import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:milieu_alert/models/navigation_models.dart';
import 'package:milieu_alert/screens/map/widgets/apple_guidance_card.dart';
import 'package:milieu_alert/screens/map/widgets/lane_guidance.dart';
import 'package:milieu_alert/services/navigation_guidance.dart';

const _mPerDeg = 111320.0;
const _lat = 52.0;
const _lon = 4.32;

/// A point [north] metres up the road and [east] metres beside it.
LatLng _at(double north, [double east = 0]) =>
    LatLng(_lat + north / _mPerDeg, _lon + east / (_mPerDeg * 0.6157));

final _road = [for (var i = 0; i <= 40; i++) _at(i * 50.0)];

SpeedLimitPoint _limit(double north, double east, int speed) {
  final p = _at(north, east);
  return SpeedLimitPoint(lat: p.latitude, lon: p.longitude, maxspeed: speed);
}

NavStep _keep(List<bool> valid) => NavStep(
      type: 'continue',
      modifier: 'straight',
      name: 'Johan de Wittlaan',
      distanceMeters: 100,
      lanes: [for (final v in valid) NavLane(valid: v)],
    );

void main() {
  test('un solo semaforo per incrocio, solo sulla strada guidata', () {
    final signals = [
      _at(500, 6),
      _at(512, -6),
      _at(530),
      _at(545, 8),
      _at(900),
      _at(920, -5),
      _at(700, 80), // via laterale
    ];
    final shown = junctionSignals(signals, _road);
    expect(shown, [signals[0], signals[4]]);
    expect(junctionSignals(const [], _road), isEmpty);
  });

  test('il limite di una via laterale non lampeggia', () {
    final cum = cumulativeDistances(_road);
    final limits = [
      _limit(100, 0, 50),
      _limit(300, 20, 30),
      _limit(450, 0, 50),
      _limit(1000, 0, 30),
      _limit(1500, 0, 30),
    ];
    int? at(double along) => currentSpeedLimitKmh(
          alongMeters: along,
          route: _road,
          cum: cum,
          limits: limits,
        );
    expect(at(320), 50);
    // Un tratto 30 vero, mappato sulla strada, resta.
    expect(at(1100), 30);
  });

  test('la freccia grande segue il consiglio di corsia', () {
    final left = _keep([true, true, false]);
    expect(left.maneuverIt, 'Tieni la sinistra');
    expect(mapsTurnIcon(left), Icons.turn_slight_left);
    final right = _keep([false, false, true]);
    expect(mapsTurnIcon(right), Icons.turn_slight_right);
    expect(mapsTurnIcon(_keep([true, true])), Icons.arrow_upward_rounded);
  });

  test('le frecce di una corsia partono dallo stesso gambo', () {
    const size = Size(28, 34);
    const dirs = ['straight', 'right'];
    final x = laneStemX(size, dirs)!;
    final straight = laneArrowGeometry(size, 'straight', stemX: x);
    final turn = laneArrowGeometry(size, 'right', stemX: x);
    expect(straight.base, turn.base);
    expect(turn.tip.dx, greaterThan(turn.base.dx));
    expect(turn.tip.dx, lessThanOrEqualTo(size.width));
    expect(laneStemX(size, const ['straight']), isNull);
  });
}
