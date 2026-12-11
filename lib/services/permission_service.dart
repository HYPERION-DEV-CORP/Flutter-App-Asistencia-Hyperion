// lib/services/permission_service.dart
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';

typedef JsonMap = Map<String, dynamic>;
typedef HeaderMap = Map<String, String>;

class PermissionService {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static Future<HeaderMap> _buildHeaders() async {
    final token = await _storage.read(key: 'auth_token');
    return <String, String>{
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  /// Consulta todas las solicitudes de papeletas del trabajador logueado
  static Future<JsonMap> fetchMyPermissionsResult(String userId) async {
    try {
      final headers = await _buildHeaders();
      final storedId = await _storage.read(key: 'user_id');
      final effectiveId =
      (userId.trim().isNotEmpty ? userId : (storedId ?? '')).trim();

      if (effectiveId.isEmpty) {
        return <String, dynamic>{
          'success': false,
          'permissions': <JsonMap>[],
          'error': 'No se encontró el identificador del trabajador.',
        };
      }

      final uri = Uri.parse(
        '${ApiConfig.baseUrl}/permissions?userId=${Uri.encodeComponent(effectiveId)}',
      );
      final response = await http.get(uri, headers: headers);

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;
      if (isJson && response.statusCode == 200) {
        final decoded = jsonDecode(response.body) as JsonMap;
        final rawList = decoded['permissions'] as List? ?? [];
        final parsed = rawList.map((e) => JsonMap.from(e as Map)).toList();
        return <String, dynamic>{
          'success': true,
          'permissions': parsed,
        };
      }

      debugPrint(
        'Error fetchMyPermissionsResult (${response.statusCode}): ${response.body}',
      );
      return <String, dynamic>{
        'success': false,
        'permissions': <JsonMap>[],
        'error': 'Error del servidor (${response.statusCode})',
      };
    } catch (e) {
      debugPrint('Excepción fetchMyPermissionsResult: $e');
      return <String, dynamic>{
        'success': false,
        'permissions': <JsonMap>[],
        'error': 'Sin conexión con el servidor',
      };
    }
  }

  /// Compatibilidad directa devolviendo solo la lista
  static Future<List<JsonMap>> getMyPermissions(String userId) async {
    final res = await fetchMyPermissionsResult(userId);
    return (res['permissions'] as List<JsonMap>?) ?? <JsonMap>[];
  }

  /// Envía una nueva papeleta (Horas Extras, Permiso por Días o Permiso por Horas)
  static Future<JsonMap> createPermission({
    required String userId,
    required String type,
    String? area,
    required String reason,
    String? permitReasonCategory,
    String? overtimeCompensation,
    JsonMap? metadata,
    required DateTime startDate,
    required DateTime endDate,
    required String signatureBase64,
  }) async {
    try {
      final headers = await _buildHeaders();
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/permissions'),
        headers: headers,
        body: jsonEncode({
          'userId': userId,
          'type': type,
          'area': area,
          'reason': reason,
          'permitReasonCategory': permitReasonCategory,
          'overtimeCompensation': overtimeCompensation,
          'metadata': metadata,
          'startDate': startDate.toUtc().toIso8601String(),
          'endDate': endDate.toUtc().toIso8601String(),
          'signatureBase64': signatureBase64,
        }),
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;
      if (isJson) {
        final decoded = jsonDecode(response.body) as JsonMap;
        if (response.statusCode == 200 || response.statusCode == 201) {
          return <String, dynamic>{'success': true, ...decoded};
        }
        return <String, dynamic>{
          'success': false,
          'error': decoded['error'] ?? 'Error al registrar solicitud',
        };
      }
      return <String, dynamic>{
        'success': false,
        'error': 'Error de respuesta del servidor (${response.statusCode})',
      };
    } catch (e) {
      return <String, dynamic>{
        'success': false,
        'error': e.toString().replaceAll('Exception: ', ''),
      };
    }
  }
}