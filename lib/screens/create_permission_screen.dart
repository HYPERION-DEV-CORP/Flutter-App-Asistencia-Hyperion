// lib/screens/create_permission_screen.dart
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:signature/signature.dart';
import '../services/permission_service.dart';
import '../services/user_profile_service.dart' hide JsonMap;
import '../theme/hyperion_colors.dart';

class CreatePermissionScreen extends StatefulWidget {
  final String userId;
  final VoidCallback? onSuccess;
  final int initialTabIndex;

  const CreatePermissionScreen({
    super.key,
    required this.userId,
    this.onSuccess,
    this.initialTabIndex = 0,
  });

  @override
  State<CreatePermissionScreen> createState() => _CreatePermissionScreenState();
}

class _CreatePermissionScreenState extends State<CreatePermissionScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Tipo de papeleta: OVERTIME_AUTH | PERSONAL_PERMIT_DAYS | PERSONAL_PERMIT_HOURS
  String _selectedFormat = 'PERSONAL_PERMIT_HOURS';

  final TextEditingController _areaController = TextEditingController();
  final TextEditingController _reasonController = TextEditingController();
  final TextEditingController _otherReasonController = TextEditingController();

  // Campos para Permiso (Días / Horas)
  String _permitCategory = 'HEALTH'; // HEALTH | PERSONAL_JUDICIAL | FAMILY | OTHER

  // Campos para Horas Extras
  String _overtimeDestination = 'PAID_MONEY'; // PAID_MONEY | COMPENSATED_REST

  // Fechas y horas
  DateTime _singleDate = DateTime.now(); // Para Horas Extras y Permiso por Horas
  TimeOfDay _startTime = const TimeOfDay(hour: 18, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 20, minute: 0);

  DateTime _rangeStartDate = DateTime.now(); // Para Permiso por Días
  DateTime _rangeEndDate = DateTime.now();

  late SignatureController _signatureController;
  String? _savedProfileSignature;
  bool _useSavedSignature = false;
  bool _isSubmitting = false;

  // Listado de solicitudes del trabajador
  bool _loadingMyRequests = true;
  String? _loadErrorMessage;
  List<JsonMap> _myRequests = [];
  String _statusFilter = 'ALL'; // ALL | PENDING | APPROVED | REJECTED

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex,
    );
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging && _tabController.index == 1) {
        _loadMyRequests();
      }
    });
    _signatureController = SignatureController(
      penStrokeWidth: 3,
      penColor: Colors.black,
      exportBackgroundColor: Colors.white,
    );
    _loadSavedProfileSignature();
    _loadMyRequests();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _signatureController.dispose();
    _areaController.dispose();
    _reasonController.dispose();
    _otherReasonController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedProfileSignature() async {
    try {
      final res = await UserProfileService.getProfileSignature(widget.userId);
      final sig = res?['signatureBase64']?.toString();
      if (mounted && sig != null && sig.isNotEmpty) {
        setState(() {
          _savedProfileSignature = sig;
          _useSavedSignature = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadMyRequests() async {
    if (mounted) {
      setState(() {
        _loadingMyRequests = true;
        _loadErrorMessage = null;
      });
    }
    final res = await PermissionService.fetchMyPermissionsResult(widget.userId);
    if (mounted) {
      setState(() {
        _myRequests = (res['permissions'] as List<JsonMap>?) ?? <JsonMap>[];
        _loadErrorMessage =
        res['success'] == true ? null : res['error']?.toString();
        _loadingMyRequests = false;
      });
    }
  }

  void _onFormatChanged(String newFormat) {
    setState(() {
      _selectedFormat = newFormat;
      if (newFormat == 'OVERTIME_AUTH') {
        _startTime = const TimeOfDay(hour: 18, minute: 0);
        _endTime = const TimeOfDay(hour: 20, minute: 0);
      } else if (newFormat == 'PERSONAL_PERMIT_HOURS') {
        _startTime = const TimeOfDay(hour: 10, minute: 0);
        _endTime = const TimeOfDay(hour: 12, minute: 0);
      }
    });
  }

  String _formatTimeOfDay(TimeOfDay t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  int get _calculatedTotalDays {
    final start = DateTime(_rangeStartDate.year, _rangeStartDate.month, _rangeStartDate.day);
    final end = DateTime(_rangeEndDate.year, _rangeEndDate.month, _rangeEndDate.day);
    final diff = end.difference(start).inDays + 1;
    return diff < 1 ? 1 : diff;
  }

  String get _calculatedDurationText {
    final startMin = _startTime.hour * 60 + _startTime.minute;
    final endMin = _endTime.hour * 60 + _endTime.minute;
    final diff = endMin - startMin;
    if (diff <= 0) return '0 horas con 0 minutos (Verifique horas)';
    final h = diff ~/ 60;
    final m = diff % 60;
    return '$h hora(s) con $m minuto(s)';
  }

  Future<void> _pickSingleDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _singleDate,
      firstDate: DateTime.now().subtract(const Duration(days: 15)),
      lastDate: DateTime.now().add(const Duration(days: 90)),
    );
    if (picked != null && mounted) {
      setState(() => _singleDate = picked);
    }
  }

  Future<void> _pickRangeDate(bool isStart) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _rangeStartDate : _rangeEndDate,
      firstDate: DateTime.now().subtract(const Duration(days: 15)),
      lastDate: DateTime.now().add(const Duration(days: 120)),
    );
    if (picked != null && mounted) {
      setState(() {
        if (isStart) {
          _rangeStartDate = picked;
          if (_rangeEndDate.isBefore(_rangeStartDate)) {
            _rangeEndDate = _rangeStartDate;
          }
        } else {
          _rangeEndDate = picked.isBefore(_rangeStartDate) ? _rangeStartDate : picked;
        }
      });
    }
  }

  Future<void> _pickTime(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _startTime : _endTime,
    );
    if (picked != null && mounted) {
      setState(() {
        if (isStart) {
          _startTime = picked;
        } else {
          _endTime = picked;
        }
      });
    }
  }

  String _categoryLabel(String code) {
    switch (code) {
      case 'HEALTH':
        return 'Salud (Cita médica / Emergencia)';
      case 'PERSONAL_JUDICIAL':
        return 'Trámites Personales / Judiciales';
      case 'FAMILY':
        return 'Temas Familiares';
      case 'OTHER':
        return 'Otros';
      default:
        return code;
    }
  }

  Future<void> _submitRequest() async {
    FocusScope.of(context).unfocus();

    if (_areaController.text.trim().isEmpty) {
      _showSnack('Por favor indique su Área de trabajo.', Colors.orange);
      return;
    }

    if (_selectedFormat == 'OVERTIME_AUTH') {
      if (_reasonController.text.trim().isEmpty) {
        _showSnack(
          'Ingrese el motivo o tarea a realizar en el sobretiempo.',
          Colors.orange,
        );
        return;
      }
    } else if (_permitCategory == 'OTHER' &&
        _otherReasonController.text.trim().isEmpty) {
      _showSnack('Especifique el motivo en el campo "Otros".', Colors.orange);
      return;
    }

    late DateTime startDateTime;
    late DateTime endDateTime;
    JsonMap metadata = {};

    if (_selectedFormat == 'PERSONAL_PERMIT_DAYS') {
      startDateTime = DateTime(
        _rangeStartDate.year,
        _rangeStartDate.month,
        _rangeStartDate.day,
        0,
        0,
      );
      endDateTime = DateTime(
        _rangeEndDate.year,
        _rangeEndDate.month,
        _rangeEndDate.day,
        23,
        59,
      );
      metadata = {
        'formatTitle': 'Papeleta de Permiso Personal (por días)',
        'totalDays': _calculatedTotalDays,
        'categoryLabel': _categoryLabel(_permitCategory),
      };
    } else {
      final startMin = _startTime.hour * 60 + _startTime.minute;
      final endMin = _endTime.hour * 60 + _endTime.minute;
      if (endMin <= startMin) {
        _showSnack(
          'La hora de término/retorno debe ser mayor a la de inicio/salida.',
          Colors.orange,
        );
        return;
      }

      startDateTime = DateTime(
        _singleDate.year,
        _singleDate.month,
        _singleDate.day,
        _startTime.hour,
        _startTime.minute,
      );
      endDateTime = DateTime(
        _singleDate.year,
        _singleDate.month,
        _singleDate.day,
        _endTime.hour,
        _endTime.minute,
      );

      if (_selectedFormat == 'OVERTIME_AUTH') {
        metadata = {
          'formatTitle': 'Papeleta de Autorización de Horas Extras',
          'startTimeStr': _formatTimeOfDay(_startTime),
          'endTimeStr': _formatTimeOfDay(_endTime),
          'durationText': _calculatedDurationText,
          'compensationLabel': _overtimeDestination == 'PAID_MONEY'
              ? 'Serán pagadas en dinero'
              : 'Serán compensadas con descanso',
        };
      } else {
        metadata = {
          'formatTitle': 'Papeleta de Permiso Personal (por horas)',
          'exitTimeStr': _formatTimeOfDay(_startTime),
          'returnTimeStr': _formatTimeOfDay(_endTime),
          'durationText': _calculatedDurationText,
          'categoryLabel': _categoryLabel(_permitCategory),
        };
      }
    }

    String finalSignatureBase64 = '';
    if (_useSavedSignature &&
        _savedProfileSignature != null &&
        _savedProfileSignature!.isNotEmpty) {
      finalSignatureBase64 = _savedProfileSignature!;
    } else {
      if (_signatureController.isEmpty) {
        _showSnack('La firma digital del empleado es obligatoria.', Colors.orange);
        return;
      }
      final Uint8List? signatureBytes = await _signatureController.toPngBytes();
      if (signatureBytes == null) return;
      finalSignatureBase64 = 'data:image/png;base64,${base64Encode(signatureBytes)}';
    }

    final composedReason = _selectedFormat == 'OVERTIME_AUTH'
        ? _reasonController.text.trim()
        : _permitCategory == 'OTHER'
        ? _otherReasonController.text.trim()
        : _categoryLabel(_permitCategory);

    setState(() => _isSubmitting = true);
    await Future.delayed(const Duration(milliseconds: 150));

    try {
      final result = await PermissionService.createPermission(
        userId: widget.userId,
        type: _selectedFormat,
        area: _areaController.text.trim(),
        reason: composedReason,
        permitReasonCategory:
        _selectedFormat == 'OVERTIME_AUTH' ? null : _permitCategory,
        overtimeCompensation:
        _selectedFormat == 'OVERTIME_AUTH' ? _overtimeDestination : null,
        metadata: metadata,
        startDate: startDateTime,
        endDate: endDateTime,
        signatureBase64: finalSignatureBase64,
      );

      if (!mounted) return;

      if (result['success'] == true) {
        _signatureController.clear();
        _reasonController.clear();
        _otherReasonController.clear();

        setState(() {
          _isSubmitting = false;
          if (result['permission'] is Map) {
            _myRequests.insert(0, JsonMap.from(result['permission'] as Map));
          }
        });
        _showSnack(
          'Papeleta enviada correctamente. Puedes ver su estado en "Mis Solicitudes".',
          Colors.green,
        );

        _tabController.animateTo(1);
        await _loadMyRequests();
      } else {
        setState(() => _isSubmitting = false);
        _showSnack(result['error'] ?? 'Error al enviar solicitud.', Colors.red);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        _showSnack('Error inesperado: $e', Colors.red);
      }
    }
  }

  void _showSnack(String msg, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: color),
    );
  }

  // =========================================================================
  // PESTAÑA 1: FORMULARIO DE PAPELETAS OFICIALES
  // =========================================================================
  Widget _buildNewRequestTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Seleccione el Formato de Papeleta:',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 8),
          _buildFormatSelector(),
          const SizedBox(height: 16),

          TextField(
            controller: _areaController,
            enabled: !_isSubmitting,
            decoration: const InputDecoration(
              labelText: 'Área / Departamento del Trabajador *',
              hintText: 'Ej. Operaciones, Seguridad, Administración...',
              prefixIcon: Icon(Icons.apartment),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),

          if (_selectedFormat == 'OVERTIME_AUTH') _buildOvertimeFields(),
          if (_selectedFormat == 'PERSONAL_PERMIT_DAYS') _buildPermitDaysFields(),
          if (_selectedFormat == 'PERSONAL_PERMIT_HOURS') _buildPermitHoursFields(),

          const SizedBox(height: 16),

          _buildSignatureSection(),

          const SizedBox(height: 22),

          SizedBox(
            height: 50,
            child: ElevatedButton.icon(
              onPressed: _isSubmitting ? null : _submitRequest,
              icon: _isSubmitting
                  ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2.5,
                ),
              )
                  : const Icon(Icons.send),
              label: Text(
                _isSubmitting
                    ? 'Enviando Papeleta...'
                    : 'Enviar Papeleta a RR.HH. / Jefe',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: HyperionColors.primaryNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormatSelector() {
    final options = [
      {
        'code': 'PERSONAL_PERMIT_HOURS',
        'title': 'Permiso Personal (Por Horas)',
        'subtitle': 'Salida y retorno dentro del mismo día',
        'icon': Icons.access_time,
      },
      {
        'code': 'PERSONAL_PERMIT_DAYS',
        'title': 'Permiso Personal (Por Días)',
        'subtitle': 'Ausencia justificada por 1 o más días',
        'icon': Icons.date_range,
      },
      {
        'code': 'OVERTIME_AUTH',
        'title': 'Autorización de Horas Extras',
        'subtitle': 'Programación de sobretiempo (pago o compensación)',
        'icon': Icons.more_time,
      },
    ];

    return Column(
      children: options.map((opt) {
        final isSelected = _selectedFormat == opt['code'];
        return GestureDetector(
          onTap: _isSubmitting ? null : () => _onFormatChanged(opt['code'] as String),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? HyperionColors.primaryNavy.withValues(alpha: 0.08)
                  : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected
                    ? HyperionColors.primaryNavy
                    : Colors.grey.shade300,
                width: isSelected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  opt['icon'] as IconData,
                  color: isSelected ? HyperionColors.primaryNavy : Colors.grey.shade600,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        opt['title'] as String,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isSelected
                              ? HyperionColors.primaryNavy
                              : Colors.black87,
                        ),
                      ),
                      Text(
                        opt['subtitle'] as String,
                        style: const TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
                Icon(
                  isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: isSelected ? HyperionColors.primaryNavy : Colors.grey,
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildOvertimeFields() {
    final dateFormatted = DateFormat('dd/MM/yyyy').format(_singleDate);
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'PROGRAMACIÓN DEL SOBRETIEMPO',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: HyperionColors.primaryNavy,
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _isSubmitting ? null : _pickSingleDate,
              icon: const Icon(Icons.calendar_today, size: 18),
              label: Text('Fecha del sobretiempo: $dateFormatted'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => _pickTime(true),
                    child: Text('Inicio: ${_formatTimeOfDay(_startTime)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => _pickTime(false),
                    child: Text('Término: ${_formatTimeOfDay(_endTime)}'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Tiempo programado: $_calculatedDurationText',
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'DESTINO DEL SOBRETIEMPO *',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Serán pagadas en dinero'),
              value: 'PAID_MONEY',
              groupValue: _overtimeDestination,
              onChanged: _isSubmitting
                  ? null
                  : (v) => setState(() => _overtimeDestination = v!),
            ),
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Serán compensadas con descanso'),
              value: 'COMPENSATED_REST',
              groupValue: _overtimeDestination,
              onChanged: _isSubmitting
                  ? null
                  : (v) => setState(() => _overtimeDestination = v!),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _reasonController,
              enabled: !_isSubmitting,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'JUSTIFICACIÓN: Motivo / Tarea a realizar *',
                hintText: 'Describa la labor extraordinaria que ejecutará...',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPermitDaysFields() {
    final startFmt = DateFormat('dd/MM/yyyy').format(_rangeStartDate);
    final endFmt = DateFormat('dd/MM/yyyy').format(_rangeEndDate);
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'DETALLE DEL PERMISO (POR DÍAS)',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: HyperionColors.primaryNavy,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => _pickRangeDate(true),
                    child: Text('Inicia: $startFmt'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => _pickRangeDate(false),
                    child: Text('Finaliza: $endFmt'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.teal.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Total de días solicitados: $_calculatedTotalDays día(s)',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
            ),
            const SizedBox(height: 14),
            _buildPermitReasonChecklist(),
          ],
        ),
      ),
    );
  }

  Widget _buildPermitHoursFields() {
    final dateFmt = DateFormat('dd/MM/yyyy').format(_singleDate);
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'DETALLE DEL PERMISO (POR HORAS)',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: HyperionColors.primaryNavy,
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _isSubmitting ? null : _pickSingleDate,
              icon: const Icon(Icons.calendar_today, size: 18),
              label: Text('Fecha del permiso: $dateFmt'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => _pickTime(true),
                    child: Text('Hora salida: ${_formatTimeOfDay(_startTime)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => _pickTime(false),
                    child: Text('Hora retorno: ${_formatTimeOfDay(_endTime)}'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.teal.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Total horas/minutos: $_calculatedDurationText',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
            ),
            const SizedBox(height: 14),
            _buildPermitReasonChecklist(),
          ],
        ),
      ),
    );
  }

  Widget _buildPermitReasonChecklist() {
    final reasons = [
      {'code': 'HEALTH', 'label': 'Salud (Cita médica / Emergencia)'},
      {'code': 'PERSONAL_JUDICIAL', 'label': 'Trámites Personales / Judiciales'},
      {'code': 'FAMILY', 'label': 'Temas Familiares'},
      {'code': 'OTHER', 'label': 'Otros (Especificar)'},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'MOTIVO DEL PERMISO *',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
        ),
        ...reasons.map(
              (r) => RadioListTile<String>(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(r['label']!),
            value: r['code']!,
            groupValue: _permitCategory,
            onChanged: _isSubmitting
                ? null
                : (val) => setState(() => _permitCategory = val!),
          ),
        ),
        if (_permitCategory == 'OTHER') ...[
          const SizedBox(height: 8),
          TextField(
            controller: _otherReasonController,
            enabled: !_isSubmitting,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Especifique otro motivo *',
              hintText: 'Indique el detalle de su permiso...',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSignatureSection() {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Firma del Empleado *',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            if (_savedProfileSignature != null &&
                _savedProfileSignature!.isNotEmpty) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Usar mi firma registrada en Mi Perfil',
                  style: TextStyle(fontSize: 13),
                ),
                value: _useSavedSignature,
                onChanged: _isSubmitting
                    ? null
                    : (val) => setState(() => _useSavedSignature = val),
              ),
            ],
            if (_useSavedSignature && _savedProfileSignature != null)
              Container(
                height: 110,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.grey.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Image.memory(
                  base64Decode(_savedProfileSignature!.split(',').last),
                  fit: BoxFit.contain,
                ),
              )
            else ...[
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFF00BFA5), width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Signature(
                  controller: _signatureController,
                  height: 150,
                  backgroundColor: Colors.white,
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _isSubmitting ? null : () => _signatureController.clear(),
                  child: const Text('Limpiar Firma', style: TextStyle(color: Colors.red)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // PESTAÑA 2: APARTADO DE ESTADO DE SOLICITUDES (APROBADA / RECHAZADA / PENDIENTE)
  // =========================================================================
  Widget _buildMyRequestsTab() {
    final filtered = _myRequests.where((item) {
      if (_statusFilter == 'ALL') return true;
      return item['status'] == _statusFilter;
    }).toList();

    return RefreshIndicator(
      onRefresh: _loadMyRequests,
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                _buildFilterChip('Todas (${_myRequests.length})', 'ALL'),
                const SizedBox(width: 8),
                _buildFilterChip('Pendientes', 'PENDING'),
                const SizedBox(width: 8),
                _buildFilterChip('Aprobadas', 'APPROVED'),
                const SizedBox(width: 8),
                _buildFilterChip('Rechazadas', 'REJECTED'),
              ],
            ),
          ),
          if (_loadErrorMessage != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: Colors.red, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _loadErrorMessage!,
                        style: const TextStyle(fontSize: 12, color: Colors.red),
                      ),
                    ),
                    TextButton(
                      onPressed: _loadMyRequests,
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _loadingMyRequests
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                ? ListView(
              children: const [
                SizedBox(height: 80),
                Center(
                  child: Text(
                    'No hay papeletas registradas en esta categoría.\nDesliza hacia abajo para actualizar.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.black54),
                  ),
                ),
              ],
            )
                : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                return _buildRequestCard(filtered[index]);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String value) {
    final selected = _statusFilter == value;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      selectedColor: HyperionColors.primaryNavy,
      labelStyle: TextStyle(
        color: selected ? Colors.white : Colors.black87,
        fontWeight: FontWeight.w600,
      ),
      onSelected: (_) => setState(() => _statusFilter = value),
    );
  }

  String _formatTypeTitle(String? type) {
    switch (type) {
      case 'OVERTIME_AUTH':
        return 'Papeleta de Horas Extras';
      case 'PERSONAL_PERMIT_DAYS':
        return 'Permiso Personal (Por Días)';
      case 'PERSONAL_PERMIT_HOURS':
        return 'Permiso Personal (Por Horas)';
      case 'MEDICAL_LEAVE':
        return 'Descanso Médico (ESSALUD)';
      case 'VACATION_LEAVE':
        return 'Saldo de Vacaciones';
      default:
        return 'Papeleta de Permiso';
    }
  }

  String _payTypeLabel(String? payType) {
    switch (payType) {
      case 'WITH_PAY':
        return 'Con goce de haber (Pagado)';
      case 'WITHOUT_PAY':
        return 'Sin goce de haber (Sujeto a descuento)';
      case 'SUBJECT_TO_RECOVERY':
        return 'Sujeto a recuperación de horas';
      default:
        return '';
    }
  }

  void _showPapeletaDetailDialog(JsonMap item) {
    final type = item['type']?.toString() ?? '';
    final status = item['status']?.toString() ?? 'PENDING';
    final area = item['area']?.toString() ?? 'No especificada';
    final reason = item['reason']?.toString() ?? '';
    final approvedBy = item['approvedBy']?.toString();
    final rejectionReason = item['rejectionReason']?.toString();
    final permitPayType = item['permitPayType']?.toString();
    final recoveryDates = item['recoveryDates']?.toString();
    final overtimeComp = item['overtimeCompensation']?.toString();
    final actualStart = item['actualOvertimeStart']?.toString();
    final actualEnd = item['actualOvertimeEnd']?.toString();
    final actualSummary = item['actualOvertimeSummary']?.toString();
    final sigRaw = item['employeeSignature']?.toString();

    final startDt = DateTime.tryParse(item['startDate']?.toString() ?? '')?.toLocal();
    final endDt = DateTime.tryParse(item['endDate']?.toString() ?? '')?.toLocal();
    final createdDt =
        DateTime.tryParse(item['createdAt']?.toString() ?? '')?.toLocal() ?? startDt;

    Widget? sigWidget;
    if (sigRaw != null &&
        sigRaw.isNotEmpty &&
        sigRaw != 'BIOMETRIC_FINGERPRINT_VERIFIED') {
      try {
        final clean = sigRaw.contains(',') ? sigRaw.split(',').last : sigRaw;
        sigWidget = Image.memory(
          base64Decode(clean.trim()),
          height: 75,
          fit: BoxFit.contain,
        );
      } catch (_) {}
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          _formatTypeTitle(type),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (createdDt != null)
                Text(
                  'Fecha de solicitud: ${DateFormat('dd/MM/yyyy').format(createdDt)}',
                  style: const TextStyle(fontSize: 12),
                ),
              Text('Área: $area', style: const TextStyle(fontSize: 12)),
              const Divider(),
              if (startDt != null && endDt != null)
                Text(
                  type == 'PERSONAL_PERMIT_DAYS'
                      ? 'Periodo: Del ${DateFormat('dd/MM/yyyy').format(startDt)} al ${DateFormat('dd/MM/yyyy').format(endDt)}'
                      : 'Fecha y horario: ${DateFormat('dd/MM/yyyy').format(startDt)} de ${DateFormat('HH:mm').format(startDt)} a ${DateFormat('HH:mm').format(endDt)}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              const SizedBox(height: 8),
              const Text(
                'Motivo / Justificación:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
              Text(reason, style: const TextStyle(fontSize: 12)),
              if (type == 'OVERTIME_AUTH' && overtimeComp != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Destino: ${overtimeComp == 'COMPENSATED_REST' ? 'Compensadas con descanso' : 'Pagadas en dinero'}',
                  style: const TextStyle(fontSize: 12, color: Colors.indigo),
                ),
              ],
              if (type == 'OVERTIME_AUTH' &&
                  (actualStart != null || actualSummary != null)) ...[
                const SizedBox(height: 8),
                const Text(
                  'Control de Ejecución (RR.HH. / Jefatura):',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                if (actualStart != null && actualEnd != null)
                  Text(
                    'Horario real: $actualStart a $actualEnd',
                    style: const TextStyle(fontSize: 12),
                  ),
                if (actualSummary != null && actualSummary.isNotEmpty)
                  Text(
                    'Total realizado: $actualSummary',
                    style: const TextStyle(fontSize: 12),
                  ),
              ],
              const Divider(),
              Text(
                'Estado: ${status == 'APPROVED' ? 'APROBADA' : status == 'REJECTED' ? 'RECHAZADA' : 'PENDIENTE DE REVISIÓN'}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: status == 'APPROVED'
                      ? Colors.green.shade800
                      : status == 'REJECTED'
                      ? Colors.red.shade800
                      : Colors.orange.shade800,
                ),
              ),
              if (status == 'APPROVED') ...[
                if (permitPayType != null && permitPayType.isNotEmpty)
                  Text(
                    'Calificación RR.HH.: ${_payTypeLabel(permitPayType)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                if (recoveryDates != null && recoveryDates.isNotEmpty)
                  Text(
                    'Recuperación: $recoveryDates',
                    style: const TextStyle(fontSize: 12),
                  ),
                if (approvedBy != null)
                  Text(
                    'Autorizado por: $approvedBy',
                    style: const TextStyle(fontSize: 12),
                  ),
              ],
              if (status == 'REJECTED') ...[
                const SizedBox(height: 4),
                Text(
                  'Motivo de rechazo: ${rejectionReason ?? 'Rechazado por Jefatura / RR.HH.'}',
                  style: TextStyle(fontSize: 12, color: Colors.red.shade800),
                ),
              ],
              if (sigWidget != null) ...[
                const SizedBox(height: 12),
                const Text(
                  'Firma del Empleado:',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: sigWidget,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Widget _buildRequestCard(JsonMap item) {
    final status = item['status']?.toString() ?? 'PENDING';
    final type = item['type']?.toString();
    final reason = item['reason']?.toString() ?? '';
    final rejectionReason = item['rejectionReason']?.toString();
    final approvedBy = item['approvedBy']?.toString();
    final permitPayType = item['permitPayType']?.toString();
    final recoveryDates = item['recoveryDates']?.toString();
    final overtimeComp = item['overtimeCompensation']?.toString();

    final startDt = DateTime.tryParse(item['startDate']?.toString() ?? '')?.toLocal();
    final endDt = DateTime.tryParse(item['endDate']?.toString() ?? '')?.toLocal();

    Color badgeColor = Colors.orange.shade800;
    Color badgeBg = Colors.orange.shade50;
    String badgeText = 'PENDIENTE DE APROBACIÓN';
    IconData badgeIcon = Icons.hourglass_top;

    if (status == 'APPROVED') {
      badgeColor = Colors.green.shade800;
      badgeBg = Colors.green.shade50;
      badgeText = 'APROBADA';
      badgeIcon = Icons.check_circle;
    } else if (status == 'REJECTED') {
      badgeColor = Colors.red.shade800;
      badgeBg = Colors.red.shade50;
      badgeText = 'RECHAZADA';
      badgeIcon = Icons.cancel;
    }

    String rangeText = '';
    if (startDt != null && endDt != null) {
      if (type == 'PERSONAL_PERMIT_DAYS') {
        rangeText =
        'Del ${DateFormat('dd/MM/yyyy').format(startDt)} al ${DateFormat('dd/MM/yyyy').format(endDt)}';
      } else {
        rangeText =
        '${DateFormat('dd/MM/yyyy').format(startDt)} • ${DateFormat('HH:mm').format(startDt)} a ${DateFormat('HH:mm').format(endDt)}';
      }
    }

    return Card(
      elevation: 1.5,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: badgeColor.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _formatTypeTitle(type),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: HyperionColors.primaryNavy,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(badgeIcon, size: 14, color: badgeColor),
                      const SizedBox(width: 4),
                      Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: badgeColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (rangeText.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                rangeText,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              reason,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
            ),
            if (type == 'OVERTIME_AUTH' && overtimeComp != null) ...[
              const SizedBox(height: 6),
              Text(
                'Destino: ${overtimeComp == 'COMPENSATED_REST' ? 'Compensadas con descanso' : 'Pagadas en dinero'}',
                style: const TextStyle(fontSize: 12, color: Colors.indigo),
              ),
            ],
            if (status == 'APPROVED') ...[
              const Divider(height: 18),
              if (permitPayType != null && permitPayType.isNotEmpty)
                Text(
                  'Calificación RR.HH.: ${_payTypeLabel(permitPayType)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.green.shade900,
                  ),
                ),
              if (recoveryDates != null && recoveryDates.isNotEmpty)
                Text(
                  'Días/Horas de recuperación: $recoveryDates',
                  style: const TextStyle(fontSize: 12, color: Colors.black87),
                ),
              if (approvedBy != null && approvedBy.isNotEmpty)
                Text(
                  'Autorizado por: $approvedBy',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
            ],
            if (status == 'REJECTED') ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Motivo del rechazo${approvedBy != null ? ' ($approvedBy)' : ''}:',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Colors.red.shade900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      (rejectionReason != null && rejectionReason.isNotEmpty)
                          ? rejectionReason
                          : 'Solicitud rechazada por Jefatura / RR.HH.',
                      style: TextStyle(fontSize: 12, color: Colors.red.shade900),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _showPapeletaDetailDialog(item),
                icon: const Icon(Icons.description_outlined, size: 16),
                label: const Text(
                  'Ver Papeleta Llenada',
                  style: TextStyle(fontSize: 12),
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Papeletas y Permisos'),
        backgroundColor: HyperionColors.primaryNavy,
        foregroundColor: Colors.white,
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: HyperionColors.cyanAccent,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: const [
            Tab(icon: Icon(Icons.edit_document), text: 'Nueva Papeleta'),
            Tab(icon: Icon(Icons.fact_check), text: 'Mis Solicitudes'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildNewRequestTab(),
          _buildMyRequestsTab(),
        ],
      ),
    );
  }
}