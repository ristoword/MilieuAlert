import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:milieu_alert/models/navigation_models.dart';
import 'package:milieu_alert/screens/map/widgets/apple_guidance_card.dart';
import 'package:milieu_alert/services/geo_utils.dart';
import 'package:milieu_alert/screens/map/widgets/driver_map_frame.dart';
import 'package:milieu_alert/screens/map/widgets/lane_guidance.dart';

NavStep _step(String type, String modifier) =>
    NavStep(type: type, modifier: modifier, name: '', distanceMeters: 100);

void main() {
  group('frecce di svolta', () {
    test('la direzione segue sempre il modifier', () {
      expect(mapsTurnIcon(_step('end of road', 'left')), Icons.turn_left);
      expect(mapsTurnIcon(_step('continue', 'right')), Icons.turn_right);
      expect(mapsTurnIcon(_step('turn', 'slight left')), Icons.turn_slight_left);
      expect(mapsTurnIcon(_step('turn', 'sharp right')), Icons.turn_sharp_right);
      expect(mapsTurnIcon(_step('off ramp', 'slight right')), Icons.ramp_right);
      expect(mapsTurnIcon(_step('fork', 'slight left')), Icons.fork_left);
      expect(mapsTurnIcon(_step('continue', 'uturn')), Icons.u_turn_left);
      expect(mapsTurnIcon(_step('new name', 'straight')),
          Icons.arrow_upward_rounded);
    });

    test('il testo corrisponde alla freccia', () {
      expect(_step('end of road', 'left').maneuverIt, 'Gira a sinistra');
      expect(_step('continue', 'right').maneuverIt, 'Gira a destra');
      expect(_step('continue', 'right').isManeuver, isTrue);
      expect(_step('continue', 'straight').isManeuver, isFalse);
      expect(_step('exit roundabout', 'right').maneuverIt,
          'Uscire dalla rotonda');
      expect(_step('turn', 'straight').maneuverIt, 'Prosegui dritto');
    });

    test('le frecce di corsia restano dentro la corsia', () {
      const dirs = [
        'straight',
        'left',
        'right',
        'slight left',
        'slight right',
        'sharp left',
        'sharp right',
      ];
      for (final size in const [Size(24, 28), Size(28, 34)]) {
        for (final d in dirs) {
          final a = laneArrowGeometry(size, d);
          for (final p in [a.base, a.bend, a.tip, a.barbA, a.barbB]) {
            expect(p.dx, inInclusiveRange(0, size.width), reason: '$d $p');
            expect(p.dy, inInclusiveRange(0, size.height), reason: '$d $p');
          }
          if (d.contains('left')) expect(a.tip.dx, lessThan(a.base.dx));
          if (d.contains('right')) expect(a.tip.dx, greaterThan(a.base.dx));
        }
      }
    });
  });

  test('un semaforo sulla strada resta anche tra due punti lontani', () {
    // 400 points; one segment is 1.4 km long, with a light half way.
    final path = [
      for (var i = 0; i < 200; i++) [52.0 + i * 0.0001, 4.5],
      for (var i = 0; i < 200; i++) [52.0326 + i * 0.0001, 4.5],
    ];
    final near = PathIndex(path, maxMeters: 25);
    expect(near.isNear(52.0263, 4.5), isTrue);
    expect(near.isNear(52.00505, 4.50002), isTrue);
    expect(near.isNear(52.0263, 4.501), isFalse);
    expect(near.isNear(52.2, 4.5), isFalse);
  });

  group('mappa 3D', () {
    // Phones, a tall phone, a tablet and landscape.
    const screens = [
      Size(320, 568),
      Size(384, 854),
      Size(412, 915),
      Size(430, 1000),
      Size(800, 1280),
      Size(915, 412),
    ];

    testWidgets('copre tutto lo schermo senza buchi', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const mapKey = Key('map');
      for (final size in screens) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(const MaterialApp(
          home: DriverMapFrame(
            tilted: true,
            child: ColoredBox(key: mapKey, color: Colors.green),
          ),
        ));
        final box = tester.renderObject<RenderBox>(find.byKey(mapKey));
        // Every screen corner must land inside the (tilted) map.
        for (final corner in [
          Offset.zero,
          Offset(size.width, 0),
          Offset(0, size.height),
          Offset(size.width, size.height),
        ]) {
          final local = box.globalToLocal(corner);
          expect(local.dx, inInclusiveRange(-0.5, box.size.width + 0.5),
              reason: '$size $corner -> $local');
          expect(local.dy, inInclusiveRange(-0.5, box.size.height + 0.5),
              reason: '$size $corner -> $local');
        }
        // The far road shrinks: the top edge is narrower than the bottom one.
        double widthAt(double y) =>
            box.localToGlobal(Offset(box.size.width, y)).dx -
            box.localToGlobal(Offset(0, y)).dx;
        expect(widthAt(0), lessThan(widthAt(box.size.height)));
      }
    });

    testWidgets('passare 2D-3D non ricrea la mappa', (tester) async {
      var created = 0;
      Widget frame(bool tilted) => MaterialApp(
            home: DriverMapFrame(
              tilted: tilted,
              child: _Probe(onCreate: () => created++),
            ),
          );
      await tester.pumpWidget(frame(false));
      await tester.pumpWidget(frame(true));
      await tester.pumpWidget(frame(false));
      expect(created, 1);
    });
  });
}

class _Probe extends StatefulWidget {
  const _Probe({required this.onCreate});

  final VoidCallback onCreate;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.onCreate();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
