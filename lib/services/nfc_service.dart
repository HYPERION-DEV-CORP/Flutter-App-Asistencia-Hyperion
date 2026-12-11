// lib/services/nfc_service.dart
import 'dart:async';
import 'package:nfc_manager/nfc_manager.dart';

class NfcService {
  static Future<String> leerTarjetaNfc() async {
    bool isAvailable = await NfcManager.instance.isAvailable();
    if (!isAvailable) {
      throw Exception('NFC no está disponible o está desactivado en este dispositivo.');
    }

    final completer = Completer<String>();

    NfcManager.instance.startSession(onDiscovered: (NfcTag tag) async {
      try {
        final data = tag.data;
        List<int>? identifier;

        if (data.containsKey('isodep')) {
          identifier = List<int>.from(data['isodep']['identifier'] ?? []);
        } else if (data.containsKey('nfca')) {
          identifier = List<int>.from(data['nfca']['identifier'] ?? []);
        } else if (data.containsKey('nfcb')) {
          identifier = List<int>.from(data['nfcb']['identifier'] ?? []);
        } else if (data.containsKey('nfcf')) {
          identifier = List<int>.from(data['nfcf']['identifier'] ?? []);
        } else if (data.containsKey('mifare')) {
          identifier = List<int>.from(data['mifare']['identifier'] ?? []);
        }

        if (identifier != null && identifier.isNotEmpty) {
          final uidResult = identifier
              .map((e) => e.toRadixString(16).padLeft(2, '0'))
              .join(':')
              .toUpperCase();
          if (!completer.isCompleted) {
            completer.complete(uidResult);
          }
        } else {
          if (!completer.isCompleted) {
            completer.completeError('No se pudo leer el UID de la tarjeta NFC.');
          }
        }
      } catch (e) {
        if (!completer.isCompleted) {
          completer.completeError('Error al procesar lectura NFC: $e');
        }
      } finally {
        await NfcManager.instance.stopSession();
      }
    });

    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        NfcManager.instance.stopSession();
        throw Exception('Tiempo de espera agotado para la lectura NFC.');
      },
    );
  }
}
