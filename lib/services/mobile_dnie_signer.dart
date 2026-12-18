import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

class MobileDnieSignerService {
  static const _channel = MethodChannel('hyperion/dnie_nfc');
  final String nextJsBaseUrl;

  MobileDnieSignerService({required this.nextJsBaseUrl});

  Future<bool> isNfcAvailable() async {
    final res = await _channel.invokeMethod<bool>('isNfcAvailable');
    return res ?? false;
  }

  Future<Uint8List> signTareoWithDnie({
    required String tareoId,
    required String jwtToken,
    required String can6Digits,
    required String signaturePin,
    required String pdfBase64,
    void Function(String stepMessage)? onProgress,
  }) async {
    try {
      onProgress?.call('Acerca tu DNIe 3.0 a la parte trasera del teléfono y mantenlo quieto...');

      // 1. Abrir canal seguro PACE (con CAN de 6 dígitos) y leer certificados públicos del chip
      final certMap = await _channel.invokeMapMethod<String, dynamic>(
        'connectAndReadCertificates',
        {'can': can6Digits},
      );

      if (certMap == null) {
        throw Exception('No se obtuvieron datos del DNIe 3.0.');
      }

      onProgress?.call('Preparando documento en el servidor...');

      // 2. Pedir a Next.js que prepare el PDF y devuelva el hash SHA-256 a firmar
      final prepareRes = await http.post(
        Uri.parse('$nextJsBaseUrl/api/tareos/$tareoId/sign/prepare'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $jwtToken',
        },
        body: jsonEncode({
          'signingCertBase64': certMap['signingCertBase64'],
          'chainCertsBase64': certMap['chainCertsBase64'],
          'signerName': certMap['signerName'],
          'signerDni': certMap['signerDni'],
          'pdfBase64': pdfBase64,
        }),
      );

      if (prepareRes.statusCode != 200) {
        throw Exception('Error preparando firma: ${prepareRes.body}');
      }

      final prepareJson = jsonDecode(prepareRes.body) as Map<String, dynamic>;
      final String sessionId = prepareJson['sessionId'];
      final String digestSha256Base64 = prepareJson['digestSha256Base64'];

      onProgress?.call('Firmando con el chip del DNIe (no retires la tarjeta)...');

      // 3. Validar PIN y firmar el digest en el chip DNIe por NFC
      final String? rawSignatureBase64 = await _channel.invokeMethod<String>(
        'signHashWithPin',
        {
          'pin': signaturePin,
          'digestSha256Base64': digestSha256Base64,
        },
      );

      if (rawSignatureBase64 == null || rawSignatureBase64.isEmpty) {
        throw Exception('El chip DNIe no devolvió la firma digital.');
      }

      onProgress?.call('Ensamblando PDF con validez legal...');

      // 4. Enviar los 256 bytes firmados a Next.js para cerrar el PDF PAdES-BASELINE-B
      final completeRes = await http.post(
        Uri.parse('$nextJsBaseUrl/api/tareos/$tareoId/sign/complete'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $jwtToken',
        },
        body: jsonEncode({
          'sessionId': sessionId,
          'rawSignatureBase64': rawSignatureBase64,
        }),
      );

      if (completeRes.statusCode != 200) {
        throw Exception('Error ensamblando PDF firmado: ${completeRes.body}');
      }

      final completeJson = jsonDecode(completeRes.body) as Map<String, dynamic>;
      return base64Decode(completeJson['signedPdfBase64'] as String);
    } finally {
      await _channel.invokeMethod('disconnect');
    }
  }
}