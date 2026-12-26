import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import '../models/sphere_target.dart';

/// Math utilities for 360° sphere target layout and 3D-to-2D HUD projection.
///
/// World coordinate convention:
/// - +X: right
/// - +Y: up (zenith)
/// - -Z: forward (initial camera look direction)
class SphereMath {
  /// Generates 30 evenly distributed capture targets covering a full 360°×180° sphere
  /// with ~40% overlap for portrait mobile cameras (~50° H × 68° V FOV):
  /// - Horizon (0°): 12 shots (30° apart)
  /// - Upper (+45°): 8 shots (45° apart)
  /// - Lower (-45°): 8 shots (45° apart)
  /// - Zenith (+90°) & Nadir (-90°): 1 shot each
  static List<SphereTarget> generateSphereTargets() {
    final targets = <SphereTarget>[];
    var id = 0;

    void addRing(double pitchDeg, int count, {double yawOffsetDeg = 0}) {
      final pitchRad = radians(pitchDeg);
      final cosPitch = math.cos(pitchRad);
      final sinPitch = math.sin(pitchRad);

      for (var i = 0; i < count; i++) {
        final yawDeg = (i * (360.0 / count) + yawOffsetDeg) % 360.0;
        final yawRad = radians(yawDeg);
        // -Z is forward at yaw = 0, +X is right at yaw = 90°
        final dir = Vector3(
          math.sin(yawRad) * cosPitch,
          sinPitch,
          -math.cos(yawRad) * cosPitch,
        )..normalize();

        targets.add(
          SphereTarget(
            id: id++,
            direction: dir,
            yawDeg: yawDeg,
            pitchDeg: pitchDeg,
          ),
        );
      }
    }

    addRing(0, 12);
    addRing(45, 8, yawOffsetDeg: 22.5);
    addRing(-45, 8, yawOffsetDeg: 22.5);

    // Zenith
    targets.add(
      SphereTarget(
        id: id++,
        direction: Vector3(0, 1, 0),
        yawDeg: 0,
        pitchDeg: 90,
      ),
    );
    // Nadir
    targets.add(
      SphereTarget(
        id: id++,
        direction: Vector3(0, -1, 0),
        yawDeg: 0,
        pitchDeg: -90,
      ),
    );

    return targets;
  }

  /// Projects [target] onto a 2D viewport of size ([viewportWidth], [viewportHeight])
  /// given the camera's world-space orientation [cameraOrientation] and vertical FOV.
  static ProjectedTarget projectTarget({
    required SphereTarget target,
    required Quaternion cameraOrientation,
    required double viewportWidth,
    required double viewportHeight,
    double verticalFovDeg = 60.0,
  }) {
    // Transform world-space target direction into camera-local space.
    final localDir = cameraOrientation.rotated(target.direction.clone())
      ..normalize();

    // Camera looks along -Z in local space.
    final forwardDot = (-localDir.z).clamp(-1.0, 1.0);
    final angularErrorDeg = degrees(math.acos(forwardDot));
    final inFront = localDir.z < -0.05;

    final halfV = math.tan(radians(verticalFovDeg * 0.5));
    final aspect = viewportHeight > 0 ? viewportWidth / viewportHeight : 1.0;
    final halfH = halfV * aspect;

    final depth = inFront ? -localDir.z : 0.05;
    final ndcX = (localDir.x / depth) / halfH;
    final ndcY = (localDir.y / depth) / halfV;

    final screenX = (ndcX * 0.5 + 0.5) * viewportWidth;
    final screenY = (0.5 - ndcY * 0.5) * viewportHeight;

    return ProjectedTarget(
      target: target,
      screenX: screenX,
      screenY: screenY,
      inFront: inFront,
      angularErrorDeg: angularErrorDeg,
    );
  }
}
