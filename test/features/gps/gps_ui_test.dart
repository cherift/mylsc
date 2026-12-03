import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:fleet_manager/core/i18n/app_localizations.dart';
import 'package:fleet_manager/core/theme/app_theme.dart';
import 'package:fleet_manager/features/fuel/domain/models/fuel_request_model.dart';
import 'package:fleet_manager/features/weighing/domain/models/weighing_record_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_alert_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_daily_stat_model.dart';
import 'package:fleet_manager/features/gps/data/repositories/gps_share_repository.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_device_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_share_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_track_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_vehicle_status.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_zone_model.dart';
import 'package:fleet_manager/features/fleet/presentation/providers/fleet_providers.dart';
import 'package:latlong2/latlong.dart';
import 'package:fleet_manager/features/gps/presentation/providers/gps_providers.dart';
import 'package:fleet_manager/features/gps/presentation/screens/gps_playback_screen.dart';
import 'package:fleet_manager/features/gps/presentation/screens/gps_share_editor_screen.dart';
import 'package:fleet_manager/features/gps/presentation/screens/gps_shared_tracking_screen.dart';
import 'package:fleet_manager/features/gps/presentation/screens/gps_tracking_screen.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_alerts_view.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_format.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_shares_view.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_stats_view.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_vehicle_list.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_vehicle_panel.dart';
import 'package:fleet_manager/features/gps/presentation/screens/gps_zone_editor_screen.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_zones_view.dart';

/// Tests de fumée de l'interface GPS avec des données fictives (positions autour
/// de Boké) : rendu sans erreur de mise en page en mobile, tablette et desktop.
/// Les tuiles de carte ne sont pas chargées (pas de réseau en test).

final DateTime _now = DateTime.now();

List<GpsDeviceModel> _devices() {
  const statuses = GpsVehicleStatus.values;
  return [
    for (var i = 0; i < 18; i++)
      GpsDeviceModel(
        carId: '20308233539247145${i.toString().padLeft(2, '0')}',
        name: '${100 + i} BL-${3100 + i}-02',
        plate: 'BL-${3100 + i}-02',
        imei: '3539947155${i.toString().padLeft(5, '0')}',
        groupName: i.isEven ? 'CAMIONS BENNES' : 'CAMIONS REMORQUES',
        truckId: i % 5 == 0 ? null : 'truck$i',
        fleetId: 'fleet1',
        immatriculation: i % 5 == 0 ? null : 'BL-${3100 + i}-02',
        numeroInterneFlotte: i % 5 == 0 ? null : '${100 + i}',
        status: statuses[i % statuses.length],
        statusSince: _now.subtract(Duration(minutes: 7 * i + 3)),
        lat: 10.78 + i * 0.004,
        lon: -14.25 + i * 0.006,
        speed: i % 6 == 0 ? 42.0 + i : 0,
        dir: (i * 37) % 360,
        accStatus: i.isEven ? 1 : 0,
        online: true,
        pointTime: _now.subtract(Duration(seconds: 20 + i * 15)),
        heartTime: _now.subtract(Duration(seconds: 10 + i * 5)),
        voltage: 26.5 - i * 0.1,
        todayKm: 12.5 + i,
        totalKm: 2400.0 + i * 10,
        updatedAt: _now.subtract(const Duration(seconds: 30)),
        zoneIds: i < 3 ? const ['z_mine'] : const [],
        zoneSince: i < 3 ? {'z_mine': _now.subtract(Duration(minutes: 25 + i * 10))} : const {},
      ),
  ];
}

List<GpsZoneModel> _zones() => const [
      GpsZoneModel(
        id: 'z_mine',
        name: 'Mine de Sangarédi',
        type: GpsZoneType.mine,
        shape: GpsZoneShape.circle,
        center: LatLng(10.785, -14.245),
        radiusM: 800,
        alertOnExit: true,
      ),
      GpsZoneModel(
        id: 'z_port',
        name: 'Port de Kamsar',
        type: GpsZoneType.port,
        shape: GpsZoneShape.polygon,
        points: [LatLng(10.83, -14.2), LatLng(10.83, -14.18), LatLng(10.85, -14.18), LatLng(10.85, -14.2)],
      ),
      GpsZoneModel(
        id: 'wg_206628',
        name: 'TRANSPORT TBA',
        type: GpsZoneType.authorized,
        shape: GpsZoneShape.polygon,
        source: 'whatsgps',
        whatsGpsOutAlarm: true,
        points: [LatLng(10.7, -14.3), LatLng(10.7, -14.1), LatLng(10.9, -14.1)],
      ),
    ];

List<GpsZoneVisitModel> _visits() => [
      GpsZoneVisitModel(
        id: 'v1',
        zoneId: 'z_mine',
        carId: '2030823353924714501',
        immatriculation: 'BL-3101-02',
        enterTime: _now.subtract(const Duration(hours: 3)),
        exitTime: _now.subtract(const Duration(hours: 2, minutes: 20)),
        durationMin: 40,
      ),
      GpsZoneVisitModel(
        id: 'v2',
        zoneId: 'z_mine',
        carId: '2030823353924714500',
        immatriculation: 'BL-3100-02',
        enterTime: _now.subtract(const Duration(minutes: 25)),
        open: true,
      ),
    ];

List<GpsAlertModel> _alerts() => [
      GpsAlertModel(
        id: 'wg_1',
        category: GpsAlertCategory.overspeed,
        label: 'Excès de vitesse',
        critical: true,
        time: _now.subtract(const Duration(minutes: 12)),
        immatriculation: 'BL-3578-02',
        speed: 51,
        remark: '50',
        lat: 10.825871,
        lon: -14.175222,
      ),
      GpsAlertModel(
        id: 'wg_2',
        category: GpsAlertCategory.other,
        alarmType: 114,
        label: 'Alarme 114 (zone / itinéraire)',
        time: _now.subtract(const Duration(hours: 2)),
        deviceName: '128 BL-3297-02',
        remark: 'TRANSPORT TBA,206628',
        isRead: true,
      ),
      GpsAlertModel(
        id: 'sys_1',
        source: 'system',
        category: GpsAlertCategory.syncFailure,
        label: 'Synchronisation GPS en échec (positions)',
        message: 'Réseau WhatsGPS : timeout',
        time: _now.subtract(const Duration(days: 1, hours: 3)),
      ),
    ];

GpsTrack _track() {
  final start = _now.subtract(const Duration(hours: 3));
  return GpsTrack([
    for (var i = 0; i < 180; i++)
      GpsTrackPoint(
        time: start.add(Duration(minutes: i)),
        lat: 10.78 + (i < 60 || i > 80 ? i : 60) * 0.0006,
        lon: -14.25 + (i < 60 || i > 80 ? i : 60) * 0.0009,
        speed: i >= 60 && i <= 80 ? 0 : 45,
        dir: 45,
        acc: 1,
      ),
  ]);
}

/// Rapport fictif : 3 jours importés pour les 6 premières balises + aujourd'hui provisoire pour la 1re.
GpsStatsReport _report(GpsStatsQuery query) {
  final devices = _devices();
  final today = DateTime.utc(_now.year, _now.month, _now.day);
  return GpsStatsReport(
    from: query.fromDay,
    to: query.toDay,
    devices: devices,
    daily: [
      for (var d = 1; d <= 3; d++)
        for (var i = 0; i < 6; i++)
          GpsDailyStatModel(
            carId: devices[i].carId,
            day: today.subtract(Duration(days: d)),
            km: 10.0 * (i + 1),
            overSpeedCount: i == 2 ? 1 : 0,
            stopCount: 2,
          ),
      GpsDailyStatModel(
        carId: devices[0].carId,
        day: today,
        km: 5,
        overSpeedCount: 0,
        stopCount: 1,
        source: GpsStatSource.tracks,
      ),
    ],
    alerts: [
      for (var k = 0; k < 3; k++)
        GpsAlertModel(
          id: 'r_os_$k',
          category: GpsAlertCategory.overspeed,
          label: 'Excès de vitesse',
          critical: k == 0,
          isRead: k > 0,
          time: _now.subtract(Duration(hours: 5 + k)),
          carId: devices[5].carId,
          speed: k == 0 ? 78 : 72,
          remark: '60',
          // Durée calculée par le serveur (1 min 47 s pour l'excès le plus rapide)
          durationSec: k == 0 ? 107 : 90,
          durationStatus: 'done',
        ),
      GpsAlertModel(
        id: 'r_zn_1',
        category: GpsAlertCategory.geofenceIn,
        label: 'Entrée dans la zone Mine de Sangarédi',
        time: _now.subtract(const Duration(hours: 8)),
        carId: devices[2].carId,
        isRead: true,
      ),
    ],
  );
}

List<GpsShareModel> _shares() => [
      GpsShareModel(
        id: 'AbCdEfGhIj0123456789',
        name: 'Équipe sécurité CBG',
        carIds: [_devices()[1].carId, _devices()[2].carId],
        vehicles: [
          GpsShareVehicle(carId: _devices()[1].carId, label: '101 · BL-3101-02'),
          GpsShareVehicle(carId: _devices()[2].carId, label: '102 · BL-3102-02'),
        ],
        recipients: const ['securite@cbg.example'],
        expiresAt: _now.add(const Duration(days: 6)),
        lastAccessAt: _now.subtract(const Duration(minutes: 20)),
        accessCount: 4,
      ),
      GpsShareModel(
        id: 'ZzYyXxWwVv9876543210',
        name: 'Auditeur port',
        carIds: [_devices()[3].carId],
        expiresAt: _now.subtract(const Duration(days: 2)),
      ),
    ];

/// Dépôt factice de l'accès externe : mot de passe « Kx7m-Qp4r-Zt9w ».
class _FakeShareRepository implements GpsShareRepository {
  @override
  Future<GpsSharedSession> login(String shareId, String password) async {
    if (password != 'Kx7m-Qp4r-Zt9w') throw const GpsShareAccessException(GpsShareAccessError.invalid);
    return GpsSharedSession(
      shareId: shareId,
      token: 'token',
      sessionExpiresAt: DateTime.now().add(const Duration(hours: 12)),
      name: 'Équipe sécurité CBG',
      expiresAt: DateTime.now().add(const Duration(days: 6)),
    );
  }

  @override
  Future<GpsSharedSnapshot> positions(GpsSharedSession session) async => GpsSharedSnapshot(
        name: session.name,
        expiresAt: session.expiresAt,
        serverTime: DateTime.now(),
        vehicles: _devices().sublist(1, 3),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget child) {
  return ProviderScope(
    overrides: [
      gpsDevicesProvider.overrideWithValue(AsyncValue.data(_devices())),
      gpsAlertsProvider.overrideWithValue(AsyncValue.data(_alerts())),
      gpsDriverByTruckProvider.overrideWithValue({'truck1': 'Mamadou Diallo'}),
      gpsCanLinkTrucksProvider.overrideWithValue(true),
      gpsMapTilesEnabledProvider.overrideWithValue(false),
      gpsZonesProvider.overrideWithValue(AsyncValue.data(_zones())),
      gpsCanManageZonesProvider.overrideWithValue(true),
      gpsZoneVisitsProvider.overrideWith((ref, zoneId) => Stream.value(_visits())),
      allFleetsProvider.overrideWith((ref) => Stream.value(const [])),
      gpsFleetScopeProvider.overrideWithValue(const AsyncValue.data(null)),
      gpsCanShareProvider.overrideWithValue(true),
      gpsShowZonesTabProvider.overrideWithValue(true),
      gpsSharesProvider.overrideWith((ref) => Stream.value(_shares())),
      gpsShareRepositoryProvider.overrideWithValue(_FakeShareRepository()),
      gpsStatsProvider.overrideWith((ref, query) async => _report(query)),
      gpsTrackProvider.overrideWith((ref, query) async => _track()),
      gpsTruckEventsProvider.overrideWith(
        (ref, query) async => (weighings: <WeighingRecordModel>[], fuel: <FuelRequestModel>[]),
      ),
    ],
    child: MaterialApp(
      // Thème sombre sans Google Fonts (pas de réseau en test)
      theme: ThemeData.dark(useMaterial3: true).copyWith(scaffoldBackgroundColor: AppColors.background),
      locale: const Locale('fr', 'FR'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    ),
  );
}

/// Monte l'app et laisse le temps au chargement réel des traductions (rootBundle).
Future<void> _pumpApp(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(_app(child));
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr');
  });

  // Le cache de rootBundle garde des Future créés dans la zone du test précédent.
  setUp(rootBundle.clear);

  group('GpsTrackingScreen', () {
    for (final (name, size) in [
      ('mobile', const Size(360, 740)),
      ('tablette', const Size(900, 1100)),
      ('desktop', const Size(1440, 900)),
    ]) {
      testWidgets('suivi en direct — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsTrackingScreen());

        expect(find.text('Suivi en direct'), findsOneWidget);
        expect(find.text('Total'), findsWidgets);
        expect(find.textContaining('CAMIONS BENNES'), findsWidgets);

        // Sélection d'un camion → fiche
        // Recherche par n° interne, puis sélection dans la liste
        await tester.enterText(find.byType(TextField).first, '3101');
        await tester.pump(const Duration(milliseconds: 300));
        final tile = find.descendant(
          of: find.byType(GpsVehicleList),
          matching: find.text('101 · BL-3101-02'),
        );
        expect(tile, findsOneWidget);
        await tester.tap(tile.first);
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(GpsVehiclePanel), findsOneWidget);
        expect(find.text('Lecture'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('alertes — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsTrackingScreen());
        await tester.tap(find.text('Alertes'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(GpsAlertsView), findsOneWidget);

        await tester.scrollUntilVisible(
          find.textContaining('limite 50 km/h'),
          200,
          scrollable: find.descendant(of: find.byType(GpsAlertsView), matching: find.byType(Scrollable)).first,
        );
        expect(find.text('Excès de vitesse'), findsWidgets);
        expect(find.textContaining('limite 50 km/h'), findsOneWidget);
        expect(find.textContaining('TRANSPORT TBA'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('Zones', () {
    for (final (name, size) in [
      ('mobile', const Size(360, 740)),
      ('tablette', const Size(900, 1100)),
      ('desktop', const Size(1440, 900)),
    ]) {
      testWidgets('liste et détail — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsTrackingScreen());
        await tester.ensureVisible(find.text('Zones'));
        await tester.pump();
        await tester.tap(find.text('Zones'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(GpsZonesView), findsOneWidget);
        final tile = find.descendant(of: find.byType(ListView), matching: find.text('Mine de Sangarédi'));
        expect(tile, findsWidgets);
        expect(find.text('TRANSPORT TBA'), findsWidgets);

        await tester.tap(tile.first);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(GpsZoneDetailPanel), findsOneWidget);
        expect(find.text('Camions présents'), findsOneWidget);
        expect(find.text('3'), findsWidgets); // 3 camions dans la zone
        expect(find.text('40 min'), findsWidgets); // durée moyenne
        expect(tester.takeException(), isNull);
      });
    }

    for (final (name, size) in [
      ('mobile', const Size(360, 740)),
      ('desktop', const Size(1440, 900)),
    ]) {
      testWidgets('éditeur — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsZoneEditorScreen());
        expect(find.text('Nouvelle zone'), findsOneWidget);

        // Enregistrer sans nom : refusé
        await tester.tap(find.text('Enregistrer'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Donnez un nom à la zone'), findsOneWidget);

        // Type « Zone interdite » : alerte d'entrée activée par défaut
        await tester.tap(find.byType(DropdownButtonFormField<GpsZoneType>));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Zone interdite').last);
        await tester.pump(const Duration(milliseconds: 300));
        final enterSwitch = tester.widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, "Alerte à l'entrée d'un camion"),
        );
        expect(enterSwitch.value, isTrue);

        // Nom saisi mais aucun centre placé : refusé
        await tester.enterText(find.widgetWithText(TextField, 'Nom de la zone'), 'Village');
        await tester.tap(find.text('Enregistrer'));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150)); // le message précédent se retire
        }
        expect(find.text('Touchez la carte pour placer le centre du cercle'), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('Rapports', () {
    for (final (name, size) in [
      ('mobile', const Size(360, 740)),
      ('tablette', const Size(900, 1100)),
      ('desktop', const Size(1440, 900)),
    ]) {
      testWidgets('vue d\'ensemble et par jour — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsTrackingScreen());
        await tester.ensureVisible(find.text('Rapports'));
        await tester.pump();
        await tester.tap(find.text('Rapports'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(GpsStatsView), findsOneWidget);
        expect(find.text('Nombre de balises'), findsOneWidget);
        expect(find.text('18'), findsWidgets);
        // 3 jours × (10+20+…+60) + 5 km provisoires
        expect(find.text('635,0'), findsOneWidget);
        expect(find.textContaining('sont provisoires'), findsOneWidget);
        // Tri par distance décroissante : la balise à 180 km en tête
        final statsList = find.descendant(of: find.byType(GpsStatsView), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(find.text('105 BL-3105-02'), 200, scrollable: statsList);
        expect(find.text('105 BL-3105-02'), findsOneWidget);
        expect(find.text('Vitesse max (km/h)'), findsWidgets);
        expect(find.textContaining('78 km/h'), findsWidgets); // vitesse max des excès de la balise 105

        await tester.ensureVisible(find.text('Kilométrage par jour'));
        await tester.pump();
        await tester.tap(find.text('Kilométrage par jour'));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Date'), size.width >= 600 ? findsOneWidget : findsNothing);

        // Ligne → Lecture du trajet sur ce jour
        await tester.scrollUntilVisible(find.text('105 BL-3105-02').first, 200, scrollable: statsList);
        final y = _now.toUtc().subtract(const Duration(days: 1));
        String two(int v) => v.toString().padLeft(2, '0');
        expect(find.textContaining('${two(y.day)}/${two(y.month)}/${y.year}'), findsWidgets);
        await tester.tap(find.text('105 BL-3105-02').first);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(GpsPlaybackScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('alertes — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsTrackingScreen());
        await tester.ensureVisible(find.text('Rapports'));
        await tester.pump();
        await tester.tap(find.text('Rapports'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        // « Alertes » est aussi le nom d'un onglet : on vise le bouton de la vue.
        final alertsSegment =
            find.descendant(of: find.byWidgetPredicate((w) => w is SegmentedButton), matching: find.text('Alertes'));
        await tester.ensureVisible(alertsSegment);
        await tester.pump();
        await tester.tap(alertsSegment);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Alertes critiques'), findsOneWidget);
        expect(find.text('Camions concernés'), findsOneWidget);
        expect(find.text('Excès de vitesse (3)'), findsOneWidget);

        final statsList = find.descendant(of: find.byType(GpsStatsView), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(find.text('105 BL-3105-02'), 200, scrollable: statsList);
        // Filtre par type : seul le camion aux excès de vitesse reste
        expect(find.text('102 · BL-3102-02'), findsOneWidget);
        await tester.ensureVisible(find.text('Excès de vitesse (3)'));
        await tester.pump();
        await tester.tap(find.text('Excès de vitesse (3)'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('102 · BL-3102-02'), findsNothing);

        // Détail des alertes du camion
        await tester.ensureVisible(find.text('105 BL-3105-02'));
        await tester.pump();
        await tester.tap(find.text('105 BL-3105-02'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Voir le trajet'), findsOneWidget);
        expect(find.textContaining('limite 60 km/h'), findsWidgets);
        expect(find.textContaining('Durée 1 min 47 s'), findsWidgets); // durée exacte de l'excès
        expect(tester.takeException(), isNull);
      });
    }

    test('totaux du rapport et clés de jour', () {
      final report = _report((fromDay: DateTime.utc(2026, 12), toDay: DateTime.utc(2026, 12, 2), fleetId: null));
      expect(report.rows.length, 18);
      expect(report.totalKm, 635);
      expect(report.totalOverSpeed, 3);
      expect(report.totalStops, 37);
      expect(report.rows.where((r) => r.hasData).length, 6);
      expect(report.hasProvisional, isTrue);
      final alertRows = report.alertRows();
      expect(alertRows.length, 2);
      final top = alertRows.firstWhere((r) => r.total == 3);
      expect(top.critical, 1);
      expect(top.unread, 1);
      expect(top.byCategory[GpsAlertCategory.overspeed], 3);
      expect(report.alertRows(category: GpsAlertCategory.geofenceIn).single.total, 1);
      expect(report.alertCategories.first, (GpsAlertCategory.overspeed, 3));
      final fastest = report.rows.firstWhere((r) => r.device.carId == report.devices[5].carId);
      expect(fastest.maxOverSpeed, 78);
      expect(report.rows.first.maxOverSpeed, isNull);
      expect(report.maxOverSpeed, 78);
      expect(GpsFormat.preciseDuration(const Duration(seconds: 45)), '45 s');
      expect(GpsFormat.preciseDuration(const Duration(seconds: 200)), '3 min 20 s');
      expect(GpsFormat.preciseDuration(const Duration(minutes: 4)), '4 min');
      expect(GpsFormat.preciseDuration(const Duration(minutes: 65)), '1 h 05 min');
      expect(GpsDailyStatModel.dayKey(DateTime.utc(2026, 3, 7)), '20260307');
      expect(GpsDailyStatModel.parseDayKey('20260307'), DateTime.utc(2026, 3, 7));
      expect(GpsDailyStatModel.parseDayKey('2026'), isNull);
    });
  });

  group('Partages', () {
    for (final (name, size) in [
      ('mobile', const Size(360, 740)),
      ('desktop', const Size(1440, 900)),
    ]) {
      testWidgets('liste — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsTrackingScreen());
        await tester.ensureVisible(find.text('Partages'));
        await tester.pump();
        await tester.tap(find.text('Partages'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(GpsSharesView), findsOneWidget);
        expect(find.text('Équipe sécurité CBG'), findsOneWidget);
        expect(find.text('Actif'), findsOneWidget);
        expect(find.text('Expirés ou désactivés'), findsOneWidget);
        expect(find.textContaining('securite@cbg.example'), findsOneWidget);
        expect(find.textContaining('4 consultation(s)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('éditeur — $name', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsShareEditorScreen());
        expect(find.text('Nouveau partage'), findsOneWidget);

        // Sans nom : refusé
        await tester.tap(find.text('Créer le partage'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Donnez un nom au partage'), findsOneWidget);

        // Adresse invalide refusée, adresse valide ajoutée
        final email = find.widgetWithText(TextField, 'nom@entreprise.com');
        await tester.enterText(email, 'pas-une-adresse');
        await tester.tap(find.text('Ajouter'));
        await tester.pump();
        expect(find.textContaining('Adresse invalide'), findsOneWidget);
        await tester.enterText(email, 'Chef@Transport.example, autre@transport.example');
        await tester.tap(find.text('Ajouter'));
        await tester.pump();
        expect(find.text('chef@transport.example'), findsOneWidget);
        expect(find.text('autre@transport.example'), findsOneWidget);

        // Sélection de véhicules
        await tester.enterText(find.widgetWithText(TextField, 'Ex. : Équipe sécurité CBG'), 'Transporteur');
        // Sur mobile, la liste des véhicules est sous le formulaire (construite au défilement).
        if (size.width < 900) {
          for (var i = 0; i < 8 && find.byType(CheckboxListTile).evaluate().isEmpty; i++) {
            await tester.drag(find.byType(ListView).last, const Offset(0, -800));
            await tester.pump();
          }
        }
        final firstVehicle = find.byType(CheckboxListTile).first;
        await tester.ensureVisible(firstVehicle);
        await tester.pump();
        await tester.tap(firstVehicle);
        await tester.pump();
        expect(find.text('1 sélectionné(s)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('lien partagé — $name', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await _setSize(tester, size);
        await _pumpApp(tester, const GpsSharedTrackingScreen(shareId: 'AbCdEfGhIj0123456789'));
        expect(find.text('Suivi GPS en direct'), findsOneWidget);

        await tester.enterText(find.byType(TextField), 'mauvais');
        await tester.tap(find.text('Ouvrir le suivi'));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Lien ou mot de passe incorrect.'), findsOneWidget);

        await tester.enterText(find.byType(TextField), 'Kx7m-Qp4r-Zt9w');
        await tester.tap(find.text('Ouvrir le suivi'));
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Équipe sécurité CBG'), findsOneWidget);
        expect(find.textContaining('2 véhicule(s)'), findsWidgets);
        if (size.width >= 900) {
          expect(find.text('101 · BL-3101-02'), findsWidgets);
        } else {
          await tester.tap(find.textContaining('2 véhicule(s)').last);
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.text('101 · BL-3101-02'), findsWidgets);
        }
        // Déconnexion → retour au mot de passe
        await tester.tapAt(const Offset(5, 5)); // ferme une éventuelle feuille
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byTooltip('Se déconnecter'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Ouvrir le suivi'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    test('modèle : état et positions partagées', () {
      final shares = _shares();
      expect(shares[0].state(), GpsShareState.active);
      expect(shares[1].state(), GpsShareState.expired);
      expect(shares[0].copyWith(isActive: false).state(), GpsShareState.revoked);
      final snap = GpsSharedSnapshot.fromJson({
        'name': 'Équipe',
        'expiresAt': 1800000000000,
        'serverTime': 1790000000000,
        'vehicles': [
          {'carId': '42', 'label': 'AT068 · AV-2505', 'status': 'arrete', 'lat': 10.8, 'lon': -14.2, 'speed': 0, 'pointTime': 1790000000000},
          {'carId': '43', 'label': 'AT069', 'status': 'inconnu'},
        ],
      });
      expect(snap.vehicles.length, 2);
      expect(snap.vehicles[0].displayName, 'AT068 · AV-2505');
      expect(snap.vehicles[0].status, GpsVehicleStatus.arrete);
      expect(snap.vehicles[0].position, isNotNull);
      expect(snap.vehicles[1].position, isNull);
      expect(gpsShareLink('abc').endsWith('/?suivi=abc'), isTrue);
    });
  });

  group('GpsZoneModel', () {
    test('cercle : appartenance et surface', () {
      final z = _zones()[0];
      expect(z.contains(const LatLng(10.785, -14.245)), isTrue);
      expect(z.contains(const LatLng(10.8, -14.245)), isFalse); // ~1,7 km
      expect(z.areaHa, closeTo(201, 1)); // π × 800² m²
    });

    test('polygone : appartenance, ancrage et lecture Firestore', () {
      final z = GpsZoneModel.fromJson({
        'name': 'Port',
        'type': 'port',
        'shape': 'polygon',
        'points': [
          {'lat': 10.83, 'lon': -14.2},
          {'lat': 10.83, 'lng': -14.18},
          {'lat': 10.85, 'lon': -14.18},
          {'lat': 10.85, 'lon': -14.2},
        ],
        'source': 'whatsgps',
      }, id: 'wg_1');
      expect(z.type, GpsZoneType.port);
      expect(z.points.length, 4);
      expect(z.isFromWhatsGps, isTrue);
      expect(z.contains(const LatLng(10.84, -14.19)), isTrue);
      expect(z.contains(const LatLng(10.86, -14.19)), isFalse);
      expect(z.anchor!.latitude, closeTo(10.84, 1e-9));
      expect(z.toJson()['points'], hasLength(4));
    });

    test('zone sans tracé (zone administrative WhatsGPS)', () {
      final z = GpsZoneModel.fromJson({'name': 'Boké', 'shape': null, 'source': 'whatsgps'}, id: 'wg_2');
      expect(z.hasGeometry, isFalse);
      expect(z.contains(const LatLng(10.9, -14.3)), isFalse);
    });

    test('alertes par défaut selon le type', () {
      expect(GpsZoneType.forbidden.defaultAlertOnEnter, isTrue);
      expect(GpsZoneType.authorized.defaultAlertOnExit, isTrue);
      expect(GpsZoneType.mine.defaultAlertOnEnter || GpsZoneType.mine.defaultAlertOnExit, isFalse);
    });
  });

  group('GpsPlaybackScreen', () {
    for (final (name, size) in [
      ('mobile', const Size(360, 740)),
      ('desktop', const Size(1440, 900)),
    ]) {
      testWidgets('lecture — $name', (tester) async {
        await _setSize(tester, size);
        await _pumpApp(tester, GpsPlaybackScreen(device: _devices()[1]));

        expect(find.text('Lecture du trajet'), findsOneWidget);
        expect(find.text('Arrêts'), findsOneWidget);
        // Lecture puis pause
        await tester.tap(find.byType(IconButton).first);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.byType(IconButton).first);
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('GpsTrack', () {
    test('distance, arrêt et vitesse max', () {
      final track = _track();
      expect(track.points.length, 180);
      expect(track.maxSpeed, 45);
      expect(track.stops.length, 1);
      expect(track.stops.first.duration, const Duration(minutes: 20));
      expect(track.distanceKm, greaterThan(15));
      expect(track.segments.length, 1);
    });

    test('un trou de plus de 20 min coupe le tracé', () {
      final t0 = DateTime(2026, 12, 1, 8);
      final track = GpsTrack([
        GpsTrackPoint(time: t0, lat: 10.8, lon: -14.2, speed: 40),
        GpsTrackPoint(time: t0.add(const Duration(minutes: 1)), lat: 10.801, lon: -14.2, speed: 40),
        GpsTrackPoint(time: t0.add(const Duration(minutes: 40)), lat: 10.9, lon: -14.2, speed: 40),
        GpsTrackPoint(time: t0.add(const Duration(minutes: 41)), lat: 10.901, lon: -14.2, speed: 40),
      ]);
      expect(track.segments.length, 2);
      expect(track.distanceKm, lessThan(1)); // le trou n'est pas compté
    });
  });
}
