import 'package:fleet_manager/core/i18n/app_localizations.dart';
import 'package:fleet_manager/core/theme/app_theme.dart';
import 'package:fleet_manager/features/auth/domain/models/user_model.dart';
import 'package:fleet_manager/features/auth/presentation/providers/auth_providers.dart';
import 'package:fleet_manager/features/settings/presentation/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Session fictive (sans Firebase).
class _FakeAuth extends StateNotifier<AsyncValue<UserModel?>> implements AuthController {
  _FakeAuth(UserModel user) : super(AsyncValue.data(user));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _user = UserModel(
  id: 'u1',
  email: 'a.toure@sogela.example',
  createdAt: DateTime(2026),
  firstName: 'Aïssatou',
  lastName: 'Touré',
  role: 'direction',
  matricule: 'DIR-0001',
);

Future<void> _pump(WidgetTester tester, Size size) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authControllerProvider.overrideWith((ref) => _FakeAuth(_user))],
      child: MaterialApp(
        theme: ThemeData.dark(useMaterial3: true).copyWith(scaffoldBackgroundColor: AppColors.background),
        locale: const Locale('fr', 'FR'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const SettingsScreen(),
      ),
    ),
  );
  for (var i = 0; i < 20 && (i < 5 || find.text('Paramètres').evaluate().isEmpty); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 200));
  }
  await tester.pumpAndSettle();
}

void main() {
  // Le cache de rootBundle garde un Future créé dans la zone du test précédent.
  setUp(rootBundle.clear);

  for (final (name, size) in [('mobile', const Size(360, 780)), ('desktop', const Size(1280, 900))]) {
    testWidgets('Paramètres — $name', (tester) async {
      await _pump(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.text('Paramètres'), findsOneWidget);
      expect(find.text('Aïssatou Touré'), findsWidgets);
      expect(find.text('Informations personnelles'), findsOneWidget);
      expect(find.text('Adresse e-mail'), findsOneWidget);
      expect(find.text('Français'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Déconnexion'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('My LSC'), findsWidgets);

      // Une ligne du compte ouvre l'éditeur sur le bon onglet
      await tester.scrollUntilVisible(find.text('Mot de passe'), -200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Mot de passe'));
      await tester.pumpAndSettle();
      expect(find.text('Modifier le profil'), findsOneWidget);
      expect(find.text('Mot de passe actuel'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
