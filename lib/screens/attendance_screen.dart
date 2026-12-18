// lib/screens/attendance_screen.dart
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../config/api_config.dart';
import '../services/biometric_service.dart';
import '../services/iso_attendance_service.dart';
import '../services/location_service.dart';
import '../services/nfc_service.dart';
import '../services/notification_service.dart';
import '../services/security_service.dart';
import '../services/user_profile_service.dart';
import '../theme/hyperion_colors.dart';
import '../main.dart';
import 'create_permission_screen.dart';
import 'monthly_tareo_sign_screen.dart';

class AttendanceScreen extends StatefulWidget {
  final String userId;
  final String userName;

  const AttendanceScreen({
    super.key,
    required this.userId,
    required this.userName,
  });

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  final _storage = const FlutterSecureStorage();
  bool _isProcessing = false;
  bool _isLoadingStatus = true;
  bool _isRemoteAllowed = false;
  String? _avatarUrl;
  ImageProvider? _avatarProvider;

  String _currentStep = 'CHECK_IN';
  String _stepDescription = 'Cargando estado de jornada...';
  String? _lastSavedAttendanceType;
  Map<String, dynamic> _records = {};
  Map<String, dynamic> _companyConfig = {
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

  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });
    _cargarAvatarUsuario();
    _cargarEstadoInicial();
    NotificationService.lunchEndStatusMessage.addListener(_onNotificationLunchEnd);
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    NotificationService.lunchEndStatusMessage.removeListener(_onNotificationLunchEnd);
    super.dispose();
  }

  void _actualizarAvatar(String? rawUrl) {
    if (!mounted) return;
    setState(() {
      _avatarUrl = rawUrl;
      _avatarProvider = _buildAvatarProvider(rawUrl);
    });
  }

  Future<void> _cargarAvatarUsuario() async {
    final cached = await _storage.read(key: 'user_avatar_url');
    if (cached != null && cached.isNotEmpty) {
      _actualizarAvatar(cached);
    }

    try {
      final fresh = await UserProfileService.getProfileAvatar(widget.userId);
      if (fresh != null && fresh.isNotEmpty) {
        if (fresh != _avatarUrl) {
          await _storage.write(key: 'user_avatar_url', value: fresh);
          _actualizarAvatar(fresh);
        }
      } else if (fresh == null) {
        await _storage.delete(key: 'user_avatar_url');
        _actualizarAvatar(null);
      }
    } catch (_) {}
  }

  String? _resolveAvatarFullUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.isEmpty) return null;
    if (rawUrl.startsWith('http') || rawUrl.startsWith('data:image')) {
      return rawUrl;
    }
    final hostBase = ApiConfig.baseUrl.replaceAll(RegExp(r'/api/v1/?$'), '');
    return '$hostBase$rawUrl';
  }

  ImageProvider? _buildAvatarProvider(String? rawUrl) {
    final resolved = _resolveAvatarFullUrl(rawUrl);
    if (resolved == null) return null;
    if (resolved.startsWith('data:image')) {
      final commaIndex = resolved.indexOf(',');
      if (commaIndex != -1) {
        try {
          return MemoryImage(base64Decode(resolved.substring(commaIndex + 1)));
        } catch (_) {
          return null;
        }
      }
    }
    return NetworkImage(resolved);
  }

  void _onNotificationLunchEnd() {
    final msg = NotificationService.lunchEndStatusMessage.value;
    if (msg == null || !mounted) return;
    NotificationService.lunchEndStatusMessage.value = null;

    if (msg.startsWith('OK:')) {
      _mostrarAlerta(msg.substring(3), Colors.green);
      _cargarEstadoInicial();
    } else if (msg.startsWith('ERR:')) {
      _mostrarAlerta(msg.substring(4), Colors.red);
    }
  }

  /// Verifica en backend si el usuario tiene puntos remotos registrados en HomeAddress
  Future<bool> _tieneUbicacionesRemotasRegistradas() async {
    try {
      final url = Uri.parse(
        '${ApiConfig.baseUrl}/users/home-address?userId=${widget.userId}',
      );
      final resp = await http.get(
        url,
        headers: {'Content-Type': 'application/json'},
      );
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is List && decoded.isNotEmpty) return true;
        if (decoded is Map) {
          final list = decoded['locations'] ?? decoded['addresses'] ?? decoded['data'];
          if (list is List && list.isNotEmpty) return true;
          if (decoded['homeAddress'] is Map) return true;
        }
      }
    } catch (_) {}
    return false;
  }

  List<int> _getLunchDays(Map<String, dynamic> cfg) {
    return (cfg['lunchDays'] as List?)
        ?.map((e) => int.tryParse(e.toString()) ?? -1)
        .toList() ??
        [1, 2, 3, 4, 5];
  }

  bool _hasLunchOnConfig(Map<String, dynamic> cfg) {
    if (_dbWeekday == 6) return false; // Sábado no tiene refrigerio
    return _getLunchDays(cfg).contains(_dbWeekday);
  }

  Future<void> _cargarEstadoInicial() async {
    setState(() => _isLoadingStatus = true);
    final remoteFlag = await IsoAttendanceService.isRemoteAllowed();
    final savedConfig = await IsoAttendanceService.getCompanyConfig();
    final savedType = await _storage.read(key: 'last_attendance_type');
    final statusData = await IsoAttendanceService.getTodayStatus(widget.userId);
    final updatedRemoteFlag = await IsoAttendanceService.isRemoteAllowed();
    final hasRemotePoints = await _tieneUbicacionesRemotasRegistradas();

    final effectiveConfig = (statusData['companyConfig'] is Map<String, dynamic>)
        ? statusData['companyConfig'] as Map<String, dynamic>
        : savedConfig;

    await NotificationService.programarRecordatoriosJornada(effectiveConfig);

    final recordsMap = (statusData['records'] is Map)
        ? Map<String, dynamic>.from(statusData['records'] as Map)
        : <String, dynamic>{};

    String resolvedStep = (statusData['nextAction'] ?? 'CHECK_IN').toString();
    String resolvedLabel =
    (statusData['nextActionLabel'] ?? 'Registrar Ingreso (Entrada)').toString();

    // Si hoy NO corresponde refrigerio (ej. Sábado) y el backend devolvió LUNCH_START/LUNCH_END,
    // saltar directamente a CHECK_OUT una vez marcada la entrada.
    final hasLunchToday = _hasLunchOnConfig(effectiveConfig);
    if (!hasLunchToday &&
        (resolvedStep == 'LUNCH_START' || resolvedStep == 'LUNCH_END')) {
      if (recordsMap['CHECK_OUT'] != null) {
        resolvedStep = 'COMPLETED';
        resolvedLabel = 'Jornada Completada';
      } else if (recordsMap['CHECK_IN'] != null) {
        resolvedStep = 'CHECK_OUT';
        resolvedLabel = 'Registrar Salida (Fin de Jornada Sabatina)';
      }
    }

    final remoteEnabled = updatedRemoteFlag ||
        remoteFlag ||
        hasRemotePoints ||
        statusData['isRemoteAllowed'] == true;

    if (remoteEnabled) {
      await _storage.write(key: 'is_remote_allowed', value: 'true');
    }

    if (mounted) {
      setState(() {
        _isRemoteAllowed = remoteEnabled;
        _companyConfig = effectiveConfig;
        _lastSavedAttendanceType = savedType;
        _currentStep = resolvedStep;
        _stepDescription = resolvedLabel;
        _records = recordsMap;
        _isLoadingStatus = false;
      });
    }
  }

  Future<void> _cerrarSesion() async {
    await _storage.deleteAll();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const DniLoginScreen()),
          (route) => false,
    );
  }

  int _parseMinutes(String? hhmm, int fallback) {
    if (hhmm == null || !hhmm.contains(':')) return fallback;
    final parts = hhmm.split(':');
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return fallback;
    return h * 60 + m;
  }

  /// Convierte DateTime.weekday (Lun=1 ... Dom=7) al formato BD (Dom=0, Lun=1 ... Sáb=6)
  int get _dbWeekday => _now.weekday == 7 ? 0 : _now.weekday;

  bool get _isLunchDayToday => _hasLunchOnConfig(_companyConfig);

  /// Devuelve el motivo del bloqueo si la hora actual no corresponde a la etapa activa; null si está habilitado.
  String? get _scheduleBlockReason {
    if (_currentStep == 'COMPLETED') return null;

    final nowMin = _now.hour * 60 + _now.minute;

    if (_currentStep == 'CHECK_IN') {
      final startStr =
      (_companyConfig['biometricCheckInStart'] ?? '06:00').toString();
      final endStr =
      (_companyConfig['biometricCheckInEnd'] ?? '11:59').toString();
      final startMin = _parseMinutes(startStr, 6 * 60);
      final endMin = _parseMinutes(endStr, 11 * 60 + 59);

      if (nowMin < startMin || nowMin > endMin) {
        return 'El registro de ingreso solo está habilitado entre $startStr y $endStr.';
      }
      return null;
    }

    if (_currentStep == 'LUNCH_START') {
      if (!_isLunchDayToday) {
        return 'Hoy no corresponde turno de refrigerio según la política de la empresa.';
      }

      final startStr =
      (_companyConfig['lunchWindowStart'] ?? '13:00').toString();
      final endStr = (_companyConfig['lunchWindowEnd'] ?? '13:30').toString();
      final startMin = _parseMinutes(startStr, 13 * 60);
      final endMin = _parseMinutes(endStr, 13 * 60 + 30);

      if (nowMin < startMin || nowMin > endMin) {
        return 'El inicio de refrigerio solo está habilitado entre $startStr y $endStr.';
      }
      return null;
    }

    if (_currentStep == 'LUNCH_END') {
      final returnEndStr =
      (_companyConfig['lunchReturnEnd'] ?? '16:59').toString();
      final returnEndMin = _parseMinutes(returnEndStr, 16 * 60 + 59);
      if (nowMin > returnEndMin) {
        return 'El plazo máximo para registrar retorno de refrigerio era hasta las $returnEndStr.';
      }

      final requiredMinutes =
          int.tryParse('${_companyConfig['lunchDurationMinutes'] ?? 60}') ?? 60;
      final lunchStartRaw = _records['LUNCH_START']?.toString();
      if (lunchStartRaw != null) {
        final lunchStartDt = DateTime.tryParse(lunchStartRaw)?.toLocal();
        if (lunchStartDt != null) {
          final elapsedMin = _now.difference(lunchStartDt).inMinutes;
          if (elapsedMin < requiredMinutes) {
            final remaining = requiredMinutes - elapsedMin;
            return 'Debes cumplir $requiredMinutes min obligatorios de refrigerio. Faltan $remaining min.';
          }
        }
      }
      return null;
    }

    if (_currentStep == 'CHECK_OUT') {
      final isSaturday = _dbWeekday == 6;
      final checkOutStartStr =
      (_companyConfig['biometricCheckOutStart'] ?? '17:00').toString();

      if (isSaturday) {
        // Jornada sabatina: 09:00 + saturdayWorkHours (4.5h = 270 min -> 13:30)
        final satHours =
            double.tryParse('${_companyConfig['saturdayWorkHours'] ?? 4.5}') ?? 4.5;
        final workStartStr =
        (_companyConfig['workStartTime'] ?? '09:00').toString();
        final startMin = _parseMinutes(workStartStr, 9 * 60);
        final requiredSatOutMin = startMin + (satHours * 60).round();

        if (nowMin < requiredSatOutMin) {
          final outH = (requiredSatOutMin ~/ 60).toString().padLeft(2, '0');
          final outM = (requiredSatOutMin % 60).toString().padLeft(2, '0');
          final remaining = requiredSatOutMin - nowMin;
          return 'Jornada sabatina (${satHours}h): la salida se habilita a las $outH:$outM (faltan $remaining min).';
        }
      } else {
        final checkOutStartMin = _parseMinutes(checkOutStartStr, 17 * 60);
        if (nowMin < checkOutStartMin) {
          return 'La marcación de salida se habilita a partir de las $checkOutStartStr.';
        }
      }
      return null;
    }

    return null;
  }

  Future<void> _procesarMarcacion({
    required String tipo,
    String? qrCode,
    String? nfcUid,
  }) async {
    if (_currentStep == 'COMPLETED') {
      _mostrarAlerta(
        'Ya completaste todas tus marcaciones del día de hoy.',
        Colors.blueGrey,
      );
      return;
    }

    final blockReason = _scheduleBlockReason;
    if (blockReason != null) {
      _mostrarAlerta(blockReason, Colors.orange.shade800);
      return;
    }

    setState(() => _isProcessing = true);

    try {
      if (!kIsWeb) {
        await SecurityService.validarIntegridadDispositivo();
        final authOk = await BiometricService.autenticarUsuario();
        if (!authOk) {
          throw Exception(
            tipo == 'FACIAL_RECOGNITION'
                ? 'Reconocimiento facial cancelado.'
                : 'Autenticación biométrica cancelada.',
          );
        }
      }

      final pos = await LocationService.obtenerUbicacionActual();

      final res = await IsoAttendanceService.postAttendance(
        userId: widget.userId,
        type: tipo,
        actionType: _currentStep,
        lat: pos.latitude,
        lng: pos.longitude,
        qrToken: qrCode,
        nfcToken: nfcUid,
        biometricToken: tipo == 'FACIAL_RECOGNITION'
            ? 'facial_recognition_ok'
            : 'biometric_ok',
      );

      if (res['success'] == true) {
        final actionExecuted = _currentStep;
        await _storage.write(key: 'last_attendance_type', value: tipo);

        if (actionExecuted == 'LUNCH_START') {
          await NotificationService.cancelarAlertaInicioRefrigerio();
          final duration =
              int.tryParse('${_companyConfig['lunchDurationMinutes'] ?? 60}') ?? 60;
          await NotificationService.programarAlertaFinRefrigerio(
            durationMinutes: duration,
          );
        } else if (actionExecuted == 'LUNCH_END') {
          await NotificationService.cancelarAlertasRefrigerio();
        }

        _mostrarAlerta(
          res['message'] ?? 'Marcación registrada correctamente',
          Colors.green,
        );
        await _cargarEstadoInicial();
      } else {
        throw Exception(
          res['message'] ?? res['error'] ?? 'Error al registrar marcación',
        );
      }
    } catch (e) {
      _mostrarAlerta(e.toString().replaceAll('Exception: ', ''), Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _marcarPorQR() async {
    final blockReason = _scheduleBlockReason;
    if (blockReason != null) {
      _mostrarAlerta(blockReason, Colors.orange.shade800);
      return;
    }

    if (_currentStep != 'CHECK_IN' && _currentStep != 'CHECK_OUT') {
      _mostrarAlerta(
        'El escaneo QR solo aplica para Ingreso y Salida.',
        Colors.orange,
      );
      return;
    }

    if (kIsWeb) {
      await _procesarMarcacion(
        tipo: 'PRESENTIAL_QR',
        qrCode: 'HYPERION_WEB_QR_TEST',
      );
      return;
    }

    final String? scannedCode = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const QrScannerScreen()),
    );

    if (scannedCode != null && scannedCode.isNotEmpty) {
      await _procesarMarcacion(tipo: 'PRESENTIAL_QR', qrCode: scannedCode);
    }
  }

  Future<void> _marcarPorNFC() async {
    final blockReason = _scheduleBlockReason;
    if (blockReason != null) {
      _mostrarAlerta(blockReason, Colors.orange.shade800);
      return;
    }

    if (_currentStep != 'CHECK_IN' && _currentStep != 'CHECK_OUT') {
      _mostrarAlerta(
        'La tarjeta NFC solo aplica para Ingreso y Salida.',
        Colors.orange,
      );
      return;
    }

    if (kIsWeb) {
      await _procesarMarcacion(
        tipo: 'PRESENTIAL_NFC',
        nfcUid: '04:A2:3B:9C:11:22:80',
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        title: Text('Acerque su Tarjeta NFC'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.contactless, size: 70, color: HyperionColors.cyanAccent),
            SizedBox(height: 16),
            Text('Mantenga su fotocheck pegado a la parte trasera del teléfono...'),
          ],
        ),
      ),
    );

    try {
      final nfcUid = await NfcService.leerTarjetaNfc();
      if (mounted) Navigator.pop(context);
      await _procesarMarcacion(tipo: 'PRESENTIAL_NFC', nfcUid: nfcUid);
    } catch (e) {
      if (mounted) Navigator.pop(context);
      _mostrarAlerta(e.toString().replaceAll('Exception: ', ''), Colors.red);
    }
  }

  void _mostrarAlerta(String mensaje, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensaje, style: const TextStyle(fontWeight: FontWeight.w600)),
        backgroundColor: color,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Widget _buildStepperItem(String label, String keyName, IconData icon) {
    final recordTime = _records[keyName];
    final isDone = recordTime != null;
    final isCurrent = _currentStep == keyName;

    Color color = Colors.grey.shade400;
    if (isDone) color = Colors.green;
    if (isCurrent) color = HyperionColors.primaryNavy;

    return Expanded(
      child: Column(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: isDone
                ? Colors.green
                : (isCurrent ? HyperionColors.primaryNavy : Colors.grey.shade300),
            child: Icon(
              isDone ? Icons.check : icon,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: isCurrent || isDone ? FontWeight.bold : FontWeight.normal,
              color: color,
            ),
          ),
          Text(
            recordTime != null
                ? DateFormat('HH:mm').format(DateTime.parse(recordTime).toLocal())
                : '--:--',
            style: TextStyle(fontSize: 10, color: Colors.grey.shade700),
          ),
        ],
      ),
    );
  }

  Widget _buildScheduleBanner(String blockReason) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade300),
      ),
      child: Row(
        children: [
          const Icon(Icons.lock_clock, color: Colors.orange),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              blockReason,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons() {
    final isCompleted = _currentStep == 'COMPLETED';
    final isLunchPhase = _isLunchDayToday &&
        (_currentStep == 'LUNCH_START' || _currentStep == 'LUNCH_END');
    final blockReason = _scheduleBlockReason;
    final isBlocked = blockReason != null;

    if (isCompleted) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.green.shade300),
        ),
        child: const Column(
          children: [
            Icon(Icons.verified, color: Colors.green, size: 48),
            SizedBox(height: 8),
            Text(
              'Jornada Laboral Completada',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.green,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Todos tus registros del día han sido guardados.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    if (isLunchPhase) {
      final isLunchStart = _currentStep == 'LUNCH_START';
      final isRemoteSession =
          _isRemoteAllowed && _lastSavedAttendanceType == 'HOME_OFFICE';

      return Column(
        children: [
          if (blockReason != null) _buildScheduleBanner(blockReason),
          _BotonMarcacion(
            titulo: isLunchStart
                ? 'Iniciar Refrigerio (${_companyConfig['lunchDurationMinutes']} min)'
                : 'Finalizar Refrigerio (Huella + GPS)',
            subtitulo: isRemoteSession
                ? 'Validación GPS en puntos remotos autorizados (radio 100 m)'
                : 'Validación GPS en sede + Huella Biométrica',
            icono: isLunchStart ? Icons.restaurant : Icons.restaurant_menu,
            color: isBlocked
                ? Colors.grey
                : (isLunchStart ? Colors.orange.shade700 : Colors.teal.shade700),
            onPressed: isBlocked
                ? null
                : () => _procesarMarcacion(
              tipo: isRemoteSession
                  ? 'HOME_OFFICE'
                  : 'BIOMETRIC_FINGERPRINT',
            ),
          ),
          if (!isRemoteSession) ...[
            const SizedBox(height: 12),
            _BotonMarcacion(
              titulo: isLunchStart
                  ? 'Iniciar Refrigerio (Reconocimiento Facial)'
                  : 'Finalizar Refrigerio (Reconocimiento Facial)',
              subtitulo: 'Validación biométrica facial + GPS en sede',
              icono: Icons.face_retouching_natural,
              color: isBlocked ? Colors.grey : Colors.deepPurple.shade700,
              onPressed: isBlocked
                  ? null
                  : () => _procesarMarcacion(tipo: 'FACIAL_RECOGNITION'),
            ),
          ],
        ],
      );
    }

    return Column(
      children: [
        if (blockReason != null) _buildScheduleBanner(blockReason),
        if (_isRemoteAllowed) ...[
          _BotonMarcacion(
            titulo: _currentStep == 'CHECK_OUT'
                ? 'Marcar Salida Remota (Home Office)'
                : 'Trabajo Remoto (Home Office)',
            subtitulo: 'Validación en puntos remotos registrados (radio 100 m)',
            icono: Icons.home_work,
            color: isBlocked ? Colors.grey : Colors.teal.shade700,
            onPressed: isBlocked
                ? null
                : () => _procesarMarcacion(tipo: 'HOME_OFFICE'),
          ),
          const SizedBox(height: 12),
        ],
        _BotonMarcacion(
          titulo: 'Marcación en Sede (GPS + Huella)',
          subtitulo: 'Validación automática en radio de geocerca',
          icono: Icons.fingerprint,
          color: isBlocked ? Colors.grey : HyperionColors.primaryNavy,
          onPressed: isBlocked
              ? null
              : () => _procesarMarcacion(tipo: 'BIOMETRIC_FINGERPRINT'),
        ),
        const SizedBox(height: 12),
        _BotonMarcacion(
          titulo: 'Reconocimiento Facial (Rostro + GPS)',
          subtitulo: 'Validación biométrica facial en sede autorizada',
          icono: Icons.face_retouching_natural,
          color: isBlocked ? Colors.grey : Colors.deepPurple.shade700,
          onPressed: isBlocked
              ? null
              : () => _procesarMarcacion(tipo: 'FACIAL_RECOGNITION'),
        ),
        const SizedBox(height: 12),
        _BotonMarcacion(
          titulo: 'Escanear Código QR de Sede',
          subtitulo: 'Escaneo en recepción + GPS + Biometría',
          icono: Icons.qr_code_scanner,
          color: isBlocked ? Colors.grey : Colors.indigo.shade700,
          onPressed: isBlocked ? null : _marcarPorQR,
        ),
        const SizedBox(height: 12),
        _BotonMarcacion(
          titulo: 'Aproximar Tarjeta / Fotocheck NFC',
          subtitulo: 'Lectura de chip sin contacto + GPS',
          icono: Icons.contactless,
          color: isBlocked ? Colors.grey : Colors.blueGrey.shade800,
          onPressed: isBlocked ? null : _marcarPorNFC,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final formattedTime = DateFormat('HH:mm:ss').format(_now);
    final formattedDate =
    DateFormat('EEEE, d MMMM yyyy', 'es_ES').format(_now);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            CircleAvatar(
              radius: 17,
              backgroundColor: Colors.white24,
              backgroundImage: _avatarProvider,
              child: _avatarProvider == null
                  ? Padding(
                padding: const EdgeInsets.all(4.0),
                child: Image.asset(
                  'assets/images/Logo_Transparente.png',
                  fit: BoxFit.contain,
                ),
              )
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Hyperion Asistencia',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    widget.userName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar estado',
            onPressed: () {
              _cargarAvatarUsuario();
              _cargarEstadoInicial();
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Cerrar sesión',
            onPressed: _cerrarSesion,
          ),
        ],
      ),
      body: _isLoadingStatus
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                vertical: 18,
                horizontal: 16,
              ),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [HyperionColors.primaryNavy, Color(0xFF1E3A8A)],
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Image.asset(
                        'assets/images/Logo_Transparente.png',
                        height: 26,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'HYPERION DIGITAL SECURITY',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white70,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    formattedTime,
                    style: const TextStyle(
                      fontSize: 38,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formattedDate.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'Siguiente acción: $_stepDescription',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 14,
                  horizontal: 8,
                ),
                child: Row(
                  children: [
                    _buildStepperItem('Ingreso', 'CHECK_IN', Icons.login),
                    if (_isLunchDayToday) ...[
                      _buildStepperItem(
                        'Ini. Refrig.',
                        'LUNCH_START',
                        Icons.restaurant,
                      ),
                      _buildStepperItem(
                        'Fin Refrig.',
                        'LUNCH_END',
                        Icons.restaurant_menu,
                      ),
                    ],
                    _buildStepperItem('Salida', 'CHECK_OUT', Icons.logout),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 20),

            if (_isProcessing)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24.0),
                  child: Column(
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('Validando GPS, Biometría e Integridad...'),
                    ],
                  ),
                ),
              )
            else
              _buildActionButtons(),

            const SizedBox(height: 20),

            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              CreatePermissionScreen(userId: widget.userId),
                        ),
                      );
                    },
                    icon: const Icon(Icons.assignment_add, size: 18),
                    label: const Text(
                      'Solicitar Permiso',
                      style: TextStyle(fontSize: 12),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: HyperionColors.primaryNavy,
                      side: const BorderSide(
                        color: HyperionColors.primaryNavy,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MonthlyTareoSignScreen(
                            userId: widget.userId,
                            year: _now.year,
                            month: _now.month,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.fact_check, size: 18),
                    label: const Text(
                      'Mi Tareo SUNAFIL',
                      style: TextStyle(fontSize: 12),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.teal.shade800,
                      side: BorderSide(color: Colors.teal.shade800),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BotonMarcacion extends StatelessWidget {
  final String titulo;
  final String subtitulo;
  final IconData icono;
  final Color color;
  final VoidCallback? onPressed;

  const _BotonMarcacion({
    required this.titulo,
    required this.subtitulo,
    required this.icono,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        disabledBackgroundColor: Colors.grey.shade400,
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white70,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        elevation: onPressed == null ? 0 : 2,
      ),
      child: Row(
        children: [
          Icon(icono, size: 32),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titulo,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitulo,
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ],
            ),
          ),
          Icon(onPressed == null ? Icons.lock : Icons.chevron_right),
        ],
      ),
    );
  }
}

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  bool _hasScanned = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Escanear QR de Asistencia')),
      body: MobileScanner(
        onDetect: (capture) {
          if (_hasScanned) return;
          final List<Barcode> barcodes = capture.barcodes;
          for (final barcode in barcodes) {
            if (barcode.rawValue != null) {
              _hasScanned = true;
              Navigator.pop(context, barcode.rawValue);
              break;
            }
          }
        },
      ),
    );
  }
}