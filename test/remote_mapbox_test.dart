import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:milieu_alert/providers/remote_config_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<RemoteMapboxState> run(MockClient client, {bool? cached}) async {
  SharedPreferences.setMockInitialValues(
    cached == null ? {} : {'remote_mapbox_allowed': cached},
  );
  final prefs = await SharedPreferences.getInstance();
  final n = RemoteMapboxNotifier(
    prefs,
    client: client,
    timeout: const Duration(milliseconds: 200),
  );
  for (var i = 0; i < 50 && !n.state.ready; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return n.state;
}

void main() {
  test('server says off: Mapbox is off and remembered', () async {
    final s = await run(MockClient((_) async => http.Response('{"mapbox":false}', 200)));
    expect(s.ready, isTrue);
    expect(s.allowed, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('remote_mapbox_allowed'), isFalse);
  });

  test('server says on', () async {
    final s = await run(MockClient((_) async => http.Response('{"mapbox":true}', 200)), cached: false);
    expect(s.allowed, isTrue);
  });

  test('server unreachable: last answer is kept', () async {
    final s = await run(MockClient((_) async => throw Exception('offline')), cached: false);
    expect(s.ready, isTrue);
    expect(s.allowed, isFalse);
  });

  test('old server without /api/config: Mapbox stays on', () async {
    final s = await run(MockClient((_) async => http.Response('not found', 404)));
    expect(s.allowed, isTrue);
  });

  test('parseMapboxAllowed ignores bad answers', () {
    expect(parseMapboxAllowed('<html>', fallback: true), isTrue);
    expect(parseMapboxAllowed('{"mapbox":"no"}', fallback: false), isFalse);
  });
}
