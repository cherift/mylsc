import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../domain/models/gps_share_model.dart';
import '../providers/gps_providers.dart';
import '../screens/gps_share_editor_screen.dart';
import 'gps_format.dart';

/// Lien public d'un partage (même forme que `shareUrl` côté Cloud Functions).
String gpsShareLink(String shareId, {String? lang}) {
  final base = Uri.base;
  final origin = base.hasScheme && base.scheme.startsWith('http')
      ? '${base.scheme}://${base.authority}'
      : 'https://soguifleet-manager.web.app';
  return '$origin/?suivi=$shareId${lang == null ? '' : '&lang=$lang'}';
}

/// Message d'erreur lisible d'un appel au callable `manageGpsShare`.
String gpsShareErrorMessage(AppLocalizations l10n, Object error) {
  if (error is FirebaseFunctionsException) return error.message ?? error.code;
  return '${l10n.translate('gps.share.error')} $error';
}

/// Onglet « Partages » (G.9, direction) : accès au suivi en direct de véhicules
/// choisis, pour une équipe externe, par lien et mot de passe.
class GpsSharesView extends ConsumerWidget {
  const GpsSharesView({super.key});

  Future<void> _create(BuildContext context) async {
    final result = await Navigator.of(context).push<GpsShareResult>(
      MaterialPageRoute(builder: (_) => const GpsShareEditorScreen()),
    );
    if (result != null && context.mounted) {
      await showGpsShareResultDialog(context, result, titleKey: 'gps.share.createdTitle');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final sharesAsync = ref.watch(gpsSharesProvider);

    return sharesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('${l10n.translate('gps.loadError')}\n$e', textAlign: TextAlign.center)),
      data: (shares) {
        final active = shares.where((s) => s.isUsable).toList();
        final others = shares.where((s) => !s.isUsable).toList();
        return LayoutBuilder(
          builder: (context, constraints) {
            final pad = constraints.maxWidth >= 600 ? 20.0 : 12.0;
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(pad, pad, pad, 32),
                  children: [
                    _Header(onCreate: () => _create(context)),
                    const SizedBox(height: 16),
                    if (shares.isEmpty)
                      _Empty(onCreate: () => _create(context))
                    else ...[
                      for (final s in active) GpsShareCard(share: s),
                      if (others.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
                          child: Text(
                            l10n.translate('gps.share.inactiveSection'),
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        for (final s in others) GpsShareCard(share: s),
                      ],
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.translate('gps.share.title'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.translate('gps.share.subtitle'),
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.35),
        ),
      ],
    );
    final button = FilledButton.icon(
      onPressed: onCreate,
      icon: const Icon(Iconsax.add, size: 18),
      label: Text(l10n.translate('gps.share.new')),
    );
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [text, const SizedBox(height: 12), button],
      );
    }
    return Row(
      children: [Expanded(child: text), const SizedBox(width: 16), button],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        children: [
          const Icon(Iconsax.share, size: 36, color: AppColors.textTertiary),
          const SizedBox(height: 12),
          Text(
            l10n.translate('gps.share.empty'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: onCreate,
            icon: const Icon(Iconsax.add, size: 18),
            label: Text(l10n.translate('gps.share.new')),
          ),
        ],
      ),
    );
  }
}

/// Carte d'un partage : état, véhicules, destinataires, consultations et actions.
class GpsShareCard extends ConsumerStatefulWidget {
  const GpsShareCard({required this.share, super.key});

  final GpsShareModel share;

  @override
  ConsumerState<GpsShareCard> createState() => _GpsShareCardState();
}

class _GpsShareCardState extends ConsumerState<GpsShareCard> {
  bool _busy = false;

  GpsShareModel get _share => widget.share;

  void _snack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? AppColors.error : null));
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) _snack(gpsShareErrorMessage(AppLocalizations.of(context), e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyLink() async {
    final l10n = AppLocalizations.of(context);
    await Clipboard.setData(ClipboardData(text: gpsShareLink(_share.id, lang: _share.lang)));
    if (mounted) _snack(l10n.translate('gps.share.linkCopied'));
  }

  Future<void> _resend() async {
    final l10n = AppLocalizations.of(context);
    if (_share.recipients.isEmpty) {
      _snack(l10n.translate('gps.share.noRecipients'), error: true);
      return;
    }
    await _run(() async {
      final r = await ref.read(gpsShareRepositoryProvider).resendShare(_share.id);
      if (!mounted) return;
      _snack(
        r.emailErrors.isEmpty
            ? l10n.translate('gps.share.emailSent').replaceAll('{n}', '${r.emailed}')
            : '${l10n.translate('gps.share.emailPartial').replaceAll('{n}', '${r.emailed}')} ${r.emailErrors.join(' · ')}',
        error: r.emailErrors.isNotEmpty,
      );
    });
  }

  Future<void> _edit() async {
    final l10n = AppLocalizations.of(context);
    final saved = await Navigator.of(context).push<GpsShareResult>(
      MaterialPageRoute(builder: (_) => GpsShareEditorScreen(share: _share)),
    );
    if (saved != null && mounted) _snack(l10n.translate('gps.share.saved'));
  }

  Future<void> _resetPassword() async {
    final options = await showDialog<_ResetOptions>(
      context: context,
      builder: (_) => _ResetPasswordDialog(hasRecipients: _share.recipients.isNotEmpty),
    );
    if (options == null || !mounted) return;
    await _run(() async {
      final r = await ref.read(gpsShareRepositoryProvider).resetPassword(
            _share.id,
            password: options.password,
            sendEmail: options.sendEmail,
            includePassword: options.includePassword,
          );
      if (mounted) await showGpsShareResultDialog(context, r, titleKey: 'gps.share.passwordResetTitle');
    });
  }

  Future<void> _revoke() async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('gps.share.revokeTitle')),
        content: Text(l10n.translate('gps.share.revokeBody').replaceAll('{name}', _share.name)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.translate('common.cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.translate('gps.share.revoke')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await ref.read(gpsShareRepositoryProvider).revokeShare(_share.id);
      if (mounted) _snack(l10n.translate('gps.share.revoked'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = _share.state();
    final color = switch (state) {
      GpsShareState.active => AppColors.success,
      GpsShareState.expired => AppColors.textTertiary,
      GpsShareState.revoked => AppColors.error,
    };
    final labels = _share.vehicles.isNotEmpty
        ? _share.vehicles.map((v) => v.label).toList()
        : _share.carIds;
    final preview = labels.take(4).join(', ') + (labels.length > 4 ? ' +${labels.length - 4}' : '');

    Widget line(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 15, color: AppColors.textTertiary),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5))),
            ],
          ),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: state == GpsShareState.active ? AppColors.surfaceBorder : AppColors.surfaceLight),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _share.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    l10n.translate(state.l10nKey),
                    style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else
                  PopupMenuButton<String>(
                    tooltip: l10n.translate('gps.share.actions'),
                    icon: const Icon(Iconsax.more, size: 20),
                    onSelected: (v) => switch (v) {
                      'copy' => _copyLink(),
                      'resend' => _resend(),
                      'edit' => _edit(),
                      'password' => _resetPassword(),
                      _ => _revoke(),
                    },
                    itemBuilder: (_) => [
                      if (_share.isActive) ...[
                        _item('copy', Iconsax.copy, l10n.translate('gps.share.copyLink')),
                        if (state == GpsShareState.active)
                          _item('resend', Iconsax.sms, l10n.translate('gps.share.resend')),
                        _item('edit', Iconsax.edit_2, l10n.translate('gps.share.edit')),
                        _item('password', Iconsax.key, l10n.translate('gps.share.resetPassword')),
                        const PopupMenuDivider(),
                        _item('revoke', Iconsax.slash, l10n.translate('gps.share.revoke'), color: AppColors.error),
                      ] else
                        _item('copy', Iconsax.copy, l10n.translate('gps.share.copyLink')),
                    ],
                  ),
              ],
            ),
            line(
              Iconsax.truck,
              '${l10n.translate('gps.share.vehiclesCount').replaceAll('{n}', '${_share.carIds.length}')} — $preview',
            ),
            line(
              Iconsax.sms,
              _share.recipients.isEmpty ? l10n.translate('gps.share.noRecipients') : _share.recipients.join(', '),
            ),
            line(
              Iconsax.calendar_1,
              '${l10n.translate(state == GpsShareState.expired ? 'gps.share.expiredOn' : 'gps.share.expiresOn')} '
              '${GpsFormat.dateTime(_share.expiresAt)}',
            ),
            line(
              Iconsax.eye,
              _share.lastAccessAt == null
                  ? l10n.translate('gps.share.neverOpened')
                  : '${l10n.translate('gps.share.lastAccess')} ${GpsFormat.ago(l10n, _share.lastAccessAt)}'
                      ' · ${l10n.translate('gps.share.accessCount').replaceAll('{n}', '${_share.accessCount}')}',
            ),
            if (state == GpsShareState.active)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: _busy ? null : _copyLink,
                      icon: const Icon(Iconsax.copy, size: 16),
                      label: Text(l10n.translate('gps.share.copyLink')),
                    ),
                    if (_share.recipients.isNotEmpty)
                      TextButton.icon(
                        onPressed: _busy ? null : _resend,
                        icon: const Icon(Iconsax.sms, size: 16),
                        label: Text(l10n.translate('gps.share.resend')),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _item(String value, IconData icon, String text, {Color? color}) => PopupMenuItem(
        value: value,
        child: Row(
          children: [
            Icon(icon, size: 18, color: color ?? AppColors.textSecondary),
            const SizedBox(width: 10),
            Text(text, style: TextStyle(color: color)),
          ],
        ),
      );
}

class _ResetOptions {
  const _ResetOptions({required this.sendEmail, required this.includePassword, this.password});

  final String? password;
  final bool sendEmail;
  final bool includePassword;
}

class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog({required this.hasRecipients});

  final bool hasRecipients;

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  final _password = TextEditingController();
  bool _generate = true;
  bool _sendEmail = false;
  bool _includePassword = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.translate('gps.share.resetPassword')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.translate('gps.share.resetPasswordBody'),
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _generate,
              onChanged: (v) => setState(() => _generate = v),
              title: Text(l10n.translate('gps.share.generatePassword')),
            ),
            if (!_generate)
              TextField(
                controller: _password,
                decoration: InputDecoration(
                  labelText: l10n.translate('gps.share.password'),
                  helperText: l10n.translate('gps.share.passwordHint'),
                  errorText: _error,
                ),
              ),
            if (widget.hasRecipients) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _sendEmail,
                onChanged: (v) => setState(() => _sendEmail = v),
                title: Text(l10n.translate('gps.share.sendEmail')),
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
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.translate('common.cancel'))),
        FilledButton(
          onPressed: () {
            if (!_generate && _password.text.length < 8) {
              setState(() => _error = l10n.translate('gps.share.passwordTooShort'));
              return;
            }
            Navigator.pop(
              context,
              _ResetOptions(
                password: _generate ? null : _password.text,
                sendEmail: _sendEmail,
                includePassword: _sendEmail && _includePassword,
              ),
            );
          },
          child: Text(l10n.translate('gps.share.confirm')),
        ),
      ],
    );
  }
}

/// Lien et mot de passe à transmettre (le mot de passe n'est affiché qu'une fois).
Future<void> showGpsShareResultDialog(BuildContext context, GpsShareResult result, {required String titleKey}) {
  final l10n = AppLocalizations.of(context);
  final link = result.url ?? gpsShareLink(result.shareId);

  Widget copyField(String label, String value, {bool mono = false}) => Builder(
        builder: (context) => Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(
            color: AppColors.backgroundSecondary,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.surfaceBorder),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5)),
                    const SizedBox(height: 2),
                    SelectableText(
                      value,
                      style: TextStyle(
                        fontSize: mono ? 17 : 13,
                        fontWeight: mono ? FontWeight.w700 : FontWeight.w500,
                        fontFamily: mono ? 'monospace' : null,
                        letterSpacing: mono ? 1 : null,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: l10n.translate('gps.copy'),
                icon: const Icon(Iconsax.copy, size: 18),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: value));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(content: Text(l10n.translate('gps.copied'))));
                  }
                },
              ),
            ],
          ),
        ),
      );

  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(l10n.translate(titleKey)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              copyField(l10n.translate('gps.share.link'), link),
              if (result.password != null) ...[
                copyField(l10n.translate('gps.share.password'), result.password!, mono: true),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Iconsax.warning_2, size: 18, color: AppColors.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.translate('gps.share.passwordOnce'),
                          style: const TextStyle(fontSize: 12.5, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (result.emailed > 0 || result.emailErrors.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  l10n.translate('gps.share.emailSent').replaceAll('{n}', '${result.emailed}'),
                  style: const TextStyle(color: AppColors.success, fontSize: 13),
                ),
                for (final e in result.emailErrors)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(e, style: const TextStyle(color: AppColors.error, fontSize: 12.5)),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(l10n.translate('gps.share.done'))),
      ],
    ),
  );
}
