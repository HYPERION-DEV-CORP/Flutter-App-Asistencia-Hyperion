// lib/services/notification_service.dart
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'iso_attendance_service.dart';

class NotificationService {
  static final FlutterLocalNotificationsPlugin _notifications =
  FlutterLocalNotificationsPlugin();

  // IDs de Ingreso (10 min antes, 5 min antes, hora exacta)
  static const int _checkIn10MinId = 201;
  static const int _checkIn5MinId = 202;
  static const int _checkInExactId = 203;

  // IDs de Inicio de Refrigerio (10 min antes, 5 min antes, hora exacta)
  static const int _lunchStart10MinId = 100;
  static const int _lunchStart5MinId = 101;
  static const int _lunchStartExactId = 102;

  // IDs de Fin de Refrigerio (10 min antes, 5 min antes, hora exacta)
  static const int _lunchEnd10MinId = 103;
  static const int _lunchEnd5MinId = 104;
  static const int _lunchEndExactId = 105;

  // IDs de Salida (10 min antes, 5 min antes, hora exacta)
  static const int _checkOut10MinId = 301;
  static const int _checkOut5MinId = 302;
  static const int _checkOutExactId = 303;

  static const String _scheduleChannelId = 'hyperion_schedule_channel';
  static const String _lunchChannelId = 'refrigerio_channel';
  static const String actionMarkLunchEnd = 'ACTION_MARK_LUNCH_END';
  static const String actionOpenLunchStart = 'ACTION_OPEN_LUNCH_START';

  /// Notifica a la UI (AttendanceScreen) cuando se marca LUNCH_END desde la notificación
  static final ValueNotifier<String?> lunchEndStatusMessage =
  ValueNotifier<String?>(null);

  static (int, int) _parseHHMM(String raw, int defaultH, int defaultM) {
    final parts = raw.split(':');
    if (parts.length < 2) return (defaultH, defaultM);
    final h = int.tryParse(parts[0]) ?? defaultH;
    final m = int.tryParse(parts[1]) ?? defaultM;
    return (h, m);
  }

  /// Convierte DateTime.weekday (Lun=1 ... Dom=7) al formato JS/BD (Dom=0, Lun=1 ... Sáb=6)
  static int _toDbWeekday(int dartWeekday) => dartWeekday == 7 ? 0 : dartWeekday;

  /// Inicializa zonas horarias, permisos y el listener de clic en la notificación
  static Future<void> init({
    Future<void> Function()? onMarkLunchEnd,
  }) async {
    if (kIsWeb) return;

    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('America/Lima'));

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidInit);

    await _notifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) async {
        if (response.actionId == actionMarkLunchEnd ||
            response.payload == actionMarkLunchEnd) {
          if (onMarkLunchEnd != null) {
            await onMarkLunchEnd();
          }
        }
      },
    );

    final launchDetails =
    await _notifications.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp == true) {
      final response = launchDetails?.notificationResponse;
      if (response != null &&
          (response.actionId == actionMarkLunchEnd ||
              response.payload == actionMarkLunchEnd)) {
        if (onMarkLunchEnd != null) {
          await onMarkLunchEnd();
        }
      }
    }

    final androidPlugin = _notifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();
    await androidPlugin?.requestExactAlarmsPermission();
  }

  /// Programa todas las alertas diarias (10 min antes, 5 min antes y hora exacta)
  /// de Ingreso, Inicio de Refrigerio y Salida según la configuración de la empresa.
  static Future<void> programarRecordatoriosJornada([
    Map<String, dynamic>? overrideConfig,
  ]) async {
    if (kIsWeb) return;

    final config =
        overrideConfig ?? await IsoAttendanceService.getSavedCompanyConfig();

    await cancelarRecordatoriosJornada();

    final now = tz.TZDateTime.now(tz.local);
    final dbWeekday = _toDbWeekday(now.weekday);

    final checkInStartStr =
        config['biometricCheckInStart']?.toString() ?? '07:00';
    final checkInEndStr =
        config['biometricCheckInEnd']?.toString() ?? '11:59';
    final lunchDays = List<int>.from(config['lunchDays'] ?? [1, 2, 3, 4, 5]);
    final windowStartStr = config['lunchWindowStart']?.toString() ?? '13:00';
    final windowEndStr = config['lunchWindowEnd']?.toString() ?? '13:30';
    final checkOutStartStr =
        config['biometricCheckOutStart']?.toString() ?? '17:00';

    const scheduleDetails = AndroidNotificationDetails(
      _scheduleChannelId,
      'Horarios y Marcaciones Hyperion',
      channelDescription:
      'Recordatorios 10 min antes, 5 min antes y a la hora exacta de cada marcación',
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
    );

    const urgentDetails = AndroidNotificationDetails(
      _scheduleChannelId,
      'Horarios y Marcaciones Hyperion',
      channelDescription:
      'Recordatorios 10 min antes, 5 min antes y a la hora exacta de cada marcación',
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
    );

    // ---------------------------------------------------------
    // 1. INGRESO (10 min antes, 5 min antes y hora exacta)
    // ---------------------------------------------------------
    final (inH, inM) = _parseHHMM(checkInStartStr, 7, 0);
    final checkInExact =
    tz.TZDateTime(tz.local, now.year, now.month, now.day, inH, inM);

    await _agendarSiFutura(
      id: _checkIn10MinId,
      title: '🕒 Ingreso en 10 minutos ($checkInStartStr)',
      body:
      'Faltan 10 minutos para iniciar la franja de ingreso ($checkInStartStr -$checkInEndStr).',
      scheduledDate: checkInExact.subtract(const Duration(minutes: 10)),
      details: scheduleDetails,
      now: now,
    );

    await _agendarSiFutura(
      id: _checkIn5MinId,
      title: '⏳ Ingreso en 5 minutos ($checkInStartStr)',
      body:
      'Faltan 5 minutos para tu hora de ingreso. Prepárate para marcar tu asistencia.',
      scheduledDate: checkInExact.subtract(const Duration(minutes: 5)),
      details: urgentDetails,
      now: now,
    );

    await _agendarSiFutura(
      id: _checkInExactId,
      title: '✅ ¡Hora de marcar Ingreso! ($checkInStartStr)',
      body:
      'Ya se encuentra habilitado el registro de ingreso (hasta las $checkInEndStr).',
      scheduledDate: checkInExact,
      details: urgentDetails,
      now: now,
    );

    // ---------------------------------------------------------
    // 2. INICIO DE REFRIGERIO (10 min antes, 5 min antes y hora exacta)
    // ---------------------------------------------------------
    if (lunchDays.contains(dbWeekday)) {
      final (lunchH, lunchM) = _parseHHMM(windowStartStr, 13, 0);
      final lunchExact = tz.TZDateTime(
          tz.local, now.year, now.month, now.day, lunchH, lunchM);

      await _agendarSiFutura(
        id: _lunchStart10MinId,
        title: '🍽️ Refrigerio en 10 minutos ($windowStartStr)',
        body:
        'Faltan 10 minutos para la apertura de refrigerio ($windowStartStr -$windowEndStr).',
        scheduledDate: lunchExact.subtract(const Duration(minutes: 10)),
        details: scheduleDetails,
        now: now,
        payload: actionOpenLunchStart,
      );

      await _agendarSiFutura(
        id: _lunchStart5MinId,
        title: '⏳ Refrigerio en 5 minutos ($windowStartStr)',
        body:
        'Faltan 5 minutos para iniciar tu refrigerio. Ventana permitida hasta las $windowEndStr.',
        scheduledDate: lunchExact.subtract(const Duration(minutes: 5)),
        details: urgentDetails,
        now: now,
        payload: actionOpenLunchStart,
      );

      await _agendarSiFutura(
        id: _lunchStartExactId,
        title: '🍽️ ¡Hora de Refrigerio! ($windowStartStr)',
        body:
        'Ya puedes registrar tu Inicio de Refrigerio (ventana permitida hasta las $windowEndStr).',
        scheduledDate: lunchExact,
        details: urgentDetails,
        now: now,
        payload: actionOpenLunchStart,
      );
    }

    // ---------------------------------------------------------
    // 3. SALIDA (10 min antes, 5 min antes y hora exacta)
    // ---------------------------------------------------------
    final isSaturday = dbWeekday == 6;
    final effectiveCheckOutStr = isSaturday ? checkInEndStr : checkOutStartStr;
    final (outH, outM) = _parseHHMM(effectiveCheckOutStr, 17, 0);
    final checkOutExact =
    tz.TZDateTime(tz.local, now.year, now.month, now.day, outH, outM);

    await _agendarSiFutura(
      id: _checkOut10MinId,
      title: '🏁 Salida en 10 minutos ($effectiveCheckOutStr)',
      body:
      'Faltan 10 minutos para habilitar tu marcación de salida de jornada.',
      scheduledDate: checkOutExact.subtract(const Duration(minutes: 10)),
      details: scheduleDetails,
      now: now,
    );

    await _agendarSiFutura(
      id: _checkOut5MinId,
      title: '⏳ Salida en 5 minutos ($effectiveCheckOutStr)',
      body:
      'Faltan 5 minutos para concluir tu horario. No olvides registrar tu salida.',
      scheduledDate: checkOutExact.subtract(const Duration(minutes: 5)),
      details: urgentDetails,
      now: now,
    );

    await _agendarSiFutura(
      id: _checkOutExactId,
      title: '🚪 ¡Hora de marcar Salida! ($effectiveCheckOutStr)',
      body:
      'Ya puedes registrar tu salida de jornada en Hyperion Asistencia.',
      scheduledDate: checkOutExact,
      details: urgentDetails,
      now: now,
    );
  }

  static Future<void> _agendarSiFutura({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required AndroidNotificationDetails details,
    required tz.TZDateTime now,
    String? payload,
  }) async {
    if (!scheduledDate.isAfter(now)) return;
    await _notifications.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      notificationDetails: NotificationDetails(android: details),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      payload: payload,
    );
  }

  /// Alias compatible para reprogramar inicio de refrigerio junto con la jornada
  static Future<void> programarAlertaInicioRefrigerio() async {
    await programarRecordatoriosJornada();
  }

  /// Cancela los recordatorios diarios de ingreso, inicio de refrigerio y salida
  static Future<void> cancelarRecordatoriosJornada() async {
    if (kIsWeb) return;
    for (final id in [
      _checkIn10MinId,
      _checkIn5MinId,
      _checkInExactId,
      _lunchStart10MinId,
      _lunchStart5MinId,
      _lunchStartExactId,
      _checkOut10MinId,
      _checkOut5MinId,
      _checkOutExactId,
    ]) {
      await _notifications.cancel(id: id);
    }
  }

  static Future<void> cancelarAlertaInicioRefrigerio() async {
    if (kIsWeb) return;
    await _notifications.cancel(id: _lunchStart10MinId);
    await _notifications.cancel(id: _lunchStart5MinId);
    await _notifications.cancel(id: _lunchStartExactId);
  }

  /// Programa alertas de fin de refrigerio: 10 min antes, 5 min antes y al cumplirse el tiempo
  static Future<void> programarAlertaFinRefrigerio({
    int? overrideDurationMinutes,
    int? durationMinutes,
  }) async {
    if (kIsWeb) return;

    await cancelarAlertasRefrigerio();

    final config = await IsoAttendanceService.getSavedCompanyConfig();
    final effectiveDuration = overrideDurationMinutes ??
        durationMinutes ??
        (config['lunchDurationMinutes'] as num?)?.toInt() ??
        60;

    final now = tz.TZDateTime.now(tz.local);

    const preventiveDetails = AndroidNotificationDetails(
      _lunchChannelId,
      'Control de Refrigerio',
      channelDescription:
      'Alertas de tiempo de descanso reglamentario de la jornada',
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
    );

    const finalDetails = AndroidNotificationDetails(
      _lunchChannelId,
      'Control de Refrigerio',
      channelDescription:
      'Alertas de tiempo de descanso reglamentario de la jornada',
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
      actions: <AndroidNotificationAction>[
        AndroidNotificationAction(
          actionMarkLunchEnd,
          'Marcar Fin de Refrigerio',
          showsUserInterface: true,
          cancelNotification: true,
        ),
      ],
    );

    // 1. Alerta preventiva 10 minutos antes de finalizar
    if (effectiveDuration > 10) {
      await _notifications.zonedSchedule(
        id: _lunchEnd10MinId,
        title: '🍱 Fin de refrigerio en 10 minutos',
        body:
        'Faltan 10 minutos para culminar su refrigerio de $effectiveDuration min. Prepárate para marcar retorno.',
        scheduledDate: now.add(Duration(minutes: effectiveDuration - 10)),
        notificationDetails:
        const NotificationDetails(android: preventiveDetails),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    }

    // 2. Segundo aviso preventivo 5 minutos antes de finalizar
    if (effectiveDuration > 5) {
      await _notifications.zonedSchedule(
        id: _lunchEnd5MinId,
        title: '⚠️ Fin de refrigerio en 5 minutos',
        body:
        'Quedan 5 minutos de tu refrigerio ($effectiveDuration min). Recuerda registrar tu retorno a tiempo.',
        scheduledDate: now.add(Duration(minutes: effectiveDuration - 5)),
        notificationDetails:
        const NotificationDetails(android: preventiveDetails),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    }

    // 3. Notificación final al cumplirse el tiempo configurado
    await _notifications.zonedSchedule(
      id: _lunchEndExactId,
      title: '⏰ Tu refrigerio ($effectiveDuration min) ha terminado',
      body:
      'Toca aquí o pulsa "Marcar Fin de Refrigerio" para registrar tu retorno ahora.',
      scheduledDate: now.add(Duration(minutes: effectiveDuration)),
      notificationDetails: const NotificationDetails(android: finalDetails),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      payload: actionMarkLunchEnd,
    );
  }

  /// Cancela las alertas pendientes cuando el usuario ya marcó su Fin de Refrigerio
  static Future<void> cancelarAlertasRefrigerio() async {
    if (kIsWeb) return;
    await _notifications.cancel(id: _lunchEnd10MinId);
    await _notifications.cancel(id: _lunchEnd5MinId);
    await _notifications.cancel(id: _lunchEndExactId);
  }
}