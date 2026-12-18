import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

class DnieSignBottomSheet extends StatefulWidget {
  final String tareoId;
  final String jwtToken;
  final String pdfBase64;
  final String nextJsBaseUrl;
  final Future<void> Function(Uint8List signedPdfBytes) onSignedSuccess;

  const DnieSignBottomSheet({
    super.key,
    required this.tareoId,
    required this.jwtToken,
    required this.pdfBase64,
    required this.nextJsBaseUrl,
    required this.onSignedSuccess,
  });

  @override
  State<DnieSignBottomSheet> createState() => _DnieSignBottomSheetState();
}

class _DnieSignBottomSheetState extends State<DnieSignBottomSheet> {
  static const MethodChannel _dnieChannel = MethodChannel('hyperion/dnie_nfc');

  final TextEditingController _canController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();

  bool _processing = false;
  String _statusMessage = '';
  String? _errorMessage;

  Future<void> _startDnieSigningFlow() async {
    final can = _canController.text.trim();
    final pin = _pinController.text.trim();

    if (can.length != 6) {
      setState(() => _errorMessage = 'Ingresa el código CAN de 6 dígitos (esquina inferior derecha del DNIe).');
      return;
    }
    if (pin.length < 4 || pin.length > 8) {
      setState(() => _errorMessage = 'Ingresa tu PIN de firma digital del DNIe (6 a 8 dígitos).');
      return;
    }
    if (widget.pdfBase64.trim().isEmpty) {
      setState(() => _errorMessage = 'El documento PDF del tareo está vacío. Vuelve a cargar el tareo.');
      return;
    }

    setState(() {
      _processing = true;
      _errorMessage = null;
      _statusMessage = 'Acerca tu DNIe 3.0 a la parte trasera del teléfono y mantenlo quieto...';
    });

    try {
      // 1. Abrir canal PACE con CAN, verificar PIN y leer certificado de firma CE82
      final certMap = await _dnieChannel.invokeMapMethod<String, dynamic>(
        'connectAndReadCertificates',
        {'can': can, 'pin': pin},
      );

      if (certMap == null || (certMap['signingCertBase64'] as String? ?? '').isEmpty) {
        throw Exception('No se pudo obtener el certificado de firma desde el DNIe 3.0.');
      }

      final String signingCertB64 = certMap['signingCertBase64'];
      final List<String> chainCertsB64 = List<String>.from(certMap['chainCertsBase64'] ?? [signingCertB64]);
      final String signerName = certMap['signerName'] ?? 'TITULAR DNIE';
      final String signerDni = certMap['signerDni'] ?? '';

      setState(() {
        _statusMessage = 'Titular: $signerName ($signerDni)\nPreparando documento PAdES en servidor...';
      });

      // 2. Enviar certificado y PDF base al backend Next.js -> HyperionPadesApi
      final prepareUri = Uri.parse('${widget.nextJsBaseUrl}/api/tareos/${widget.tareoId}/sign/prepare');
      final prepareResp = await http
          .post(
        prepareUri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.jwtToken}',
        },
        body: jsonEncode({
          'pdfBase64': widget.pdfBase64,
          'signingCertBase64': signingCertB64,
          'signingCertificateBase64': signingCertB64,
          'chainCertsBase64': chainCertsB64,
          'chainCertificatesBase64': chainCertsB64,
          'signerName': signerName,
          'signerDni': signerDni,
          'reason': 'Conformidad de Registro de Asistencia - Ley N° 27269',
          'location': 'Perú',
        }),
      )
          .timeout(const Duration(seconds: 20));

      if (prepareResp.statusCode != 200) {
        throw Exception('Error preparando firma en servidor (${prepareResp.statusCode}): ${prepareResp.body}');
      }

      final prepareJson = jsonDecode(prepareResp.body) as Map<String, dynamic>;
      final String sessionId = (prepareJson['sessionId'] ?? prepareJson['transactionId'])?.toString() ?? '';
      final String digestSha256B64 = prepareJson['digestSha256Base64']?.toString() ?? '';
      final String signedAttributesB64 = prepareJson['signedAttributesBase64']?.toString() ?? '';

      if (sessionId.isEmpty || digestSha256B64.isEmpty) {
        throw Exception('Respuesta incompleta de /prepare: ${prepareResp.body}');
      }

      setState(() {
        _statusMessage = 'Firmando criptográficamente en chip DNIe 3.0...\nNo retires el DNIe todavía.';
      });

      // 3. Firmar el hash SHA-256 dentro del chip seguro del DNIe 3.0
      final String? signatureB64 = await _dnieChannel.invokeMethod<String>(
        'signHashWithPin',
        {
          'pin': pin,
          'digestSha256Base64': digestSha256B64,
          'signedAttributesBase64': signedAttributesB64,
        },
      );

      if (signatureB64 == null || signatureB64.isEmpty) {
        throw Exception('El chip DNIe no devolvió la firma digital.');
      }

      setState(() {
        _statusMessage = 'Incrustando firma PAdES-BASELINE-B en el PDF...';
      });

      // 4. Completar la firma PAdES en el servidor y obtener el PDF firmado
      final completeUri = Uri.parse('${widget.nextJsBaseUrl}/api/tareos/${widget.tareoId}/sign/complete');
      final completeResp = await http
          .post(
        completeUri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.jwtToken}',
        },
        body: jsonEncode({
          'sessionId': sessionId,
          'transactionId': sessionId,
          'signatureBase64': signatureB64,
          'rawSignatureBase64': signatureB64,
          'cmsSignatureBase64': signatureB64,
          'signerName': signerName,
          'signerDni': signerDni,
        }),
      )
          .timeout(const Duration(seconds: 20));

      if (completeResp.statusCode != 200) {
        throw Exception('Error completando firma PAdES (${completeResp.statusCode}): ${completeResp.body}');
      }

      final completeJson = jsonDecode(completeResp.body) as Map<String, dynamic>;
      final String signedPdfB64 = completeJson['signedPdfBase64']?.toString() ?? '';
      if (signedPdfB64.isEmpty) {
        throw Exception('El servidor completó la firma pero no devolvió signedPdfBase64.');
      }
      final Uint8List signedPdfBytes = base64Decode(signedPdfB64);

      await _dnieChannel.invokeMethod('disconnect');

      if (!mounted) return;
      Navigator.of(context).pop();
      await widget.onSignedSuccess(signedPdfBytes);
    } catch (e) {
      try {
        await _dnieChannel.invokeMethod('disconnect');
      } catch (_) {}
      if (mounted) {
        setState(() {
          _processing = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  void dispose() {
    _canController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Firmar Tareo con DNIe 3.0',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Acerca tu DNIe 3.0 a la parte trasera del teléfono y mantenlo quieto...',
            style: TextStyle(fontSize: 13, color: Colors.black54),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _canController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            enabled: !_processing,
            decoration: const InputDecoration(
              labelText: 'Código CAN (6 dígitos)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _pinController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 8,
            enabled: !_processing,
            decoration: const InputDecoration(
              labelText: 'PIN de Firma Digital',
              border: OutlineInputBorder(),
            ),
          ),
          if (_statusMessage.isNotEmpty && _processing) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _statusMessage,
                    style: TextStyle(fontSize: 12.5, color: Colors.teal.shade800),
                  ),
                ),
              ],
            ),
          ],
          if (_errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorMessage!,
              style: TextStyle(color: Colors.red.shade700, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _processing ? null : _startDnieSigningFlow,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 13),
              foregroundColor: Colors.teal.shade800,
              side: BorderSide(color: Colors.teal.shade700),
            ),
            icon: const Icon(Icons.nfc),
            label: Text(
              _processing ? 'Procesando firma NFC...' : 'Iniciar Firma NFC',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}