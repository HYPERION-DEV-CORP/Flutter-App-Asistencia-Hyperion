// lib/screens/profile_screen.dart
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:signature/signature.dart';
import '../config/api_config.dart';
import '../services/iso_attendance_service.dart';
import '../services/location_service.dart';
import '../services/user_profile_service.dart';
import '../theme/hyperion_colors.dart';
import '../main.dart';
import 'monthly_tareo_sign_screen.dart';

class ProfileScreen extends StatefulWidget {
  final String userId;
  final String userName;

  const ProfileScreen({
    super.key,
    required this.userId,
    required this.userName,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _CanPromptDialog extends StatefulWidget {
  const _CanPromptDialog();

  @override
  State<_CanPromptDialog> createState() => _CanPromptDialogState();
}

class _CanPromptDialogState extends State<_CanPromptDialog> {
  final _canCtrl = TextEditingController();

  @override
  void dispose() {
    _canCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Verificar DNIe 3.0 por NFC'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ingresa el código CAN (6 dígitos impresos en la esquina inferior derecha del anverso de tu DNIe) y luego acerca la tarjeta al teléfono:',
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _canCtrl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Código CAN (6 dígitos)',
                hintText: 'Ej. 123456',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton.icon(
          onPressed: () => Navigator.pop(context, _canCtrl.text.trim()),
          icon: const Icon(Icons.nfc, size: 18),
          label: const Text('Leer DNIe'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.teal.shade700,
            foregroundColor: Colors.white,
          ),
        ),
      ],
    );
  }
}

class _ProfileScreenState extends State<ProfileScreen> {
  static const _dnieChannel = MethodChannel('hyperion/dnie_nfc');

  final _storage = const FlutterSecureStorage();
  final _picker = ImagePicker();
  final SignatureController _sigController = SignatureController(
    penStrokeWidth: 3,
    penColor: Colors.black,
    exportBackgroundColor: Colors.white,
  );

  bool _loadingSignature = true;
  bool _savingSignature = false;
  String? _savedSignatureBase64;
  bool _isEditingSignature = false;

  // Avatar
  String? _avatarUrl;
  bool _uploadingAvatar = false;

  // Ubicaciones Remotas (máximo 2)
  bool _isRemoteAllowed = false;
  List<Map<String, dynamic>> _remoteLocations = [];
  bool _loadingLocations = false;
  bool _savingLocation = false;
  final _locationLabelCtrl = TextEditingController();

  // Diagnóstico rápido de DNIe 3.0 NFC
  bool _testingDnieNfc = false;
  String? _dnieVerifiedSummary;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _sigController.dispose();
    _locationLabelCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    await Future.wait([
      _loadSignature(),
      _loadAvatar(),
      _loadRemoteLocations(),
    ]);
  }

  Future<void> _loadAvatar() async {
    final cached = await _storage.read(key: 'user_avatar_url');
    if (mounted && cached != null && cached.isNotEmpty) {
      setState(() => _avatarUrl = cached);
    }

    try {
      final freshUrl = await UserProfileService.getProfileAvatar(widget.userId);
      if (freshUrl != null && freshUrl.isNotEmpty) {
        await _storage.write(key: 'user_avatar_url', value: freshUrl);
        if (mounted) setState(() => _avatarUrl = freshUrl);
      } else if (freshUrl == null) {
        await _storage.delete(key: 'user_avatar_url');
        if (mounted) setState(() => _avatarUrl = null);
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

  void _mostrarOpcionesAvatar() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Foto de Perfil del Trabajador',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.camera_alt, color: HyperionColors.primaryNavy),
                title: const Text('Tomar foto con cámara'),
                onTap: () {
                  Navigator.pop(ctx);
                  _seleccionarYSubirAvatar(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library, color: HyperionColors.primaryNavy),
                title: const Text('Elegir de la galería'),
                onTap: () {
                  Navigator.pop(ctx);
                  _seleccionarYSubirAvatar(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _seleccionarYSubirAvatar(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 600,
        maxHeight: 600,
        imageQuality: 80,
      );
      if (picked == null) return;

      setState(() => _uploadingAvatar = true);
      final token = await _storage.read(key: 'auth_token');

      final uploadedUrl = await UserProfileService.uploadProfileAvatar(
        userId: widget.userId,
        imageFile: File(picked.path),
        token: token,
      );

      if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
        await _storage.write(key: 'user_avatar_url', value: uploadedUrl);
        if (mounted) {
          setState(() => _avatarUrl = uploadedUrl);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Foto de perfil actualizada correctamente'),
              backgroundColor: Colors.green,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al actualizar foto: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  Future<void> _loadSignature() async {
    setState(() => _loadingSignature = true);
    try {
      final res = await UserProfileService.getProfileSignature(widget.userId);
      setState(() {
        _savedSignatureBase64 = res['signatureBase64'] as String?;
        _isEditingSignature =
            _savedSignatureBase64 == null || _savedSignatureBase64!.isEmpty;
      });
    } catch (_) {
      setState(() => _isEditingSignature = true);
    } finally {
      if (mounted) setState(() => _loadingSignature = false);
    }
  }

  Future<void> _loadRemoteLocations() async {
    final remoteFlag = await IsoAttendanceService.isRemoteAllowed();
    if (mounted) {
      setState(() {
        _isRemoteAllowed = remoteFlag;
        _loadingLocations = true;
      });
    }

    try {
      final res = await IsoAttendanceService.getRemoteLocations(widget.userId);
      if (mounted) {
        setState(() {
          if (res['isRemoteAllowed'] is bool) {
            _isRemoteAllowed = res['isRemoteAllowed'] as bool;
          }
          _remoteLocations = (res['locations'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingLocations = false);
    }
  }

  Future<void> _registrarNuevaUbicacionRemota() async {
    if (_remoteLocations.length >= 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ya tiene el máximo de 2 ubicaciones remotas registradas.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _savingLocation = true);
    try {
      final pos = await LocationService.obtenerUbicacionActual();
      final labelText = _locationLabelCtrl.text.trim();
      final defaultLabel = _remoteLocations.isEmpty
          ? 'Domicilio Principal'
          : 'Ubicación Remota 2';

      final res = await IsoAttendanceService.saveRemoteLocation(
        userId: widget.userId,
        label: labelText.isNotEmpty ? labelText : defaultLabel,
        latitude: pos.latitude,
        longitude: pos.longitude,
      );

      if (res['success'] == true) {
        _locationLabelCtrl.clear();
        await _loadRemoteLocations();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                res['message'] ?? 'Ubicación remota registrada (Radio 100 m)',
              ),
              backgroundColor: Colors.green,
            ),
          );
        }
      } else {
        throw Exception(res['error'] ?? 'No se pudo guardar la ubicación');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _savingLocation = false);
    }
  }

  Future<void> _eliminarUbicacionRemota(String locationId) async {
    setState(() => _loadingLocations = true);
    try {
      final res = await IsoAttendanceService.deleteRemoteLocation(
        userId: widget.userId,
        locationId: locationId,
      );
      if (res['success'] == true) {
        await _loadRemoteLocations();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Ubicación remota eliminada'),
              backgroundColor: Colors.indigo,
            ),
          );
        }
      } else {
        throw Exception(res['error'] ?? 'No se pudo eliminar');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingLocations = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _saveSignature() async {
    if (_sigController.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Por favor dibuje su firma en el recuadro'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _savingSignature = true);
    try {
      final bytes = await _sigController.toPngBytes();
      if (bytes == null) throw Exception('No se pudo exportar la firma');
      final b64 = 'data:image/png;base64,${base64Encode(bytes)}';

      await UserProfileService.updateProfileSignature(
        userId: widget.userId,
        signatureBase64: b64,
      );

      setState(() {
        _savedSignatureBase64 = b64;
        _isEditingSignature = false;
      });
      _sigController.clear();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Firma digital guardada correctamente'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _savingSignature = false);
    }
  }

  /// Prueba rápida de lectura NFC del DNIe 3.0 usando el CAN de 6 dígitos
  Future<void> _probarLecturaDnieNfc() async {
    final canValue = await showDialog<String>(
      context: context,
      builder: (ctx) => const _CanPromptDialog(),
    );

    if (canValue == null || canValue.length != 6) return;

    setState(() => _testingDnieNfc = true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Acerca tu DNIe 3.0 a la parte trasera del teléfono...'),
          duration: Duration(seconds: 4),
        ),
      );
    }

    try {
      final nfcOk = await _dnieChannel.invokeMethod<bool>('isNfcAvailable') ?? false;
      if (!nfcOk) {
        throw Exception('El NFC está desactivado o no está disponible en este teléfono.');
      }

      final certMap = await _dnieChannel.invokeMapMethod<String, dynamic>(
        'connectAndReadCertificates',
        {'can': canValue},
      );

      if (certMap == null) {
        throw Exception('No se obtuvieron certificados del chip DNIe.');
      }

      final name = certMap['signerName']?.toString() ?? 'Titular';
      final dni = certMap['signerDni']?.toString() ?? '-';

      if (mounted) {
        setState(() => _dnieVerifiedSummary = '$name • DNI: $dni');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('DNIe 3.0 verificado: $name (DNI $dni)'),
            backgroundColor: Colors.teal.shade700,
          ),
        );
      }
    } on PlatformException catch (pe) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(pe.message ?? 'Error leyendo DNIe por NFC'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      await _dnieChannel.invokeMethod('disconnect');
      if (mounted) setState(() => _testingDnieNfc = false);
    }
  }

  void _showChangePasswordDialog() {
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    bool submitting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Cambiar Contraseña'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: currentCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Contraseña Actual',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: newCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Nueva Contraseña (mín. 6 caracteres)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirmar Nueva Contraseña',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: submitting
                  ? null
                  : () async {
                if (newCtrl.text.trim().length < 6) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Mínimo 6 caracteres'),
                      backgroundColor: Colors.orange,
                    ),
                  );
                  return;
                }
                if (newCtrl.text.trim() != confirmCtrl.text.trim()) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Las contraseñas no coinciden'),
                      backgroundColor: Colors.orange,
                    ),
                  );
                  return;
                }
                setModalState(() => submitting = true);
                try {
                  await UserProfileService.changePassword(
                    userId: widget.userId,
                    currentPassword: currentCtrl.text.trim(),
                    newPassword: newCtrl.text.trim(),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(
                        content: Text('Contraseña actualizada con éxito'),
                        backgroundColor: Colors.green,
                      ),
                    );
                  }
                } catch (e) {
                  setModalState(() => submitting = false);
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        content: Text('$e'),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: HyperionColors.primaryNavy,
                foregroundColor: Colors.white,
              ),
              child: submitting
                  ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
                  : const Text('Actualizar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _cerrarSesion() async {
    await _storage.deleteAll();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const DniLoginScreen()),
          (route) => false,
    );
  }

  Widget _buildSignaturePreview() {
    if (_savedSignatureBase64 == null || _savedSignatureBase64!.isEmpty) {
      return const Text('Sin firma registrada');
    }
    try {
      final cleanB64 = _savedSignatureBase64!.contains(',')
          ? _savedSignatureBase64!.split(',').last
          : _savedSignatureBase64!;
      return Container(
        height: 130,
        width: double.infinity,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Image.memory(base64Decode(cleanB64), fit: BoxFit.contain),
      );
    } catch (_) {
      return const Text('Firma registrada en servidor');
    }
  }

  Widget _buildRemoteLocationsCard() {
    if (!_isRemoteAllowed) return const SizedBox.shrink();

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.home_work, color: Colors.teal),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Puntos de Trabajo Remoto (Máx. 2)',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_remoteLocations.length}/2',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.teal.shade800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Puedes registrar hasta 2 ubicaciones autorizadas para Home Office. Cada punto tendrá un radio GPS permitido de 100 metros.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 12),
            if (_loadingLocations)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(),
                ),
              )
            else ...[
              if (_remoteLocations.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: const Text(
                    'Aún no tienes ubicaciones remotas registradas. Registra tu posición actual para marcar Home Office.',
                    style: TextStyle(fontSize: 12, color: Colors.black87),
                  ),
                ),
              ..._remoteLocations.asMap().entries.map((entry) {
                final idx = entry.key;
                final loc = entry.value;
                final locId = loc['id']?.toString() ?? '';
                final label = loc['label']?.toString() ?? 'Ubicación ${idx + 1}';
                final lat = (loc['latitude'] as num?)?.toStringAsFixed(5) ?? '-';
                final lng = (loc['longitude'] as num?)?.toStringAsFixed(5) ?? '-';
                final radius = (loc['radiusM'] as num?)?.toInt() ?? 100;

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: Colors.teal.shade100,
                        child: Text(
                          '${idx + 1}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.teal.shade900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              'GPS: $lat, $lng • Radio: ${radius}m',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.red),
                        tooltip: 'Eliminar ubicación',
                        onPressed: locId.isEmpty
                            ? null
                            : () => _eliminarUbicacionRemota(locId),
                      ),
                    ],
                  ),
                );
              }),
              if (_remoteLocations.length < 2) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _locationLabelCtrl,
                  decoration: InputDecoration(
                    labelText: _remoteLocations.isEmpty
                        ? 'Etiqueta (ej. Casa Principal)'
                        : 'Etiqueta 2da ubicación (ej. Casa de Campo)',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.label_outline, size: 20),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed:
                    _savingLocation ? null : _registrarNuevaUbicacionRemota,
                    icon: _savingLocation
                        ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                        : const Icon(Icons.add_location_alt),
                    label: Text(
                      _savingLocation
                          ? 'Obteniendo GPS...'
                          : 'Guardar Ubicación Actual (${_remoteLocations.length + 1}/2)',
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDnieVerificationCard() {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.contactless, color: Colors.teal.shade700),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'DNI Electrónico 3.0 (Firma NFC)',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Comprueba la lectura NFC de tu DNIe 3.0 (Ley N° 27269) para firmar tus tareos mensuales sin papeles.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            if (_dnieVerifiedSummary != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.teal.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.teal.shade200),
                ),
                child: Row(
                  children: [
                    Icon(Icons.verified_user, color: Colors.teal.shade800, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _dnieVerifiedSummary!,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.teal.shade900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _testingDnieNfc ? null : _probarLecturaDnieNfc,
                icon: _testingDnieNfc
                    ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
                    : const Icon(Icons.nfc),
                label: Text(
                  _testingDnieNfc
                      ? 'Esperando DNIe en antena NFC...'
                      : 'Probar Lectura de DNIe 3.0 (NFC)',
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.teal.shade800,
                  side: BorderSide(color: Colors.teal.shade700),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final avatarProvider = _buildAvatarProvider(_avatarUrl);

    return Scaffold(
      appBar: AppBar(title: const Text('Mi Perfil y Firma SUNAFIL')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Cabecera de Usuario con Avatar editable
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: _uploadingAvatar ? null : _mostrarOpcionesAvatar,
                      child: Stack(
                        alignment: Alignment.bottomRight,
                        children: [
                          CircleAvatar(
                            radius: 34,
                            backgroundColor: HyperionColors.primaryNavy,
                            backgroundImage: avatarProvider,
                            child: _uploadingAvatar
                                ? const CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.5,
                            )
                                : (avatarProvider == null
                                ? const Icon(
                              Icons.person,
                              color: Colors.white,
                              size: 36,
                            )
                                : null),
                          ),
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: Colors.indigo.shade700,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                            child: const Icon(
                              Icons.camera_alt,
                              size: 13,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.userName,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Toca la foto para actualizar tu avatar',
                            style: TextStyle(fontSize: 12, color: Colors.black54),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Tarjeta de Ubicaciones Remotas (si tiene isRemoteAllowed)
            _buildRemoteLocationsCard(),

            if (_isRemoteAllowed) const SizedBox(height: 16),

            // Tarjeta de Diagnóstico DNIe 3.0 NFC
            _buildDnieVerificationCard(),

            const SizedBox(height: 16),

            // Sección de Firma Manuscrita Permanente
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Firma Manuscrita del Trabajador',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (!_isEditingSignature &&
                            _savedSignatureBase64 != null)
                          TextButton.icon(
                            onPressed: () =>
                                setState(() => _isEditingSignature = true),
                            icon: const Icon(Icons.edit, size: 18),
                            label: const Text('Actualizar'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Esta firma se estampará en sus papeletas de permiso si no utiliza DNIe.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                    const SizedBox(height: 12),
                    if (_loadingSignature)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else if (_isEditingSignature) ...[
                      Container(
                        height: 160,
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: HyperionColors.primaryNavy,
                            width: 1.5,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Signature(
                          controller: _sigController,
                          backgroundColor: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => _sigController.clear(),
                            child: const Text('Limpiar'),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed: _savingSignature ? null : _saveSignature,
                            icon: const Icon(Icons.save),
                            label: Text(
                              _savingSignature
                                  ? 'Guardando...'
                                  : 'Guardar Firma',
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: HyperionColors.primaryNavy,
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ] else
                      _buildSignaturePreview(),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Acceso directo al Tareo Mensual SUNAFIL
            ListTile(
              tileColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: const Icon(
                Icons.fact_check,
                color: HyperionColors.primaryNavy,
              ),
              title: const Text(
                'Registro de Asistencia SUNAFIL (Tareo)',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Revisar marcaciones del mes y firmar con DNIe 3.0 o firma manuscrita',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MonthlyTareoSignScreen(
                      userId: widget.userId,
                      year: now.year,
                      month: now.month,
                    ),
                  ),
                );
              },
            ),

            const SizedBox(height: 12),

            // Cambiar Contraseña
            ListTile(
              tileColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: const Icon(
                Icons.lock_reset,
                color: HyperionColors.primaryNavy,
              ),
              title: const Text(
                'Cambiar Contraseña',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text('Actualizar clave de acceso personal'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _showChangePasswordDialog,
            ),

            const SizedBox(height: 24),

            // Cerrar Sesión
            OutlinedButton.icon(
              onPressed: _cerrarSesion,
              icon: const Icon(Icons.logout, color: Colors.red),
              label: const Text(
                'Cerrar Sesión',
                style: TextStyle(
                  color: Colors.red,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.red),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}