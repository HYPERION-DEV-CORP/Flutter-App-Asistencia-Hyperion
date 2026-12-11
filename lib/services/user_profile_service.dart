// lib/services/user_profile_service.dart
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';

typedef JsonMap = Map<String, dynamic>;

class UserProfileService {
  static Future<JsonMap> getProfileSignature(String userId) async {
    final res = await http.get(
      Uri.parse('${ApiConfig.baseUrl}/users/signature?userId=$userId'),
      headers: {'Content-Type': 'application/json'},
    );
    return _decode(res);
  }

  static Future<JsonMap> updateProfileSignature({
    required String userId,
    required String signatureBase64,
  }) async {
    final res = await http.patch(
      Uri.parse('${ApiConfig.baseUrl}/users/signature'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'userId': userId, 'signatureBase64': signatureBase64}),
    );
    return _decode(res);
  }

  static Future<String?> getProfileAvatar(String userId) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/users/$userId');
    final response = await http.get(
      url,
      headers: {'Content-Type': 'application/json'},
    );

    final isJson =
        response.headers['content-type']?.contains('application/json') ?? false;
    if (isJson && response.statusCode == 200 && response.body.isNotEmpty) {
      final data = jsonDecode(response.body);
      final user = data['user'] ?? data;
      return user['avatarUrl']?.toString();
    }
    return null;
  }

  static Future<String?> uploadProfileAvatar({
    required String userId,
    required File imageFile,
    String? token,
  }) async {
    final bytes = await imageFile.readAsBytes();
    final lowerPath = imageFile.path.toLowerCase();
    final mimeType = lowerPath.endsWith('.png')
        ? 'image/png'
        : lowerPath.endsWith('.webp')
        ? 'image/webp'
        : 'image/jpeg';

    final dataUri = 'data:$mimeType;base64,${base64Encode(bytes)}';

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };

    final res = await http.post(
      Uri.parse('${ApiConfig.baseUrl}/users/avatar'),
      headers: headers,
      body: jsonEncode({
        'userId': userId,
        'imageBase64': dataUri,
      }),
    );

    final data = _decode(res);
    return data['avatarUrl']?.toString();
  }

  static Future<JsonMap> changePassword({
    required String userId,
    required String currentPassword,
    required String newPassword,
  }) async {
    final res = await http.patch(
      Uri.parse('${ApiConfig.baseUrl}/users/password'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'userId': userId,
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      }),
    );
    return _decode(res);
  }

  static Future<JsonMap> forgotPassword(String identifier) async {
    final res = await http.post(
      Uri.parse('${ApiConfig.baseUrl}/auth/forgot-password'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'identifier': identifier}),
    );
    return _decode(res);
  }

  static Future<JsonMap> resetPassword({
    required String identifier,
    required String code,
    required String newPassword,
  }) async {
    final res = await http.post(
      Uri.parse('${ApiConfig.baseUrl}/auth/reset-password'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'identifier': identifier,
        'code': code,
        'newPassword': newPassword,
      }),
    );
    return _decode(res);
  }

  static Future<JsonMap> getMonthlyTareo({
    required String userId,
    required int year,
    required int month,
  }) async {
    final res = await http.get(
      Uri.parse(
        '${ApiConfig.baseUrl}/reports/attendance-sheet?userId=$userId&year=$year&month=$month',
      ),
      headers: {'Content-Type': 'application/json'},
    );
    return _decode(res);
  }

  static Future<JsonMap> signMonthlyClosing({
    required String userId,
    required int year,
    required int month,
    required String closingSignatureBase64,
  }) async {
    final res = await http.post(
      Uri.parse('${ApiConfig.baseUrl}/reports/attendance-sheet/sign-closing'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'userId': userId,
        'year': year,
        'month': month,
        'closingSignature': closingSignatureBase64,
      }),
    );
    return _decode(res);
  }

  static JsonMap _decode(http.Response res) {
    final isJson =
        res.headers['content-type']?.contains('application/json') ?? false;
    if (!isJson) {
      throw Exception(
        'Respuesta inesperada del servidor (HTTP ${res.statusCode}). Verifique el despliegue del backend.',
      );
    }

    final data = res.body.isNotEmpty
        ? jsonDecode(res.body) as JsonMap
        : <String, dynamic>{};
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return data;
    }
    throw Exception(data['error'] ?? 'Error de servidor (${res.statusCode})');
  }
}