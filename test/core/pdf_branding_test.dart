import 'dart:io';

import 'package:fleet_manager/core/utils/pdf_branding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('en-tête PDF : logo chargé et document généré', () async {
    final brand = await PdfBranding.load();
    expect(brand.logo, isNotNull);

    final doc = pw.Document()
      ..addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          header: brand.header((_) => pw.Text('Rapport GPS', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold))),
          build: (_) => [for (var i = 0; i < 60; i++) pw.Text('Ligne $i')],
        ),
      );
    final bytes = await doc.save();
    expect(bytes.length, greaterThan(1000));

    final out = Platform.environment['PDF_BRANDING_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });
}
