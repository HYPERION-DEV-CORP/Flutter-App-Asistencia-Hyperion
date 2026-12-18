// lib/config/api_config.dart
class ApiConfig {
  // Cambia ambos a 'false' únicamente cuando vayas a generar el APK final de Producción
  static const bool isLocal = false; //true si es local
  static const bool isStaging = false; //false si es modo prueba

  static const String _localUrl = 'http://192.168.1.145:3000/api/v1';
  static const String _prodUrl =
      'https://frontend-backend-asistencia-hyperion.onrender.com/api/v1';
  static const String _stagingUrl =
      'https://frontend-backend-asistencia-hyperion-uvn7.onrender.com/api/v1';

  static String get baseUrl {
    if (isLocal) return _localUrl;
    return isStaging ? _stagingUrl : _prodUrl;
  }
}