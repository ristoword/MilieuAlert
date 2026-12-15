import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:milieu_alert/services/trip_arrival.dart';

void main() {
  group('voiceAllowed', () {
    test('a trip keeps talking in the background', () {
      expect(
        voiceAllowed(navigating: true, lifecycle: AppLifecycleState.paused),
        isTrue,
      );
    });

    test('without a trip the app is silent once it is off screen', () {
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        expect(voiceAllowed(navigating: false, lifecycle: state), isFalse);
      }
      expect(
        voiceAllowed(navigating: false, lifecycle: AppLifecycleState.resumed),
        isTrue,
      );
    });
  });

  group('reachedDestination', () {
    bool reached(double crow,
            {bool arrive = false,
            double toManeuver = 500,
            bool offRoute = false,
            double? accuracy = 8}) =>
        reachedDestination(
          crowMeters: crow,
          onArriveStep: arrive,
          metersToManeuver: toManeuver,
          offRoute: offRoute,
          accuracy: accuracy,
        );

    test('close to the destination', () {
      expect(reached(30), isTrue);
      expect(reached(120), isFalse);
    });

    test('end of the route counts when the address is back from the road', () {
      expect(reached(70, arrive: true, toManeuver: 10), isTrue);
      expect(reached(70, arrive: true, toManeuver: 10, offRoute: true), isFalse);
    });

    test('a poor GPS fix does not end a trip', () {
      expect(reached(10, accuracy: 90), isFalse);
    });
  });

  group('TripArrival', () {
    testWidgets('ends the trip after the delay, once', (tester) async {
      var ended = 0;
      final arrival = TripArrival(onEnd: () => ended++);
      expect(arrival.update(reached: true, crowMeters: 20), isTrue);
      expect(arrival.update(reached: true, crowMeters: 20), isFalse);
      await tester.pump(kArrivalEndDelay - const Duration(seconds: 1));
      expect(ended, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(ended, 1);
      expect(arrival.arrived, isFalse);
    });

    testWidgets('driving away again keeps the trip', (tester) async {
      var ended = 0;
      final arrival = TripArrival(onEnd: () => ended++);
      arrival.update(reached: true, crowMeters: 20);
      arrival.update(reached: false, crowMeters: 300);
      expect(arrival.arrived, isFalse);
      await tester.pump(kArrivalEndDelay);
      expect(ended, 0);
    });
  });
}
