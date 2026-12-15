import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/hazard_strings.dart';
import '../models/navigation_models.dart';
import '../models/zone_status.dart';
import '../services/geo_utils.dart';
import '../services/trip_arrival.dart';
import '../services/tts_service.dart';
import 'hazard_provider.dart';
import 'location_provider.dart';
import 'navigation_provider.dart';
import 'settings_provider.dart';
import 'zone_event_provider.dart';

final ttsServiceProvider = Provider<TtsService>((ref) {
  final tts = TtsService();
  ref.onDispose(() {
    tts.stop();
  });
  return tts;
});

/// Turn-by-turn and alert speech. During a trip it also runs in the background;
/// otherwise only while the app is on screen.
final voiceGuidanceProvider = Provider<VoiceGuidance>((ref) {
  final guidance = VoiceGuidance(ref);
  ref.listen<LocationState>(locationProvider, guidance.onLocation);
  ref.listen<HazardState>(hazardProvider, guidance.onHazards);
  ref.listen<NavigationState>(navigationProvider, guidance.onNavigation);
  ref.listen<ZoneEvent?>(zoneEventProvider, guidance.onZoneEvent);
  final lifecycle = AppLifecycleListener(
    onHide: guidance.onAppHidden,
    onDetach: guidance.onAppClosed,
  );
  ref.onDispose(lifecycle.dispose);
  ref.onDispose(guidance.dispose);
  return guidance;
});

class VoiceGuidance {
  VoiceGuidance(this._ref);

  final Ref _ref;
  final Set<String> _spoken = {};
  DateTime? _lastSpeakAt;
  final Map<String, _ProximityVoiceTracker> _proximityTrackers = {};
  String? _activeCameraTrackerId;
  String? _activeLezTrackerId;
  late final TripArrival _arrival = TripArrival(onEnd: _endTrip);

  static const List<int> _proximityBuckets = [750, 400, 200, 100];
  /// Low emission zone heads-up: one far notice, one close notice.
  static const List<int> _zoneBuckets = [500, 150];
  static const double _proximityMaxMeters = 800;

  TtsService get _tts => _ref.read(ttsServiceProvider);
  String get _lang => _ref.read(localeProvider).languageCode;
  void dispose() {
    _arrival.reset();
    _tts.stop();
  }

  void onAppHidden() {
    if (!_ref.read(navigationProvider).navigating) _tts.stop();
  }

  /// The app was closed, not just put in the background: end the trip too.
  void onAppClosed() {
    _arrival.reset();
    if (_ref.read(navigationProvider).navigating) _endTrip();
    _tts.stop();
  }

  void _endTrip() =>
      _ref.read(navigationProvider.notifier).stopNavigation();

  /// Silent in the background without a trip, and after arriving.
  bool get _mayTalk =>
      !_arrival.arrived &&
      voiceAllowed(
        navigating: _ref.read(navigationProvider).navigating,
        lifecycle: WidgetsBinding.instance.lifecycleState,
      );

  void _checkArrival(
      LocationState loc, LiveNavInfo? live, NavigationState nav) {
    final dest = nav.destination;
    final lat = loc.latitude;
    final lon = loc.longitude;
    if (live == null || dest == null || lat == null || lon == null) return;
    // Leaving the car at a drop-off point is not the end: a walk follows.
    if (nav.usingDropOff && !nav.walkLegActive) return;
    final crow = haversineMeters(lat, lon, dest.lat, dest.lon);
    final onArriveStep = live.currentStep?.type == 'arrive';
    final reached = reachedDestination(
      crowMeters: crow,
      onArriveStep: onArriveStep,
      metersToManeuver: live.metersToManeuver,
      offRoute: live.offRoute,
      accuracy: loc.accuracy,
    );
    // Say it before muting, unless the last turn prompt already did.
    if (reached && !_arrival.arrived && !onArriveStep) {
      _speak(
        'turn-arrived',
        _t(it: 'Sei arrivato', nl: 'Je bent er', en: 'You have arrived'),
        critical: true,
        skipCooldown: true,
      );
    }
    _arrival.update(reached: reached, crowMeters: crow);
  }

  void onLocation(LocationState? prev, LocationState next) {
    _maybeSpeakLez(prev?.nearestZone, next.nearestZone);

    final nav = _ref.read(navigationProvider);
    LiveNavInfo? live;
    if (next.latitude != null && next.longitude != null) {
      live = _ref.read(navigationProvider.notifier).liveInfo(
            next.latitude!,
            next.longitude!,
            heading: next.heading,
            accuracy: next.accuracy,
            speedMps: next.speed,
          );
    }
    if (nav.navigating) {
      if (_arrival.arrived) {
        _checkArrival(next, live, nav);
        return;
      }
      if (nav.recalculating || live?.offRoute == true) {
        _speak(
          'reroute',
          _t(
            it: 'Ricalcolo percorso',
            nl: 'Route opnieuw berekend',
            en: 'Recalculating route',
          ),
          critical: true,
          skipCooldown: true,
        );
      } else {
        _spoken.remove('reroute');
        _maybeSpeakTurn(live, nav, speedMps: next.speed);
      }
      _checkArrival(next, live, nav);
    }
    if (nav.mode.isCar) {
      _maybeSpeakCamera(live?.nextCamera, live?.nextCameraMeters);
    }
    _maybeSpeakIncomingHazards();
  }

  void _maybeSpeakIncomingHazards() {
    final incoming = _ref.read(hazardProvider).incoming;
    final active = {for (final r in incoming) r.id};
    for (final id in _proximityTrackers.keys.toList()) {
      if (id.startsWith('haz-') && !active.contains(id.substring(4))) {
        _clearProximityTracker(id);
      }
    }
    for (final report in incoming) {
      final meters = report.distanceMeters;
      if (meters == null || meters > _proximityMaxMeters) {
        _clearProximityTracker('haz-${report.id}');
        continue;
      }
      final dist = formatDistance(meters);
      final title = HazardStrings(_lang).bannerTitle(report.type, dist);
      unawaited(
        _speakProximityAlert(
          trackerId: 'haz-${report.id}',
          meters: meters,
          text: title,
          critical: meters <= 120,
        ),
      );
    }
  }

  void onHazards(HazardState? prev, HazardState next) {
    final seen = {for (final r in prev?.incoming ?? const []) r.id};
    for (final report in next.incoming) {
      if (seen.contains(report.id)) continue;
      final meters = report.distanceMeters;
      if (meters == null || meters > _proximityMaxMeters) continue;
      final dist = formatDistance(meters);
      final title = HazardStrings(_lang).bannerTitle(report.type, dist);
      unawaited(
        _speakProximityAlert(
          trackerId: 'haz-${report.id}',
          meters: meters,
          text: title,
          critical: meters <= 120,
        ),
      );
    }
  }

  void onNavigation(NavigationState? prev, NavigationState next) {
    if (!next.navigating ||
        prev?.destination != next.destination ||
        prev?.walkLegActive != next.walkLegActive) {
      _arrival.reset();
    }
    if (prev?.navigating == true && !next.navigating) {
      _spoken.removeWhere((k) =>
          k.startsWith('turn-') ||
          k == 'reroute' ||
          k == 'walk-leg');
      _proximityTrackers.clear();
      _activeCameraTrackerId = null;
      _activeLezTrackerId = null;
    }
    if (next.recalculating && prev?.recalculating != true) {
      _spoken.remove('reroute');
      _speak(
        'reroute',
        _t(
          it: 'Ricalcolo percorso',
          nl: 'Route opnieuw berekend',
          en: 'Recalculating route',
        ),
        critical: true,
        skipCooldown: true,
      );
    }
    if (next.walkLegActive && prev?.walkLegActive != true) {
      final walk = formatDistance(next.walkMeters);
      _speak(
        'walk-leg',
        _t(
          it: 'Lascia l’auto e cammina $walk',
          nl: 'Laat de auto achter en loop $walk',
          en: 'Leave the car and walk $walk',
        ),
        critical: true,
        skipCooldown: true,
      );
    }
    if (prev?.routeDistanceMeters != next.routeDistanceMeters ||
        prev?.steps != next.steps) {
      _spoken.removeWhere((k) => k.startsWith('turn-'));
    }
    final seen = {for (final a in prev?.alerts ?? const []) a.id};
    for (final alert in next.alerts) {
      if (seen.contains(alert.id)) continue;
      if (alert.kind == RouteAlertKind.newCamera ||
          alert.kind == RouteAlertKind.newZone) {
        continue;
      }
      _speak('alert-${alert.id}', alert.message);
    }
  }

  void _maybeSpeakTurn(LiveNavInfo? live, NavigationState nav,
      {double? speedMps}) {
    final step = live?.currentStep;
    if (step == null || live == null) return;
    if (live.offRoute || nav.recalculating) return;
    if (!step.isManeuver && step.lanes.isEmpty) return;
    if (step.type == 'arrive' && nav.usingDropOff && !nav.walkLegActive) {
      return;
    }
    final meters = live.metersToManeuver;
    // Calm cadence: one heads-up (200 m), the maneuver itself, and an early
    // 400 m notice only at road speed (>= 50 km/h).
    final fast = (speedMps ?? 0) * 3.6 >= 50;
    final bucket = meters <= 40
        ? 'now'
        : meters <= 200
            ? 'mid200'
            : (meters <= 400 && fast)
                ? 'far400'
                : null;
    if (bucket == null) return;
    final key = 'turn-${live.stepIndex}-$bucket';
    final text = _turnPhrase(step, bucket, meters);
    _speak(key, text, critical: bucket == 'now', skipCooldown: true);
  }

  void onZoneEvent(ZoneEvent? prev, ZoneEvent? next) {
    if (next == null || next.seq == prev?.seq) return;
    final name = next.zoneName;
    final String text;
    switch (next.kind) {
      case ZoneEventKind.entered:
        text = next.allowed
            ? _t(
                it: 'Sei entrato in $name. Veicolo autorizzato',
                nl: 'Je bent $name binnengereden. Voertuig toegestaan',
                en: 'You entered $name. Vehicle allowed',
              )
            : _t(
                it: 'Attenzione. Sei entrato in $name. Veicolo non autorizzato',
                nl: 'Let op. Je bent $name binnengereden. Voertuig niet toegestaan',
                en: 'Warning. You entered $name. Vehicle not allowed',
              );
      case ZoneEventKind.dwell:
        text = _t(
          it: 'Sei fermo in $name da più di 2 minuti',
          nl: 'Je staat al meer dan 2 minuten stil in $name',
          en: 'You have been stopped in $name for over 2 minutes',
        );
      case ZoneEventKind.exited:
        text = _t(
          it: 'Sei uscito da $name',
          nl: 'Je hebt $name verlaten',
          en: 'You left $name',
        );
    }
    _speak(
      'zone-${next.seq}',
      text,
      critical: !next.allowed && next.kind != ZoneEventKind.exited,
      skipCooldown: true,
    );
  }

  void _maybeSpeakLez(ZoneProximity? prev, ZoneProximity? next) {
    if (next == null || next.status == ZoneStatus.safe) {
      if (_activeLezTrackerId != null) {
        _clearProximityTracker(_activeLezTrackerId!);
        _activeLezTrackerId = null;
      }
      return;
    }
    // Inside-zone speech is event based (enter / stopped 2 min / exit), see
    // onZoneEvent. Only the "approaching" heads-up is handled here, once per
    // distance bucket (no periodic repeats).
    if (next.status != ZoneStatus.approaching) {
      if (_activeLezTrackerId != null) {
        _clearProximityTracker(_activeLezTrackerId!);
        _activeLezTrackerId = null;
      }
      return;
    }
    final trackerId = 'lez-${next.zoneId}-${next.status.name}';
    if (_activeLezTrackerId != null && _activeLezTrackerId != trackerId) {
      _clearProximityTracker(_activeLezTrackerId!);
    }
    _activeLezTrackerId = trackerId;

    final dist = formatDistance(next.distanceMeters);
    final text = _t(
      it: 'Milieuzone tra $dist. ${next.zoneName}',
      nl: 'Milieuzone over $dist. ${next.zoneName}',
      en: 'Low emission zone in $dist. ${next.zoneName}',
    );
    unawaited(
      _speakProximityAlert(
        trackerId: trackerId,
        meters: next.distanceMeters ?? _proximityMaxMeters,
        text: text,
        buckets: _zoneBuckets,
      ),
    );
  }

  void _maybeSpeakCamera(SpeedCamera? camera, double? meters) {
    if (camera == null || meters == null || meters > _proximityMaxMeters) {
      if (_activeCameraTrackerId != null) {
        _clearProximityTracker(_activeCameraTrackerId!);
        _activeCameraTrackerId = null;
      }
      return;
    }
    final trackerId = 'cam-${camera.id}';
    if (_activeCameraTrackerId != null && _activeCameraTrackerId != trackerId) {
      _clearProximityTracker(_activeCameraTrackerId!);
    }
    _activeCameraTrackerId = trackerId;

    final dist = formatDistance(meters);
    final limit = camera.maxspeed;
    final limitBit = (limit != null && limit.isNotEmpty)
        ? _t(it: '. Limite $limit', nl: '. Limiet $limit', en: '. Limit $limit')
        : '';
    final text = _t(
      it: 'Autovelox tra $dist$limitBit',
      nl: 'Flitser over $dist$limitBit',
      en: 'Speed camera in $dist$limitBit',
    );
    unawaited(
      _speakProximityAlert(
        trackerId: trackerId,
        meters: meters,
        text: text,
        critical: meters <= 120,
      ),
    );
  }

  String _turnPhrase(NavStep step, String bucket, double meters) {
    final action = _maneuver(_lang, step);
    if (step.type == 'arrive') {
      return _t(it: 'Sei arrivato', nl: 'Je bent er', en: 'You have arrived');
    }
    if (bucket == 'now') {
      return _t(it: 'Adesso, $action', nl: 'Nu, $action', en: 'Now, $action');
    }
    final dist = formatDistance(meters);
    return _t(
      it: 'Tra $dist, $action',
      nl: 'Over $dist, $action',
      en: 'In $dist, $action',
    );
  }

  String _maneuver(String lang, NavStep step) {
    if (lang == 'nl') return _maneuverNl(step);
    if (lang == 'en') return _maneuverEn(step);
    return step.maneuverIt;
  }

  String _maneuverEn(NavStep step) {
    switch (step.turnType) {
      case 'arrive':
        return 'you have arrived';
      case 'roundabout':
      case 'rotary':
        return 'enter the roundabout';
      case 'exit roundabout':
        return 'exit the roundabout';
      case 'merge':
        return 'merge';
      case 'fork':
        return step.modifier.contains('left') ? 'keep left' : 'keep right';
      case 'on ramp':
        return 'take the ramp';
      case 'off ramp':
      case 'exit':
        return 'take the exit';
      case 'turn':
        if (step.modifier.contains('uturn')) return 'make a U-turn';
        if (step.modifier == 'straight') return 'continue straight';
        if (step.modifier.contains('slight left')) return 'keep left';
        if (step.modifier.contains('slight right')) return 'keep right';
        if (step.modifier.contains('left')) return 'turn left';
        if (step.modifier.contains('right')) return 'turn right';
        return 'turn';
      default:
        return 'continue';
    }
  }

  String _maneuverNl(NavStep step) {
    switch (step.turnType) {
      case 'arrive':
        return 'je bent er';
      case 'roundabout':
      case 'rotary':
        return 'rij de rotonde op';
      case 'exit roundabout':
        return 'verlaat de rotonde';
      case 'merge':
        return 'voeg in';
      case 'fork':
        return step.modifier.contains('left')
            ? 'houd links aan'
            : 'houd rechts aan';
      case 'on ramp':
        return 'neem de oprit';
      case 'off ramp':
      case 'exit':
        return 'neem de afrit';
      case 'turn':
        if (step.modifier.contains('uturn')) return 'keer om';
        if (step.modifier == 'straight') return 'rechtdoor';
        if (step.modifier.contains('slight left')) return 'houd links aan';
        if (step.modifier.contains('slight right')) return 'houd rechts aan';
        if (step.modifier.contains('left')) return 'linksaf';
        if (step.modifier.contains('right')) return 'rechtsaf';
        return 'afslaan';
      default:
        return 'rechtdoor';
    }
  }

  String _t({required String it, required String nl, required String en}) {
    switch (_lang) {
      case 'nl':
        return nl;
      case 'en':
        return en;
      default:
        return it;
    }
  }

  Future<void> preview() {
    final sample = _t(
      it: 'Gira a destra tra 200 metri',
      nl: 'Over 200 meter rechtsaf',
      en: 'Turn right in 200 meters',
    );
    return _tts.speak(
      sample,
      languageCode: _lang,
      critical: true,
    );
  }

  void _clearProximityTracker(String trackerId) {
    _proximityTrackers.remove(trackerId);
  }

  Future<void> _speakProximityAlert({
    required String trackerId,
    required double meters,
    required String text,
    double maxRange = _proximityMaxMeters,
    bool critical = false,
    List<int> buckets = _proximityBuckets,
  }) async {
    if (text.trim().isEmpty || !_mayTalk) return;
    if (meters > maxRange) {
      _clearProximityTracker(trackerId);
      return;
    }

    final tracker =
        _proximityTrackers.putIfAbsent(trackerId, _ProximityVoiceTracker.new);
    final now = DateTime.now();

    // Smallest bucket that still contains the distance; farther than the
    // widest bucket stays silent until the vehicle gets inside it.
    int? bucketHit;
    for (final b in buckets) {
      if (meters <= b) bucketHit = b;
    }
    if (bucketHit == null) return;

    // One announcement per bucket: no timed repeats (they sounded nagging).
    if (tracker.bucketsSpoken.contains(bucketHit)) return;

    var speakCritical = critical;
    if (_tts.speaking && !speakCritical) return;
    if (speakCritical && _tts.speaking) {
      await _tts.stop();
    }

    tracker.bucketsSpoken.add(bucketHit);
    tracker.lastSpokenAt = now;
    _lastSpeakAt = now;

    await _tts.speak(
      text,
      languageCode: _lang,
      critical: speakCritical,
    );
  }

  Future<void> _speak(
    String key,
    String text, {
    bool critical = false,
    bool skipCooldown = false,
  }) async {
    if (text.trim().isEmpty || !_mayTalk) return;
    if (_spoken.contains(key)) return;
    final now = DateTime.now();
    if (!critical &&
        !skipCooldown &&
        _lastSpeakAt != null &&
        now.difference(_lastSpeakAt!) < const Duration(seconds: 5)) {
      return;
    }
    _spoken.add(key);
    if (_spoken.length > 100) {
      _spoken.remove(_spoken.first);
    }
    _lastSpeakAt = now;
    await _tts.speak(
      text,
      languageCode: _lang,
      critical: critical,
    );
  }
}

class _ProximityVoiceTracker {
  final Set<int> bucketsSpoken = {};
  DateTime? lastSpokenAt;
}
