import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'navigation_guidance.dart';

/// Time between "you have arrived" and the end of the trip: long enough to park
/// and use the parking card.
const Duration kArrivalEndDelay = Duration(minutes: 2);

/// Driving this far from the destination again means the trip is not over
/// (looking for a parking space, or only passing by).
const double kLeftDestinationMeters = 150;

/// Outside a trip the app only talks while it is on screen. During a trip it
/// keeps talking with the screen locked or another app in front.
bool voiceAllowed({
  required bool navigating,
  required AppLifecycleState? lifecycle,
}) =>
    navigating ||
    lifecycle == null ||
    lifecycle == AppLifecycleState.resumed ||
    lifecycle == AppLifecycleState.inactive;

bool reachedDestination({
  required double crowMeters,
  required bool onArriveStep,
  required double metersToManeuver,
  required bool offRoute,
  double? accuracy,
}) {
  if ((accuracy ?? 0) >= kArriveAccuracyMeters) return false;
  if (crowMeters <= kArriveCrowMeters) return true;
  // The destination can sit back from the road: the end of the route counts.
  return onArriveStep && !offRoute && metersToManeuver <= kArriveCrowMeters;
}

/// Ends a trip on its own once the destination has been reached.
class TripArrival {
  TripArrival({required this.onEnd});

  final void Function() onEnd;
  Timer? _timer;

  bool get arrived => _timer != null;

  /// Returns true only on the update where the vehicle arrives.
  bool update({required bool reached, required double crowMeters}) {
    if (arrived) {
      if (crowMeters > kLeftDestinationMeters) reset();
      return false;
    }
    if (!reached) return false;
    _timer = Timer(kArrivalEndDelay, () {
      _timer = null;
      onEnd();
    });
    return true;
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
  }
}
