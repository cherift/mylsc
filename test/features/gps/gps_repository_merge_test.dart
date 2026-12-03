import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:fleet_manager/features/gps/data/repositories/gps_repository.dart';

/// Fusion des requêtes par flotte (superviseur flotte) : attend la première
/// valeur de chaque flotte, puis réémet à chaque mise à jour ; une flotte en
/// erreur (droit retiré, flotte supprimée) compte pour vide sans bloquer les autres.
void main() {
  test('combine les dernières valeurs de chaque flotte', () async {
    final a = StreamController<List<int>>();
    final b = StreamController<List<int>>();
    final out = <List<int>>[];
    final sub = GpsRepository.mergeLatest([a.stream, b.stream]).listen(out.add);

    a.add([1, 2]);
    await pumpEventQueue();
    expect(out, isEmpty, reason: 'attend la première valeur de chaque flux');

    b.add([3]);
    await pumpEventQueue();
    expect(out.last, [1, 2, 3]);

    a.add([4]);
    await pumpEventQueue();
    expect(out.last, [4, 3]);

    await sub.cancel();
    await a.close();
    await b.close();
  });

  test('une flotte en erreur compte pour vide', () async {
    final a = StreamController<List<int>>();
    final b = StreamController<List<int>>();
    final out = <List<int>>[];
    final sub = GpsRepository.mergeLatest([a.stream, b.stream]).listen(out.add);

    a.add([1]);
    b.addError(Exception('permission-denied'));
    await pumpEventQueue();
    expect(out.last, [1]);

    await sub.cancel();
    await a.close();
    await b.close();
  });

  test('aucune flotte : liste vide', () async {
    expect(await GpsRepository.mergeLatest<int>([]).first, isEmpty);
  });
}
