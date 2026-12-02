import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:fleet_manager/core/i18n/app_localizations.dart';
import 'package:fleet_manager/core/theme/app_theme.dart';
import 'package:fleet_manager/features/fuel/domain/models/fuel_request_model.dart';
import 'package:fleet_manager/features/weighing/domain/models/weighing_record_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_alert_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_device_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_track_model.dart';
import 'package:fleet_manager/features/gps/domain/models/gps_vehicle_status.dart';
import 'package:fleet_manager/features/gps/presentation/providers/gps_providers.dart';
import 'package:fleet_manager/features/gps/presentation/screens/gps_playback_screen.dart';
import 'package:fleet_manager/features/gps/presentation/screens/gps_tracking_screen.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_alerts_view.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_vehicle_list.dart';
import 'package:fleet_manager/features/gps/presentation/widgets/gps_vehicle_panel.dart';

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
      ),
  ];
}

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

Widget _app(Widget child) {
  return ProviderScope(
    overrides: [
      gpsDevicesProvider.overrideWithValue(AsyncValue.data(_devices())),
      gpsAlertsProvider.overrideWithValue(AsyncValue.data(_alerts())),
      gpsDriverByTruckProvider.overrideWithValue({'truck1': 'Mamadou Diallo'}),
      gpsCanLinkTrucksProvider.overrideWithValue(true),
      gpsMapTilesEnabledProvider.overrideWithValue(false),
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
