import 'dart:convert';

/// Name stored in the cartoon style, used to tell it apart.
const kCartoonStyleName = 'MilieuAlert cartoon';

/// Colors of the cartoon map, one set for day and one for night.
class CartoonPalette {
  const CartoonPalette({
    required this.land,
    required this.park,
    required this.water,
    required this.waterEdge,
    required this.road,
    required this.mainRoad,
    required this.motorway,
    required this.outline,
    required this.buildings,
    required this.sky,
    required this.horizon,
    required this.label,
    required this.labelHalo,
    required this.ambient,
    required this.sun,
  });

  final String land;
  final String park;
  final String water;
  final String waterEdge;
  final String road;
  final String mainRoad;
  final String motorway;
  final String outline;
  final List<String> buildings;
  final String sky;
  final String horizon;
  final String label;
  final String labelHalo;
  final double ambient;
  final double sun;

  static const day = CartoonPalette(
    land: '#f7ecd0',
    park: '#8fdc6a',
    water: '#4fc3ff',
    waterEdge: '#2b8fd6',
    road: '#ffffff',
    mainRoad: '#ffd23f',
    motorway: '#ff9a3c',
    outline: '#2a3a4a',
    buildings: ['#ff8fa3', '#ffc861', '#8fd3ff', '#b49cff', '#7fe0b4', '#ffb07c'],
    sky: '#7cc8ff',
    horizon: '#d9f1ff',
    label: '#2a3a4a',
    labelHalo: '#ffffff',
    ambient: 0.55,
    sun: 0.55,
  );

  static const night = CartoonPalette(
    land: '#1d2340',
    park: '#2e5c46',
    water: '#1f4f8f',
    waterEdge: '#3e86e0',
    road: '#3b4470',
    mainRoad: '#6b5fd0',
    motorway: '#c4508a',
    outline: '#0b0e1f',
    buildings: ['#3d3f80', '#4a3a7a', '#2f5a86', '#5a3f86', '#36507e', '#443a6e'],
    sky: '#0d1230',
    horizon: '#3a2f6e',
    label: '#e8ecff',
    labelHalo: '#0b0e1f',
    ambient: 0.45,
    sun: 0.35,
  );
}

const _noRoad = ['path', 'pedestrian', 'track', 'major_rail', 'minor_rail', 'service_rail', 'ferry', 'aerialway', 'golf'];
const _bigRoads = ['motorway', 'trunk', 'primary', 'motorway_link', 'trunk_link'];

/// The cartoon map as a Mapbox style (Mapbox Streets data, own colors).
///
/// It has the slots `bottom`, `middle` and `top`, like Mapbox Standard, so the
/// app's own layers (route, zones, pins) land in the same places.
Map<String, Object?> cartoonStyle({required bool dark}) {
  final p = dark ? CartoonPalette.night : CartoonPalette.day;
  final b = p.buildings;
  final roadFilter = [
    'all',
    ['!', ['in', ['get', 'class'], ['literal', _noRoad]]],
    ['!=', ['get', 'structure'], 'tunnel'],
  ];
  List<Object> roadWidth(double low, double big, double mid, double small, double high) => [
        'interpolate', ['exponential', 1.6], ['zoom'],
        12, low,
        17, ['match', ['get', 'class'], _bigRoads, big, ['secondary', 'tertiary', 'primary_link', 'secondary_link'], mid, small],
        20, high,
      ];

  return {
    'version': 8,
    'name': kCartoonStyleName,
    'glyphs': 'mapbox://fonts/mapbox/{fontstack}/{range}.pbf',
    'sources': {
      'streets': {'type': 'vector', 'url': 'mapbox://mapbox.mapbox-streets-v8'},
    },
    'fog': {
      'color': p.horizon,
      'high-color': p.sky,
      'horizon-blend': 0.12,
      'space-color': p.sky,
      'star-intensity': dark ? 0.4 : 0.0,
      'range': [1, 12],
    },
    'lights': [
      {
        'id': 'ambient',
        'type': 'ambient',
        'properties': {'color': '#ffffff', 'intensity': p.ambient},
      },
      {
        'id': 'sun',
        'type': 'directional',
        'properties': {
          'color': '#ffffff',
          'intensity': p.sun,
          'direction': [210, 40],
          'cast-shadows': true,
          'shadow-intensity': 0.35,
        },
      },
    ],
    'layers': [
      {'id': 'land', 'type': 'background', 'paint': {'background-color': p.land}},
      {
        'id': 'green',
        'type': 'fill',
        'source': 'streets',
        'source-layer': 'landuse',
        'filter': ['in', ['get', 'class'], ['literal', ['park', 'grass', 'pitch', 'cemetery', 'wood', 'scrub', 'agriculture', 'playground']]],
        'paint': {'fill-color': p.park},
      },
      {
        'id': 'water',
        'type': 'fill',
        'source': 'streets',
        'source-layer': 'water',
        'paint': {'fill-color': p.water},
      },
      {
        'id': 'water-edge',
        'type': 'line',
        'source': 'streets',
        'source-layer': 'water',
        'paint': {'line-color': p.waterEdge, 'line-width': ['interpolate', ['linear'], ['zoom'], 12, 1, 17, 3]},
      },
      {
        'id': 'waterway',
        'type': 'line',
        'source': 'streets',
        'source-layer': 'waterway',
        'paint': {'line-color': p.water, 'line-width': ['interpolate', ['linear'], ['zoom'], 12, 1, 18, 8]},
      },
      {'id': 'bottom', 'type': 'slot'},
      {
        'id': 'road-case',
        'type': 'line',
        'source': 'streets',
        'source-layer': 'road',
        'filter': roadFilter,
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {'line-color': p.outline, 'line-width': roadWidth(3, 40, 32, 24, 90)},
      },
      {
        'id': 'road',
        'type': 'line',
        'source': 'streets',
        'source-layer': 'road',
        'filter': roadFilter,
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {
          'line-color': [
            'match', ['get', 'class'],
            ['motorway', 'trunk', 'motorway_link', 'trunk_link'], p.motorway,
            ['primary', 'secondary', 'primary_link', 'secondary_link'], p.mainRoad,
            p.road,
          ],
          'line-width': roadWidth(1.8, 32, 25, 17, 76),
        },
      },
      {
        'id': 'path',
        'type': 'line',
        'source': 'streets',
        'source-layer': 'road',
        'minzoom': 15,
        'filter': ['in', ['get', 'class'], ['literal', ['path', 'pedestrian']]],
        'paint': {'line-color': p.outline, 'line-width': 1.5, 'line-dasharray': [2, 2], 'line-opacity': 0.45},
      },
      {'id': 'middle', 'type': 'slot'},
      {
        'id': 'building-shadow',
        'type': 'fill',
        'source': 'streets',
        'source-layer': 'building',
        'minzoom': 14,
        'paint': {'fill-color': p.outline, 'fill-opacity': 0.22, 'fill-translate': [4, 4]},
      },
      {
        'id': 'building',
        'type': 'fill-extrusion',
        'source': 'streets',
        'source-layer': 'building',
        'minzoom': 14,
        'filter': ['!=', ['get', 'underground'], 'true'],
        'paint': {
          'fill-extrusion-color': [
            'match', ['%', ['to-number', ['coalesce', ['id'], 0]], 6],
            0, b[0], 1, b[1], 2, b[2], 3, b[3], 4, b[4], b[5],
          ],
          'fill-extrusion-height': [
            'interpolate', ['linear'], ['zoom'],
            14, 0,
            15.2, ['max', 6, ['coalesce', ['get', 'height'], 8]],
          ],
          'fill-extrusion-base': ['coalesce', ['get', 'min_height'], 0],
          'fill-extrusion-vertical-gradient': true,
          'fill-extrusion-ambient-occlusion-intensity': 0.35,
          'fill-extrusion-opacity': 1,
        },
      },
      {
        'id': 'road-label',
        'type': 'symbol',
        'source': 'streets',
        'source-layer': 'road',
        'minzoom': 15,
        'filter': ['has', 'name'],
        'layout': {
          'text-field': ['get', 'name'],
          'text-font': ['DIN Pro Bold', 'Arial Unicode MS Bold'],
          'text-size': 14,
          'symbol-placement': 'line',
          'text-max-angle': 30,
        },
        'paint': {'text-color': p.label, 'text-halo-color': p.labelHalo, 'text-halo-width': 2.5},
      },
      {
        'id': 'place-label',
        'type': 'symbol',
        'source': 'streets',
        'source-layer': 'place_label',
        'maxzoom': 15,
        'layout': {
          'text-field': ['get', 'name'],
          'text-font': ['DIN Pro Bold', 'Arial Unicode MS Bold'],
          'text-size': ['interpolate', ['linear'], ['zoom'], 8, 12, 14, 18],
        },
        'paint': {'text-color': p.label, 'text-halo-color': p.labelHalo, 'text-halo-width': 3},
      },
      {'id': 'top', 'type': 'slot'},
    ],
  };
}

String cartoonStyleJson({required bool dark}) => jsonEncode(cartoonStyle(dark: dark));
