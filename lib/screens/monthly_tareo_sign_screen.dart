// lib/screens/monthly_tareo_sign_screen.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:open_filex/open_filex.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:signature/signature.dart';
import '../config/api_config.dart';
import '../services/user_profile_service.dart';
import '../widgets/dnie_sign_bottom_sheet.dart';

class MonthlyTareoSignScreen extends StatefulWidget {
  final String userId;
  final int year;
  final int month;

  const MonthlyTareoSignScreen({
    super.key,
    required this.userId,
    required this.year,
    required this.month,
  });

  @override
  State<MonthlyTareoSignScreen> createState() => _MonthlyTareoSignScreenState();
}

class _MonthlyTareoSignScreenState extends State<MonthlyTareoSignScreen> {
  final _storage = const FlutterSecureStorage();
  final SignatureController _closingSigController = SignatureController(
    penStrokeWidth: 3,
    penColor: Colors.black,
    exportBackgroundColor: Colors.white,
  );

  JsonMap? _tareoData;
  String? _lastSignedPdfPath;
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _loadTareo();
  }

  Future<void> _loadTareo() async {
    setState(() => _loading = true);
    try {
      final res = await UserProfileService.getMonthlyTareo(
        userId: widget.userId,
        year: widget.year,
        month: widget.month,
      );
      if (mounted) setState(() => _tareoData = res);
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), Colors.red.shade700);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Guarda los bytes del PDF firmado en disco temporal y lo abre con el visor PDF del teléfono
  Future<void> _saveAndOpenSignedPdf(Uint8List signedPdfBytes) async {
    final tempDir = Directory.systemTemp;
    final monthStr = widget.month.toString().padLeft(2, '0');
    final fileName = 'Tareo_SUNAFIL_${widget.year}_${monthStr}_FIRMADO.pdf';
    final signedFile = File('${tempDir.path}/$fileName');
    await signedFile.writeAsBytes(signedPdfBytes, flush: true);

    if (mounted) {
      setState(() => _lastSignedPdfPath = signedFile.path);
    }

    final result = await OpenFilex.open(signedFile.path);
    if (result.type != ResultType.done && mounted) {
      _showSnack(
        'PDF guardado en ${signedFile.path}. Instala un visor PDF (ej. Adobe Acrobat) para abrirlo.',
        Colors.orange.shade800,
      );
    }
  }

  /// Abre el PDF firmado ya guardado o lo reconstruye desde signedPdfBase64 si vino del servidor
  Future<void> _viewExistingSignedPdf() async {
    try {
      if (_lastSignedPdfPath != null && await File(_lastSignedPdfPath!).exists()) {
        await OpenFilex.open(_lastSignedPdfPath!);
        return;
      }

      final serverSignedB64 =
          (_tareoData?['closingSignOff']?['signedPdfBase64'] ?? _tareoData?['signedPdfBase64'])
              ?.toString()
              .trim() ??
              '';

      if (serverSignedB64.isNotEmpty) {
        await _saveAndOpenSignedPdf(base64Decode(serverSignedB64));
      } else {
        _showSnack(
          'El PDF firmado de esta sesión se muestra al completar la firma NFC.',
          Colors.indigo.shade700,
        );
      }
    } catch (e) {
      _showSnack('No se pudo abrir el PDF firmado: $e', Colors.red.shade700);
    }
  }

  /// Genera en memoria el PDF base del Tareo SUNAFIL si el backend solo devolvió JSON
  Future<String> _resolveOrBuildPdfBase64() async {
    final existing = _tareoData?['pdfBase64']?.toString().trim() ?? '';
    if (existing.isNotEmpty) return existing;

    final header = (_tareoData?['header'] as Map?)?.cast<String, dynamic>() ?? {};
    final rows = (_tareoData?['rows'] as List?) ?? [];

    final title = header['title']?.toString() ??
        'REGISTRO DE ASISTENCIA - ${widget.month.toString().padLeft(2, '0')}/${widget.year}';
    final employeeName = header['employeeName']?.toString() ?? 'TRABAJADOR';
    final dni = header['dni']?.toString() ?? '';
    final companyName = header['companyName']?.toString() ?? 'CONTROL DE ASISTENCIA SUNAFIL';
    final ruc = header['ruc']?.toString() ?? '';

    final doc = pw.Document(
      version: PdfVersion.pdf_1_4,
      compress: false,
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (pw.Context ctx) => [
          pw.Text(
            companyName,
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          if (ruc.isNotEmpty)
            pw.Text('RUC: $ruc', style: const pw.TextStyle(fontSize: 10)),
          pw.SizedBox(height: 6),
          pw.Text(
            title,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            'Trabajador: $employeeName   |   DNI: $dni',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
            headers: const [
              'Fecha',
              'Día',
              'Ingreso',
              'Ini. Refrig.',
              'Fin Refrig.',
              'Salida',
              'Observaciones',
            ],
            data: rows.map((item) {
              final r = (item as Map).cast<String, dynamic>();
              final isRest = r['isSunday'] == true || r['isHoliday'] == true;
              return [
                r['dateFormatted']?.toString() ?? '',
                r['dayName']?.toString() ?? '',
                isRest ? '-' : (r['checkIn']?.toString() ?? '-'),
                isRest ? '-' : (r['lunchStart']?.toString() ?? '-'),
                isRest ? '-' : (r['lunchEnd']?.toString() ?? '-'),
                isRest ? '-' : (r['checkOut']?.toString() ?? '-'),
                r['observations']?.toString() ?? '',
              ];
            }).toList(),
          ),
          pw.SizedBox(height: 18),
          pw.Text(
            'Documento generado para Firma Digital Criptográfica PAdES con DNIe 3.0 conforme a la Ley N° 27269.',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
          ),
        ],
      ),
    );

    final Uint8List pdfBytes = await doc.save();
    return base64Encode(pdfBytes);
  }

  /// Abre el flujo de Firma Digital Criptográfica con DNIe 3.0 por NFC
  Future<void> _openDnieNfcSignModal() async {
    setState(() => _submitting = true);
    try {
      final token = await _storage.read(key: 'auth_token') ?? '';
      final hostBase = ApiConfig.baseUrl.replaceAll(RegExp(r'/api/v1/?$'), '');

      final tareoId = _tareoData?['id']?.toString() ??
          '${widget.userId}_${widget.year}_${widget.month.toString().padLeft(2, '0')}';
      final rawPdfBase64 = await _resolveOrBuildPdfBase64();

      if (!mounted) return;

      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (_) => DnieSignBottomSheet(
          tareoId: tareoId,
          jwtToken: token,
          pdfBase64: rawPdfBase64,
          nextJsBaseUrl: hostBase,
          onSignedSuccess: (Uint8List signedPdfBytes) async {
            _showSnack(
              'Tareo firmado digitalmente con DNIe 3.0 (Validez Legal Ley N° 27269).',
              Colors.teal.shade700,
            );
            await _saveAndOpenSignedPdf(signedPdfBytes);
            await _loadTareo();
          },
        ),
      );
    } catch (e) {
      _showSnack('Error preparando PDF del tareo: $e', Colors.red.shade700);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submitNewSignature() async {
    if (_closingSigController.isEmpty) {
      _showSnack('Por favor realice su firma nuevamente en el recuadro.', Colors.orange);
      return;
    }

    setState(() => _submitting = true);
    try {
      final Uint8List? bytes = await _closingSigController.toPngBytes();
      if (bytes == null) return;
      final base64Sig = base64Encode(bytes);

      final res = await UserProfileService.signMonthlyClosing(
        userId: widget.userId,
        year: widget.year,
        month: widget.month,
        closingSignatureBase64: base64Sig,
      );

      _closingSigController.clear();
      _showSnack(res['message'] ?? 'Tareo SUNAFIL firmado con éxito.', Colors.green.shade700);
      await _loadTareo();
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), Colors.red.shade700);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _showSnack(String msg, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: color),
    );
  }

  @override
  void dispose() {
    _closingSigController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final header = _tareoData?['header'] as JsonMap?;
    final rows = (_tareoData?['rows'] as List?) ?? [];
    final closingSig = _tareoData?['closingSignOff']?['closingSignature'] as String?;
    final isDnieSigned = _tareoData?['closingSignOff']?['dnieSigned'] == true;
    final hasSignedPdfAvailable = _lastSignedPdfPath != null ||
        ((_tareoData?['closingSignOff']?['signedPdfBase64'] ?? _tareoData?['signedPdfBase64'])
            ?.toString()
            .isNotEmpty ??
            false);

    return Scaffold(
      appBar: AppBar(
        title: Text('Tareo SUNAFIL - ${widget.month.toString().padLeft(2, '0')}/${widget.year}'),
        backgroundColor: Colors.indigo.shade800,
        foregroundColor: Colors.white,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
        children: [
          if (header != null)
            Container(
              width: double.infinity,
              color: Colors.indigo.shade50,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    header['title'] ?? 'REGISTRO DE ASISTENCIA',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${header['employeeName']} • DNI: ${header['dni']}',
                    style: const TextStyle(fontSize: 12, color: Colors.black87),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(10),
              itemCount: rows.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, index) {
                final r = rows[index] as JsonMap;
                final isRest = r['isSunday'] == true || r['isHoliday'] == true;
                return Container(
                  color: isRest ? Colors.grey.shade200 : Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          '${r['dateFormatted']}\n${r['dayName']}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: isRest ? FontWeight.bold : FontWeight.w500,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 4,
                        child: Text(
                          isRest
                              ? '-'
                              : 'Ing: ${r['checkIn']} | Sal: ${r['checkOut']}\nRef: ${r['lunchStart']} - ${r['lunchEnd']}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Text(
                          r['observations'] ?? '',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: isRest ? FontWeight.bold : FontWeight.w600,
                            color: isRest ? Colors.indigo.shade800 : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              border: Border(top: BorderSide(color: Colors.grey.shade300)),
            ),
            child: (closingSig != null && closingSig.isNotEmpty) || isDnieSigned || hasSignedPdfAvailable
                ? Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      (isDnieSigned || hasSignedPdfAvailable) ? Icons.nfc : Icons.verified,
                      color: Colors.teal,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      (isDnieSigned || hasSignedPdfAvailable)
                          ? 'Tareo Firmado Digitalmente con DNIe 3.0'
                          : 'Tareo Mensual Firmado y Conformado',
                      style: const TextStyle(
                        color: Colors.teal,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                if (hasSignedPdfAvailable) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _viewExistingSignedPdf,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.teal.shade800,
                        side: BorderSide(color: Colors.teal.shade700),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: const Icon(Icons.picture_as_pdf),
                      label: const Text(
                        'Abrir / Verificar PDF Firmado',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
                if (closingSig != null && closingSig.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(6),
                    color: Colors.white,
                    child: Image.memory(base64Decode(closingSig), height: 60),
                  ),
                ],
              ],
            )
                : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ElevatedButton.icon(
                  onPressed: _submitting ? null : _openDnieNfcSignModal,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal.shade700,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.nfc),
                  label: const Text(
                    'Firmar Digitalmente con DNIe 3.0 (NFC)',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 10),
                const Row(
                  children: [
                    Expanded(child: Divider()),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'O firma manuscrita',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                    ),
                    Expanded(child: Divider()),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.indigo.shade400),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Signature(
                    controller: _closingSigController,
                    height: 95,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => _closingSigController.clear(),
                      child: const Text('Limpiar'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: _submitting ? null : _submitNewSignature,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.indigo.shade800,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.draw, size: 18),
                      label: Text(_submitting ? 'Firmando...' : 'Confirmar Manuscrita'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}