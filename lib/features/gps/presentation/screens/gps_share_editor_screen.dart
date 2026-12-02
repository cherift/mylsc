import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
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
    } else {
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
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      initialDate: _expiresAt.isAfter(now) ? _expiresAt : now.add(const Duration(days: 7)),
    );
    if (picked == null) return;
    setState(() {
      _validity = _Validity.custom;
      _expiresAt = _endOfDay(picked);
    });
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
        );
      } else {
        result = await repo.updateShare(
          widget.share!.id,
          name: name,
          carIds: _selected.toList(),
          recipients: _recipients,
          expiresAt: _expiresAt,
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

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.backgroundSecondary,
        title: Text(l10n.translate(_isNew ? 'gps.share.new' : 'gps.share.edit')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(_isNew ? Iconsax.share : Iconsax.tick_circle, size: 18),
              label: Text(l10n.translate(_isNew ? 'gps.share.createAndSend' : 'gps.share.save')),
            ),
          ),
        ],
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
                Expanded(flex: 4, child: vehicles),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [form, const SizedBox(height: 18), vehicles],
          );
        },
      ),
    );
  }

  Widget _section(String title, List<Widget> children, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(hint, style: const TextStyle(color: AppColors.textTertiary, fontSize: 12)),
              ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      );

  Widget _buildForm(AppLocalizations l10n) {
    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _section(l10n.translate('gps.share.nameLabel'), [
            TextField(
              controller: _name,
              maxLength: 80,
              decoration: InputDecoration(hintText: l10n.translate('gps.share.nameHint')),
            ),
          ]),
          _section(
            l10n.translate('gps.share.recipients'),
            hint: l10n.translate('gps.share.recipientsHint'),
            [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      onSubmitted: (_) => _addEmails(),
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: const Icon(Iconsax.sms, size: 18),
                        hintText: 'nom@entreprise.com',
                        errorText: _emailError,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _addEmails, child: Text(l10n.translate('gps.share.add'))),
                ],
              ),
              if (_recipients.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final e in _recipients)
                      InputChip(
                        label: Text(e),
                        onDeleted: () => setState(() => _recipients.remove(e)),
                      ),
                  ],
                ),
              ],
            ],
          ),
          _section(l10n.translate('gps.share.validityLabel'), [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in _Validity.values)
                  ChoiceChip(
                    label: Text(l10n.translate(v.l10nKey)),
                    selected: _validity == v,
                    onSelected: (_) => _pickValidity(v),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${l10n.translate('gps.share.expiresOn')} ${GpsFormat.dateTime(_expiresAt)}',
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
            ),
          ]),
          if (_isNew)
            _section(l10n.translate('gps.share.access'), [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _generatePassword,
                onChanged: (v) => setState(() => _generatePassword = v),
                title: Text(l10n.translate('gps.share.generatePassword')),
                subtitle: Text(
                  l10n.translate('gps.share.generatePasswordHint'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              if (!_generatePassword)
                TextField(
                  controller: _password,
                  decoration: InputDecoration(
                    labelText: l10n.translate('gps.share.password'),
                    helperText: l10n.translate('gps.share.passwordHint'),
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _sendEmail,
                onChanged: (v) => setState(() => _sendEmail = v),
                title: Text(l10n.translate('gps.share.sendEmail')),
                subtitle: Text(
                  l10n.translate(_recipients.isEmpty ? 'gps.share.sendEmailNoRecipient' : 'gps.share.sendEmailHint'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              if (_sendEmail)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _includePassword,
                  onChanged: (v) => setState(() => _includePassword = v),
                  title: Text(l10n.translate('gps.share.includePassword')),
                  subtitle: Text(
                    l10n.translate('gps.share.includePasswordHint'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ])
          else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.info.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                l10n.translate('gps.share.editHint'),
                style: const TextStyle(fontSize: 12.5, height: 1.35),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVehicles(AppLocalizations l10n, List<GpsDeviceModel> devices, {required bool scrollable}) {
    final q = _query.trim().toLowerCase();
    final filtered = devices.where((d) => q.isEmpty || d.searchText.contains(q) || d.displayName.toLowerCase().contains(q)).toList();
    final allFilteredSelected = filtered.isNotEmpty && filtered.every((d) => _selected.contains(d.carId));

    final header = Padding(
      padding: EdgeInsets.fromLTRB(scrollable ? 16 : 0, scrollable ? 16 : 0, scrollable ? 16 : 0, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${l10n.translate('gps.share.vehicles')} (${_selected.length})',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              TextButton(
                onPressed: filtered.isEmpty
                    ? null
                    : () => setState(() {
                          if (allFilteredSelected) {
                            _selected.removeAll(filtered.map((d) => d.carId));
                          } else {
                            _selected.addAll(filtered.map((d) => d.carId));
                          }
                        }),
                child: Text(l10n.translate(allFilteredSelected ? 'gps.share.unselectAll' : 'gps.share.selectAll')),
              ),
            ],
          ),
          Text(l10n.translate('gps.share.vehiclesHint'), style: const TextStyle(color: AppColors.textTertiary, fontSize: 12)),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v),
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Iconsax.search_normal, size: 18),
              hintText: l10n.translate('gps.searchHint'),
            ),
          ),
        ],
      ),
    );

    Widget tile(GpsDeviceModel d) => CheckboxListTile(
          dense: true,
          value: _selected.contains(d.carId),
          onChanged: (v) => setState(() => (v ?? false) ? _selected.add(d.carId) : _selected.remove(d.carId)),
          secondary: Icon(d.status.icon, color: d.status.color, size: 20),
          title: Text(d.displayName, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            [if (d.groupName != null) d.groupName!, l10n.translate(d.status.l10nKey)].join(' · '),
            style: const TextStyle(fontSize: 11.5, color: AppColors.textTertiary),
          ),
        );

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
