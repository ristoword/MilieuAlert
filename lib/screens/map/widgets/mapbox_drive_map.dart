import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mbx;

import '../../../core/theme.dart';
import '../../../models/emission_zone.dart';
import '../../../models/hazard_report.dart';
import '../../../models/navigation_models.dart';
import '../../../providers/hazard_provider.dart';
import '../../../providers/navigation_provider.dart';
import '../../../services/navigation_guidance.dart';
import 'cartoon_style.dart';
import 'report_sheet.dart' show hazardColor, hazardIcon;

/// Mapbox access token, given at build time with
/// `--dart-define-from-file=config/mapbox.json`. Empty means: keep the old map.
const String kMapboxToken = String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

bool get mapboxAvailable => kMapboxToken.startsWith('pk.');

/// Sets the token once, before the first [MapboxDriveMap] is built.
void initMapbox() {
  if (mapboxAvailable) mbx.MapboxOptions.setAccessToken(kMapboxToken);
}

/// GeoJSON for a line, coordinates in [lon, lat] order.
Map<String, Object?> lineFeature(List<LatLng> pts, [Map<String, Object?>? p]) => {
      'type': 'Feature',
      'properties': p ?? const <String, Object?>{},
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          for (final q in pts) [q.longitude, q.latitude],
        ],
      },
    };

Map<String, Object?> pointFeature(
  double lat,
  double lon,
  Map<String, Object?> props,
) =>
    {
      'type': 'Feature',
      'properties': props,
      'geometry': {
        'type': 'Point',
        'coordinates': [lon, lat],
      },
    };

String featureCollection(Iterable<Map<String, Object?>> features) =>
    jsonEncode({'type': 'FeatureCollection', 'features': features.toList()});

/// Emission zones as polygons. [onRouteIds] are drawn in orange.
String zonesGeoJson(List<EmissionZone> zones, Set<String> onRouteIds) {
  final features = <Map<String, Object?>>[];
  for (final z in zones) {
    final rings = <List<List<double>>>[];
    for (final ring in z.polygonCoordinates) {
      final r = [
        for (final pt in ring)
          if (pt.length >= 2) [pt[0], pt[1]],
      ];
      if (r.length < 3) continue;
      if (r.first[0] != r.last[0] || r.first[1] != r.last[1]) {
        r.add([r.first[0], r.first[1]]);
      }
      rings.add(r);
    }
    if (rings.isEmpty) continue;
    // Each ring is drawn as its own polygon, like the old map did.
    for (final r in rings) {
      features.add({
        'type': 'Feature',
        'properties': {'id': z.id, 'onRoute': onRouteIds.contains(z.id)},
        'geometry': {
          'type': 'Polygon',
          'coordinates': [r],
        },
      });
    }
  }
  return featureCollection(features);
}

String _hex(Color c) {
  final v = c.toARGB32();
  return '#${(v & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
}

double _alpha(Color c) => ((c.toARGB32() >> 24) & 0xFF) / 255.0;

/// The driving map drawn by Mapbox: 3D buildings, day/night light, the route,
/// emission zones, cameras, driver reports and traffic lights.
///
/// The camera follows the driver by itself while [follow] is true. When the
/// driver moves the map, [onUserGesture] tells the screen to stop following.
class MapboxDriveMap extends ConsumerStatefulWidget {
  const MapboxDriveMap({
    super.key,
    required this.follow,
    required this.headingUp,
    required this.tilt3d,
    required this.isDark,
    this.cartoon = false,
    required this.zones,
    required this.zonesOnRoute,
    required this.showZones,
    required this.overviewSeq,
    required this.onUserGesture,
    required this.onOpenHazard,
  });

  final bool follow;
  final bool headingUp;
  final bool tilt3d;
  final bool isDark;

  /// Colorful cartoon map instead of Mapbox Standard. Only the base map
  /// changes: route, zones, cameras, lights and reports stay the same.
  final bool cartoon;
  final List<EmissionZone> zones;
  final List<EmissionZone> zonesOnRoute;
  final bool showZones;

  /// Bumped by the screen each time it wants the whole route on screen.
  final int overviewSeq;
  final VoidCallback onUserGesture;
  final void Function(BuildContext context, HazardReport report) onOpenHazard;

  @override
  ConsumerState<MapboxDriveMap> createState() => _MapboxDriveMapState();
}

class _MapboxDriveMapState extends ConsumerState<MapboxDriveMap> {
  final mbx.ViewportController _viewport = mbx.ViewportController();
  mbx.MapboxMap? _map;
  bool _styleReady = false;
  Future<void> _setupChain = Future.value();
  final List<StreamSubscription<Object?>> _subs = [];
  final Map<String, String> _lastData = {};

  static const _srcRoute = 'ma-route';
  static const _srcAlt = 'ma-alt';
  static const _srcZones = 'ma-zones';
  static const _srcPins = 'ma-pins';
  static const _srcDest = 'ma-dest';

  @override
  void didUpdateWidget(MapboxDriveMap old) {
    super.didUpdateWidget(old);
    if (old.follow != widget.follow ||
        old.headingUp != widget.headingUp ||
        old.tilt3d != widget.tilt3d ||
        old.overviewSeq != widget.overviewSeq) {
      _applyCamera(overview: old.overviewSeq != widget.overviewSeq);
    }
    if (old.cartoon != widget.cartoon ||
        (widget.cartoon && old.isDark != widget.isDark)) {
      _loadBaseStyle();
    } else if (old.isDark != widget.isDark) {
      _applyLight();
    }
    if (old.zones != widget.zones ||
        old.zonesOnRoute != widget.zonesOnRoute ||
        old.showZones != widget.showZones) {
      _pushZones();
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _viewport.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- camera

  void _applyCamera({bool overview = false}) {
    final nav = ref.read(navigationProvider);
    if (overview && nav.route.length >= 2) {
      _viewport.moveTo(
        mbx.OverviewViewportState(
          geometry: mbx.LineString(
            coordinates: [
              for (final p in nav.route) mbx.Position(p.longitude, p.latitude),
            ],
          ),
          geometryPadding: const EdgeInsets.fromLTRB(48, 160, 48, 260),
          maxZoom: 15.5,
        ),
      );
      return;
    }
    if (!widget.follow) {
      _viewport.moveTo(const mbx.IdleViewportState(), transition: null);
      return;
    }
    final h = MediaQuery.sizeOf(context).height;
    _viewport.moveTo(
      mbx.FollowPuckViewportState(
        zoom: widget.tilt3d ? 16.8 : 16.0,
        bearing: widget.headingUp
            ? const mbx.FollowPuckViewportStateBearingCourse()
            : const mbx.FollowPuckViewportStateBearingConstant(0),
        pitch: widget.tilt3d ? 62 : 0,
        // Puck in the lower part of the screen: more road ahead is visible.
        padding: mbx.MbxEdgeInsets(
          top: widget.tilt3d ? h * 0.42 : h * 0.25,
          left: 0,
          bottom: 0,
          right: 0,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- setup

  Future<void> _onMapCreated(mbx.MapboxMap map) async {
    _map = map;
    void userMoved(Object? _) {
      if (widget.follow) widget.onUserGesture();
    }

    _subs
      ..add(map.gestures.pan.gestureEvents.listen(userMoved))
      ..add(map.gestures.rotate.gestureEvents.listen(userMoved))
      ..add(map.gestures.pitch.gestureEvents.listen(userMoved));
    unawaited(map.scaleBar.updateSettings(mbx.ScaleBarSettings(enabled: false)));
    unawaited(map.compass.updateSettings(mbx.CompassSettings(enabled: false)));
    unawaited(_applyPuck());
    if (widget.cartoon) {
      // The cartoon style is also passed as styleUri; load it here when the
      // platform did not take JSON there.
      try {
        final json = await map.style.getStyleJSON();
        if (!json.contains(kCartoonStyleName)) await _loadBaseStyle();
      } catch (_) {
        await _loadBaseStyle();
      }
    }
    map.addInteraction(
      mbx.TapInteraction(
        mbx.FeaturesetDescriptor(layerId: 'ma-pins'),
        (feature, _) => _onPinTap(feature.properties),
      ),
      interactionID: 'ma-pin-tap',
    );
  }

  void _onPinTap(Map<String, Object?> props) {
    final id = props['report'];
    if (id is! String || id.isEmpty) return;
    for (final r in ref.read(hazardProvider).reports) {
      if (r.id == id) {
        widget.onOpenHazard(context, r);
        return;
      }
    }
  }

  String get _baseStyle => widget.cartoon
      ? cartoonStyleJson(dark: widget.isDark)
      : mbx.MapboxStyles.STANDARD;

  Future<void> _loadBaseStyle() async {
    final map = _map;
    if (map == null) return;
    _styleReady = false;
    try {
      if (widget.cartoon) {
        await map.loadStyleJson(_baseStyle);
      } else {
        await map.loadStyleURI(_baseStyle);
      }
    } catch (e) {
      debugPrint('Mapbox style load failed: $e');
    }
    unawaited(_applyPuck());
  }

  Future<void> _applyPuck() async {
    final map = _map;
    if (map == null) return;
    mbx.LocationPuck2D puck = mbx.DefaultLocationPuck2D();
    if (widget.cartoon) {
      try {
        puck = mbx.LocationPuck2D(
          topImage: await _carPng(),
          scaleExpression: jsonEncode([
            'interpolate', ['linear'], ['zoom'], 12, 0.3, 16, 0.46, 19, 0.7,
          ]),
        );
      } catch (_) {}
    }
    try {
      await map.location.updateSettings(
        mbx.LocationComponentSettings(
          enabled: true,
          puckBearingEnabled: true,
          puckBearing: mbx.PuckBearing.COURSE,
          pulsingEnabled: false,
          locationPuck: mbx.LocationPuck(locationPuck2D: puck),
        ),
      );
    } catch (e) {
      debugPrint('Mapbox puck update failed: $e');
    }
  }

  void _onStyleLoaded(mbx.StyleLoadedEventData _) {
    // One setup at a time: a new style can load while the last setup runs.
    _setupChain = _setupChain.then((_) => _setupStyle());
  }

  Future<void> _setupStyle() async {
    final map = _map;
    if (map == null) return;
    final style = map.style;
    _lastData.clear();
    try {
      if (!widget.cartoon) await _applyLight();
      await _addIcons(style);
      const empty = '{"type":"FeatureCollection","features":[]}';
      for (final id in [_srcZones, _srcAlt, _srcRoute, _srcPins, _srcDest]) {
        if (await style.styleSourceExists(id)) continue;
        await style.addStyleSource(id, '{"type":"geojson","data":$empty}');
      }
      await _addLayers(style);
      _styleReady = true;
      _pushZones();
      _pushRoute();
      _pushPins();
      _applyCamera();
    } catch (e) {
      debugPrint('Mapbox style setup failed: $e');
    }
  }

  Future<void> _applyLight() async {
    final map = _map;
    if (map == null || widget.cartoon) return;
    try {
      await map.style.setStyleImportConfigProperty(
        'basemap',
        'lightPreset',
        widget.isDark ? 'night' : 'day',
      );
      await map.style.setStyleImportConfigProperty(
        'basemap',
        'show3dObjects',
        true,
      );
      await map.style.setStyleImportConfigProperty(
        'basemap',
        'showPointOfInterestLabels',
        false,
      );
    } catch (_) {}
  }

  Future<void> _addLayers(mbx.StyleManager style) async {
    final zoneFill = MapsColors.lezFill;
    final zoneRouteFill = MapsColors.lezOnRouteFill;
    final layers = <Map<String, Object?>>[
      {
        'id': 'ma-zones-fill',
        'type': 'fill',
        'source': _srcZones,
        'slot': 'middle',
        'paint': {
          'fill-color': [
            'case',
            ['get', 'onRoute'],
            _hex(zoneRouteFill),
            _hex(zoneFill),
          ],
          'fill-opacity': [
            'case',
            ['get', 'onRoute'],
            _alpha(zoneRouteFill),
            _alpha(zoneFill),
          ],
          'fill-emissive-strength': 1,
        },
      },
      {
        'id': 'ma-zones-line',
        'type': 'line',
        'source': _srcZones,
        'slot': 'middle',
        'paint': {
          'line-color': [
            'case',
            ['get', 'onRoute'],
            _hex(MapsColors.lezOnRouteBorder),
            _hex(MapsColors.lezBorder),
          ],
          'line-width': [
            'case',
            ['get', 'onRoute'],
            2.5,
            1.6,
          ],
          'line-emissive-strength': 1,
        },
      },
      {
        'id': 'ma-alt',
        'type': 'line',
        'source': _srcAlt,
        'slot': 'middle',
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {
          'line-color': _hex(MapsColors.routeAlt),
          'line-opacity': 0.75,
          'line-width': 7,
          'line-emissive-strength': 1,
        },
      },
      {
        'id': 'ma-route-casing',
        'type': 'line',
        'source': _srcRoute,
        'slot': 'middle',
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {
          'line-color': widget.cartoon
              ? (widget.isDark ? '#0b0e1f' : '#1d2b3a')
              : '#ffffff',
          'line-width': [
            'interpolate', ['linear'], ['zoom'], 10, 6, 16, 14, 19, 30,
          ],
          'line-emissive-strength': 1,
        },
      },
      {
        'id': 'ma-route',
        'type': 'line',
        'source': _srcRoute,
        'slot': 'middle',
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {
          'line-color': ['coalesce', ['get', 'color'], _hex(MapsColors.route)],
          'line-width': [
            'interpolate', ['linear'], ['zoom'], 10, 4, 16, 10, 19, 22,
          ],
          'line-emissive-strength': 1,
        },
      },
      if (widget.cartoon)
        {
          'id': 'ma-route-dash',
          'type': 'line',
          'source': _srcRoute,
          'slot': 'middle',
          'paint': {
            'line-color': '#ffffff',
            'line-width': [
              'interpolate', ['linear'], ['zoom'], 10, 1, 16, 2.5, 19, 5,
            ],
            'line-dasharray': [1.5, 2.5],
            'line-opacity': 0.9,
            'line-emissive-strength': 1,
          },
        },
      {
        'id': 'ma-pins',
        'type': 'symbol',
        'source': _srcPins,
        'slot': 'top',
        'layout': {
          'icon-image': ['get', 'icon'],
          'icon-size': [
            'interpolate', ['linear'], ['zoom'], 12, 0.7, 16, 1.0,
          ],
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
          'icon-anchor': 'bottom',
          'symbol-sort-key': ['get', 'rank'],
        },
        'paint': {'icon-emissive-strength': 1},
      },
      {
        'id': 'ma-dest',
        'type': 'symbol',
        'source': _srcDest,
        'slot': 'top',
        'layout': {
          'icon-image': ['get', 'icon'],
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
          'icon-anchor': 'bottom',
        },
        'paint': {'icon-emissive-strength': 1},
      },
    ];
    for (final l in layers) {
      if (await style.styleLayerExists(l['id']! as String)) continue;
      await style.addStyleLayer(jsonEncode(l), null);
    }
  }

  // ---------------------------------------------------------------- icons

  Future<void> _addIcons(mbx.StyleManager style) async {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Future<void> add(String id, ui.Image img) async {
      await style.addImage(id, dpr, await mbx.StyleImage.fromImage(img));
    }

    await add('ma-camera', await _pinImage(Icons.photo_camera, const Color(0xFF1C1C1E), dpr));
    await add('ma-camera-community', await _pinImage(Icons.photo_camera, const Color(0xFFFF9F0A), dpr));
    await add('ma-dest', await _pinImage(Icons.flag_rounded, MapsColors.endRed, dpr));
    await add('ma-origin', await _pinImage(Icons.trip_origin, const Color(0xFF34C759), dpr));
    await add('ma-parking', await _pinImage(Icons.local_parking_rounded, MapsColors.accent, dpr));
    await add('ma-signal', await _trafficLightImage(dpr));
    for (final t in HazardType.values) {
      await add('ma-hz-${t.name}', await _pinImage(hazardIcon(t), hazardColor(t), dpr));
    }
  }

  /// A round pin with a white border, an icon and a small tail.
  static Future<ui.Image> _pinImage(IconData icon, Color color, double dpr) async {
    const w = 40.0, h = 48.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(dpr);
    final center = const Offset(w / 2, 20);
    c.drawCircle(center.translate(0, 2), 17, Paint()..color = const Color(0x55000000));
    final tail = Path()
      ..moveTo(w / 2 - 7, 32)
      ..lineTo(w / 2, h - 2)
      ..lineTo(w / 2 + 7, 32)
      ..close();
    c.drawPath(tail, Paint()..color = Colors.white);
    c.drawCircle(center, 17, Paint()..color = Colors.white);
    c.drawCircle(center, 14, Paint()..color = color);
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: 18,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, center - Offset(tp.width / 2, tp.height / 2));
    return rec.endRecording().toImage((w * dpr).ceil(), (h * dpr).ceil());
  }

  /// The red car seen from above, used as the location puck. Facing up.
  /// At night it has its headlights and tail lights on.
  Future<Uint8List> _carPng() async => (await rootBundle.load(
        widget.isDark
            ? 'assets/map/car_top_night.png'
            : 'assets/map/car_top.png',
      ))
          .buffer
          .asUint8List();

  static Future<ui.Image> _trafficLightImage(double dpr) async {
    const w = 18.0, h = 30.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(dpr);
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(2, 1, 14, 26),
      const Radius.circular(4),
    );
    c.drawRRect(body, Paint()..color = const Color(0xFF1C1C1E));
    c.drawRRect(
      body,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    const colors = [Color(0xFFFF3B30), Color(0xFFFFCC00), Color(0xFF34C759)];
    for (var i = 0; i < 3; i++) {
      c.drawCircle(Offset(9, 6 + i * 8.0), 3, Paint()..color = colors[i]);
    }
    return rec.endRecording().toImage((w * dpr).ceil(), (h * dpr).ceil());
  }

  // ---------------------------------------------------------------- data

  Future<void> _setData(String source, String json) async {
    final map = _map;
    if (map == null || !_styleReady) return;
    if (_lastData[source] == json) return;
    _lastData[source] = json;
    try {
      await map.style.setStyleSourceProperty(source, 'data', json);
    } catch (e) {
      _lastData.remove(source);
      debugPrint('Mapbox data update failed for $source: $e');
    }
  }

  void _pushZones() {
    final ids = {for (final z in widget.zonesOnRoute) z.id};
    _setData(
      _srcZones,
      widget.showZones
          ? zonesGeoJson(widget.zones, ids)
          : featureCollection(const []),
    );
  }

  void _pushRoute() {
    final nav = ref.read(navigationProvider);
    final lines = <Map<String, Object?>>[];
    if (nav.route.length >= 2) {
      lines.add(lineFeature(nav.route, {
        if (nav.walkLegActive) 'color': _hex(MapsColors.accent),
      }));
    }
    if (nav.usingDropOff && !nav.walkLegActive && nav.walkRoute.length >= 2) {
      lines.add(lineFeature(nav.walkRoute, {'color': _hex(MapsColors.accent)}));
    }
    _setData(_srcRoute, featureCollection(lines));
    _setData(
      _srcAlt,
      featureCollection([
        for (var i = 0; i < nav.alternativeRoutes.length; i++)
          if (nav.alternativeRoutes.length > 1 &&
              i != nav.selectedRoute &&
              nav.alternativeRoutes[i].length >= 2)
            lineFeature(nav.alternativeRoutes[i]),
      ]),
    );
    final dest = <Map<String, Object?>>[];
    if (nav.destination != null) {
      dest.add(pointFeature(nav.destination!.lat, nav.destination!.lon, {'icon': 'ma-dest'}));
    }
    if (!nav.originIsMyLocation && nav.origin != null) {
      dest.add(pointFeature(nav.origin!.lat, nav.origin!.lon, {'icon': 'ma-origin'}));
    }
    if (nav.usingDropOff && !nav.walkLegActive && nav.dropOff != null) {
      dest.add(pointFeature(nav.dropOff!.lat, nav.dropOff!.lon, {'icon': 'ma-parking'}));
    }
    _setData(_srcDest, featureCollection(dest));
  }

  void _pushPins() {
    final nav = ref.read(navigationProvider);
    final hazards = ref.read(hazardProvider);
    final pins = <Map<String, Object?>>[];
    if (nav.mode.isCar && nav.hasRoute) {
      for (final s in junctionSignals(nav.signals, nav.route)) {
        pins.add(pointFeature(s.latitude, s.longitude, {'icon': 'ma-signal', 'rank': 0}));
      }
    }
    final seen = <String>{};
    for (final c in [...nav.cameras, ...hazards.cameras]) {
      if (c.isCommunity || !seen.add(c.id)) continue;
      pins.add(pointFeature(c.lat, c.lon, {'icon': 'ma-camera', 'rank': 1}));
    }
    for (final r in hazards.reports) {
      pins.add(pointFeature(r.lat, r.lon, {
        'icon': r.type.isCamera ? 'ma-camera-community' : 'ma-hz-${r.type.name}',
        'report': r.id,
        'rank': 2,
      }));
    }
    _setData(_srcPins, featureCollection(pins));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(navigationProvider, (prev, next) {
      _pushRoute();
      _pushPins();
      // A new route while not driving: show all of it.
      if (prev?.route != next.route && next.route.length >= 2 && !widget.follow) {
        _applyCamera(overview: true);
      }
    });
    ref.listen(hazardProvider, (_, __) => _pushPins());
    return mbx.MapWidget(
      key: const ValueKey('mapbox-drive-map'),
      styleUri: _baseStyle,
      viewportController: _viewport,
      viewport: mbx.FollowPuckViewportState(
        zoom: 15,
        bearing: const mbx.FollowPuckViewportStateBearingConstant(0),
        pitch: widget.tilt3d ? 62 : 0,
      ),
      onMapCreated: _onMapCreated,
      onStyleLoadedListener: _onStyleLoaded,
    );
  }
}
