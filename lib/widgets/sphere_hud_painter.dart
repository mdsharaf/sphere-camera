import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;

import '../models/sphere_target.dart';
import '../services/sphere_math.dart';

/// Paints the 3D-projected target dots, center alignment reticle, and
/// off-screen directional indicator over the live camera preview.
class SphereHudPainter extends CustomPainter {
  SphereHudPainter({
    required this.targets,
    required this.orientation,
    required this.holdProgress,
    required this.isAligned,
    required this.isCapturing,
    this.verticalFovDeg = 60.0,
  });

  final List<SphereTarget> targets;
  final Quaternion orientation;
  final double holdProgress;
  final bool isAligned;
  final bool isCapturing;
  final double verticalFovDeg;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    ProjectedTarget? nearestUncaptured;
    var nearestError = double.infinity;

    // 1. Project and draw all sphere targets
    for (final target in targets) {
      final proj = SphereMath.projectTarget(
        target: target,
        cameraOrientation: orientation,
        viewportWidth: size.width,
        viewportHeight: size.height,
        verticalFovDeg: verticalFovDeg,
      );

      if (!target.isCaptured && proj.angularErrorDeg < nearestError) {
        nearestError = proj.angularErrorDeg;
        nearestUncaptured = proj;
      }

      if (!proj.inFront) continue;

      final pos = Offset(proj.screenX, proj.screenY);
      // Skip dots far outside the viewport
      if (pos.dx < -40 ||
          pos.dx > size.width + 40 ||
          pos.dy < -40 ||
          pos.dy > size.height + 40) {
        continue;
      }

      if (target.isCaptured) {
        _drawCapturedDot(canvas, pos);
      } else {
        final isClosest = proj.angularErrorDeg < 6.0;
        _drawTargetDot(canvas, pos, highlight: isClosest);
      }
    }

    // 2. Draw directional guide arrow if nearest uncaptured target is off-center
    if (nearestUncaptured != null && nearestUncaptured.angularErrorDeg > 14.0) {
      _drawDirectionGuide(canvas, center, nearestUncaptured);
    }

    // 3. Draw fixed center reticle + dwell progress arc
    _drawCenterReticle(canvas, center);
  }

  void _drawCapturedDot(Canvas canvas, Offset pos) {
    final fill = Paint()
      ..color = Colors.greenAccent.withValues(alpha: 0.45)
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = Colors.greenAccent.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    canvas.drawCircle(pos, 7, fill);
    canvas.drawCircle(pos, 7, stroke);
  }

  void _drawTargetDot(Canvas canvas, Offset pos, {required bool highlight}) {
    final outerRadius = highlight ? 15.0 : 11.0;
    final glow = Paint()
      ..color = (highlight ? Colors.cyanAccent : Colors.white)
          .withValues(alpha: 0.25)
      ..style = PaintingStyle.fill;
    final core = Paint()
      ..color = highlight ? Colors.cyanAccent : Colors.white
      ..style = PaintingStyle.fill;

    canvas.drawCircle(pos, outerRadius, glow);
    canvas.drawCircle(pos, 6.0, core);
  }

  void _drawDirectionGuide(
    Canvas canvas,
    Offset center,
    ProjectedTarget target,
  ) {
    final dx = target.screenX - center.dx;
    final dy = target.screenY - center.dy;
    final angle = math.atan2(dy, dx);
    const ringRadius = 68.0;

    final tip = Offset(
      center.dx + math.cos(angle) * (ringRadius + 14),
      center.dy + math.sin(angle) * (ringRadius + 14),
    );
    final left = Offset(
      center.dx + math.cos(angle - 0.18) * ringRadius,
      center.dy + math.sin(angle - 0.18) * ringRadius,
    );
    final right = Offset(
      center.dx + math.cos(angle + 0.18) * ringRadius,
      center.dy + math.sin(angle + 0.18) * ringRadius,
    );

    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();

    final paint = Paint()
      ..color = Colors.cyanAccent.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, paint);
  }

  void _drawCenterReticle(Canvas canvas, Offset center) {
    const radius = 34.0;
    final ringColor = isCapturing
        ? Colors.amberAccent
        : (isAligned ? Colors.greenAccent : Colors.white.withValues(alpha: 0.85));

    final ringPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = isAligned ? 3.0 : 2.0;

    canvas.drawCircle(center, radius, ringPaint);

    // Center crosshair dot
    canvas.drawCircle(
      center,
      2.5,
      Paint()..color = ringColor,
    );

    // Animated dwell progress arc
    if (holdProgress > 0.0) {
      final progressPaint = Paint()
        ..color = Colors.greenAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius + 6),
        -math.pi / 2,
        2 * math.pi * holdProgress,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant SphereHudPainter oldDelegate) {
    return oldDelegate.orientation != orientation ||
        oldDelegate.holdProgress != holdProgress ||
        oldDelegate.isAligned != isAligned ||
        oldDelegate.isCapturing != isCapturing ||
        oldDelegate.targets != targets;
  }
}
