import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/i18n/locale_provider.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/pdf_branding.dart';
import '../../../../core/widgets/user_avatar_widget.dart';
import '../../../../services/auth_service.dart' hide authControllerProvider;
import '../../../auth/domain/models/role_helper.dart';
import '../../../auth/domain/models/user_model.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../auth/presentation/widgets/auth_widgets.dart';
import '../../../users/presentation/providers/user_management_providers.dart';

/// Version installée (« 1.0.6 (10) »), lue une fois.
final _appVersionProvider = FutureProvider<String>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty ? info.version : '${info.version} (${info.buildNumber})';
  } catch (_) {
    return AppConstants.appVersion;
  }
});

/// Langues de l'application.
const _languages = [
  (locale: Locale('fr', 'FR'), flag: '🇫🇷', native: 'Français', key: 'settings.french'),
  (locale: Locale('en', 'US'), flag: '🇬🇧', native: 'English', key: 'settings.english'),
  (locale: Locale('zh', 'CN'), flag: '🇨🇳', native: '中文', key: 'settings.chinese'),
];

/// Écran Paramètres : profil, compte, préférences, à propos, déconnexion.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final user = ref.watch(authControllerProvider).valueOrNull;
    final width = MediaQuery.sizeOf(context).width;
    final pad = width < 600 ? AppSpacing.md : AppSpacing.xl;

    void openEditor(int tab) {
      if (user == null) return;
      showDialog<void>(
        context: context,
        builder: (_) => EditProfileDialog(userModel: user, initialTab: tab),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: EdgeInsets.fromLTRB(pad, pad, pad, AppSpacing.xl),
              children: [
                // ── Titre ──
                Text(
                  l10n.translate('settings.title'),
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.translate('settings.subtitle'),
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 14),
                ),
                const SizedBox(height: AppSpacing.lg),

                if (user != null) ...[
                  _ProfileCard(user: user, onEdit: () => openEditor(0))
                      .animate()
                      .fadeIn(duration: 400.ms)
                      .slideY(begin: 0.05),
                  const SizedBox(height: AppSpacing.xl),

                  // ── Compte ──
                  _SectionLabel(l10n.translate('settings.accountSection')),
                  _Group(
                    children: [
                      _SettingTile(
                        icon: Iconsax.user,
                        title: l10n.translate('settings.personalInfo'),
                        subtitle: user.fullName,
                        onTap: () => openEditor(0),
                      ),
                      _SettingTile(
                        icon: Iconsax.sms,
                        title: l10n.translate('settings.emailAddress'),
                        subtitle: (user.email.isNotEmpty) ? user.email : l10n.translate('settings.noEmail'),
                        onTap: () => openEditor(1),
                      ),
                      _SettingTile(
                        icon: Iconsax.lock,
                        title: l10n.translate('settings.tabPassword'),
                        subtitle: l10n.translate('settings.passwordTileHint'),
                        onTap: () => openEditor(2),
                      ),
                    ],
                  ).animate().fadeIn(duration: 400.ms, delay: 80.ms),
                  const SizedBox(height: AppSpacing.xl),
                ],

                // ── Préférences ──
                _SectionLabel(l10n.translate('settings.preferencesSection')),
                const _LanguageCard().animate().fadeIn(duration: 400.ms, delay: 140.ms),
                const SizedBox(height: AppSpacing.xl),

                // ── À propos ──
                _SectionLabel(l10n.translate('settings.aboutSection')),
                const _AboutCard().animate().fadeIn(duration: 400.ms, delay: 200.ms),

                if (user != null) ...[
                  const SizedBox(height: AppSpacing.xl),
                  _Group(
                    children: [
                      _SettingTile(
                        icon: Iconsax.logout,
                        title: l10n.translate('auth.logout'),
                        color: AppColors.error,
                        showChevron: false,
                        onTap: () async {
                          await ref.read(authControllerProvider.notifier).signOut();
                          if (context.mounted) {
                            await Navigator.of(context, rootNavigator: true).pushNamedAndRemoveUntil('/login', (_) => false);
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Profil ────────────────────────────────────────────────────────────────────

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.user, required this.onEdit});

  final UserModel user;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final role = RoleHelper.getTranslatedNameFromString(context, user.role);
    final matricule = user.matricule;

    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          user.fullName,
          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
        ),
        if (user.email.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            user.email,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (role.isNotEmpty) _HeroChip(icon: Iconsax.briefcase, text: role),
            if (matricule != null && matricule.isNotEmpty)
              _HeroChip(icon: Iconsax.personalcard, text: '${l10n.translate('users.matricule')} $matricule'),
          ],
        ),
      ],
    );

    final editButton = FilledButton.icon(
      onPressed: onEdit,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: AppColors.primaryDark,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      ),
      icon: const Icon(Iconsax.edit_2, size: 16),
      label: Text(l10n.translate('settings.editProfile')),
    );

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.primary, AppColors.primaryDark],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppShadows.glow,
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final avatar = Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.6), width: 2),
            ),
            child: UserAvatarWidget(radius: 34, photoUrl: user.photoUrl, initials: user.initials),
          );
          if (c.maxWidth < 460) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    avatar,
                    const SizedBox(width: AppSpacing.md),
                    Expanded(child: identity),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                SizedBox(width: double.infinity, child: editButton),
              ],
            );
          }
          return Row(
            children: [
              avatar,
              const SizedBox(width: AppSpacing.lg),
              Expanded(child: identity),
              const SizedBox(width: AppSpacing.md),
              editButton,
            ],
          );
        },
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Briques de liste ──────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(
            color: AppColors.textTertiary,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
      );
}

/// Groupe de lignes dans une carte arrondie, séparées par un filet.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.surfaceBorder),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 64, color: AppColors.surfaceBorder),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _SettingTile extends StatelessWidget {
  const _SettingTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.color = AppColors.primary,
    this.showChevron = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final Color color;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final danger = color == AppColors.error;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, size: 19, color: color),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: danger ? AppColors.error : AppColors.textPrimary,
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
            ),
      trailing: showChevron ? const Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textTertiary) : null,
    );
  }
}

// ── Langue ────────────────────────────────────────────────────────────────────

class _LanguageCard extends ConsumerWidget {
  const _LanguageCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(localeProvider).languageCode;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(Iconsax.language_square, size: 19, color: AppColors.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.translate('settings.languageSection'),
                      style: const TextStyle(color: AppColors.textPrimary, fontSize: 14.5, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      l10n.translate('settings.languageSectionSubtitle'),
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, c) {
              final compact = c.maxWidth < 420;
              return Row(
                children: [
                  for (var i = 0; i < _languages.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _LanguageOption(
                        flag: _languages[i].flag,
                        native: _languages[i].native,
                        name: compact ? null : l10n.translate(_languages[i].key),
                        selected: current == _languages[i].locale.languageCode,
                        onTap: () async {
                          final lang = _languages[i];
                          if (current == lang.locale.languageCode) return;
                          await ref.read(localeProvider.notifier).setLocale(lang.locale);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                SnackBar(
                                  content: Text(
                                    AppLocalizations.of(context)
                                        .translate('settings.languageChanged')
                                        .replaceAll('{language}', lang.native),
                                  ),
                                  backgroundColor: AppColors.success,
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                          }
                        },
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _LanguageOption extends StatelessWidget {
  const _LanguageOption({
    required this.flag,
    required this.native,
    required this.selected,
    required this.onTap,
    this.name,
  });

  final String flag;
  final String native;
  final String? name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.primary.withValues(alpha: 0.12) : AppColors.backgroundSecondary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.surfaceBorder, width: selected ? 1.6 : 1),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Column(
            children: [
              Text(flag, style: const TextStyle(fontSize: 24)),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    const Icon(Iconsax.tick_circle5, size: 14, color: AppColors.primary),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      native,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? AppColors.primary : AppColors.textPrimary,
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
              if (name != null && name != native)
                Text(
                  name!,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── À propos ──────────────────────────────────────────────────────────────────

class _AboutCard extends ConsumerWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final version = ref.watch(_appVersionProvider).valueOrNull ?? AppConstants.appVersion;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: Image.asset(PdfBranding.logoAsset, fit: BoxFit.contain),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: AppConstants.appName,
                        style: TextStyle(color: AppColors.textPrimary, fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                      TextSpan(
                        text: ' ${AppConstants.companyBrand}',
                        style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.translate('settings.version').replaceAll('{v}', version),
                  style: const TextStyle(color: AppColors.textTertiary, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Dialogue d'édition du profil ──────────────────────────────────────────────

class EditProfileDialog extends ConsumerStatefulWidget {
  const EditProfileDialog({required this.userModel, this.initialTab = 0, super.key});

  final dynamic userModel;

  /// Onglet ouvert : 0 informations, 1 e-mail, 2 mot de passe.
  final int initialTab;

  @override
  ConsumerState<EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends ConsumerState<EditProfileDialog>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Infos
  late final TextEditingController _firstNameCtrl;
  late final TextEditingController _lastNameCtrl;
  bool _infoLoading = false;

  // Email
  late final TextEditingController _newEmailCtrl;
  final TextEditingController _emailPasswordCtrl = TextEditingController();
  bool _emailLoading = false;
  bool _emailPasswordVisible = false;

  // Mot de passe
  final TextEditingController _currentPasswordCtrl = TextEditingController();
  final TextEditingController _newPasswordCtrl = TextEditingController();
  final TextEditingController _confirmPasswordCtrl = TextEditingController();
  bool _pwdLoading = false;
  bool _currentPwdVisible = false;
  bool _newPwdVisible = false;
  bool _confirmPwdVisible = false;

  final _infoKey = GlobalKey<FormState>();
  final _emailKey = GlobalKey<FormState>();
  final _pwdKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this, initialIndex: widget.initialTab.clamp(0, 2));
    _firstNameCtrl =
        TextEditingController(text: widget.userModel.firstName as String? ?? '');
    _lastNameCtrl =
        TextEditingController(text: widget.userModel.lastName as String? ?? '');
    _newEmailCtrl =
        TextEditingController(text: widget.userModel.email as String? ?? '');
  }

  @override
  void dispose() {
    _tabController.dispose();
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _newEmailCtrl.dispose();
    _emailPasswordCtrl.dispose();
    _currentPasswordCtrl.dispose();
    _newPasswordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    super.dispose();
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  Future<void> _saveInfo() async {
    if (!_infoKey.currentState!.validate()) return;
    setState(() => _infoLoading = true);
    try {
      final repo = ref.read(userManagementRepositoryProvider);
      await repo.updateUserBasicInfo(
        userId: widget.userModel.id as String,
        firstName: _firstNameCtrl.text.trim(),
        lastName: _lastNameCtrl.text.trim(),
      );
      ref.invalidate(authControllerProvider);
      if (mounted) {
        _showSuccess(AppLocalizations.of(context)
            .translate('settings.profileUpdated'));
      }
    } catch (e) {
      if (mounted) _showError(e.toString());
    } finally {
      if (mounted) setState(() => _infoLoading = false);
    }
  }

  Future<void> _saveEmail() async {
    if (!_emailKey.currentState!.validate()) return;
    final newEmail = _newEmailCtrl.text.trim();
    final password = _emailPasswordCtrl.text;
    if (newEmail == (widget.userModel.email as String? ?? '')) {
      _showError(AppLocalizations.of(context)
          .translate('settings.emailUnchanged'));
      return;
    }
    setState(() => _emailLoading = true);
    try {
      // Réauthentification
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception('Not authenticated');
      final credential = EmailAuthProvider.credential(
        email: user.email ?? '',
        password: password,
      );
      await user.reauthenticateWithCredential(credential);
      await user.verifyBeforeUpdateEmail(newEmail);

      // Mise à jour Firestore
      final repo = ref.read(userManagementRepositoryProvider);
      await repo.updateUserEmail(
        userId: widget.userModel.id as String,
        email: newEmail,
      );
      ref.invalidate(authControllerProvider);
      if (mounted) {
        _showSuccess(AppLocalizations.of(context)
            .translate('settings.emailVerificationSent'));
        _emailPasswordCtrl.clear();
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) _showError(_mapFirebaseError(e.code));
    } catch (e) {
      if (mounted) _showError(e.toString());
    } finally {
      if (mounted) setState(() => _emailLoading = false);
    }
  }

  Future<void> _savePassword() async {
    if (!_pwdKey.currentState!.validate()) return;
    setState(() => _pwdLoading = true);
    try {
      final authService = ref.read(authServiceProvider);
      final result = await authService.updatePassword(
        currentPassword: _currentPasswordCtrl.text,
        newPassword: _newPasswordCtrl.text,
      );
      if (!result.success) throw Exception(result.errorMessage);
      if (mounted) {
        _showSuccess(AppLocalizations.of(context)
            .translate('settings.passwordUpdated'));
        _currentPasswordCtrl.clear();
        _newPasswordCtrl.clear();
        _confirmPasswordCtrl.clear();
      }
    } catch (e) {
      if (mounted) _showError(e.toString());
    } finally {
      if (mounted) setState(() => _pwdLoading = false);
    }
  }

  void _showSuccess(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: AppColors.success),
    );
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: AppColors.error),
    );
  }

  String _mapFirebaseError(String code) {
    switch (code) {
      case 'wrong-password':
        return AppLocalizations.of(context)
            .translate('settings.wrongPassword');
      case 'requires-recent-login':
        return AppLocalizations.of(context)
            .translate('settings.requiresRecentLogin');
      case 'email-already-in-use':
        return AppLocalizations.of(context)
            .translate('settings.emailAlreadyInUse');
      default:
        return code;
    }
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final size = MediaQuery.of(context).size;

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Container(
        width: size.width < 600 ? size.width * 0.95 : 520,
        constraints: BoxConstraints(maxHeight: size.height * 0.88),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            _buildDialogHeader(l10n),
            // Tabs
            Container(
              color: AppColors.backgroundSecondary,
              child: TabBar(
                controller: _tabController,
                labelColor: AppColors.primary,
                unselectedLabelColor: AppColors.textSecondary,
                indicatorColor: AppColors.primary,
                labelStyle: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w600),
                tabs: [
                  Tab(text: l10n.translate('settings.tabInfo')),
                  Tab(text: l10n.translate('settings.tabEmail')),
                  Tab(text: l10n.translate('settings.tabPassword')),
                ],
              ),
            ),
            // Content
            Flexible(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildInfoTab(l10n),
                  _buildEmailTab(l10n),
                  _buildPasswordTab(l10n),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDialogHeader(AppLocalizations l10n) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.surfaceBorder)),
      ),
      child: Row(
        children: [
          UserAvatarWidget(
            radius: 24,
            photoUrl: widget.userModel.photoUrl as String?,
            initials: widget.userModel.initials as String,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.translate('settings.editProfileTitle'),
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  widget.userModel.fullName as String,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: AppColors.textSecondary),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  // ── Tab Informations ───────────────────────────────────────────────────────

  Widget _buildInfoTab(AppLocalizations l10n) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Form(
        key: _infoKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.sm),
            PremiumTextField(
              controller: _firstNameCtrl,
              label: l10n.translate('users.createUserDialog.firstName'),
              prefixIcon: Iconsax.user,
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? l10n.translate('settings.fieldRequired') : null,
            ),
            const SizedBox(height: AppSpacing.md),
            PremiumTextField(
              controller: _lastNameCtrl,
              label: l10n.translate('users.createUserDialog.lastName'),
              prefixIcon: Iconsax.user,
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? l10n.translate('settings.fieldRequired') : null,
            ),
            const SizedBox(height: AppSpacing.xl),
            _SaveButton(
              label: l10n.translate('settings.saveInfo'),
              isLoading: _infoLoading,
              onPressed: _saveInfo,
            ),
          ],
        ),
      ),
    );
  }

  // ── Tab Email ──────────────────────────────────────────────────────────────

  Widget _buildEmailTab(AppLocalizations l10n) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Form(
        key: _emailKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.info.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(
                    color: AppColors.info.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Iconsax.info_circle,
                      color: AppColors.info, size: 18),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      l10n.translate('settings.emailChangeInfo'),
                      style: const TextStyle(
                          color: AppColors.info, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            PremiumTextField(
              controller: _newEmailCtrl,
              label: l10n.translate('settings.newEmail'),
              prefixIcon: Iconsax.sms,
              keyboardType: TextInputType.emailAddress,
              validator: (v) {
                if (v == null || v.trim().isEmpty) {
                  return l10n.translate('settings.fieldRequired');
                }
                if (!v.contains('@')) {
                  return l10n.translate('settings.invalidEmail');
                }
                return null;
              },
            ),
            const SizedBox(height: AppSpacing.md),
            _buildPasswordField(
              controller: _emailPasswordCtrl,
              label: l10n.translate('settings.currentPasswordConfirm'),
              icon: Iconsax.lock,
              visible: _emailPasswordVisible,
              onToggle: () => setState(
                  () => _emailPasswordVisible = !_emailPasswordVisible),
              validator: (v) => (v == null || v.isEmpty)
                  ? l10n.translate('settings.fieldRequired')
                  : null,
            ),
            const SizedBox(height: AppSpacing.xl),
            _SaveButton(
              label: l10n.translate('settings.saveEmail'),
              isLoading: _emailLoading,
              onPressed: _saveEmail,
            ),
          ],
        ),
      ),
    );
  }

  // ── Tab Mot de passe ───────────────────────────────────────────────────────

  Widget _buildPasswordTab(AppLocalizations l10n) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Form(
        key: _pwdKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.sm),
            _buildPasswordField(
              controller: _currentPasswordCtrl,
              label: l10n.translate('settings.currentPassword'),
              icon: Iconsax.lock,
              visible: _currentPwdVisible,
              onToggle: () => setState(
                  () => _currentPwdVisible = !_currentPwdVisible),
              validator: (v) => (v == null || v.isEmpty)
                  ? l10n.translate('settings.fieldRequired')
                  : null,
            ),
            const SizedBox(height: AppSpacing.md),
            _buildPasswordField(
              controller: _newPasswordCtrl,
              label: l10n.translate('settings.newPassword'),
              icon: Iconsax.lock_1,
              visible: _newPwdVisible,
              onToggle: () =>
                  setState(() => _newPwdVisible = !_newPwdVisible),
              validator: (v) {
                if (v == null || v.isEmpty) {
                  return l10n.translate('settings.fieldRequired');
                }
                if (v.length < 6) {
                  return l10n.translate('settings.passwordTooShort');
                }
                return null;
              },
            ),
            const SizedBox(height: AppSpacing.md),
            _buildPasswordField(
              controller: _confirmPasswordCtrl,
              label: l10n.translate('settings.confirmPassword'),
              icon: Iconsax.lock_1,
              visible: _confirmPwdVisible,
              onToggle: () => setState(
                  () => _confirmPwdVisible = !_confirmPwdVisible),
              validator: (v) {
                if (v == null || v.isEmpty) {
                  return l10n.translate('settings.fieldRequired');
                }
                if (v != _newPasswordCtrl.text) {
                  return l10n.translate('settings.passwordMismatch');
                }
                return null;
              },
            ),
            const SizedBox(height: AppSpacing.xl),
            _SaveButton(
              label: l10n.translate('settings.savePassword'),
              isLoading: _pwdLoading,
              onPressed: _savePassword,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPasswordField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required bool visible,
    required VoidCallback onToggle,
    required String? Function(String?) validator,
  }) {
    return TextFormField(
      controller: controller,
      obscureText: !visible,
      validator: validator,
      style:
          const TextStyle(color: AppColors.textPrimary, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        labelStyle:
            const TextStyle(color: AppColors.textSecondary, fontSize: 14),
        prefixIcon:
            Icon(icon, size: 18, color: AppColors.textTertiary),
        suffixIcon: IconButton(
          icon: Icon(
            visible ? Iconsax.eye_slash : Iconsax.eye,
            size: 18,
            color: AppColors.textTertiary,
          ),
          onPressed: onToggle,
        ),
        filled: true,
        fillColor: AppColors.backgroundSecondary,
        contentPadding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md, vertical: AppSpacing.md),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: const BorderSide(color: AppColors.surfaceBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: const BorderSide(color: AppColors.surfaceBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide:
              const BorderSide(color: AppColors.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: const BorderSide(color: AppColors.error),
        ),
      ),
    );
  }
}

// ── Bouton de sauvegarde ──────────────────────────────────────────────────────

class _SaveButton extends StatelessWidget {
  const _SaveButton({
    required this.label,
    required this.isLoading,
    required this.onPressed,
  });

  final String label;
  final bool isLoading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ElevatedButton.icon(
        onPressed: isLoading ? null : onPressed,
        icon: isLoading
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              )
            : const Icon(Iconsax.tick_circle, size: 18),
        label: Text(label),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
    );
  }
}
