import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The tilted map is drawn larger than the screen, otherwise the corners
/// that recede into the distance show an empty background.
const double kTiltWidthFactor = 1.35;
const double kTiltHeightFactor = 1.75;

/// Vertical position of the tilt axis, as a fraction of the screen height.
const double kTiltPivot = 0.775;

/// Apple Maps–like driver tilt on top of flutter_map (no MapLibre).
/// The far road (top) shrinks. The perspective is relative to the screen
/// [height], so phones and tablets look alike and the map never folds over.
Matrix4 driverTiltMatrix({double degrees = 30, double height = 900}) {
  return Matrix4.identity()
    ..setEntry(3, 2, 0.55 / math.max(height, 1))
    ..rotateX(-degrees * math.pi / 180)
    ..scaleByDouble(1.1, 1.1, 1.1, 1);
}

class DriverMapFrame extends StatelessWidget {
  const DriverMapFrame({
    super.key,
    required this.tilted,
    required this.child,
  });

  final bool tilted;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Same widget tree in 2D and 3D, so toggling never rebuilds the map.
    // No LayoutBuilder here: around the map it kept tiles that had arrived
    // from being drawn until the map was moved.
    final height = MediaQuery.sizeOf(context).height;
    return ClipRect(
      child: CustomSingleChildLayout(
        delegate: _OverhangLayout(
          tilted ? kTiltWidthFactor : 1,
          tilted ? kTiltHeightFactor : 1,
        ),
        child: Transform(
          // The axis sits at [kTiltPivot] of the visible area.
          alignment: const Alignment(
              0, (kTiltPivot - 0.5) * 2 / kTiltHeightFactor),
          transform: tilted
              ? driverTiltMatrix(height: height)
              : Matrix4.identity(),
          filterQuality: tilted ? FilterQuality.low : null,
          child: child,
        ),
      ),
    );
  }
}

/// Gives the child a multiple of the available size, centred on it.
class _OverhangLayout extends SingleChildLayoutDelegate {
  const _OverhangLayout(this.widthFactor, this.heightFactor);

  final double widthFactor;
  final double heightFactor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    return BoxConstraints.tight(
      Size(size.width * widthFactor, size.height * heightFactor),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
        (size.width - childSize.width) / 2,
        (size.height - childSize.height) / 2,
      );

  @override
  bool shouldRelayout(_OverhangLayout oldDelegate) =>
      oldDelegate.widthFactor != widthFactor ||
      oldDelegate.heightFactor != heightFactor;
}
