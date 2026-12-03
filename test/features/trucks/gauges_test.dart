import 'package:fleet_manager/features/trucks/presentation/widgets/dashboard/fuel_gauge_widget.dart';
import 'package:fleet_manager/features/trucks/presentation/widgets/dashboard/speed_gauge_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _at(double width, Widget child) => MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: width, child: SingleChildScrollView(child: child))),
      ),
    );

void main() {
  // 137 px : jauge dont le contenu fait 89 px (largeur relevée dans l'erreur,
  // deux jauges côte à côte sur mobile) ; 110 px : encore plus étroit.
  for (final width in [110.0, 137.0, 200.0, 320.0]) {
    testWidgets('jauges sans débordement — $width px', (tester) async {
      await tester.pumpWidget(_at(width, const FuelGaugeWidget(fuelLevel: 0.05, capacity: 400)));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'carburant');
      expect(find.text('CRITIQUE'), findsOneWidget);

      await tester.pumpWidget(_at(width, const SpeedGaugeWidget(currentSpeed: 54, maxSpeed: 120)));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'vitesse');
      expect(find.text('EN MOUVEMENT'), findsOneWidget);
    });
  }
}
