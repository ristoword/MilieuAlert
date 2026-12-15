import 'package:flutter_test/flutter_test.dart';
import 'package:milieu_alert/models/hazard_report.dart';
import 'package:milieu_alert/providers/hazard_provider.dart';

HazardReport _report(String id, double meters, {int deny = 0}) => HazardReport(
      id: id,
      type: HazardType.jam,
      lat: 52,
      lon: 4.5,
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      denyCount: deny,
      distanceMeters: meters,
    );

void main() {
  test('una segnalazione lontana viene annunciata quando ci si avvicina', () {
    final announced = <String>{};
    var alerts = mergeIncoming(
      reports: [_report('a', 3000)],
      previous: const [],
      announced: announced,
    );
    expect(alerts, isEmpty);
    alerts = mergeIncoming(
      reports: [_report('a', 900)],
      previous: alerts,
      announced: announced,
    );
    expect(alerts.single.id, 'a');
    alerts = mergeIncoming(
      reports: [_report('a', 400)],
      previous: alerts,
      announced: announced,
    );
    expect(alerts.single.distanceMeters, 400);
  });

  test('la prima segnalazione di un altro conducente viene annunciata', () {
    final announced = <String>{};
    mergeIncoming(reports: const [], previous: const [], announced: announced);
    final alerts = mergeIncoming(
      reports: [_report('b', 500)],
      previous: const [],
      announced: announced,
    );
    expect(alerts, hasLength(1));
  });

  test('segnalazioni proprie, rimosse o superate non restano', () {
    final announced = <String>{'mine'};
    expect(
      mergeIncoming(
        reports: [_report('mine', 10), _report('no', 100, deny: 3)],
        previous: [_report('gone', 100)],
        announced: announced,
      ),
      isEmpty,
    );
  });
}
