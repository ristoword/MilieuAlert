import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:milieu_alert/screens/map/widgets/cartoon_style.dart';

void main() {
  List<Map<String, Object?>> layers(bool dark) =>
      (cartoonStyle(dark: dark)['layers']! as List).cast<Map<String, Object?>>();

  test('has the bottom, middle and top slots the app layers use, in order', () {
    final ids = [for (final l in layers(false)) if (l['type'] == 'slot') l['id']];
    expect(ids, ['bottom', 'middle', 'top']);
  });

  test('route and pins slots sit above roads; buildings above the route slot', () {
    final ids = [for (final l in layers(false)) l['id']];
    expect(ids.indexOf('middle'), greaterThan(ids.indexOf('road')));
    expect(ids.indexOf('building'), greaterThan(ids.indexOf('middle')));
    expect(ids.indexOf('top'), ids.length - 1);
  });

  test('3D buildings come from Mapbox Streets with real heights', () {
    final b = layers(false).firstWhere((l) => l['id'] == 'building');
    expect(b['type'], 'fill-extrusion');
    expect(b['source-layer'], 'building');
    expect(jsonEncode(b['paint']), contains('"height"'));
  });

  test('day and night use different colors and valid JSON', () {
    final day = cartoonStyleJson(dark: false);
    final night = cartoonStyleJson(dark: true);
    expect(day, isNot(night));
    expect((jsonDecode(day) as Map)['name'], kCartoonStyleName);
    expect(day, contains(CartoonPalette.day.land));
    expect(night, contains(CartoonPalette.night.land));
  });
}
