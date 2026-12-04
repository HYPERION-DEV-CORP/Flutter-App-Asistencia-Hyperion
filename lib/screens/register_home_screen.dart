// lib/screens/register_home_screen.dart
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../services/location_service.dart';
import '../theme/hyperion_colors.dart';

class RegisterHomeScreen extends StatefulWidget {
  final String userId;

  const RegisterHomeScreen({super.key, required this.userId});

  @override
  State<RegisterHomeScreen> createState() => _RegisterHomeScreenState();
}

class _RegisterHomeScreenState extends State<RegisterHomeScreen> {
  static const int _maxLocations = 2;
  static const double _defaultRadiusMeters = 100.0;

  final _aliasController = TextEditingController(text: 'Casa Principal');
  final _addressRefController = TextEditingController();

  Position? _currentPosition;
  bool _isLoadingList = true;
  bool _isLoadingGps = false;
  bool _isSaving = false;

  List _savedLocations = [];

  @override
  void initState() {
    super.initState();
    _cargarUbicacionesRegistradas();
  }

  @override
  void dispose() {
    _aliasController.dispose();
    _addressRefController.dispose();
    super.dispose();
  }

  Future _cargarUbicacionesRegistradas() async {
    setState(() => _isLoadingList = true);
    try {
      final url = Uri.parse(
        '${ApiConfig.baseUrl}/users/home-address?userId=${widget.userId}',
      );
      final response = await http.get(
        url,
        headers: {'Content-Type': 'application/json'},
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;

      if (isJson && response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        List rawList = [];

        if (decoded is List) {
          rawList = decoded;
        } else if (decoded is Map) {
          if (decoded['locations'] is List) {
            rawList = decoded['locations'] as List;
          } else if (decoded['addresses'] is List) {
            rawList = decoded['addresses'] as List;
          } else if (decoded['data'] is List) {
            rawList = decoded['data'] as List;
          } else if (decoded['homeAddress'] is Map) {
            rawList = [decoded['homeAddress']];
          }
        }

        if (mounted) {
          setState(() {
            _savedLocations = rawList
                .where((e) => e is Map)
                .map((e) => Map.from(e as Map))
                .toList();
            if (_savedLocations.length == 1 &&
                _aliasController.text == 'Casa Principal') {
              _aliasController.text = 'Ubicación Remota 2';
            }
          });
        }
      }
    } catch (e) {
      debugPrint('Aviso cargando ubicaciones remotas: $e');
    } finally {
      if (mounted) setState(() => _isLoadingList = false);
    }
  }

  Future _obtenerUbicacionGPS() async {
    setState(() => _isLoadingGps = true);
    try {
      final pos = await LocationService.obtenerUbicacionActual();
      if (!mounted) return;
      setState(() => _currentPosition = pos);
      _mostrarSnackBar(
        'Ubicación GPS capturada (Radio geocerca: 100m)',
        Colors.green,
      );
    } catch (e) {
      _mostrarSnackBar('Error al obtener GPS: $e', Colors.red);
    } finally {
      if (mounted) setState(() => _isLoadingGps = false);
    }
  }

  Future _guardarDomicilio() async {
    if (_savedLocations.length >= _maxLocations) {
      _mostrarSnackBar(
        'Ya alcanzó el límite máximo de $_maxLocations ubicaciones remotas. Elimine una para registrar otra.',
        Colors.orange,
      );
      return;
    }

    final alias = _aliasController.text.trim();
    if (alias.isEmpty) {
      _mostrarSnackBar(
        'Ingrese un alias para identificar esta ubicación',
        Colors.orange,
      );
      return;
    }

    if (_currentPosition == null) {
      _mostrarSnackBar(
        'Primero debe capturar el punto GPS de su ubicación actual',
        Colors.orange,
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final url = Uri.parse('${ApiConfig.baseUrl}/users/home-address');

      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'userId': widget.userId,
          'alias': alias,
          'lat': _currentPosition!.latitude.toString(),
          'lng': _currentPosition!.longitude.toString(),
          'radiusM': _defaultRadiusMeters,
          'address': _addressRefController.text.trim(),
        }),
      );

      final isJson =
          response.headers['content-type']?.contains('application/json') ?? false;

      if (isJson) {
        final resData = jsonDecode(response.body);

        if (response.statusCode == 200 || response.statusCode == 201) {
          _mostrarSnackBar(
            '¡Ubicación remota registrada con radio de 100m!',
            Colors.green,
          );
          setState(() {
            _currentPosition = null;
            _addressRefController.clear();
          });
          await _cargarUbicacionesRegistradas();
        } else {
          _mostrarSnackBar(
            resData['error'] ?? 'Error al registrar la ubicación',
            Colors.red,
          );
        }
      } else {
        _mostrarSnackBar(
          'Error del servidor (${response.statusCode}). Verifique la conexión.',
          Colors.red,
        );
      }
    } catch (e) {
      _mostrarSnackBar('Error de conexión con el servidor: $e', Colors.red);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future _eliminarUbicacion(Map loc, int index) async {
    final confirm = await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar ubicación remota'),
        content: Text(
          '¿Desea eliminar "${loc['alias'] ?? 'Ubicación ${index + 1}'}" de sus puntos autorizados?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: HyperionColors.dangerRed,
              foregroundColor: Colors.white,
            ),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isLoadingList = true);
    try {
      final locationId = loc['id']?.toString();
      final query = locationId != null && locationId.isNotEmpty
          ? 'userId=${widget.userId}&id=$locationId'
          : 'userId=${widget.userId}&index=$index';

      final url = Uri.parse('${ApiConfig.baseUrl}/users/home-address?$query');
      final response = await http.delete(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'userId': widget.userId,
          if (locationId != null) 'id': locationId,
          'alias': loc['alias'],
        }),
      );

      if (response.statusCode == 200 || response.statusCode == 204) {
        _mostrarSnackBar('Ubicación eliminada correctamente', Colors.green);
        await _cargarUbicacionesRegistradas();
      } else {
        String errMsg = 'No se pudo eliminar la ubicación (${response.statusCode})';
        try {
          final body = jsonDecode(response.body);
          if (body is Map && body['error'] != null) {
            errMsg = body['error'].toString();
          }
        } catch (_) {}
        _mostrarSnackBar(errMsg, Colors.red);
        if (mounted) setState(() => _isLoadingList = false);
      }
    } catch (e) {
      _mostrarSnackBar('Error de conexión al eliminar: $e', Colors.red);
      if (mounted) setState(() => _isLoadingList = false);
    }
  }

  void _mostrarSnackBar(String msg, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool limitReached = _savedLocations.length >= _maxLocations;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Puntos de Trabajo Remoto'),
        backgroundColor: HyperionColors.primaryNavy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            onPressed: _cargarUbicacionesRegistradas,
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar ubicaciones',
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: limitReached
                    ? Colors.amber.shade50
                    : HyperionColors.primaryNavy.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: limitReached
                      ? Colors.amber.shade400
                      : HyperionColors.primaryNavy.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    limitReached ? Icons.info_outline : Icons.radar_rounded,
                    color: limitReached
                        ? Colors.amber.shade900
                        : HyperionColors.primaryNavy,
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ubicaciones registradas: ${_savedLocations.length} de$_maxLocations (Radio: 100m)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: limitReached
                                ? Colors.amber.shade900
                                : HyperionColors.primaryNavy,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          limitReached
                              ? 'Has alcanzado el máximo de 2 puntos autorizados. Elimina uno si deseas reemplazarlo.'
                              : 'Cada punto registrado habilita una geocerca de 100 metros a la redonda para marcar entrada, refrigerio y salida.',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),
            const Text(
              'UBICACIONES AUTORIZADAS',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: HyperionColors.primaryNavy,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 10),

            if (_isLoadingList)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_savedLocations.isEmpty)
              Card(
                color: Colors.grey.shade50,
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Aún no tienes ubicaciones registradas para trabajo remoto.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ),
              )
            else
              ...List.generate(_savedLocations.length, (index) {
                final loc = _savedLocations[index] as Map;
                final alias =
                    loc['alias']?.toString() ?? 'Ubicación ${index + 1}';
                final address = loc['address']?.toString() ?? '';
                final lat = loc['lat']?.toString() ?? '-';
                final lng = loc['lng']?.toString() ?? '-';
                final radius = loc['radiusM']?.toString() ?? '100';

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          HyperionColors.primaryNavy.withValues(alpha: 0.12),
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: HyperionColors.primaryNavy,
                        ),
                      ),
                    ),
                    title: Text(
                      alias,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (address.isNotEmpty)
                          Text(
                            address,
                            style: const TextStyle(fontSize: 12),
                          ),
                        Text(
                          'Lat: $lat \vert{} Lng:$lng',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade700,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          'Geocerca permitida: ${radius}m a la redonda',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.teal.shade700,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: HyperionColors.dangerRed,
                      ),
                      tooltip: 'Eliminar ubicación',
                      onPressed: () => _eliminarUbicacion(loc, index),
                    ),
                  ),
                );
              }),

            if (!limitReached) ...[
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 12),
              Text(
                'REGISTRAR NUEVA UBICACIÓN (${_savedLocations.length + 1} DE$_maxLocations)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: HyperionColors.primaryNavy,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Ubíquese FÍSICAMENTE en el punto de trabajo remoto y capture su GPS actual. El sistema asignará un radio de 100 metros a la redonda.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
              const SizedBox(height: 16),

              TextField(
                controller: _aliasController,
                decoration: const InputDecoration(
                  labelText: 'Alias de la Ubicación',
                  hintText: 'Ej: Casa Principal, Departamento Miraflores',
                  prefixIcon: Icon(Icons.bookmark),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),

              TextField(
                controller: _addressRefController,
                decoration: const InputDecoration(
                  labelText: 'Dirección o Referencia (Opcional)',
                  hintText: 'Ej: Av. San Martin 123 - Dpto 402',
                  prefixIcon: Icon(Icons.map),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),

              Card(
                color: Colors.grey.shade100,
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    children: [
                      Text(
                        _currentPosition == null
                            ? 'GPS: No capturado'
                            : 'Latitud: ${_currentPosition!.latitude.toStringAsFixed(6)}\nLongitud:${_currentPosition!.longitude.toStringAsFixed(6)}\nRadio configurado: 100 metros',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: _currentPosition == null
                              ? Colors.red
                              : Colors.green.shade800,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _isLoadingGps
                          ? const CircularProgressIndicator()
                          : ElevatedButton.icon(
                              onPressed: _obtenerUbicacionGPS,
                              icon: const Icon(Icons.my_location),
                              label: const Text('Tomar Ubicación GPS Actual'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.teal,
                                foregroundColor: Colors.white,
                              ),
                            ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              _isSaving
                  ? const Center(child: CircularProgressIndicator())
                  : ElevatedButton.icon(
                      onPressed: _guardarDomicilio,
                      icon: const Icon(Icons.save),
                      label: const Text(
                        'Guardar Ubicación (Radio 100m)',
                        style: TextStyle(fontSize: 15),
                      ),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.all(15),
                        backgroundColor: HyperionColors.primaryNavy,
                        foregroundColor: Colors.white,
                      ),
                    ),
            ],
          ],
        ),
      ),
    );
  }
}