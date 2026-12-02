import 'dart:io';

import '../../../../core/utils/pdf_branding.dart';
import 'package:excel/excel.dart' as xl;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../../../core/utils/file_download.dart';
import '../../../../core/utils/pdf_utils.dart';

/// Tableau à exporter : titre, filtres appliqués (en-tête, T.23), colonnes, lignes
/// et ligne de total facultative.
class GpsStatsTable {
  const GpsStatsTable({
    required this.title,
    required this.filters,
    required this.headers,
    required this.rows,
    required this.fileBase,
    this.total,
    this.note,
  });

  final String title;
  final List<(String, String)> filters;
  final List<String> headers;
  final List<List<String>> rows;
  final List<String>? total;
  final String? note;

  /// Nom de fichier sans extension.
  final String fileBase;
}

/// Exports CSV / Excel / PDF des statistiques GPS (même présentation que les
/// rapports carburant).
class GpsStatsExport {
  GpsStatsExport._();

  static String _stamp() => DateFormat('yyyyMMdd_HHmm').format(DateTime.now());

  static Future<void> csv(GpsStatsTable t) async {
    String q(String v) => '"${v.replaceAll('"', '""')}"';
    final buffer = StringBuffer();
    for (final (label, value) in t.filters) {
      buffer.writeln('${q(label)};${q(value)}');
    }
    buffer
      ..writeln()
      ..writeln(t.headers.map(q).join(';'));
    for (final r in t.rows) {
      buffer.writeln(r.map(q).join(';'));
    }
    if (t.total != null) buffer.writeln(t.total!.map(q).join(';'));
    // BOM : accents corrects à l'ouverture dans Excel.
    await _save('﻿$buffer', null, '${t.fileBase}_${_stamp()}.csv', t.title);
  }

  static Future<void> excel(GpsStatsTable t) async {
    final book = xl.Excel.createExcel();
    const sheetName = 'Statistiques';
    book.rename('Sheet1', sheetName);
    final sheet = book[sheetName];

    final infoStyle = xl.CellStyle(bold: true, backgroundColorHex: xl.ExcelColor.fromHexString('#EFF6FF'));
    final headerStyle = xl.CellStyle(
      bold: true,
      backgroundColorHex: xl.ExcelColor.fromHexString('#1E40AF'),
      fontColorHex: xl.ExcelColor.fromHexString('#FFFFFF'),
    );
    final totalStyle = xl.CellStyle(bold: true, backgroundColorHex: xl.ExcelColor.fromHexString('#E5E7EB'));

    void styleRow(xl.CellStyle style, int columns) {
      final row = sheet.maxRows - 1;
      for (var c = 0; c < columns; c++) {
        sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: row)).cellStyle = style;
      }
    }

    sheet.appendRow([xl.TextCellValue(t.title)]);
    styleRow(infoStyle, 1);
    for (final (label, value) in t.filters) {
      sheet.appendRow([xl.TextCellValue(label), xl.TextCellValue(value)]);
      styleRow(infoStyle, 2);
    }
    sheet
      ..appendRow([xl.TextCellValue('')])
      ..appendRow(t.headers.map(xl.TextCellValue.new).toList());
    styleRow(headerStyle, t.headers.length);

    xl.CellValue cell(String v) {
      final n = double.tryParse(v);
      return n == null ? xl.TextCellValue(v) : xl.DoubleCellValue(n);
    }

    for (final r in t.rows) {
      sheet.appendRow(r.map(cell).toList());
    }
    if (t.total != null) {
      sheet.appendRow(t.total!.map(cell).toList());
      styleRow(totalStyle, t.headers.length);
    }
    for (var c = 0; c < t.headers.length; c++) {
      sheet.setColumnWidth(c, c == 1 ? 28 : 16);
    }

    final bytes = book.encode();
    if (bytes == null) return;
    await _save(null, bytes, '${t.fileBase}_${_stamp()}.xlsx', t.title);
  }

  static Future<void> pdf(GpsStatsTable t) async {
    final brand = await PdfBranding.load();
    final doc = pw.Document(theme: brand.theme);
    const small = pw.TextStyle(fontSize: 9, color: PdfColors.grey700);

    pw.Widget cell(String v, {bool bold = false, PdfColor? color}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: pw.Text(v, style: pw.TextStyle(fontSize: 8, fontWeight: bold ? pw.FontWeight.bold : null, color: color)),
        );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        header: brand.header((_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(t.title, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            for (final (label, value) in t.filters) pw.Text('$label : $value', style: small),
            pw.SizedBox(height: 10),
          ],
        )),
        build: (_) => [
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey300),
            columnWidths: {
              for (var i = 0; i < t.headers.length; i++)
                i: i == 1 ? const pw.FlexColumnWidth(3) : (i == 0 ? const pw.FixedColumnWidth(30) : const pw.FlexColumnWidth(1.4)),
            },
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF1E40AF)),
                children: [for (final h in t.headers) cell(h, bold: true, color: PdfColors.white)],
              ),
              for (var i = 0; i < t.rows.length; i++)
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: i.isEven ? PdfColors.grey50 : PdfColors.white),
                  children: [for (final v in t.rows[i]) cell(v)],
                ),
              if (t.total != null)
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: PdfColors.grey200),
                  children: [for (final v in t.total!) cell(v, bold: true)],
                ),
            ],
          ),
          if (t.note != null) ...[pw.SizedBox(height: 8), pw.Text(t.note!, style: small)],
          pw.SizedBox(height: 8),
          pw.Text('Généré le ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}', style: small),
        ],
      ),
    );

    await printOrSharePdf(await doc.save(), filename: '${t.fileBase}_${_stamp()}.pdf');
  }

  static Future<void> _save(String? text, List<int>? bytes, String filename, String title) async {
    if (kIsWeb) {
      if (text != null) {
        downloadFileWeb(text, filename);
      } else {
        downloadFileBytesWeb(bytes!, filename);
      }
      return;
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$filename');
    if (text != null) {
      await file.writeAsString(text);
    } else {
      await file.writeAsBytes(bytes!);
    }
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], title: title));
  }
}
