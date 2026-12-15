import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../../models/navigation_models.dart';

/// OSRM lane row: one arrow per real lane, valid lanes lit, others dim.
/// Hidden when the step has no intersection.lanes.
class LaneGuidanceRow extends StatelessWidget {
  const LaneGuidanceRow({
    super.key,
    required this.lanes,
    this.compact = false,
    this.maneuverModifier = '',
  });

  final List<NavLane> lanes;
  final bool compact;
  /// Step modifier ("left", "slight right"…), used to light the right arrow
  /// when OSRM does not say which indication of a lane is the valid one.
  final String maneuverModifier;

  @override
  Widget build(BuildContext context) {
    if (lanes.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lit = isDark ? Colors.white : MapsColors.ink;
    final dim = (isDark ? Colors.white : MapsColors.ink).withValues(alpha: 0.22);
    final hasValid = lanes.any((l) => l.valid);
    final h = compact ? 28.0 : 34.0;
    final w = compact ? 24.0 : 28.0;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < lanes.length; i++) ...[
              if (i > 0) SizedBox(width: compact ? 4 : 6),
              SizedBox(
                width: w,
                height: h,
                child: CustomPaint(
                  painter: _LaneArrowPainter(
                    indications: lanes[i].indications,
                    highlight: lanes[i].valid
                        ? (lanes[i].validIndication ?? maneuverModifier)
                        : '',
                    color: (!hasValid || lanes[i].valid) ? lit : dim,
                    emphasis: !hasValid || lanes[i].valid,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The arrows of one lane grow from the same stem, as painted on the road.
/// Null for a single arrow, which centres itself.
double? laneStemX(Size size, List<String> dirs) {
  if (dirs.length < 2) return null;
  final left = dirs.any((d) => d.toLowerCase().contains('left'));
  final right = dirs.any((d) => d.toLowerCase().contains('right'));
  final side = left == right ? 0.0 : (right ? 1.0 : -1.0);
  return size.width / 2 - side * size.width * 0.14;
}

/// A road-marking arrow: straight stem, then a bend toward [dir]. Every point
/// stays inside [size], so neighbouring lanes never overlap.
({
  Offset base,
  Offset bend,
  Offset tip,
  Offset barbA,
  Offset barbB,
}) laneArrowGeometry(Size size, String dir, {double? stemX}) {
  final d = dir.toLowerCase();
  final side = d.contains('left') ? -1.0 : (d.contains('right') ? 1.0 : 0.0);
  final double degrees = side == 0
      ? 0
      : d.contains('slight')
          ? 32
          : d.contains('sharp')
              ? 125
              : 90;
  final angle = side * degrees * math.pi / 180;
  const head = 6.5;
  const margin = 2.0;
  final cx = size.width / 2;
  final base = Offset(
    stemX ?? cx - side * size.width * 0.14,
    size.height - margin,
  );
  final bend = Offset(
    base.dx,
    side == 0
        ? size.height * 0.5
        : size.height * (d.contains('sharp') ? 0.34 : 0.48),
  );
  final dirVec = Offset(math.sin(angle), -math.cos(angle));
  // Longest second segment that keeps the tip inside the box.
  var length = side == 0 ? bend.dy - margin : size.height * 0.36;
  if (dirVec.dx.abs() > 0.01) {
    final room = dirVec.dx > 0 ? size.width - margin - bend.dx : bend.dx - margin;
    length = math.min(length, room / dirVec.dx.abs());
  }
  final tip = bend + dirVec * length;
  Offset barb(double spread) {
    final a = angle + math.pi + spread;
    final p = tip + Offset(math.sin(a), -math.cos(a)) * head;
    return Offset(
      p.dx.clamp(0.0, size.width),
      p.dy.clamp(0.0, size.height),
    );
  }

  return (
    base: base,
    bend: bend,
    tip: tip,
    barbA: barb(0.72),
    barbB: barb(-0.72),
  );
}

class _LaneArrowPainter extends CustomPainter {
  _LaneArrowPainter({
    required this.indications,
    required this.color,
    required this.emphasis,
    this.highlight = '',
  });

  final List<String> indications;
  final Color color;
  final bool emphasis;
  /// Indication that follows the route; the other arrows of the same lane are
  /// drawn faint so a multi-arrow lane reads as one clear choice.
  final String highlight;

  bool _sameSide(String a, String b) {
    final x = a.toLowerCase();
    final y = b.toLowerCase();
    if (x.contains('uturn') || y.contains('uturn')) {
      return x.contains('uturn') && y.contains('uturn');
    }
    if (x.contains('left') != y.contains('left')) return false;
    if (x.contains('right') != y.contains('right')) return false;
    return true;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dirs = indications.isEmpty ? const ['straight'] : indications;
    final hasMatch = dirs.length > 1 &&
        highlight.isNotEmpty &&
        dirs.any((d) => _sameSide(d, highlight));
    // Faint arrows first, the followed one last so it stays on top.
    final ordered = [...dirs]..sort((a, b) {
        final am = hasMatch && _sameSide(a, highlight) ? 1 : 0;
        final bm = hasMatch && _sameSide(b, highlight) ? 1 : 0;
        return am.compareTo(bm);
      });
    for (final dir in ordered) {
      final isFollowed = !hasMatch || _sameSide(dir, highlight);
      final paint = Paint()
        ..color = isFollowed ? color : color.withValues(alpha: 0.32)
        ..strokeWidth = emphasis && isFollowed ? 3.2 : 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      _paintIndication(canvas, size, dir, paint, laneStemX(size, dirs));
    }
  }

  void _paintIndication(
    Canvas canvas,
    Size size,
    String raw,
    Paint paint,
    double? stemX,
  ) {
    final dir = raw.toLowerCase().trim();
    if (dir.contains('uturn') || dir.contains('u-turn')) {
      _paintUturn(canvas, size, paint, dir.contains('right'));
      return;
    }

    final arrow = laneArrowGeometry(size, dir, stemX: stemX);
    final path = Path()
      ..moveTo(arrow.base.dx, arrow.base.dy)
      ..lineTo(arrow.bend.dx, arrow.bend.dy)
      ..lineTo(arrow.tip.dx, arrow.tip.dy);
    canvas.drawPath(path, paint);

    final head = Path()
      ..moveTo(arrow.barbA.dx, arrow.barbA.dy)
      ..lineTo(arrow.tip.dx, arrow.tip.dy)
      ..lineTo(arrow.barbB.dx, arrow.barbB.dy);
    canvas.drawPath(head, paint);
  }

  void _paintUturn(Canvas canvas, Size size, Paint paint, bool right) {
    final cx = size.width / 2;
    final bottom = size.height - 1.5;
    final midY = size.height * 0.42;
    final side = right ? 1.0 : -1.0;
    final x2 = cx + side * (size.width * 0.32);
    final path = Path()
      ..moveTo(cx, bottom)
      ..lineTo(cx, midY)
      ..arcToPoint(
        Offset(x2, midY),
        radius: Radius.circular((x2 - cx).abs() / 2),
        clockwise: right,
      )
      ..lineTo(x2, bottom - 6);
    canvas.drawPath(path, paint);
    final head = Path()
      ..moveTo(x2 - side * 5.5, bottom - 13)
      ..lineTo(x2, bottom - 5)
      ..lineTo(x2 + side * 5.5, bottom - 13);
    canvas.drawPath(head, paint);
  }

  @override
  bool shouldRepaint(covariant _LaneArrowPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.emphasis != emphasis ||
        oldDelegate.highlight != highlight ||
        oldDelegate.indications.join() != indications.join();
  }
}
