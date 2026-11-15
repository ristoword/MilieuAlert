import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/zone_status.dart';
import 'location_provider.dart';

enum ZoneEventKind { entered, dwell, exited }

class ZoneEvent {
  const ZoneEvent({
    required this.seq,
    required this.kind,
    required this.zoneId,
    required this.zoneName,
    required this.allowed,
    required this.at,
  });

  final DateTime at;
  final int seq;
  final ZoneEventKind kind;
  final String zoneId;
  final String zoneName;
  final bool allowed;
}

/// Turns the raw "am I inside a zone" stream into a few one-shot events:
/// entered, stopped for 2+ minutes inside, and exited. GPS jitter on the zone
/// border is absorbed by a short exit debounce so it never spams.
class ZoneEventNotifier extends StateNotifier<ZoneEvent?> {
  ZoneEventNotifier(this._ref) : super(null) {
    _ref.listen<LocationState>(locationProvider, _onLocation);
  }

  final Ref _ref;

  static const Duration stationaryThreshold = Duration(minutes: 2);
  static const Duration exitDebounce = Duration(seconds: 15);
  static const double _movingMps = 1.5;

  int _seq = 0;
  String? _zoneId;
  String _zoneName = '';
  bool _allowed = true;
  DateTime? _stoppedSince;
  bool _dwellFired = false;
  DateTime? _outsideSince;

  void _emit(ZoneEventKind kind) {
    final id = _zoneId;
    if (id == null) return;
    state = ZoneEvent(
      seq: ++_seq,
      kind: kind,
      zoneId: id,
      zoneName: _zoneName,
      allowed: _allowed,
      at: DateTime.now(),
    );
  }

  void _onLocation(LocationState? prev, LocationState next) {
    final now = DateTime.now();
    final z = next.nearestZone;
    final inside = z != null && z.status == ZoneStatus.inside;

    if (inside) {
      _outsideSince = null;
      if (_zoneId != z.zoneId) {
        // Moved into a (different) zone.
        if (_zoneId != null) _emit(ZoneEventKind.exited);
        _zoneId = z.zoneId;
        _zoneName = z.zoneName;
        _allowed = z.isVehicleAllowed != false;
        _stoppedSince = null;
        _dwellFired = false;
        _emit(ZoneEventKind.entered);
        return;
      }
      _allowed = z.isVehicleAllowed != false;
      final speed = next.speed;
      final moving = speed != null && speed > _movingMps;
      if (moving) {
        _stoppedSince = null;
      } else {
        _stoppedSince ??= now;
        if (!_dwellFired && now.difference(_stoppedSince!) >= stationaryThreshold) {
          _dwellFired = true;
          _emit(ZoneEventKind.dwell);
        }
      }
      return;
    }

    if (_zoneId == null) return;
    _outsideSince ??= now;
    if (now.difference(_outsideSince!) >= exitDebounce) {
      _emit(ZoneEventKind.exited);
      _zoneId = null;
      _stoppedSince = null;
      _dwellFired = false;
      _outsideSince = null;
    }
  }
}

final zoneEventProvider =
    StateNotifierProvider<ZoneEventNotifier, ZoneEvent?>((ref) {
  return ZoneEventNotifier(ref);
});
