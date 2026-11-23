import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../../models/navigation_models.dart';
import '../../../models/poi_category.dart';

class LocationPuck extends StatelessWidget {
  const LocationPuck({super.key, this.heading, this.car = false});

  final double? heading;

  /// Draw a top-down car instead of the blue dot (used while navigating).
  final bool car;

  @override
  Widget build(BuildContext context) {
    final deg = heading;
    if (car) {
      final carWidget = SizedBox(
        width: 40,
        height: 40,
        child: CustomPaint(painter: _CarPainter()),
      );
      if (deg == null || deg < 0 || deg > 360 || deg == 0) return carWidget;
      return Transform.rotate(angle: deg * math.pi / 180, child: carWidget);
    }
    final rotate = deg != null && deg >= 0 && deg <= 360;
    final puck = SizedBox(
      width: 36,
      height: 36,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (rotate)
            Positioned(
              top: 0,
              child: CustomPaint(
                size: const Size(14, 10),
                painter: _PuckConePainter(),
              ),
            ),
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: MapsColors.route,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: MapsColors.route.withValues(alpha: 0.45),
                  blurRadius: 8,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!rotate) return puck;
    return Transform.rotate(
      angle: deg * math.pi / 180,
      child: puck,
    );
  }
}

/// Simple top-down car: shadow, body, glass and roof, pointing up.
class _CarPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final cx = w / 2;
    final bodyW = w * 0.46, bodyH = h * 0.86;
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, h / 2), width: bodyW, height: bodyH),
      Radius.circular(bodyW * 0.42),
    );
    canvas.drawRRect(
      body.shift(const Offset(1.5, 2.5)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    // Wheels
    final wheel = Paint()..color = const Color(0xFF1C1C1E);
    for (final dy in [h * 0.28, h * 0.74]) {
      for (final dx in [cx - bodyW / 2 - 1, cx + bodyW / 2 + 1]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: Offset(dx, dy), width: 3.2, height: h * 0.16),
            const Radius.circular(1.5),
          ),
          wheel,
        );
      }
    }
    canvas.drawRRect(body, Paint()..color = MapsColors.route);
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.white,
    );
    // Windshield, roof, rear window
    final glass = Paint()..color = const Color(0xFF0B1B33).withValues(alpha: 0.85);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset(cx, h * 0.34), width: bodyW * 0.74, height: h * 0.16),
        const Radius.circular(3),
      ),
      glass,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset(cx, h * 0.52), width: bodyW * 0.7, height: h * 0.18),
        const Radius.circular(3),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.22),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: Offset(cx, h * 0.7), width: bodyW * 0.66, height: h * 0.1),
        const Radius.circular(3),
      ),
      glass,
    );
    // Headlights
    final light = Paint()..color = const Color(0xFFFFE9A8);
    canvas.drawCircle(Offset(cx - bodyW * 0.26, h * 0.1), 1.6, light);
    canvas.drawCircle(Offset(cx + bodyW * 0.26, h * 0.1), 1.6, light);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PuckConePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = MapsColors.route.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Small traffic-light marker for signalised junctions on the route.
class TrafficLightPin extends StatelessWidget {
  const TrafficLightPin({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF2B2F36),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 4,
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 3),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _Lamp(Color(0xFFFF3B30)),
          _Lamp(Color(0xFFFFC107)),
          _Lamp(Color(0xFF34C759)),
        ],
      ),
    );
  }
}

class _Lamp extends StatelessWidget {
  const _Lamp(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class CameraPin extends StatelessWidget {
  const CameraPin({super.key, this.community = false});

  final bool community;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          decoration: BoxDecoration(
            color: community ? const Color(0xFFFF3B30) : const Color(0xFFFF9F0A),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 6,
              ),
            ],
          ),
          child: Icon(
            community ? Icons.videocam_outlined : Icons.videocam,
            color: Colors.white,
            size: 16,
          ),
        ),
        if (community)
          const Positioned(
            right: -3,
            bottom: -3,
            child: CircleAvatar(
              radius: 7,
              backgroundColor: Colors.white,
              child: Icon(Icons.person, size: 10, color: Color(0xFFFF3B30)),
            ),
          ),
      ],
    );
  }
}

class HazardPin extends StatelessWidget {
  const HazardPin({
    super.key,
    required this.icon,
    required this.color,
  });

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 6,
          ),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: 16),
    );
  }
}

class PoiPin extends StatelessWidget {
  const PoiPin({super.key, required this.hit});

  final PlaceHit hit;

  @override
  Widget build(BuildContext context) {
    final cat = poiCategoryById(hit.category);
    final color = hit.inLez ? MapsColors.lezOnRouteBorder : MapsColors.route;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 6,
              ),
            ],
          ),
          child: Icon(
            cat?.icon ?? Icons.place_rounded,
            color: Colors.white,
            size: 16,
          ),
        ),
        if (hit.inLez)
          const Positioned(
            right: -2,
            top: -2,
            child: Icon(
              Icons.shield,
              size: 12,
              color: Colors.white,
            ),
          ),
      ],
    );
  }
}
