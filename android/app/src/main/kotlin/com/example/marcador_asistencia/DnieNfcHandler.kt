package com.example.marcador_asistencia

import android.app.Activity
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.IsoDep
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import net.sf.scuba.smartcards.APDUWrapper
import net.sf.scuba.smartcards.CardService
import net.sf.scuba.smartcards.CardServiceException
import net.sf.scuba.smartcards.CommandAPDU
import net.sf.scuba.smartcards.ResponseAPDU
import org.bouncycastle.jce.provider.BouncyCastleProvider
import org.jmrtd.PACEKeySpec
import org.jmrtd.PassportService
import org.jmrtd.lds.CardAccessFile
import org.jmrtd.lds.PACEInfo
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.security.Security
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.concurrent.atomic.AtomicBoolean
import javax.security.auth.x500.X500Principal

class DnieNfcHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "DNIE_HYBRID"

        // Manual APDU DNIe v3.0 (IN Groupe / SELP)
        private val AID_IAS = byteArrayOf(
            0xA0.toByte(), 0x00, 0x00, 0x00, 0x77, 0x03, 0x0C, 0x60,
            0x00, 0x00, 0x00, 0xFE.toByte(), 0x00, 0x00, 0x05, 0x00
        )
        private val AID_ADF_PKI = byteArrayOf(
            0xE8.toByte(), 0x28, 0xBD.toByte(), 0x08, 0x0F, 0xD2.toByte(),
            0x50, 0x47, 0x65, 0x6E, 0x65, 0x72, 0x69, 0x63
        )
        private val FID_CERT_FIRMA_V3 = byteArrayOf(0xCE.toByte(), 0x82.toByte())

        // DNIe 3.0 PKCS#15 estándar
        private val AID_PKCS15 = byteArrayOf(
            0xA0.toByte(), 0x00, 0x00, 0x00, 0x63, 0x50, 0x4B, 0x43, 0x53, 0x2D, 0x31, 0x35
        )
        private val FID_CERT_FIRMA_P15 = byteArrayOf(0x50, 0x02)

        // Prefijo DigestInfo ASN.1 para SHA-256 (PKCS#1 v1.5) — usado solo en PKCS#15
        private val SHA256_DIGEST_INFO_PREFIX = byteArrayOf(
            0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86.toByte(), 0x48, 0x01,
            0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20
        )
    }

    init {
        Security.removeProvider("BC")
        Security.insertProviderAt(BouncyCastleProvider(), 1)
    }

    private var nfcAdapter: NfcAdapter? = NfcAdapter.getDefaultAdapter(activity)
    private var activeIsoDep: IsoDep? = null
    private var activeCardService: CardService? = null
    private var activeWrapper: APDUWrapper? = null
    private var secureService: PassportService? = null
    private var isInGroupeApplet = false
    private var useSmForPki = false
    private var pinAlreadyVerifiedInSession = false
    private var verifiedPinRef: Int = 0x03
    private val mainHandler = Handler(Looper.getMainLooper())
    private var timeoutRunnable: Runnable? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isNfcAvailable" -> {
                result.success(nfcAdapter != null && nfcAdapter?.isEnabled == true)
            }

            "connectAndReadCertificates" -> {
                val can = call.argument<String>("can")
                val pin = call.argument<String>("pin")
                if (can.isNullOrBlank() || can.length != 6) {
                    result.error("INVALID_CAN", "El CAN debe tener exactamente 6 dígitos.", null)
                    return
                }
                startNfcSession(can, pin, result)
            }

            "signHashWithPin" -> {
                val pin = call.argument<String>("pin") ?: ""
                val digestB64 = call.argument<String>("digestSha256Base64") ?: ""
                Thread {
                    try {
                        val sigB64 = executeChipSignature(pin, Base64.decode(digestB64, Base64.NO_WRAP))
                        mainHandler.post { result.success(sigB64) }
                    } catch (t: Throwable) {
                        mainHandler.post {
                            result.error("SIGN_ERROR", t.message ?: "Error firmando en chip DNIe", null)
                        }
                    }
                }.start()
            }

            "disconnect" -> {
                closeSession()
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    private fun startNfcSession(can: String, pin: String?, result: MethodChannel.Result) {
        closeSession()

        val adapter = nfcAdapter ?: NfcAdapter.getDefaultAdapter(activity).also { nfcAdapter = it }
        if (adapter == null || !adapter.isEnabled) {
            result.error("NFC_DISABLED", "Active el NFC en su teléfono antes de continuar.", null)
            return
        }

        pinAlreadyVerifiedInSession = false
        val completed = AtomicBoolean(false)

        val timeoutTask = Runnable {
            if (completed.compareAndSet(false, true)) {
                closeSession()
                result.error(
                    "NFC_TIMEOUT",
                    "Tiempo agotado esperando el DNIe. Retírelo 2 segundos y vuélvalo a apoyar en la parte trasera.",
                    null
                )
            }
        }
        timeoutRunnable = timeoutTask
        mainHandler.postDelayed(timeoutTask, 20000)

        val extras = Bundle().apply {
            putInt(NfcAdapter.EXTRA_READER_PRESENCE_CHECK_DELAY, 10000)
        }

        adapter.enableReaderMode(
            activity,
            { tag: Tag ->
                if (!completed.compareAndSet(false, true)) return@enableReaderMode
                mainHandler.removeCallbacks(timeoutTask)
                try {
                    val isoDep = IsoDep.get(tag)
                        ?: throw Exception("La tarjeta detectada no soporta ISO-DEP.")
                    isoDep.timeout = 15000
                    isoDep.connect()
                    activeIsoDep = isoDep

                    val cardService = CleanIsoDepCardService(isoDep)
                    cardService.open()

                    val service = PassportService(
                        cardService,
                        PassportService.NORMAL_MAX_TRANCEIVE_LENGTH,
                        PassportService.DEFAULT_MAX_BLOCKSIZE,
                        false,
                        false
                    )
                    service.open()

                    // 1. Leer parámetros PACE desde EF.CardAccess (MF / 011C)
                    var paceInfos: List<PACEInfo> = emptyList()
                    var lastErr = ""
                    for (caAttempt in 1..3) {
                        try {
                            val cardAccessBytes = service.getInputStream(PassportService.EF_CARD_ACCESS).readBytes()
                            paceInfos = CardAccessFile(ByteArrayInputStream(cardAccessBytes))
                                .securityInfos
                                .filterIsInstance<PACEInfo>()
                            if (paceInfos.isNotEmpty()) break
                        } catch (e: Exception) {
                            lastErr = e.message ?: "Error leyendo EF.CardAccess"
                            Log.w(TAG, "EF.CardAccess intento $caAttempt: $lastErr")
                            Thread.sleep(100)
                        }
                    }

                    if (paceInfos.isEmpty()) {
                        throw Exception("No se pudo leer EF.CardAccess. Separe el DNIe 2 segundos y vuelva a apoyarlo.")
                    }

                    // 2. Seleccionar AID_IAS ANTES de iniciar PACE para que el canal seguro SM nazca dentro del Applet IAS/PKI
                    val preSelectIas = cardService.transmit(CommandAPDU(0x00, 0xA4, 0x04, 0x0C, AID_IAS))
                    val iasPreSelected = (preSelectIas.sw == 0x9000)
                    Log.i(TAG, "Pre-SELECT IAS antes de PACE: SW=${Integer.toHexString(preSelectIas.sw).uppercase()}")

                    val paceKey = PACEKeySpec.createCANKey(can)
                    var paceOk = false

                    // Intentar PACE primero sobre IAS preseleccionado; si el lote requiere MF para PACE, reintentar en MF
                    for (attempt in 1..2) {
                        if (attempt == 2 && iasPreSelected) {
                            cardService.transmit(CommandAPDU(0x00, 0xA4, 0x00, 0x0C, byteArrayOf(0x3F, 0x00)))
                        }
                        for (info in paceInfos) {
                            try {
                                service.doPACE(
                                    paceKey,
                                    info.objectIdentifier,
                                    PACEInfo.toParameterSpec(info.parameterId),
                                    null
                                )
                                paceOk = true
                                break
                            } catch (cse: CardServiceException) {
                                lastErr = "SW=${Integer.toHexString(cse.sw).uppercase()} (${cse.message})"
                                Log.w(TAG, "PACE intento $attempt falló: $lastErr")
                            } catch (ex: Exception) {
                                lastErr = ex.message ?: "Error PACE"
                                Log.w(TAG, "PACE intento $attempt falló: $lastErr")
                            }
                        }
                        if (paceOk) break
                        if (!isoDep.isConnected) break
                        Thread.sleep(120)
                    }

                    if (!paceOk) {
                        throw Exception("Error PACE con CAN '$can': $lastErr")
                    }

                    val wrapper = service.wrapper
                    secureService = service
                    activeCardService = cardService
                    activeWrapper = wrapper

                    val certsData = readCertificatesOverPace(cardService, wrapper, pin, iasPreSelected)

                    if (pin.isNullOrBlank()) {
                        closeSession()
                    }

                    mainHandler.post { result.success(certsData) }
                } catch (t: Throwable) {
                    closeSession()
                    val cleanMsg = if (t.message?.contains("out of date", ignoreCase = true) == true) {
                        "Etiqueta NFC desactualizada. Separe el DNIe del teléfono 2 segundos y vuelva a acercarlo."
                    } else {
                        t.message ?: "Error leyendo DNIe por NFC."
                    }
                    mainHandler.post {
                        result.error("NFC_PACE_ERROR", cleanMsg, null)
                    }
                }
            },
            NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK,
            extras
        )
    }

    private fun transmitPki(
        cardService: CardService,
        wrapper: APDUWrapper?,
        useSm: Boolean,
        cmd: CommandAPDU
    ): ResponseAPDU {
        if (!useSm || wrapper == null) {
            return cardService.transmit(cmd)
        }
        return try {
            val wrapped = wrapper.wrap(cmd)
            val rawResp = cardService.transmit(wrapped)
            wrapper.unwrap(rawResp)
        } catch (cse: CardServiceException) {
            if (cse.sw != -1) {
                val sw1 = ((cse.sw shr 8) and 0xFF).toByte()
                val sw2 = (cse.sw and 0xFF).toByte()
                ResponseAPDU(byteArrayOf(sw1, sw2))
            } else {
                throw cse
            }
        }
    }

    private fun readCertificatesOverPace(
        cardService: CardService,
        wrapper: APDUWrapper?,
        pin: String?,
        iasAlreadySelected: Boolean
    ): Map<String, Any> {
        var firCertBytes = ByteArray(0)
        val diagLog = StringBuilder()

        // 1. Probar entrar directamente a ADF_PKI con SM activo (si IAS ya fue preseleccionado antes de PACE)
        var pkiSelected = false
        if (iasAlreadySelected && wrapper != null) {
            val rPkiDirect = transmitPki(cardService, wrapper, true, CommandAPDU(0x00, 0xA4, 0x04, 0x0C, AID_ADF_PKI))
            diagLog.append("PKI_DIRECT_SM=${Integer.toHexString(rPkiDirect.sw).uppercase()} ")
            if (rPkiDirect.sw == 0x9000) {
                useSmForPki = true
                pkiSelected = true
            }
        }

        // Si aún no está en ADF_PKI, seleccionar IAS y luego ADF_PKI preservando SM si el chip lo acepta
        if (!pkiSelected) {
            var rIas = transmitPki(cardService, wrapper, wrapper != null, CommandAPDU(0x00, 0xA4, 0x04, 0x0C, AID_IAS))
            if (rIas.sw == 0x9000) {
                useSmForPki = (wrapper != null)
                diagLog.append("IAS_SM=9000 ")
            } else {
                diagLog.append("IAS_SM=${Integer.toHexString(rIas.sw).uppercase()} ")
                useSmForPki = false
                rIas = cardService.transmit(CommandAPDU(0x00, 0xA4, 0x04, 0x0C, AID_IAS))
                diagLog.append("IAS_PLAIN=${Integer.toHexString(rIas.sw).uppercase()} ")
            }

            if (rIas.sw == 0x9000) {
                val rPki = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0xA4, 0x04, 0x0C, AID_ADF_PKI))
                diagLog.append("PKI=${Integer.toHexString(rPki.sw).uppercase()} ")
                pkiSelected = (rPki.sw == 0x9000)
            }
        }

        if (pkiSelected) {
            isInGroupeApplet = true

            if (pin.isNullOrBlank()) {
                return mapOf(
                    "signingCertBase64" to "",
                    "chainCertsBase64" to emptyList<String>(),
                    "signerName" to "DNIe 3.0 Verificado (PACE + PKI OK)",
                    "signerDni" to "CAN OK"
                )
            }

            var selResp = selectCe82(cardService, wrapper, useSmForPki)
            diagLog.append("CE82=${Integer.toHexString(selResp.sw).uppercase()} ")

            if (selResp.sw == 0x6985 || selResp.sw == 0x6982) {
                verifyV3Pin(cardService, wrapper, useSmForPki, pin, diagLog)
                pinAlreadyVerifiedInSession = true
                selResp = selectCe82(cardService, wrapper, useSmForPki)
                diagLog.append("CE82_POST_PIN=${Integer.toHexString(selResp.sw).uppercase()} ")
            }

            if (selResp.sw == 0x9000) {
                firCertBytes = readBinaryChunks(cardService, wrapper, useSmForPki)
            }
        }

        // 2. Esquema B de respaldo: PKCS#15 estándar -> 5002
        if (firCertBytes.isEmpty()) {
            val rP15 = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0xA4, 0x04, 0x0C, AID_PKCS15))
            diagLog.append("P15=${Integer.toHexString(rP15.sw).uppercase()} ")
            if (rP15.sw == 0x9000) {
                isInGroupeApplet = false
                if (pin.isNullOrBlank()) {
                    return mapOf(
                        "signingCertBase64" to "",
                        "chainCertsBase64" to emptyList<String>(),
                        "signerName" to "DNIe 3.0 Verificado (PKCS#15 OK)",
                        "signerDni" to "CAN OK"
                    )
                }
                val selP15 = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0xA4, 0x02, 0x0C, FID_CERT_FIRMA_P15))
                if (selP15.sw == 0x9000) {
                    firCertBytes = readBinaryChunks(cardService, wrapper, useSmForPki)
                }
            }
        }

        if (firCertBytes.isEmpty()) {
            throw Exception("Canal PACE OK, pero sin certificado. Traza: [$diagLog]")
        }

        val cf = CertificateFactory.getInstance("X.509")
        val x509Fir = cf.generateCertificate(ByteArrayInputStream(firCertBytes)) as X509Certificate

        val subject = x509Fir.subjectX500Principal.name
        val subjectRfc = x509Fir.subjectX500Principal.getName(X500Principal.RFC1779)
        Log.i(TAG, "Cert Subject: $subject")
        Log.i(TAG, "Cert Subject RFC1779: $subjectRfc")

        val cn = Regex("CN=([^,]+)").find(subject)?.groupValues?.get(1)?.trim() ?: "TITULAR DNIE"

        // 1. Buscar DNI en el CN (ej. "... FIR 70000001 hard" o "... P_FIR 70000001")
        val dniFromCn = Regex("\\b(?:FIR|AUT|CIF|P_FIR|P_AUT|P_CIF)\\s+([0-9]{8})\\b", RegexOption.IGNORE_CASE)
            .find(cn)?.groupValues?.get(1)

        // 2. Buscar en SERIALNUMBER / OID.2.5.4.5 (texto plano)
        val dniFromSerial = Regex("(?:SERIALNUMBER|2\\.5\\.4\\.5)=(?:PNOPE-|DNI-|IDPE-)?([0-9]{8})", RegexOption.IGNORE_CASE)
            .find("$subject,$subjectRfc")?.groupValues?.get(1)

        // 3. Buscar en OID.2.5.4.5 codificado en hex ASN.1 (#13... o #0C...)
        var dniFromHex: String? = null
        val hexMatch = Regex("2\\.5\\.4\\.5=#([0-9A-Fa-f]+)").find(subject)
        if (hexMatch != null) {
            try {
                val hex = hexMatch.groupValues[1]
                val decoded = hex.drop(4).chunked(2).map { it.toInt(16).toByte() }.toByteArray().toString(Charsets.UTF_8)
                dniFromHex = Regex("([0-9]{8})").find(decoded)?.groupValues?.get(1)
            } catch (_: Exception) {
            }
        }

        val dni = dniFromCn ?: dniFromSerial ?: dniFromHex
        ?: Regex("\\b([0-9]{8})\\b").find("$subject,$subjectRfc")?.groupValues?.get(1)
        ?: "00000000"

        val cleanName = cn.replace(
            Regex("\\s+(?:FIR|AUT|CIF|P_FIR|P_AUT|P_CIF)\\s+\\d{8}(?:\\s+hard)?$", RegexOption.IGNORE_CASE),
            ""
        ).trim()

        val certB64 = Base64.encodeToString(firCertBytes, Base64.NO_WRAP)
        return mapOf(
            "signingCertBase64" to certB64,
            "chainCertsBase64" to listOf(certB64),
            "signerName" to cleanName,
            "signerDni" to dni
        )
    }

    private fun selectCe82(
        cardService: CardService,
        wrapper: APDUWrapper?,
        useSm: Boolean
    ): ResponseAPDU {
        val r04 = transmitPki(cardService, wrapper, useSm, CommandAPDU(0x00, 0xA4, 0x02, 0x04, FID_CERT_FIRMA_V3, 256))
        if (r04.sw == 0x9000 || r04.sw == 0x6985 || r04.sw == 0x6982) {
            return r04
        }
        return transmitPki(cardService, wrapper, useSm, CommandAPDU(0x00, 0xA4, 0x02, 0x0C, FID_CERT_FIRMA_V3))
    }

    private fun readBinaryChunks(
        cardService: CardService,
        wrapper: APDUWrapper?,
        useSm: Boolean
    ): ByteArray {
        val out = ByteArrayOutputStream()
        var offset = 0
        var expectedDerLen = -1
        val maxChunk = 128

        while (true) {
            val toRead = if (expectedDerLen > 0) minOf(maxChunk, expectedDerLen - offset) else maxChunk
            if (toRead <= 0) break

            val p1 = (offset shr 8) and 0x7F
            val p2 = offset and 0xFF
            val resp = transmitPki(cardService, wrapper, useSm, CommandAPDU(0x00, 0xB0, p1, p2, toRead))

            if (resp.data.isNotEmpty()) {
                if (offset == 0 && resp.data.size >= 4 &&
                    resp.data[0] == 0x30.toByte() && resp.data[1] == 0x82.toByte()
                ) {
                    val bodyLen = ((resp.data[2].toInt() and 0xFF) shl 8) or (resp.data[3].toInt() and 0xFF)
                    expectedDerLen = 4 + bodyLen
                }
                out.write(resp.data)
                offset += resp.data.size
            }

            if (expectedDerLen > 0 && offset >= expectedDerLen) break
            if (resp.sw == 0x6282 || resp.sw == 0x6B00 || resp.data.size < toRead || resp.sw != 0x9000) break
        }

        val allBytes = out.toByteArray()
        return if (expectedDerLen in 1 until allBytes.size) {
            allBytes.copyOfRange(0, expectedDerLen)
        } else {
            allBytes
        }
    }

    /**
     * Verifica el PIN en IAS ECC v3.0 probando las referencias estándar de PIN de firma / usuario
     * (0x03 global, 0x83 local ADF, 0x81 local usuario, 0x01 global usuario, 0x82 local firma).
     */
    private fun verifyV3Pin(
        cardService: CardService,
        wrapper: APDUWrapper?,
        useSm: Boolean,
        pin: String,
        diagLog: StringBuilder? = null
    ) {
        val pinAscii = pin.toByteArray(Charsets.US_ASCII)
        val paddedPin = ByteArray(12) { 0xFF.toByte() }
        System.arraycopy(pinAscii, 0, paddedPin, 0, pinAscii.size.coerceAtMost(12))

        val candidates = listOf(
            Pair(0x03, paddedPin),
            Pair(0x83, paddedPin),
            Pair(0x81, paddedPin),
            Pair(0x01, paddedPin),
            Pair(0x82, paddedPin),
            Pair(0x81, pinAscii),
            Pair(0x83, pinAscii)
        )

        var lastSw = 0x6985
        for ((p2Ref, payload) in candidates) {
            val resp = transmitPki(cardService, wrapper, useSm, CommandAPDU(0x00, 0x20, 0x00, p2Ref, payload))
            lastSw = resp.sw
            diagLog?.append("PIN(${"%02X".format(p2Ref)},len=${payload.size})=${Integer.toHexString(lastSw).uppercase()} ")

            if (lastSw == 0x9000) {
                verifiedPinRef = p2Ref
                return
            }
            if ((lastSw and 0xFFF0) == 0x63C0 || lastSw == 0x6983) {
                checkPinSw(lastSw, diagLog?.toString())
            }
        }

        checkPinSw(lastSw, diagLog?.toString())
    }

    private fun executeChipSignature(pin: String, sha256Digest: ByteArray): String {
        val cardService = activeCardService
            ?: throw Exception("La sesión NFC con el DNIe se perdió. Mantenga el DNIe pegado al teléfono.")
        val wrapper = activeWrapper

        val pinAscii = pin.toByteArray(Charsets.US_ASCII)

        if (isInGroupeApplet) {
            if (!pinAlreadyVerifiedInSession) {
                verifyV3Pin(cardService, wrapper, useSmForPki, pin)
                pinAlreadyVerifiedInSession = true
            }

            val mseData = byteArrayOf(0x84.toByte(), 0x01, 0x82.toByte(), 0x80.toByte(), 0x01, 0x42)
            var mseResp = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0x22, 0x41, 0xB6, mseData))
            if (mseResp.sw == 0x6982 || mseResp.sw == 0x6985) {
                verifyV3Pin(cardService, wrapper, useSmForPki, pin)
                pinAlreadyVerifiedInSession = true
                mseResp = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0x22, 0x41, 0xB6, mseData))
            }
            if (mseResp.sw != 0x9000) {
                throw Exception("Error MSE_SET (SW=${Integer.toHexString(mseResp.sw).uppercase()}).")
            }

            // En IAS ECC v3.0 (algoritmo 0x42), PSO_SIGN espera exactamente los 32 bytes crudos del hash SHA-256
            val signResp = transmitPki(
                cardService,
                wrapper,
                useSmForPki,
                CommandAPDU(0x00, 0x2A, 0x9E, 0x9A, sha256Digest, 256)
            )
            Log.i(TAG, "PSO_SIGN (raw 32B): SW=${Integer.toHexString(signResp.sw).uppercase()}, len=${signResp.data.size}")

            if (signResp.sw != 0x9000) {
                throw Exception("Error PSO_SIGN (SW=${Integer.toHexString(signResp.sw).uppercase()}).")
            }
            return Base64.encodeToString(signResp.data, Base64.NO_WRAP)
        } else {
            val verifyResp = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0x20, 0x00, 0x81, pinAscii))
            checkPinSw(verifyResp.sw)

            val mseData = byteArrayOf(0x80.toByte(), 0x01, 0x02, 0x84.toByte(), 0x01, 0x01)
            val mseResp = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0x22, 0x41, 0xB6, mseData))
            if (mseResp.sw != 0x9000) {
                throw Exception("Error MSE_SET (SW=${Integer.toHexString(mseResp.sw).uppercase()}).")
            }

            val digestInfo = SHA256_DIGEST_INFO_PREFIX + sha256Digest
            val signResp = transmitPki(cardService, wrapper, useSmForPki, CommandAPDU(0x00, 0x2A, 0x9E, 0x9A, digestInfo, 256))
            if (signResp.sw != 0x9000) {
                throw Exception("Error PSO_SIGN (SW=${Integer.toHexString(signResp.sw).uppercase()}).")
            }
            return Base64.encodeToString(signResp.data, Base64.NO_WRAP)
        }
    }

    private fun checkPinSw(sw: Int, trace: String? = null) {
        if (sw == 0x9000) return
        if ((sw and 0xFFF0) == 0x63C0) {
            val tries = sw and 0x000F
            throw Exception("PIN incorrecto. Intentos restantes: $tries")
        }
        if (sw == 0x6983) {
            throw Exception("El PIN de su DNIe está bloqueado.")
        }
        val extra = if (!trace.isNullOrBlank()) " [$trace]" else ""
        throw Exception("Error verificando PIN (SW=${Integer.toHexString(sw).uppercase()}).$extra")
    }

    private fun closeSession() {
        timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutRunnable = null
        try {
            nfcAdapter?.disableReaderMode(activity)
        } catch (_: Exception) {
        }
        try {
            secureService?.close()
        } catch (_: Exception) {
        }
        try {
            activeCardService?.close()
        } catch (_: Exception) {
        }
        try {
            activeIsoDep?.close()
        } catch (_: Exception) {
        } finally {
            activeWrapper = null
            activeCardService = null
            secureService = null
            activeIsoDep = null
            useSmForPki = false
            pinAlreadyVerifiedInSession = false
        }
    }

    private class CleanIsoDepCardService(private val isoDep: IsoDep) : CardService() {
        override fun open() {
            if (!isoDep.isConnected) isoDep.connect()
        }

        override fun isOpen(): Boolean = isoDep.isConnected

        override fun transmit(commandAPDU: CommandAPDU): ResponseAPDU {
            var resp = transceiveClean(commandAPDU.bytes)
            var sw1 = (resp.sw shr 8) and 0xFF
            var sw2 = resp.sw and 0xFF

            if (sw1 == 0x61) {
                val out = ByteArrayOutputStream()
                while (sw1 == 0x61) {
                    if (resp.data.isNotEmpty()) out.write(resp.data)
                    val getRespCmd = byteArrayOf(0x00, 0xC0.toByte(), 0x00, 0x00, sw2.toByte())
                    resp = transceiveClean(getRespCmd)
                    sw1 = (resp.sw shr 8) and 0xFF
                    sw2 = resp.sw and 0xFF
                }
                if (resp.data.isNotEmpty()) out.write(resp.data)
                out.write(sw1)
                out.write(sw2)
                return ResponseAPDU(out.toByteArray())
            }
            return resp
        }

        private fun transceiveClean(cmdBytes: ByteArray): ResponseAPDU {
            val raw = isoDep.transceive(cmdBytes)
            if (raw.size < 2) {
                return ResponseAPDU(byteArrayOf(0x6F, 0x00))
            }

            val alreadyValid9000 = raw[raw.size - 2] == 0x90.toByte() && raw[raw.size - 1] == 0x00.toByte()
            if (alreadyValid9000) {
                return ResponseAPDU(raw)
            }

            val hasPcbPrefix = raw[0] == 0x02.toByte() || raw[0] == 0x03.toByte()
            if (hasPcbPrefix) {
                val last = raw[raw.size - 1]
                if (last == 0x90.toByte()) {
                    val fixed = ByteArray(raw.size)
                    System.arraycopy(raw, 1, fixed, 0, raw.size - 1)
                    fixed[fixed.size - 1] = 0x00
                    return ResponseAPDU(fixed)
                }

                if (raw.size == 2) {
                    val sw1 = last.toInt() and 0xFF
                    val sw2 = when (sw1) {
                        0x69 -> 0x85
                        0x6A -> 0x82
                        0x62 -> 0x82
                        0x68 -> 0x82
                        0x63 -> 0xC0
                        else -> 0x00
                    }
                    return ResponseAPDU(byteArrayOf(sw1.toByte(), sw2.toByte()))
                }
            }

            return ResponseAPDU(raw)
        }

        override fun getATR(): ByteArray? = isoDep.historicalBytes ?: isoDep.hiLayerResponse

        override fun close() {
            try {
                isoDep.close()
            } catch (_: Exception) {
            }
        }

        override fun isConnectionLost(e: Exception?): Boolean = !isoDep.isConnected
    }
}