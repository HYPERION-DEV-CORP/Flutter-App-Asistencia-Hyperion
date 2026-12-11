// lib/services/security_service.dart
import 'package:safe_device/safe_device.dart';

class SecurityService {
  static Future<void> validarIntegridadDispositivo() async {
    bool isJailBroken = await SafeDevice.isJailBroken;
    if (isJailBroken) {
      throw Exception('Se detectó que el dispositivo tiene Root / Jailbreak. Acceso bloqueado por seguridad.');
    }

    bool isRealDevice = await SafeDevice.isRealDevice;
    if (!isRealDevice) {
      throw Exception('Se detectó uso de un Emulador/Dispositivo no real. Acceso bloqueado por seguridad.');
    }
  }
}
