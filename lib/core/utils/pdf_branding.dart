import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../constants/app_constants.dart';

/// En-tête commun à tous les rapports PDF : logo + « My LSC by Sogela »,
/// date d'édition à droite et filet bleu.
///
/// Fournit aussi la police Unicode des PDF ([theme]) : Helvetica, la police
/// par défaut du package `pdf`, ne couvre que le latin de base et affiche un
/// carré barré pour « → », « − » ou l'espace fine des milliers (`fr_FR`).
///
/// ```dart
/// final brand = await PdfBranding.load();
/// final pdf = pw.Document(theme: brand.theme);
/// pw.MultiPage(header: brand.header((ctx) => monEnTete), ...)
/// ```
class PdfBranding {
  const PdfBranding._(this.logo, this.generatedAt, this.theme);

  static const logoAsset = 'assets/images/logo.png';
  static const _regularFont = 'assets/fonts/NotoSans-Regular.ttf';
  static const _boldFont = 'assets/fonts/NotoSans-Bold.ttf';

  /// Secours pour les flèches et symboles mathématiques (→, ≥, ≤…).
  static const _symbolsFont = 'assets/fonts/NotoSansMath-Regular.ttf';
  static const _blue = PdfColor.fromInt(0xFF0B3D91);
  static const _accent = PdfColor.fromInt(0xFF1E88E5);

  static pw.MemoryImage? _cachedLogo;
  static pw.ThemeData? _cachedTheme;

  /// Logo de l'app (null si l'asset est illisible : l'en-tête reste valable).
  final pw.MemoryImage? logo;
  final DateTime generatedAt;

  /// Thème des documents (Noto Sans) ; null si les polices sont illisibles.
  final pw.ThemeData? theme;

  /// Charge le logo une seule fois (asset embarqué, fonctionne aussi sur le web).
  static Future<PdfBranding> load() async {
    if (_cachedLogo == null) {
      try {
        final bytes = (await rootBundle.load(logoAsset)).buffer.asUint8List();
        _cachedLogo = pw.MemoryImage(bytes);
      } catch (_) {
        // Pas de logo : nom seul
      }
    }
    if (_cachedTheme == null) {
      try {
        final regular = pw.Font.ttf(await rootBundle.load(_regularFont));
        final bold = pw.Font.ttf(await rootBundle.load(_boldFont));
        final symbols = pw.Font.ttf(await rootBundle.load(_symbolsFont));
        _cachedTheme = pw.ThemeData.withFont(
          base: regular,
          bold: bold,
          italic: regular,
          boldItalic: bold,
          fontFallback: [symbols],
        );
      } catch (_) {
        // Polices indisponibles : police par défaut du package
      }
    }
    return PdfBranding._(_cachedLogo, DateTime.now(), _cachedTheme);
  }

  /// Bandeau entreprise seul (pour les pages simples `pw.Page`).
  pw.Widget bar({double logoSize = 30}) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          children: [
            if (logo != null) ...[
              pw.Image(logo!, width: logoSize, height: logoSize),
              pw.SizedBox(width: 8),
            ],
            pw.RichText(
              text: pw.TextSpan(
                children: [
                  pw.TextSpan(
                    text: AppConstants.appName,
                    style: pw.TextStyle(fontSize: logoSize * 0.5, fontWeight: pw.FontWeight.bold, color: _blue),
                  ),
                  pw.TextSpan(
                    text: ' ${AppConstants.companyBrand}',
                    style: pw.TextStyle(fontSize: logoSize * 0.4, color: PdfColors.blueGrey600),
                  ),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Text(
              DateFormat('dd/MM/yyyy HH:mm').format(generatedAt),
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.blueGrey500),
            ),
          ],
        ),
        pw.SizedBox(height: 5),
        pw.Container(height: 1.5, color: _accent),
        pw.SizedBox(height: 10),
      ],
    );
  }

  /// En-tête de `pw.MultiPage` : bandeau entreprise (répété sur chaque page)
  /// suivi de l'en-tête propre au rapport.
  pw.Widget Function(pw.Context) header([pw.Widget Function(pw.Context)? inner]) {
    return (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [bar(), if (inner != null) inner(ctx)],
        );
  }
}
