import 'dart:io';

import 'package:fleet_manager/core/utils/pdf_branding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('en-tête PDF : logo chargé et document généré', () async {
    final brand = await PdfBranding.load();
    expect(brand.logo, isNotNull);

    expect(brand.theme, isNotNull);
    // Caractères absents d'Helvetica (carrés barrés avant la police Unicode).
    final sample = '${NumberFormat('#,##0.0', 'fr_FR').format(1234567.8)} L · 01/12 → 02/12 · −12 · ≥ 80 km/h · 25 °C · « Rapport » — Total';
    final doc = pw.Document(theme: brand.theme)
      ..addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          header: brand.header((_) => pw.Text('Rapport GPS', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold))),
          build: (_) => [
            pw.Text(sample, style: const pw.TextStyle(fontSize: 14)),
            pw.Text(sample, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          ],
        ),
      );
    final bytes = await doc.save();
    expect(bytes.length, greaterThan(1000));

    final out = Platform.environment['PDF_BRANDING_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });
}
