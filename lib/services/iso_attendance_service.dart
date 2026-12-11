// lib/services/iso_attendance_service.dart
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';

class IsoAttendanceService {
  static const _storage = FlutterSecureStorage();
  static const String _configStorageKey = 'company_lunch_config';
  static const String _remoteAllowedKey = 'user_is_remote_allowed';

  static Map<String, dynamic> get defaultCompanyConfig => {
    'biometricCheckInStart': '06:00',
    'biometricCheckInEnd': '11:59',
    'lunchWindowStart': '13:00',
    'lunchWindowEnd': '13:30',
    'lunchReturnEnd': '16:59',
    'lunchDurationMinutes': 60,
    'biometricCheckOutStart': '17:00',
    'lunchDays': [1, 2, 3, 4, 5],
    'saturdayWorkHours': 4.5,
  };

  static Future<void> saveRemoteAllowed(bool? isAllowed) async {
    if (isAllowed == null) return;
    await _storage.write(key: _remoteAllowedKey, value: isAllowed ? 'true' : 'false');
  }

  static Future<bool> getSavedRemoteAllowed() async {
    try {
      final raw = await _storage.read(key: _remoteAllowedKey);
      return raw == 'true';
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isRemoteAllowed() => getSavedRemoteAllowed();

  static Future<void> saveCompanyConfig(Map<String, dynamic>? config) async {
    if (config == null) return;
    await _storage.write(key: _configStorageKey, value: jsonEncode(config));
  }

  static Future<Map<String, dynamic>> getSavedCompanyConfig() async {
    try {
      final raw = await _storage.read(key: _configStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        return {...defaultCompanyConfig, ...decoded};
      }
    } catch (_) {}
    return defaultCompanyConfig;
  }

  static Future<Map<String, dynamic>> getCompanyConfig() => getSavedCompanyConfig();

  static Future<Map<String, dynamic>> getTodayStatus(String userId) async {
    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/attendance/today?userId=$userId'),
        headers: {'Content-Type': 'application/json'},
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;
      if (isJson && response.statusCode == 200) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;

        if (decoded['companyConfig'] is Map<String, dynamic>) {
          await saveCompanyConfig(decoded['companyConfig'] as Map<String, dynamic>);
        }
        if (decoded['isRemoteAllowed'] is bool) {
          await saveRemoteAllowed(decoded['isRemoteAllowed'] as bool);
        } else if (decoded['user'] is Map && decoded['user']['isRemoteAllowed'] is bool) {
          await saveRemoteAllowed(decoded['user']['isRemoteAllowed'] as bool);
        }

        final record = decoded['record'] is Map
            ? Map<String, dynamic>.from(decoded['record'] as Map)
            : null;

        final records = <String, dynamic>{
          if (record?['checkIn'] != null) 'CHECK_IN': record!['checkIn'],
          if (record?['lunchStart'] != null) 'LUNCH_START': record!['lunchStart'],
          if (record?['lunchEnd'] != null) 'LUNCH_END': record!['lunchEnd'],
          if (record?['checkOut'] != null) 'CHECK_OUT': record!['checkOut'],
        };

        String nextAction = 'CHECK_IN';
        String nextActionLabel = 'Registrar Ingreso (Entrada)';

        if (records['CHECK_IN'] == null) {
          nextAction = 'CHECK_IN';
          nextActionLabel = 'Registrar Ingreso (Entrada)';
        } else if (records['LUNCH_START'] == null) {
          nextAction = 'LUNCH_START';
          nextActionLabel = 'Iniciar Refrigerio';
        } else if (records['LUNCH_END'] == null) {
          nextAction = 'LUNCH_END';
          nextActionLabel = 'Finalizar Refrigerio (Retorno)';
        } else if (records['CHECK_OUT'] == null) {
          nextAction = 'CHECK_OUT';
          nextActionLabel = 'Registrar Salida';
        } else {
          nextAction = 'COMPLETED';
          nextActionLabel = 'Jornada Completada';
        }

        return {
          'success': true,
          'data': decoded,
          'record': record,
          'records': records,
          'nextAction': nextAction,
          'nextActionLabel': nextActionLabel,
          'companyConfig': decoded['companyConfig'],
          'isRemoteAllowed': decoded['isRemoteAllowed'],
        };
      }
      return {'success': false, 'data': null};
    } catch (e) {
      return {'success': false, 'data': null};
    }
  }

  static Future<Map<String, dynamic>> postAttendance({
    required String userId,
    required String type,
    required String actionType,
    required double lat,
    required double lng,
    String? signature,
    String? qrContent,
    String? qrToken,
    String? nfcToken,
    String? biometricToken,
  }) async {
    try {
      final url = Uri.parse('${ApiConfig.baseUrl}/attendance');

      final finalQr = qrToken ?? qrContent;

      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'userId': userId,
          'type': type,
          'actionType': actionType,
          'lat': lat.toString(),
          'lng': lng.toString(),
          'signature': signature,
          'qrContent': finalQr,
          'nfcToken': nfcToken,
          'biometricToken': biometricToken,
        }),
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;

      if (isJson) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (response.statusCode == 200 || response.statusCode == 201) {
          return {
            'success': true,
            'message': data['message'] ?? 'Marcación registrada con éxito',
            'data': data,
          };
        } else {
          return {
            'success': false,
            'message': data['error'] ?? 'Error en la solicitud',
          };
        }
      } else {
        return {
          'success': false,
          'message':
          'Respuesta no válida del servidor (${response.statusCode}). Verifique la conexión con Next.js.',
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message':
        'Error de conexión o red: ${e.toString().replaceAll('Exception: ', '')}',
      };
    }
  }

  static Future<Map<String, dynamic>> getRemoteLocations(String userId) async {
    try {
      final response = await http.get(
        Uri.parse('${ApiConfig.baseUrl}/users/home-address?userId=$userId'),
        headers: {'Content-Type': 'application/json'},
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;
      if (isJson && response.statusCode == 200) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final rawList = (decoded['locations'] as List? ?? []);
        final normalized = rawList.map((item) {
          final map = Map<String, dynamic>.from(item as Map);
          map['label'] = map['alias'] ?? map['label'] ?? 'Ubicación Remota';
          return map;
        }).toList();

        return {'success': true, ...decoded, 'locations': normalized};
      }
      return {'success': false, 'locations': []};
    } catch (e) {
      return {'success': false, 'locations': []};
    }
  }

  static Future<Map<String, dynamic>> saveRemoteLocation({
    required String userId,
    required String label,
    required double latitude,
    required double longitude,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/users/home-address'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'userId': userId,
          'alias': label,
          'lat': latitude,
          'lng': longitude,
        }),
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;
      if (isJson) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        if (response.statusCode == 200 || response.statusCode == 201) {
          return {
            'success': true,
            'message': decoded['message'] ?? 'Ubicación remota registrada',
            ...decoded,
          };
        }
        return {
          'success': false,
          'error': decoded['error'] ?? 'Error al guardar ubicación',
        };
      }
      return {
        'success': false,
        'error': 'Error de respuesta del servidor (${response.statusCode})',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString().replaceAll('Exception: ', ''),
      };
    }
  }

  static Future<Map<String, dynamic>> deleteRemoteLocation({
    required String userId,
    required String locationId,
  }) async {
    try {
      final response = await http.delete(
        Uri.parse(
          '${ApiConfig.baseUrl}/users/home-address?userId=$userId&id=$locationId',
        ),
        headers: {'Content-Type': 'application/json'},
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;
      if (isJson) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        if (response.statusCode == 200) {
          return {
            'success': true,
            'message': decoded['message'] ?? 'Ubicación remota eliminada',
            ...decoded,
          };
        }
        return {
          'success': false,
          'error': decoded['error'] ?? 'Error al eliminar ubicación',
        };
      }
      return {
        'success': false,
        'error': 'Error de respuesta del servidor (${response.statusCode})',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString().replaceAll('Exception: ', ''),
      };
    }
  }
}