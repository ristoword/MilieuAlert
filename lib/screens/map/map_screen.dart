import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';
import 'package:latlong2/latlong.dart';

import '../../core/constants.dart';
import '../../core/theme.dart';
import '../../core/widgets/main_bottom_nav.dart';
import '../../models/emission_zone.dart';
import '../../models/navigation_models.dart';
import '../../models/poi_category.dart';
import '../../models/zone_status.dart';
import '../../models/saved_places.dart';
import '../../models/hazard_report.dart';
import '../../l10n/hazard_strings.dart';
import '../../l10n/l10n_ext.dart';
import '../../providers/ai_assist_provider.dart';
import '../../providers/favorites_provider.dart';
import '../../providers/hazard_provider.dart';
import '../../providers/live_hud_provider.dart';
import '../../providers/location_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/voice_guidance_provider.dart';
import '../../providers/wake_lock_provider.dart';
import '../../services/wake_lock.dart';
import '../../providers/push_provider.dart';
import '../../providers/remote_config_provider.dart';
import '../../providers/zone_event_provider.dart';
import '../../providers/zone_provider.dart';
import '../../providers/entitlement_provider.dart';
import '../../core/widgets/paywall.dart';
import '../../services/geo_utils.dart';
import '../../services/navigation_guidance.dart';
import 'widgets/ai_assist_sheet.dart';
import 'widgets/ai_hint_banner.dart';
import 'widgets/alert_banner.dart';
import 'widgets/apple_eta_tray.dart';
import 'widgets/apple_guidance_card.dart';
import 'widgets/driver_map_frame.dart';
import 'widgets/favorites_panel.dart';
import 'widgets/hazard_detail_sheet.dart';
import 'widgets/incident_banners.dart';
import 'widgets/map_compass.dart';
import 'widgets/map_pins.dart';
import 'widgets/mapbox_drive_map.dart';
import 'widgets/parking_prompt.dart';
import 'widgets/report_sheet.dart';
import 'widgets/search_sheet.dart';
import 'widgets/transient_alert.dart';

/// True when the camera change came from a pan, pinch, or two-finger rotate.
/// Programmatic GPS/follow moves must not match, or heading-up is paused.
bool isUserMapCameraGesture(MapEventSource source) {
  switch (source) {
    case MapEventSource.onDrag:
    case MapEventSource.dragStart:
    case MapEventSource.dragEnd:
    case MapEventSource.onMultiFinger:
    case MapEventSource.multiFingerGestureStart:
    case MapEventSource.multiFingerEnd:
    case MapEventSource.cursorKeyboardRotation:
    case MapEventSource.flingAnimationController:
      return true;
    default:
      return false;
  }
}

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key, this.openNavigation = false});

  /// When true (`/map?nav=1`), focus the A→B destination field.
  final bool openNavigation;

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _distance = Distance();

  final MapController _mapController = MapController();
  // Kept from initState: `ref` must not be used once the screen is disposed.
  late final LocationNotifier _location;
  late final HazardNotifier _hazards;
  // Retries tiles that fail on a weak mobile connection or a busy server.
  final NetworkTileProvider _tiles = NetworkTileProvider(
    httpClient: RetryClient(
      http.Client(),
      retries: 4,
      when: (r) => const {408, 429, 500, 502, 503, 504}.contains(r.statusCode),
      whenError: (_, __) => true,
    ),
  );
  final TextEditingController _originCtrl = TextEditingController();
  final TextEditingController _destCtrl = TextEditingController();
  final FocusNode _originFocus = FocusNode();
  final FocusNode _destFocus = FocusNode();
  bool _movedToUser = false;
  bool _sheetExpanded = false;
  bool _trayExpanded = false;
  bool _wasGuiding = false;
  bool _tilt3d = false;
  bool _userSetMapMode = false;
  bool _headingUp = false;
  bool _mapReady = false;
  double _lastAutoRotation = 0;
  double? _lastRouteBearing;
  LatLng? _lastAutoCenter;
  double? _pendingZoom;
  // Mapbox map: bumped to show the whole route.
  int _mbxOverviewSeq = 0;
  bool get _useMapbox {
    final remote = ref.read(remoteMapboxProvider);
    return mapboxAvailable &&
        ref.read(useMapboxProvider) &&
        remote.ready &&
        remote.allowed;
  }
  Timer? _northUpPeek;
  Timer? _followResume;
  static const _followResumeDelay = Duration(seconds: 5);
  static const _puckScreenOffset = Offset(0, 118);

  // The tile proxy serves the same OSM raster for light and dark, so the app
  // restyles it: a calmer, slightly desaturated look by day and a real night
  // palette (inverted, blue-tinted) by night.
  static const List<double> _softTileMatrix = [
    0.86, 0.12, 0.02, 0, 6, //
    0.05, 0.93, 0.02, 0, 6,
    0.05, 0.12, 0.83, 0, 10,
    0, 0, 0, 1, 0,
  ];
  static const List<double> _nightTileMatrix = [
    -0.62, 0, 0, 0, 200, //
    0, -0.62, 0, 0, 205,
    0, 0, -0.58, 0, 228,
    0, 0, 0, 1, 0,
  ];

  // Smooth course-up camera: glide between GPS fixes instead of jumping.
  late final AnimationController _camAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  )..addListener(_onCamTick);
  LatLng? _animFrom;
  LatLng? _animTo;
  double _animFromBearing = 0;
  double _animToBearing = 0;
  double _animZoom = 16;
  LatLng? _animCur;
  double _animCurBearing = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _location = ref.read(locationProvider.notifier);
    _hazards = ref.read(hazardProvider.notifier);
    _originCtrl.text = 'La mia posizione';
    _originFocus.addListener(() {
      if (_originFocus.hasFocus) {
        ref.read(navigationProvider.notifier).setActiveField(SearchField.origin);
        _expandSheetForInput();
      }
    });
    _destFocus.addListener(() {
      if (_destFocus.hasFocus) {
        ref
            .read(navigationProvider.notifier)
            .setActiveField(SearchField.destination);
        _expandSheetForInput();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _originCtrl.text = l10nOf(context).myLocation;
      final locN = ref.read(locationProvider.notifier);
      locN.startTracking();
      locN.setFollow(true);
      locN.liveFix.addListener(_onLiveFix);
      ref.read(liveHudProvider);
      ref.read(entitlementProvider.notifier).refresh();
      final loc = ref.read(locationProvider);
      // Driver reports are free for everybody.
      ref.read(hazardProvider.notifier).start(
            lat: loc.latitude,
            lon: loc.longitude,
          );
      if (widget.openNavigation) _enterNavMode();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(locationProvider.notifier).startTracking(restart: true);
      unawaited(ref.read(remoteMapboxProvider.notifier).refresh());
      // Back from another app: ask again for the screen to stay on.
      if (ref.read(navigationProvider).navigating) {
        unawaited(acquireScreenWakeLock());
      }
    } else if (state == AppLifecycleState.paused) {
      // Does nothing unless the user switched on alerts for a closed app.
      unawaited(ref.read(pushProvider.notifier).saveLastArea());
    }
  }

  @override
  void didUpdateWidget(MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.openNavigation && !oldWidget.openNavigation) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _enterNavMode();
      });
    }
  }

  void _enterNavMode() {
    ref.read(navigationProvider.notifier).setActiveField(SearchField.destination);
    setState(() => _sheetExpanded = true);
    _destFocus.requestFocus();
  }

  void _expandSheetForInput() {
    if (_sheetExpanded) return;
    setState(() => _sheetExpanded = true);
  }

  void _onLiveFix() {
    if (!mounted) return;
    final fix = ref.read(locationProvider.notifier).liveFix.value;
    if (fix == null) return;
    ref.read(hazardProvider.notifier).updateAnchor(fix.lat, fix.lon);
    final nav = ref.read(navigationProvider);
    if (nav.navigating &&
        ref.read(locationProvider).follow &&
        _mapReady) {
      _syncCameraToLiveFix(fix);
    }
  }

  void _syncCameraToLiveFix(LiveGpsFix fix, {double? zoom}) {
    if (!_movedToUser || ref.read(locationProvider).follow) {
      final z = zoom ?? (_movedToUser ? null : 16.0);
      _movedToUser = true;
      _moveToUser(
        fix.lat,
        fix.lon,
        zoom: z,
        headingHint: fix.heading,
        speedMps: fix.speedMps,
      );
    }
  }

  void _applyLiveCamera({double? zoom}) {
    final fix = ref.read(locationProvider.notifier).liveFix.value;
    if (fix != null) {
      _syncCameraToLiveFix(fix, zoom: zoom);
      return;
    }
    final loc = ref.read(locationProvider);
    if (loc.latitude != null && loc.longitude != null) {
      _moveToUser(loc.latitude!, loc.longitude!, zoom: zoom, speedMps: loc.speed);
    }
  }

  double _bearingMaxStepDeg(double? speedMps) {
    final kmh = (speedMps ?? 0) * 3.6;
    if (kmh < kCourseUpHoldBelowKmh) return 25;
    if (kmh < kMinGpsSpeedForCourseHeadingKmh) return 30;
    return 45;
  }

  bool _wantsCourseUp(NavigationState nav) {
    return nav.navigating && nav.mode != TravelMode.transit;
  }

  void _cancelNorthUpPeek() {
    _northUpPeek?.cancel();
    _northUpPeek = null;
  }

  void _cancelFollowResume() {
    _followResume?.cancel();
    _followResume = null;
  }

  void _scheduleFollowResume() {
    _cancelFollowResume();
    _followResume = Timer(_followResumeDelay, () {
      if (!mounted) return;
      final nav = ref.read(navigationProvider);
      if (!nav.navigating) return;
      if (ref.read(locationProvider).follow) return;
      if (_wantsCourseUp(nav)) {
        _startCourseUp();
      } else {
        ref.read(locationProvider.notifier).setFollow(true);
        _applyLiveCamera();
      }
    });
  }

  void _scheduleCourseUpResume() {
    _cancelNorthUpPeek();
    _northUpPeek = Timer(kNorthUpPeekDuration, () {
      if (!mounted) return;
      final nav = ref.read(navigationProvider);
      if (!_wantsCourseUp(nav)) return;
      if (!ref.read(locationProvider).follow) return;
      _startCourseUp();
    });
  }

  void _startCourseUp({double? zoom}) {
    _cancelNorthUpPeek();
    if (!_headingUp) {
      setState(() => _headingUp = true);
    }
    ref.read(locationProvider.notifier).setFollow(true);
    _applyLiveCamera(zoom: zoom);
  }

  void _toggleSheet() {
    setState(() {
      _sheetExpanded = !_sheetExpanded;
      if (!_sheetExpanded) FocusManager.instance.primaryFocus?.unfocus();
    });
  }

  void _toggleTray([bool? expanded]) {
    setState(() {
      _trayExpanded = expanded ?? !_trayExpanded;
    });
  }

  @override
  void dispose() {
    _camAnim.dispose();
    _cancelNorthUpPeek();
    _cancelFollowResume();
    WidgetsBinding.instance.removeObserver(this);
    _location.liveFix.removeListener(_onLiveFix);
    _originCtrl.dispose();
    _destCtrl.dispose();
    _originFocus.dispose();
    _destFocus.dispose();
    _hazards.stop();
    super.dispose();
  }

  void _fitRoute(List<LatLng> route) {
    if (route.length < 2) return;
    if (_useMapbox) {
      setState(() => _mbxOverviewSeq++);
      return;
    }
    _withProgrammaticCamera(() {
      _mapController.fitCamera(
        CameraFit.coordinates(
          coordinates: route,
          padding: _fitPadding(
            EdgeInsets.fromLTRB(36, 120, 36, _trayExpanded ? 240 : 90),
          ),
          maxZoom: 15,
        ),
      );
    });
  }

  /// Padding for camera fits. It never eats most of the screen (landscape,
  /// open keyboard), which would zoom the map out until it looks empty. In 3D
  /// the map is larger than the screen, so the overhang is added on top.
  EdgeInsets _fitPadding(EdgeInsets wanted) {
    final size = MediaQuery.sizeOf(context);
    final v = math.min(1.0, size.height * 0.6 / math.max(wanted.vertical, 1));
    final h = math.min(1.0, size.width * 0.4 / math.max(wanted.horizontal, 1));
    final safe = EdgeInsets.fromLTRB(
      wanted.left * h,
      wanted.top * v,
      wanted.right * h,
      wanted.bottom * v,
    );
    if (!_tilt3d) return safe;
    return safe +
        EdgeInsets.symmetric(
          horizontal: size.width * (kTiltWidthFactor - 1) / 2,
          vertical: size.height * (kTiltHeightFactor - 1) / 2,
        );
  }

  double? _courseForFix(
    double lat,
    double lon, {
    double? headingHint,
    double? speedMps,
  }) {
    final nav = ref.read(navigationProvider);
    final loc = ref.read(locationProvider);
    final fix = ref.read(locationProvider.notifier).liveFix.value;
    return courseUpBearing(
      lat: lat,
      lon: lon,
      gpsHeading: headingHint ?? loc.heading,
      speedMps: speedMps ?? fix?.speedMps ?? loc.speed,
      accuracyMeters: fix?.accuracy ?? loc.accuracy,
      lastRouteBearing: _lastRouteBearing,
      route: nav.hasRoute ? nav.route : const [],
    );
  }

  /// Runs a camera move made by the app and remembers where it left the map,
  /// so a later gesture is measured against it.
  void _withProgrammaticCamera(void Function() fn) {
    try {
      fn();
    } catch (_) {
    } finally {
      try {
        _lastAutoCenter = _mapController.camera.center;
        _lastAutoRotation = _mapController.camera.rotation;
      } catch (_) {}
    }
  }

  void _glideCourseUp(LatLng target, double zoom, double bearing) {
    final from = _animCur ?? target;
    final fromBearing =
        _animCur == null ? bearing : _animCurBearing;
    // Large jumps (first fix, recenter, teleport) snap instead of gliding.
    final jump = _distance(from, target) > 120;
    _animFrom = jump ? target : from;
    _animTo = target;
    _animFromBearing = jump ? bearing : fromBearing;
    _animToBearing = bearing;
    _animZoom = zoom;
    _camAnim.forward(from: 0);
  }

  void _onCamTick() {
    final a = _animFrom, b = _animTo;
    if (a == null || b == null || !_mapReady) return;
    // The driver panned, opened the overview or chose north-up mid-glide.
    if (!_headingUp || !ref.read(locationProvider).follow) {
      _camAnim.stop();
      _animCur = null;
      return;
    }
    final t = Curves.easeOutCubic.transform(_camAnim.value);
    final pos = LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );
    var diff = _animToBearing - _animFromBearing;
    if (diff > 180) diff -= 360;
    if (diff < -180) diff += 360;
    final bearing = ((_animFromBearing + diff * t) % 360 + 360) % 360;
    _animCur = pos;
    _animCurBearing = bearing;
    _withProgrammaticCamera(() {
      _mapController.moveAndRotate(pos, _animZoom, (360 - bearing) % 360);
      _mapController.move(pos, _animZoom, offset: _puckScreenOffset);
    });
  }

  void _moveToUser(
    double lat,
    double lon, {
    double? zoom,
    double? headingHint,
    double? speedMps,
  }) {
    if (!_mapReady) {
      _pendingZoom = zoom ?? _pendingZoom ?? 16;
      return;
    }
    _withProgrammaticCamera(() {
      final z = zoom ?? _mapController.camera.zoom;
      final follow = ref.read(locationProvider).follow;
      final target = LatLng(lat, lon);
      // Course-up is independent of the 2D/3D tilt overlay.
      if (_headingUp && follow) {
        var bearing = _courseForFix(
          lat,
          lon,
          headingHint: headingHint,
          speedMps: speedMps,
        );
        // Map rotation is clockwise-positive: the course that sits at the top
        // of the screen is the NEGATIVE of the camera rotation.
        final prevCourse = ((-_lastAutoRotation) % 360 + 360) % 360;
        bearing ??= _lastRouteBearing ?? prevCourse;
        _lastRouteBearing = bearing;
        bearing = smoothCourseUpBearing(
          bearing,
          prevCourse,
          maxStepDeg: _bearingMaxStepDeg(speedMps),
        );
        bearing = (bearing % 360 + 360) % 360;
        // Rotate around the puck first, then offset so the road ahead
        // fills the screen. Re-assert rotation so a following move()
        // cannot leave the camera north-up.
        _glideCourseUp(target, z, bearing);
        return;
      }
      _animCur = null;
      if (!_headingUp && _mapController.camera.rotation.abs() > 0.4) {
        _mapController.rotate(0);
        _lastAutoRotation = 0;
      }
      if (_tilt3d) {
        _mapController.move(target, z, offset: _puckScreenOffset);
      } else {
        _mapController.move(target, z);
      }
    });
  }

  void _toggle3d() {
    setState(() {
      _userSetMapMode = true;
      _tilt3d = !_tilt3d;
    });
    _applyLiveCamera();
  }

  void _onCompassTap() {
    final nav = ref.read(navigationProvider);
    final follow = ref.read(locationProvider).follow;
    if (!follow) {
      _startCourseUp();
      return;
    }
    // During guidance, heading-up stays the default. Tap peeks north-up,
    // then course-up resumes automatically.
    if (_wantsCourseUp(nav)) {
      if (_headingUp) {
        setState(() => _headingUp = false);
        _withProgrammaticCamera(() {
          _mapController.rotate(0);
          _lastAutoRotation = 0;
        });
        _applyLiveCamera();
        _scheduleCourseUpResume();
      } else {
        _startCourseUp();
      }
      return;
    }
    _cancelNorthUpPeek();
    setState(() => _headingUp = !_headingUp);
    if (!_headingUp) {
      _withProgrammaticCamera(() {
        _mapController.rotate(0);
        _lastAutoRotation = 0;
      });
    }
    _applyLiveCamera();
  }

  void _onUserMapEvent(MapEvent event) {
    // Never blocked while the app is gliding: that is most of the time while
    // driving, and a finger on the map must always win.
    if (!_mapReady) return;
    if (event.source == MapEventSource.mapController ||
        event.source == MapEventSource.fitCamera) {
      return;
    }
    if (!isUserMapCameraGesture(event.source)) return;
    _pauseFollowIfUserPanned(event.camera, source: event.source);
  }

  void _pauseFollowIfUserPanned(
    MapCamera camera, {
    MapEventSource? source,
  }) {
    final loc = ref.read(locationProvider);
    if (!loc.follow) return;
    var paused = false;
    final expected = _lastAutoCenter ??
        (loc.latitude != null && loc.longitude != null
            ? LatLng(loc.latitude!, loc.longitude!)
            : null);
    if (expected != null) {
      final meters = _distance.as(
        LengthUnit.Meter,
        expected,
        camera.center,
      );
      if (meters > 28) paused = true;
    }
    final rotated = source == null ||
        source == MapEventSource.onMultiFinger ||
        source == MapEventSource.multiFingerGestureStart ||
        source == MapEventSource.multiFingerEnd ||
        source == MapEventSource.cursorKeyboardRotation;
    if (rotated && headingDeltaDeg(camera.rotation, _lastAutoRotation) > 7) {
      paused = true;
    }
    if (paused) {
      _cancelNorthUpPeek();
      ref.read(locationProvider.notifier).setFollow(false);
      if (_wantsCourseUp(ref.read(navigationProvider))) {
        _scheduleFollowResume();
      }
    }
  }

  /// The driver moved the Mapbox map: stop following, like on the old map.
  void _onMapboxGesture() {
    if (!ref.read(locationProvider).follow) return;
    _cancelNorthUpPeek();
    ref.read(locationProvider.notifier).setFollow(false);
    if (_wantsCourseUp(ref.read(navigationProvider))) {
      _scheduleFollowResume();
    }
  }

  Widget _recenterButton(bool follow) {
    return _RoundMapButton(
      icon: follow ? Icons.gps_fixed : Icons.gps_not_fixed,
      tooltip: follow ? l10nOf(context).centered : l10nOf(context).recenter,
      emphasized: !follow,
      onTap: _recenter,
    );
  }

  Widget _sideMapButtons(bool follow) {
    final l10n = HazardStrings.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MapCompassButton(
          controller: _mapController,
          headingUp: _headingUp,
          northUpTooltip: l10n.compassNorthUp,
          headingUpTooltip: l10n.compassHeadingUp,
          onTap: _onCompassTap,
        ),
        const SizedBox(height: 8),
        _RoundMapButton(
          icon: _tilt3d ? Icons.threed_rotation : Icons.map_outlined,
          tooltip: _tilt3d ? l10n.toggle3d : l10n.toggle2d,
          emphasized: _tilt3d,
          label: _tilt3d ? '3D' : '2D',
          onTap: _toggle3d,
        ),
        const SizedBox(height: 8),
        _RoundMapButton(
          icon: Icons.campaign_outlined,
          tooltip: l10n.nearbyFeed,
          onTap: () => showHazardFeedSheet(context),
        ),
        const SizedBox(height: 8),
        _RoundMapButton(
          icon: Icons.local_parking_rounded,
          tooltip: l10nOf(context).parkingTooltip,
          onTap: () => launchEasyPark(context),
        ),
        const SizedBox(height: 8),
        _recenterButton(follow),
        const SizedBox(height: 10),
        Material(
          color: const Color(0xFFFF9F0A),
          shape: const CircleBorder(),
          elevation: 3,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => showHazardReportSheet(context, ref),
            child: const SizedBox(
              width: 56,
              height: 56,
              child: Icon(Icons.add, color: Colors.white, size: 32),
            ),
          ),
        ),
      ],
    );
  }

  void _fitPois(List<PlaceHit> hits, LocationState location) {
    if (hits.isEmpty) return;
    ref.read(locationProvider.notifier).setFollow(false);
    final pts = hits.map((h) => LatLng(h.lat, h.lon)).toList();
    if (location.latitude != null && location.longitude != null) {
      pts.add(LatLng(location.latitude!, location.longitude!));
    }
    _withProgrammaticCamera(() {
      _mapController.fitCamera(
        CameraFit.coordinates(
          coordinates: pts,
          padding: _fitPadding(const EdgeInsets.fromLTRB(40, 80, 40, 280)),
          maxZoom: 15,
        ),
      );
    });
  }

  void _showOverview() {
    final nav = ref.read(navigationProvider);
    ref.read(locationProvider.notifier).setFollow(false);
    _fitRoute(nav.route);
    setState(() => _trayExpanded = true);
  }

  void _recenter() {
    _cancelFollowResume();
    final nav = ref.read(navigationProvider);
    ref.read(locationProvider.notifier).setFollow(true);
    ref.read(locationProvider.notifier).startTracking();
    if (_wantsCourseUp(nav)) {
      _startCourseUp(zoom: 16);
      return;
    }
    _applyLiveCamera(zoom: 16);
  }

  @override
  Widget build(BuildContext context) {
    final locOnce = ref.read(locationProvider);
    final zonesAsync = ref.watch(zonesProvider);
    final nav = ref.watch(navigationProvider);
    final follow = ref.watch(locationProvider.select((s) => s.follow));
    ref.watch(voiceGuidanceProvider);
    ref.watch(screenWakeLockProvider);
    // A trip may end with the screen locked: remember where it ended.
    ref.listen<bool>(navigationProvider.select((s) => s.navigating),
        (was, now) {
      if (was == true && !now) {
        // The trip can also end on its own, on arrival.
        _originCtrl.text = l10nOf(context).myLocation;
        _destCtrl.clear();
        unawaited(ref.read(pushProvider.notifier).saveLastArea());
      }
    });
    // Speed-camera data depends on the subscription: refresh when it changes.
    ref.listen<bool>(navigatorOnlyProvider, (_, __) {
      _hazards.subscriptionChanged();
    });
    final entitlement = ref.watch(entitlementProvider);
    final premium = entitlement.fullAccess;
    ref.listen<LiveHudController>(liveHudProvider, (_, __) {
      if (!mounted) return;
      final snap = ref.read(liveHudProvider).snapshot;
      final fix = snap.fix;
      if (fix == null || !snap.follow) return;
      _syncCameraToLiveFix(fix);
    });
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final remoteMbx = ref.watch(remoteMapboxProvider);
    final useMbx = mapboxAvailable &&
        ref.watch(useMapboxProvider) &&
        remoteMbx.ready &&
        remoteMbx.allowed;
    final topPad = MediaQuery.of(context).padding.top;

    ref.listen(navigationProvider, (prev, next) {
      if (next.originIsMyLocation &&
          (prev == null || !prev.originIsMyLocation) &&
          !_originFocus.hasFocus) {
        _originCtrl.text = l10nOf(context).myLocation;
      } else if (!next.originIsMyLocation &&
          next.origin != null &&
          next.origin!.label != prev?.origin?.label &&
          !_originFocus.hasFocus) {
        _originCtrl.text = next.origin!.label;
      }
      if (next.destination != null &&
          next.destination!.label != prev?.destination?.label &&
          !_destFocus.hasFocus) {
        _destCtrl.text = next.destination!.label;
      }
      if (next.nearbyResults.isNotEmpty &&
          next.nearbyResults != prev?.nearbyResults) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _fitPois(next.nearbyResults, ref.read(locationProvider));
        });
      }
      final startedGuiding = next.navigating && prev?.navigating != true;
      final gotRouteWhileGuiding =
          next.navigating && next.hasRoute && prev?.hasRoute != true;
      if ((startedGuiding || gotRouteWhileGuiding) && _wantsCourseUp(next)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _startCourseUp(zoom: 16);
        });
      }
      if (!next.hasRoute) return;
      final routeChanged = prev?.selectedRoute != next.selectedRoute ||
          prev?.routeDistanceMeters != next.routeDistanceMeters ||
          prev?.destination?.label != next.destination?.label;
      if (routeChanged && !next.navigating) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          // Otherwise the next GPS tick snaps away from the route preview.
          ref.read(locationProvider.notifier).setFollow(false);
          _fitRoute(next.route);
        });
      }
      final justPlanned = prev?.routing == true && !next.routing;
      if (justPlanned && next.destination != null) {
        ref.read(favoritesProvider.notifier).rememberSuccessfulTrip(
              origin: next.origin,
              originIsMyLocation: next.originIsMyLocation,
              destination: next.destination!,
              location: ref.read(locationProvider),
            );
      }
    });

    final center = LatLng(
      locOnce.latitude ?? AppConstants.initialLat,
      locOnce.longitude ?? AppConstants.initialLng,
    );

    final guiding = nav.navigating;
    final needsChromeSync = guiding != _wasGuiding ||
        (nav.suggestions.isNotEmpty && !_sheetExpanded);
    if (needsChromeSync) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          if (guiding != _wasGuiding) {
            _wasGuiding = guiding;
            if (guiding) {
              _sheetExpanded = false;
              _trayExpanded = false;
              FocusManager.instance.primaryFocus?.unfocus();
              _headingUp = nav.mode != TravelMode.transit;
            } else {
              // Full map when driving without a destination.
              _sheetExpanded = nav.destination != null;
              _trayExpanded = false;
              if (!_userSetMapMode) _tilt3d = false;
              _headingUp = false;
              _lastRouteBearing = null;
              _cancelNorthUpPeek();
              _cancelFollowResume();
              _withProgrammaticCamera(() {
                _mapController.rotate(0);
                _lastAutoRotation = 0;
              });
            }
          }
          if (nav.suggestions.isNotEmpty) {
            _sheetExpanded = true;
          }
        });
        final loc = ref.read(locationProvider);
        if (guiding &&
            _headingUp &&
            loc.latitude != null &&
            loc.longitude != null) {
          ref.read(locationProvider.notifier).setFollow(true);
          _moveToUser(loc.latitude!, loc.longitude!, zoom: 16);
        }
      });
    }

    final originPoint = !nav.originIsMyLocation && nav.origin != null
        ? LatLng(nav.origin!.lat, nav.origin!.lon)
        : null;

    return Scaffold(
      bottomNavigationBar: const MainBottomNav(),
      body: Stack(
        children: [
          if (useMbx)
            MapboxDriveMap(
              follow: follow,
              headingUp: _headingUp,
              tilt3d: _tilt3d,
              isDark: isDark,
              cartoon: ref.watch(cartoonMapProvider),
              zones: zonesAsync.valueOrNull ?? const <EmissionZone>[],
              zonesOnRoute: nav.zonesOnRoute,
              showZones: premium,
              overviewSeq: _mbxOverviewSeq,
              onUserGesture: _onMapboxGesture,
              onOpenHazard: showHazardDetailSheet,
            )
          else
          DriverMapFrame(
            tilted: _tilt3d,
            child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: center,
              minZoom: 3,
              maxZoom: 19,
              initialZoom: locOnce.latitude != null
                  ? 13
                  : AppConstants.initialZoom,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all,
              ),
              onMapReady: () {
                _mapReady = true;
                final zoom = _pendingZoom;
                _pendingZoom = null;
                _applyLiveCamera(zoom: zoom);
              },
              onTap: (_, __) => FocusScope.of(context).unfocus(),
              onMapEvent: _onUserMapEvent,
            ),
            children: [
              // One filter for the whole layer. A filter per tile costs dozens
              // of off-screen buffers per frame and could leave the map blank
              // until it was touched.
              ColorFiltered(
                colorFilter: ColorFilter.matrix(
                  isDark ? _nightTileMatrix : _softTileMatrix,
                ),
                child: TileLayer(
                  urlTemplate: isDark
                      ? AppConstants.osmTileUrl
                      : AppConstants.osmTileUrlLight,
                  userAgentPackageName: 'com.milieualert.app',
                  tileProvider: _tiles,
                  maxNativeZoom: 19,
                  keepBuffer: 3,
                  // A tile that still failed is requested again next time.
                  evictErrorTileStrategy:
                      EvictErrorTileStrategy.notVisibleRespectMargin,
                ),
              ),
              zonesAsync.when(
                data: (zones) => PolygonLayer(
                  polygons: premium
                      ? _polygonsFor(zones, nav.zonesOnRoute)
                      : const <Polygon>[],
                ),
                loading: () => const PolygonLayer(polygons: <Polygon>[]),
                error: (_, __) => const PolygonLayer(polygons: <Polygon>[]),
              ),
              if (nav.alternativeRoutes.length > 1)
                PolylineLayer(
                  polylines: [
                    for (var i = 0; i < nav.alternativeRoutes.length; i++)
                      if (i != nav.selectedRoute &&
                          nav.alternativeRoutes[i].length >= 2)
                        Polyline(
                          points: nav.alternativeRoutes[i],
                          color: MapsColors.routeAlt,
                          strokeWidth: 6,
                        ),
                  ],
                ),
              if (nav.route.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: nav.route,
                      color: MapsColors.routeCasing,
                      strokeWidth: 11,
                    ),
                    Polyline(
                      points: nav.route,
                      color: nav.walkLegActive
                          ? MapsColors.accent
                          : MapsColors.route,
                      strokeWidth: 7,
                    ),
                  ],
                ),
              if (nav.usingDropOff &&
                  premium &&
                  !nav.walkLegActive &&
                  nav.walkRoute.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: nav.walkRoute,
                      color: MapsColors.accent,
                      strokeWidth: 5,
                    ),
                  ],
                ),
              MarkerLayer(
                rotate: true,
                markers: [
                if (!guiding && premium)
                  for (final poi in nav.nearbyResults)
                    Marker(
                      point: LatLng(poi.lat, poi.lon),
                      width: 32,
                      height: 32,
                      rotate: true,
                      child: PoiPin(hit: poi),
                    ),
                if (originPoint != null)
                  Marker(
                    point: originPoint,
                    width: 36,
                    height: 36,
                    rotate: true,
                    child: const Icon(
                      Icons.trip_origin,
                      color: Color(0xFF34C759),
                      size: 28,
                    ),
                  ),
                if (nav.destination != null)
                  Marker(
                    point: LatLng(nav.destination!.lat, nav.destination!.lon),
                    width: 36,
                    height: 36,
                    rotate: true,
                    child: const Icon(
                      Icons.location_on,
                      color: MapsColors.endRed,
                      size: 36,
                    ),
                  ),
                if (nav.usingDropOff &&
                    premium &&
                    !nav.walkLegActive &&
                    nav.dropOff != null)
                  Marker(
                    point: LatLng(nav.dropOff!.lat, nav.dropOff!.lon),
                    width: 34,
                    height: 34,
                    rotate: true,
                    child: const Icon(
                      Icons.local_parking_rounded,
                      color: MapsColors.accent,
                      size: 30,
                    ),
                  ),
              ]),
              _HazardPinsLayer(onOpenHazard: showHazardDetailSheet),
              _LivePuckLayer(headingUp: _headingUp),
              if (!_tilt3d)
                const RichAttributionWidget(
                  attributions: [
                    TextSourceAttribution('© OpenStreetMap contributors'),
                  ],
                ),
            ],
          ),
          ),
          // The tilted map pushes its own credit off screen.
          if (_tilt3d && !useMbx)
            const Positioned(
              left: 8,
              bottom: 2,
              child: IgnorePointer(
                child: Text(
                  '© OpenStreetMap contributors',
                  style: TextStyle(fontSize: 10, color: Colors.grey),
                ),
              ),
            ),
          Positioned(
            top: topPad + 8,
            left: 12,
            right: 12,
            child: Column(
              children: [
                if (!guiding)
                  Align(
                    alignment: Alignment.topRight,
                    child: _RoundMapButton(
                      icon: Icons.settings_outlined,
                      tooltip: l10nOf(context).settings,
                      onTap: () => context.push('/settings'),
                    ),
                  ),
                if (!guiding) const SizedBox(height: 8),
                _LiveAlertHost(
                  guiding: guiding,
                  onOpenAi: _openAi,
                  premium: premium,
                ),
                if (guiding) ...[
                  const SizedBox(height: 8),
                  const _LiveGuidanceCard(),
                ],
              ],
            ),
          ),
          if (!guiding)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _sideMapButtons(follow),
                    ),
                  ),
                  const PaywallBanner(),
                  ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.62,
                ),
                child: SingleChildScrollView(
                  child: SearchSheet(
                originCtrl: _originCtrl,
                destCtrl: _destCtrl,
                originFocus: _originFocus,
                destFocus: _destFocus,
                nav: nav,
                expanded: _sheetExpanded,
                highlighted: widget.openNavigation,
                premiumUnlocked: premium,
                onUpgrade: () => showPaywallSheet(context),
                onToggleExpanded: _toggleSheet,
                onOriginQuery: (q) {
                  if (isMyLocationText(q, l10nOf(context))) return;
                  final lang = ref.read(localeProvider).languageCode;
                  ref.read(navigationProvider.notifier).search(
                        q,
                        lang: lang,
                        field: SearchField.origin,
                      );
                },
                onDestQuery: (q) {
                  final lang = ref.read(localeProvider).languageCode;
                  ref.read(navigationProvider.notifier).search(
                        q,
                        lang: lang,
                        field: SearchField.destination,
                      );
                },
                onSelectSuggestion: (hit) async {
                  final field = nav.activeField;
                  if (field == SearchField.origin) {
                    _originCtrl.text = hit.label;
                  } else {
                    _destCtrl.text = hit.label;
                  }
                  await ref.read(navigationProvider.notifier).selectPlace(hit);
                  if (!context.mounted) return;
                  setState(() => _sheetExpanded = true);
                  FocusScope.of(context).unfocus();
                },
                onUseMyLocation: () {
                  _originCtrl.text = l10nOf(context).myLocation;
                  ref.read(navigationProvider.notifier).useMyLocationAsOrigin();
                  if (nav.destination != null) {
                    ref.read(navigationProvider.notifier).planRoute(
                          startFollowing: false,
                        );
                  }
                },
                onSwap: () {
                  final a = _originCtrl.text;
                  _originCtrl.text = _destCtrl.text;
                  _destCtrl.text = a;
                  ref.read(navigationProvider.notifier).swapEnds();
                },
                onPlan: () {
                  ref.read(navigationProvider.notifier).planRoute(
                        startFollowing: false,
                      );
                },
                onGo: () async {
                  var n = ref.read(navigationProvider);
                  if (n.destination == null && n.suggestions.isNotEmpty) {
                    _destCtrl.text = n.suggestions.first.label;
                    await ref
                        .read(navigationProvider.notifier)
                        .selectPlace(n.suggestions.first);
                    n = ref.read(navigationProvider);
                  }
                  if (!n.hasRoute) {
                    await ref.read(navigationProvider.notifier).planRoute(
                          startFollowing: true,
                        );
                  } else {
                    ref.read(navigationProvider.notifier).beginGuidance();
                  }
                  if (!mounted) return;
                  n = ref.read(navigationProvider);
                  if (_wantsCourseUp(n)) _startCourseUp(zoom: 16);
                },
                onSelectAlternative: (i) {
                  ref.read(navigationProvider.notifier).selectAlternative(i);
                },
                onSavedPlaceTap: _onSavedPlaceTap,
                onAddSuggested: (label) =>
                    _openFavoritesHub(tab: 0, prefillLabel: label),
                onManagePlaces: () => _openFavoritesHub(tab: 0),
                onOpenItineraries: () => _openFavoritesHub(tab: 1),
                onSelectPoi: (hit) async {
                  _destCtrl.text = hit.label;
                  await ref.read(navigationProvider.notifier).goToPoi(hit);
                  if (!context.mounted) return;
                  FocusScope.of(context).unfocus();
                },
                onSelectCategory: _onSelectCategory,
                onApplyItinerary: _applyItinerary,
              ),
                ),
              ),
                ],
              ),
            ),
          if (guiding)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _sideMapButtons(follow),
                    ),
                  ),
                  const ParkingArrivalCard(),
                  _LiveEtaTray(
                expanded: _trayExpanded,
                onToggleExpanded: _toggleTray,
                onStop: () {
                  ref.read(navigationProvider.notifier).stopNavigation();
                  _originCtrl.text = l10nOf(context).myLocation;
                  _destCtrl.clear();
                },
                onOverview: _showOverview,
                onRecenter: _recenter,
                onSelectAlternative: (i) {
                  ref.read(navigationProvider.notifier).selectAlternative(i);
                },
              ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _onSelectCategory(PoiCategory category) async {
    if (ref.read(entitlementProvider).navigatorOnly) {
      showPaywallSheet(context);
      return;
    }
    setState(() => _sheetExpanded = true);
    FocusManager.instance.primaryFocus?.unfocus();
    final loc = ref.read(locationProvider);
    var lat = loc.latitude;
    var lon = loc.longitude;
    if (lat == null || lon == null) {
      try {
        final cam = _mapController.camera.center;
        lat = cam.latitude;
        lon = cam.longitude;
      } catch (_) {}
    }
    await ref.read(navigationProvider.notifier).searchNearby(
          category.id,
          lat: lat,
          lon: lon,
        );
  }

  List<Polygon> _polygonsFor(
    List<EmissionZone> zones,
    List<EmissionZone> onRoute,
  ) {
    final onRouteIds = {for (final z in onRoute) z.id};
    final polygons = <Polygon>[];
    for (final zone in zones) {
      final highlighted = onRouteIds.contains(zone.id);
      for (final ring in zone.polygonCoordinates) {
        if (ring.length < 3) continue;
        final points = <LatLng>[];
        for (final pt in ring) {
          if (pt.length < 2) continue;
          points.add(LatLng(pt[1], pt[0]));
        }
        if (points.length < 3) continue;
        polygons.add(
          Polygon(
            points: points,
            color: highlighted ? MapsColors.lezOnRouteFill : MapsColors.lezFill,
            borderColor: highlighted
                ? MapsColors.lezOnRouteBorder
                : MapsColors.lezBorder,
            borderStrokeWidth: highlighted ? 2.5 : 1.6,
          ),
        );
      }
    }
    return polygons;
  }

  PlaceHit? _originHitForSave(NavigationState nav) {
    if (nav.origin != null) return nav.origin;
    final loc = ref.read(locationProvider);
    if (nav.originIsMyLocation &&
        loc.latitude != null &&
        loc.longitude != null) {
      return PlaceHit(
        label: l10nOf(context).myLocation,
        lat: loc.latitude!,
        lon: loc.longitude!,
      );
    }
    return null;
  }

  void _openFavoritesHub({int tab = 0, String? prefillLabel}) {
    if (ref.read(entitlementProvider).navigatorOnly) {
      showPaywallSheet(context);
      return;
    }
    final nav = ref.read(navigationProvider);
    showFavoritesHub(
      context: context,
      initialTab: tab,
      currentOrigin: _originHitForSave(nav),
      currentDestination: nav.destination,
      prefillLabel: prefillLabel,
      onApplyPlace: _onSavedPlaceTap,
      onApplyItinerary: _applyItinerary,
    );
  }

  void _openAi() {
    if (ref.read(entitlementProvider).navigatorOnly) {
      showPaywallSheet(context);
      return;
    }
    showAiAssistSheet(context);
  }

  Future<void> _onSavedPlaceTap(SavedPlace place) async {
    if (ref.read(entitlementProvider).navigatorOnly) {
      showPaywallSheet(context);
      return;
    }
    SearchField field;
    if (_originFocus.hasFocus) {
      field = SearchField.origin;
    } else {
      field = SearchField.destination;
    }
    await _applySavedPlace(place, field);
  }

  Future<void> _applySavedPlace(SavedPlace place, SearchField field) async {
    final display =
        place.address.trim().isEmpty ? place.label : place.address;
    if (field == SearchField.origin) {
      _originCtrl.text = display;
    } else {
      _destCtrl.text = display;
    }
    final notifier = ref.read(navigationProvider.notifier);
    notifier.setEndpoint(
      PlaceHit(label: display, lat: place.lat, lon: place.lon),
      field,
    );
    final next = ref.read(navigationProvider);
    final hasOrigin = next.origin != null || next.originIsMyLocation;
    if (hasOrigin && next.destination != null) {
      await notifier.planRoute(startFollowing: false);
    }
    if (!mounted) return;
    FocusScope.of(context).unfocus();
  }

  Future<void> _applyItinerary(FavoriteItinerary trip) async {
    _originCtrl.text = trip.originLabel;
    _destCtrl.text = trip.destLabel;
    final notifier = ref.read(navigationProvider.notifier);
    if (trip.originIsMyLocation) {
      notifier.useMyLocationAsOrigin();
    } else {
      notifier.setEndpoint(
        PlaceHit(
          label: trip.originLabel,
          lat: trip.originLat,
          lon: trip.originLon,
        ),
        SearchField.origin,
      );
    }
    notifier.setEndpoint(
      PlaceHit(
        label: trip.destLabel,
        lat: trip.destLat,
        lon: trip.destLon,
      ),
      SearchField.destination,
    );
    await notifier.planRoute(startFollowing: false);
    await ref.read(favoritesProvider.notifier).touchItinerary(trip.id);
    if (!mounted) return;
    FocusScope.of(context).unfocus();
  }
}

class _LivePuckLayer extends ConsumerWidget {
  const _LivePuckLayer({required this.headingUp});

  final bool headingUp;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<LiveGpsFix?>(
      valueListenable: ref.read(locationProvider.notifier).liveFix,
      builder: (context, fix, _) {
        if (fix == null) return const MarkerLayer(markers: []);
        return MarkerLayer(
          rotate: true,
          markers: [
            Marker(
              point: LatLng(fix.lat, fix.lon),
              width: 40,
              height: 40,
              rotate: true,
              child: LocationPuck(
                heading: headingUp ? 0 : fix.heading,
                car: headingUp,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HazardPinsLayer extends ConsumerWidget {
  const _HazardPinsLayer({required this.onOpenHazard});

  final void Function(BuildContext context, HazardReport report) onOpenHazard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(navigationProvider);
    final hazards = ref.watch(hazardProvider);
    final markers = <Marker>[];
    // Traffic lights on the route (car only), drawn under the other pins.
    if (nav.mode.isCar && nav.hasRoute) {
      for (final s in junctionSignals(nav.signals, nav.route)) {
        markers.add(
          Marker(
            point: s,
            width: 18,
            height: 26,
            rotate: true,
            child: const TrafficLightPin(),
          ),
        );
      }
    }
    final osmIds = <String>{};
    for (final c in [...nav.cameras, ...hazards.cameras]) {
      if (c.isCommunity) continue;
      if (!osmIds.add(c.id)) continue;
      markers.add(
        Marker(
          point: LatLng(c.lat, c.lon),
          width: 34,
          height: 34,
          rotate: true,
          child: const CameraPin(),
        ),
      );
    }
    for (final r in hazards.reports) {
      markers.add(
        Marker(
          point: LatLng(r.lat, r.lon),
          width: 38,
          height: 38,
          rotate: true,
          child: GestureDetector(
            onTap: () => onOpenHazard(context, r),
            child: r.type.isCamera
                ? const CameraPin(community: true)
                : HazardPin(
                    icon: hazardIcon(r.type),
                    color: hazardColor(r.type),
                  ),
          ),
        ),
      );
    }
    return MarkerLayer(rotate: true, markers: markers);
  }
}

class _LiveGuidanceCard extends ConsumerWidget {
  const _LiveGuidanceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hud = ref.watch(liveHudProvider);
    final nav = ref.watch(navigationProvider);
    return AppleGuidanceCard(nav: nav, live: hud.snapshot.live);
  }
}

class _LiveEtaTray extends ConsumerWidget {
  const _LiveEtaTray({
    required this.expanded,
    required this.onToggleExpanded,
    required this.onStop,
    required this.onOverview,
    required this.onRecenter,
    required this.onSelectAlternative,
  });

  final bool expanded;
  final ValueChanged<bool?> onToggleExpanded;
  final VoidCallback onStop;
  final VoidCallback onOverview;
  final VoidCallback onRecenter;
  final ValueChanged<int> onSelectAlternative;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hud = ref.watch(liveHudProvider);
    final nav = ref.watch(navigationProvider);
    final snap = hud.snapshot;
    final loc = LocationState(
      latitude: snap.fix?.lat,
      longitude: snap.fix?.lon,
      heading: snap.fix?.heading,
      follow: snap.follow,
      nearestZone: snap.nearestZone,
    );
    return AppleEtaTray(
      location: loc,
      nav: nav,
      live: snap.live,
      expanded: expanded,
      onToggleExpanded: onToggleExpanded,
      onStop: onStop,
      onOverview: onOverview,
      onRecenter: onRecenter,
      onSelectAlternative: onSelectAlternative,
    );
  }
}

class _LiveAlertHost extends ConsumerWidget {
  const _LiveAlertHost({
    required this.guiding,
    required this.onOpenAi,
    required this.premium,
  });

  final bool guiding;
  final VoidCallback onOpenAi;
  final bool premium;

  /// Banner for approaching a zone, or being inside with a vehicle that is NOT
  /// allowed. "Inside and allowed" is announced only through zone events.
  bool _zoneAlertActive(ZoneProximity? zone) =>
      zone != null &&
      zone.status != ZoneStatus.safe &&
      !(zone.status == ZoneStatus.inside && zone.isVehicleAllowed != false);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hud = ref.watch(liveHudProvider);
    final nav = ref.watch(navigationProvider);
    final hazards = ref.watch(hazardProvider);
    final live = hud.snapshot.live;
    final zone = hud.snapshot.nearestZone;
    final nextCamera = live?.nextCamera;
    final showCameraBanner = nextCamera != null &&
        (live?.nextCameraMeters ?? 9999) <= 1000 &&
        (!nextCamera.isCommunity ||
            hazards.reports.any((r) =>
                !r.hiddenByVotes &&
                (r.id == nextCamera.reportId ||
                    'c-${r.id}' == nextCamera.id)));
    final crowdL10n = HazardStrings.of(context);
    final fix = hud.snapshot.fix;
    final crowdUpcoming = fix != null
        ? ref.read(hazardProvider.notifier).upcoming(
              lat: fix.lat,
              lon: fix.lon,
              heading: fix.heading,
            )
        : null;
    if (!premium) {
      return TransientAlertSlot(
        candidates: _crowdCandidates(
          ref: ref,
          context: context,
          hazards: hazards,
          crowdUpcoming: crowdUpcoming,
          crowdL10n: crowdL10n,
        ),
      );
    }
    final ai = ref.watch(aiAssistProvider);
    return TransientAlertSlot(
      candidates: _candidates(
        ref: ref,
        context: context,
        zone: zone,
        nav: nav,
        hazards: hazards,
        ai: ai,
        live: live,
        guiding: guiding,
        showCameraBanner: showCameraBanner,
        crowdUpcoming: crowdUpcoming,
        crowdL10n: crowdL10n,
      ),
    );
  }

  /// Alerts coming from other drivers.
  List<TransientAlert> _crowdCandidates({
    required WidgetRef ref,
    required BuildContext context,
    required HazardState hazards,
    required HazardReport? crowdUpcoming,
    required HazardStrings crowdL10n,
  }) {
    TransientAlert alert(
      String id,
      int priority,
      HazardReport report, {
      VoidCallback? onDismiss,
    }) =>
        TransientAlert(
          id: id,
          priority: priority,
          child: CrowdHazardBanner(
            title: crowdL10n.bannerTitle(
              report.type,
              formatDistance(report.distanceMeters),
            ),
            subtitle:
                '${crowdL10n.aDriver} · ${crowdL10n.timeAgo(report.createdAt)}',
            icon: hazardIcon(report.type),
            color: hazardColor(report.type),
            onTap: () => showHazardDetailSheet(context, report),
            onDismiss: onDismiss,
          ),
        );

    return [
      if (crowdUpcoming != null)
        alert('crowd:${crowdUpcoming.id}', 95, crowdUpcoming),
      for (final incoming in hazards.incoming)
        if (incoming.id != crowdUpcoming?.id)
          alert(
            'in:${incoming.id}',
            100,
            incoming,
            onDismiss: () => ref
                .read(hazardProvider.notifier)
                .dismissIncoming(incoming.id),
          ),
    ];
  }

  List<TransientAlert> _candidates({
    required WidgetRef ref,
    required BuildContext context,
    required ZoneProximity? zone,
    required NavigationState nav,
    required HazardState hazards,
    required AiAssistState ai,
    required LiveNavInfo? live,
    required bool guiding,
    required bool showCameraBanner,
    required HazardReport? crowdUpcoming,
    required HazardStrings crowdL10n,
  }) {
    final out = <TransientAlert>[];
    final zoneEvent = ref.watch(zoneEventProvider);
    if (zoneEvent != null &&
        DateTime.now().difference(zoneEvent.at) < const Duration(seconds: 10)) {
      out.add(TransientAlert(
        id: 'zoneevt:${zoneEvent.seq}',
        priority: zoneEvent.allowed ? 96 : 111,
        child: ZoneEventBanner(event: zoneEvent),
      ));
    }
    if (_zoneAlertActive(zone)) {
      final unauthorized = zone!.isVehicleAllowed == false;
      out.add(TransientAlert(
        id: 'zone:${zone.zoneId}:${zone.status}:${zone.isVehicleAllowed}',
        priority: unauthorized
            ? (zone.status == ZoneStatus.inside ? 110 : 105)
            : (zone.status == ZoneStatus.inside ? 92 : 93),
        child: AlertBanner(
          proximity: zone,
          onAskAi: () {
            ref.read(aiAssistProvider.notifier).askAboutProximity();
            onOpenAi();
          },
        ),
      ));
    }
    for (final alert in nav.alerts) {
      out.add(TransientAlert(
        id: 'alert:${alert.id}',
        priority: alert.critical ? 50 : 40,
        child: RouteChangeBanners(
          alerts: [alert],
          onDismiss: (id) =>
              ref.read(navigationProvider.notifier).dismissAlert(id),
          onAskAi: (a) {
            ref.read(aiAssistProvider.notifier).askAboutAlert(a);
            onOpenAi();
          },
        ),
      ));
    }
    if (ai.hint != null) {
      out.add(TransientAlert(
        id: 'hint:${ai.hint!.id}',
        priority: 20,
        child: AiHintBanner(
          hint: ai.hint!,
          onDismiss: () => ref.read(aiAssistProvider.notifier).dismissHint(),
          onOpen: onOpenAi,
        ),
      ));
    }
    final nextCamera = live?.nextCamera;
    if (showCameraBanner && nextCamera != null) {
      out.add(TransientAlert(
        id: 'cam:${nextCamera.id}',
        priority: 90,
        child: CameraIncidentBanner(
          meters: live?.nextCameraMeters,
          maxspeed: nextCamera.maxspeed,
          community: nextCamera.isCommunity,
        ),
      ));
    }
    out.addAll(_crowdCandidates(
      ref: ref,
      context: context,
      hazards: hazards,
      // The camera banner already covers a camera report.
      crowdUpcoming: showCameraBanner && crowdUpcoming?.type.isCamera == true
          ? null
          : crowdUpcoming,
      crowdL10n: crowdL10n,
    ));
    if (guiding && nav.zonesOnRoute.isNotEmpty) {
      out.add(TransientAlert(
        id: 'routezones:${nav.zonesOnRoute.map((z) => z.id).join(',')}',
        priority: 94,
        child: RouteZoneBanner(zones: nav.zonesOnRoute),
      ));
    }
    return out;
  }
}

class _RoundMapButton extends StatelessWidget {
  const _RoundMapButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.emphasized = false,
    this.label,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool emphasized;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return MapsGlass(
      radius: 22,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: label == null
            ? Icon(
                icon,
                color: emphasized ? MapsColors.route : MapsColors.accent,
                size: 20,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    color: emphasized ? MapsColors.route : MapsColors.accent,
                    size: 16,
                  ),
                  Text(
                    label!,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: emphasized ? MapsColors.route : MapsColors.accent,
                    ),
                  ),
                ],
              ),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}
