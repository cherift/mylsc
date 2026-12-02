import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/i18n/locale_provider.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/date_time_picker.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_share_model.dart';
import '../providers/gps_providers.dart';
import '../widgets/gps_format.dart';
import '../widgets/gps_shares_view.dart';

/// Durées proposées pour un partage (la date peut aussi être choisie).
enum _Validity {
  day(Duration(days: 1)),
  week(Duration(days: 7)),
  month(Duration(days: 30)),
  quarter(Duration(days: 90)),
  custom(null);

  const _Validity(this.duration);

  final Duration? duration;

  String get l10nKey => 'gps.share.validity.$name';
}

/// Création / modification d'un partage du suivi (direction).
/// Renvoie le [GpsShareResult] (lien + mot de passe à la création).
class GpsShareEditorScreen extends ConsumerStatefulWidget {
  const GpsShareEditorScreen({super.key, this.share});

  /// null : nouveau partage.
  final GpsShareModel? share;

  @override
  ConsumerState<GpsShareEditorScreen> createState() => _GpsShareEditorScreenState();
}

class _GpsShareEditorScreenState extends ConsumerState<GpsShareEditorScreen> {
  /// Noms des langues, chacun dans sa propre langue.
  static const _languageNames = {'fr': 'Français', 'en': 'English', 'zh': '中文'};

  static final _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _search = TextEditingController();
  final _recipients = <String>[];
  final _selected = <String>{};
  _Validity _validity = _Validity.week;
  late DateTime _expiresAt;
  bool _generatePassword = true;
  bool _sendEmail = true;
  bool _includePassword = false;
  bool _showPassword = false;

  /// Langue de l'e-mail et de la page partagée (par défaut : celle de l'app).
  String _lang = 'fr';
  bool _saving = false;
  String _query = '';
  String? _emailError;

  bool get _isNew => widget.share == null;

  @override
  void initState() {
    super.initState();
    final share = widget.share;
    if (share != null) {
      _name.text = share.name;
      _recipients.addAll(share.recipients);
      _selected.addAll(share.carIds);
      _validity = _Validity.custom;
      _expiresAt = share.expiresAt;
      _lang = share.lang;
    } else {
      final appLang = ref.read(localeProvider).languageCode;
      _lang = GpsShareModel.languages.contains(appLang) ? appLang : 'fr';
      _expiresAt = _endOfDay(DateTime.now().add(_validity.duration!));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _search.dispose();
    super.dispose();
  }

  static DateTime _endOfDay(DateTime d) => DateTime(d.year, d.month, d.day, 23, 59);

  void _snack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.error : null));
  }

  /// Ajoute une ou plusieurs adresses (séparées par virgule, point-virgule ou espace).
  bool _addEmails() {
    final l10n = AppLocalizations.of(context);
    final parts = _email.text.split(RegExp(r'[\s,;]+')).map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty);
    final invalid = parts.where((e) => !_emailRe.hasMatch(e)).toList();
    if (invalid.isNotEmpty) {
      setState(() => _emailError = '${l10n.translate('gps.share.invalidEmail')} ${invalid.join(', ')}');
      return false;
    }
    setState(() {
      for (final e in parts) {
        if (!_recipients.contains(e)) _recipients.add(e);
      }
      _email.clear();
      _emailError = null;
    });
    return true;
  }

  Future<void> _pickValidity(_Validity v) async {
    if (v != _Validity.custom) {
      setState(() {
        _validity = v;
        _expiresAt = _endOfDay(DateTime.now().add(v.duration!));
      });
      return;
    }
    await _pickExpiry();
  }

  /// Date et heure de fin choisies librement (1 an au plus).
  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final picked = await DateTimePicker.dateTime(
      context,
      initial: _expiresAt.isAfter(now) ? _expiresAt : _endOfDay(now.add(const Duration(days: 7))),
      firstDate: DateUtils.dateOnly(now),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _validity = _Validity.custom;
      _expiresAt = picked;
    });
  }

  /// « dans 7 jour(s) » / « dans 5 h » / expiré.
  String _remaining(AppLocalizations l10n) {
    final left = _expiresAt.difference(DateTime.now());
    if (left.isNegative) return l10n.translate('gps.share.expiryPast');
    if (left.inHours < 24) {
      return l10n.translate('gps.share.remainingHours').replaceAll('{n}', '${left.inHours < 1 ? 1 : left.inHours}');
    }
    return l10n.translate('gps.share.remainingDays').replaceAll('{n}', '${(left.inHours / 24).round()}');
  }

  /// 0 faible, 1 moyen, 2 fort (longueur + variété des caractères).
  static int _strength(String p) {
    if (p.length < 8) return 0;
    final kinds = [
      RegExp('[a-z]'),
      RegExp('[A-Z]'),
      RegExp('[0-9]'),
      RegExp('[^A-Za-z0-9]'),
    ].where((r) => r.hasMatch(p)).length;
    if (p.length >= 12 && kinds >= 3) return 2;
    return kinds >= 2 ? 1 : 0;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    if (_email.text.trim().isNotEmpty && !_addEmails()) return;
    final name = _name.text.trim();
    if (name.length < 2) return _snack(l10n.translate('gps.share.nameRequired'), error: true);
    if (_selected.isEmpty) return _snack(l10n.translate('gps.share.vehiclesRequired'), error: true);
    if (!_expiresAt.isAfter(DateTime.now())) return _snack(l10n.translate('gps.share.expiryPast'), error: true);
    if (_isNew && !_generatePassword && _password.text.length < 8) {
      return _snack(l10n.translate('gps.share.passwordTooShort'), error: true);
    }

    setState(() => _saving = true);
    final repo = ref.read(gpsShareRepositoryProvider);
    try {
      final GpsShareResult result;
      if (_isNew) {
        result = await repo.createShare(
          name: name,
          carIds: _selected.toList(),
          recipients: _recipients,
          expiresAt: _expiresAt,
          password: _generatePassword ? null : _password.text,
          sendEmail: _sendEmail && _recipients.isNotEmpty,
          includePassword: _sendEmail && _includePassword,
          lang: _lang,
        );
      } else {
        result = await repo.updateShare(
          widget.share!.id,
          name: name,
          carIds: _selected.toList(),
          recipients: _recipients,
          expiresAt: _expiresAt,
          lang: _lang,
        );
      }
      if (mounted) Navigator.of(context).pop(result);
    } catch (e) {
      if (mounted) _snack(gpsShareErrorMessage(l10n, e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final devices = [...ref.watch(gpsDevicesProvider).valueOrNull ?? const <GpsDeviceModel>[]]
      ..sort((a, b) => a.displayName.compareTo(b.displayName));

    // Mobile : bouton d'enregistrement fixé en bas ; large écran : dans la barre.
    final wideScreen = MediaQuery.sizeOf(context).width >= AppConstants.tabletBreakpoint;
    final saveButton = FilledButton.icon(
      onPressed: _saving ? null : _save,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: _saving
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(_isNew ? Iconsax.share : Iconsax.tick_circle, size: 18),
      label: Text(l10n.translate(_isNew ? 'gps.share.createAndSend' : 'gps.share.save')),
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.backgroundSecondary,
        title: Text(l10n.translate(_isNew ? 'gps.share.new' : 'gps.share.edit')),
        actions: [
          if (wideScreen) Padding(padding: const EdgeInsets.only(right: 12), child: saveButton),
        ],
      ),
      bottomNavigationBar: wideScreen
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                decoration: const BoxDecoration(
                  color: AppColors.backgroundSecondary,
                  border: Border(top: BorderSide(color: AppColors.surfaceBorder)),
                ),
                child: saveButton,
              ),
            ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= AppConstants.tabletBreakpoint;
          final form = _buildForm(l10n);
          final vehicles = _buildVehicles(l10n, devices, scrollable: wide);
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: ListView(padding: const EdgeInsets.all(20), children: [form]),
                ),
                Container(width: 1, color: AppColors.surfaceBorder),
                Expanded(
                  flex: 4,
                  child: Material(color: AppColors.backgroundSecondary, child: vehicles),
                ),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              form,
              Material(
                color: AppColors.backgroundSecondary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: AppColors.surfaceBorder),
                ),
                child: Padding(padding: const EdgeInsets.all(16), child: vehicles),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Carte de formulaire : pastille d'icône, titre, aide et contenu.
  Widget _card({
    required IconData icon,
    required String title,
    required List<Widget> children,
    String? subtitle,
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: AppColors.backgroundSecondary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.surfaceBorder),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 18, color: AppColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        if (subtitle != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subtitle,
                              style: const TextStyle(color: AppColors.textTertiary, fontSize: 12, height: 1.3),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[const SizedBox(width: 8), trailing],
                ],
              ),
              const SizedBox(height: 14),
              ...children,
            ],
          ),
        ),
      ),
    );
  }

  /// Pastille de compteur (destinataires, véhicules).
  Widget _pill(String text, {Color color = AppColors.primary}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      );

  /// Champ compact et arrondi, cohérent dans tout le formulaire.
  InputDecoration _input({String? hint, IconData? icon, Widget? suffix, String? error, String? helper}) {
    final radius = BorderRadius.circular(12);
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: AppColors.surface,
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 14),
      helperText: helper,
      errorText: error,
      errorMaxLines: 2,
      counterText: '',
      prefixIcon: icon == null ? null : Icon(icon, size: 18),
      suffixIcon: suffix,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder:
          OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.surfaceBorder)),
      focusedBorder:
          OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.primary, width: 1.6)),
      errorBorder: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.error)),
      focusedErrorBorder:
          OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.error, width: 1.6)),
    );
  }

  /// Option on/off présentée comme une tuile arrondie.
  Widget _toggle({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
    Color? accent,
  }) {
    final color = accent ?? AppColors.primary;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SwitchListTile(
        tileColor: value ? color.withValues(alpha: 0.07) : AppColors.surface,
        value: value,
        onChanged: onChanged,
        activeThumbColor: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: value ? color.withValues(alpha: 0.5) : AppColors.surfaceBorder),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        secondary: Icon(icon, size: 20, color: value ? color : AppColors.textTertiary),
        title: Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: AppColors.textTertiary)),
      ),
    );
  }

  Widget _buildForm(AppLocalizations l10n) {
    final strength = _strength(_password.text);
    final strengthColor = [AppColors.error, AppColors.warning, AppColors.success][strength];
    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Nom ─────────────────────────────────────────────
          _card(
            icon: Iconsax.tag,
            title: l10n.translate('gps.share.nameLabel'),
            subtitle: l10n.translate('gps.share.nameSub'),
            children: [
              TextField(
                controller: _name,
                maxLength: 80,
                textCapitalization: TextCapitalization.sentences,
                decoration: _input(hint: l10n.translate('gps.share.nameHint'), icon: Iconsax.edit_2),
              ),
            ],
          ),

          // ── Destinataires ───────────────────────────────────
          _card(
            icon: Iconsax.people,
            title: l10n.translate('gps.share.recipients'),
            subtitle: l10n.translate('gps.share.recipientsHint'),
            trailing: _recipients.isEmpty
                ? null
                : _pill(l10n.translate('gps.share.recipientsCount').replaceAll('{n}', '${_recipients.length}')),
            children: [
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                onSubmitted: (_) => _addEmails(),
                onChanged: (_) {
                  if (_emailError != null) setState(() => _emailError = null);
                },
                decoration: _input(
                  hint: 'nom@entreprise.com',
                  icon: Iconsax.sms,
                  error: _emailError,
                  suffix: Padding(
                    padding: const EdgeInsets.all(6),
                    child: FilledButton.tonalIcon(
                      onPressed: _addEmails,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                      ),
                      icon: const Icon(Iconsax.add, size: 16),
                      label: Text(l10n.translate('gps.share.add')),
                    ),
                  ),
                ),
              ),
              if (_recipients.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final e in _recipients)
                      InputChip(
                        avatar: CircleAvatar(
                          backgroundColor: AppColors.primary.withValues(alpha: 0.25),
                          child: Text(
                            e.characters.first.toUpperCase(),
                            style: const TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                        ),
                        label: Text(e),
                        backgroundColor: AppColors.surface,
                        side: const BorderSide(color: AppColors.surfaceBorder),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        deleteIcon: const Icon(Iconsax.close_circle, size: 16),
                        onDeleted: () => setState(() => _recipients.remove(e)),
                      ),
                  ],
                ),
              ],
            ],
          ),

          // ── Durée d'accès ───────────────────────────────────
          _card(
            icon: Iconsax.timer_1,
            title: l10n.translate('gps.share.validityLabel'),
            subtitle: l10n.translate('gps.share.validitySub'),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final v in _Validity.values)
                    ChoiceChip(
                      showCheckmark: false,
                      avatar: v == _Validity.custom ? const Icon(Iconsax.calendar_edit, size: 16) : null,
                      label: Text(l10n.translate(v.l10nKey)),
                      selected: _validity == v,
                      selectedColor: AppColors.primary.withValues(alpha: 0.2),
                      side: BorderSide(color: _validity == v ? AppColors.primary : AppColors.surfaceBorder),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: _validity == v ? FontWeight.w700 : FontWeight.w500,
                        color: _validity == v ? AppColors.primary : AppColors.textSecondary,
                      ),
                      onSelected: (_) => _pickValidity(v),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Tooltip(
                message: l10n.translate('gps.share.changeExpiry'),
                child: InkWell(
                  onTap: _pickExpiry,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.surfaceBorder),
                    ),
                    child: Row(
                      children: [
                        const Icon(Iconsax.calendar_tick, size: 20, color: AppColors.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${l10n.translate('gps.share.expiresOn')} ${GpsFormat.dateTime(_expiresAt)}',
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _remaining(l10n),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: _expiresAt.isAfter(DateTime.now()) ? AppColors.textTertiary : AppColors.error,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Iconsax.edit_2, size: 16, color: AppColors.textTertiary),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          // ── Langue de l'e-mail et de la page ──────────────
          _card(
            icon: Iconsax.language_square,
            title: l10n.translate('gps.share.language'),
            subtitle: l10n.translate('gps.share.languageSub'),
            children: [
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    selectedBackgroundColor: AppColors.primary.withValues(alpha: 0.2),
                    selectedForegroundColor: AppColors.primary,
                    side: const BorderSide(color: AppColors.surfaceBorder),
                  ),
                  segments: [
                    for (final code in GpsShareModel.languages)
                      ButtonSegment(value: code, label: Text(_languageNames[code]!)),
                  ],
                  selected: {_lang},
                  onSelectionChanged: (v) => setState(() => _lang = v.first),
                ),
              ),
            ],
          ),

          // ── Accès (création) ou rappel (modification) ──────
          if (_isNew)
            _card(
              icon: Iconsax.lock_1,
              title: l10n.translate('gps.share.access'),
              subtitle: l10n.translate('gps.share.accessSub'),
              children: [
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      selectedBackgroundColor: AppColors.primary.withValues(alpha: 0.2),
                      selectedForegroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.surfaceBorder),
                    ),
                    segments: [
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Iconsax.magicpen, size: 16),
                        label: Text(l10n.translate('gps.share.passwordGenerate')),
                      ),
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Iconsax.key, size: 16),
                        label: Text(l10n.translate('gps.share.passwordChoose')),
                      ),
                    ],
                    selected: {_generatePassword},
                    onSelectionChanged: (v) => setState(() => _generatePassword = v.first),
                  ),
                ),
                const SizedBox(height: 10),
                if (_generatePassword)
                  Row(
                    children: [
                      const Icon(Iconsax.shield_tick, size: 16, color: AppColors.success),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.translate('gps.share.generatePasswordHint'),
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  )
                else ...[
                  TextField(
                    controller: _password,
                    obscureText: !_showPassword,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => setState(() {}),
                    decoration: _input(
                      hint: l10n.translate('gps.share.password'),
                      icon: Iconsax.lock,
                      helper: l10n.translate('gps.share.passwordHint'),
                      suffix: IconButton(
                        tooltip: l10n.translate(_showPassword ? 'gps.share.hidePassword' : 'gps.share.showPassword'),
                        icon: Icon(_showPassword ? Iconsax.eye_slash : Iconsax.eye, size: 18),
                        onPressed: () => setState(() => _showPassword = !_showPassword),
                      ),
                    ),
                  ),
                  if (_password.text.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: (strength + 1) / 3,
                              minHeight: 5,
                              color: strengthColor,
                              backgroundColor: AppColors.surfaceBorder,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          l10n.translate('gps.share.strength.${['weak', 'medium', 'strong'][strength]}'),
                          style: TextStyle(fontSize: 12, color: strengthColor, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ],
                ],
                const SizedBox(height: 6),
                _toggle(
                  icon: Iconsax.send_2,
                  title: l10n.translate('gps.share.sendEmail'),
                  subtitle: l10n.translate(
                    _recipients.isEmpty ? 'gps.share.sendEmailNoRecipient' : 'gps.share.sendEmailHint',
                  ),
                  value: _sendEmail,
                  onChanged: (v) => setState(() => _sendEmail = v),
                ),
                if (_sendEmail)
                  _toggle(
                    icon: Iconsax.warning_2,
                    accent: AppColors.warning,
                    title: l10n.translate('gps.share.includePassword'),
                    subtitle: l10n.translate('gps.share.includePasswordHint'),
                    value: _includePassword,
                    onChanged: (v) => setState(() => _includePassword = v),
                  ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.info.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.info.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Iconsax.info_circle, size: 18, color: AppColors.info),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.translate('gps.share.editHint'),
                      style: const TextStyle(fontSize: 12.5, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVehicles(AppLocalizations l10n, List<GpsDeviceModel> devices, {required bool scrollable}) {
    final q = _query.trim().toLowerCase();
    final filtered =
        devices.where((d) => q.isEmpty || d.searchText.contains(q) || d.displayName.toLowerCase().contains(q)).toList();
    final allFilteredSelected = filtered.isNotEmpty && filtered.every((d) => _selected.contains(d.carId));

    final header = Padding(
      padding: EdgeInsets.fromLTRB(scrollable ? 16 : 0, scrollable ? 16 : 0, scrollable ? 16 : 0, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Iconsax.truck, size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.translate('gps.share.vehicles'),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    Text(
                      l10n.translate('gps.share.vehiclesHint'),
                      style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              _pill(
                l10n.translate('gps.share.selectedCount').replaceAll('{n}', '${_selected.length}'),
                color: _selected.isEmpty ? AppColors.textTertiary : AppColors.primary,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  style: const TextStyle(fontSize: 13.5),
                  decoration: _input(
                    hint: l10n.translate('gps.searchHint'),
                    icon: Iconsax.search_normal,
                    suffix: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Iconsax.close_circle, size: 16),
                            onPressed: () => setState(() {
                              _search.clear();
                              _query = '';
                            }),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: filtered.isEmpty
                    ? null
                    : () => setState(() {
                          if (allFilteredSelected) {
                            _selected.removeAll(filtered.map((d) => d.carId));
                          } else {
                            _selected.addAll(filtered.map((d) => d.carId));
                          }
                        }),
                icon: Icon(allFilteredSelected ? Iconsax.minus_square : Iconsax.tick_square, size: 16),
                label: Text(l10n.translate(allFilteredSelected ? 'gps.share.unselectAll' : 'gps.share.selectAll')),
              ),
            ],
          ),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  l10n.translate('gps.share.noVehicleFound'),
                  style: const TextStyle(color: AppColors.textTertiary, fontSize: 13),
                ),
              ),
            ),
        ],
      ),
    );

    Widget tile(GpsDeviceModel d) {
      final selected = _selected.contains(d.carId);
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: scrollable ? 12 : 0, vertical: 2),
        child: CheckboxListTile(
          dense: true,
          value: selected,
          controlAffinity: ListTileControlAffinity.trailing,
          tileColor: selected ? AppColors.primary.withValues(alpha: 0.08) : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          onChanged: (v) => setState(() => (v ?? false) ? _selected.add(d.carId) : _selected.remove(d.carId)),
          secondary: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: d.status.color.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(d.status.icon, color: d.status.color, size: 16),
          ),
          title: Text(
            d.displayName,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
          ),
          subtitle: Text(
            [if (d.groupName != null) d.groupName!, l10n.translate(d.status.l10nKey)].join(' · '),
            style: const TextStyle(fontSize: 11.5, color: AppColors.textTertiary),
          ),
        ),
      );
    }

    final list = Material(color: Colors.transparent, child: Column(children: [for (final d in filtered) tile(d)]));
    if (!scrollable) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, list]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: Material(
            color: Colors.transparent,
            child: ListView.builder(
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: filtered.length,
              itemBuilder: (_, i) => tile(filtered[i]),
            ),
          ),
        ),
      ],
    );
  }
}
