import 'package:vector_math/vector_math_64.dart';

/// A single capture point on the unit sphere.
class SphereTarget {
  SphereTarget({
    required this.id,
    required this.direction,
    required this.yawDeg,
    required this.pitchDeg,
    this.imagePath,
    this.capturedOrientation,
  });

  final int id;

  /// Unit vector in world space (Y-up, -Z forward, +X right).
  final Vector3 direction;

  /// Horizontal angle in degrees (-180..180).
  final double yawDeg;

  /// Vertical elevation angle in degrees (-90..90).
  final double pitchDeg;

  /// Path to the captured JPEG frame, if captured.
  String? imagePath;

  /// Recorded device orientation quaternion at the moment of capture.
  Quaternion? capturedOrientation;

  bool get isCaptured => imagePath != null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'yawDeg': yawDeg,
        'pitchDeg': pitchDeg,
        'direction': [direction.x, direction.y, direction.z],
        'imagePath': imagePath,
        'quaternion': capturedOrientation == null
            ? null
            : [
                capturedOrientation!.x,
                capturedOrientation!.y,
                capturedOrientation!.z,
                capturedOrientation!.w,
              ],
      };
}

/// Result of projecting a 3D [SphereTarget] onto the 2D camera viewport.
class ProjectedTarget {
  const ProjectedTarget({
    required this.target,
    required this.screenX,
    required this.screenY,
    required this.inFront,
    required this.angularErrorDeg,
  });

  final SphereTarget target;
  final double screenX;
  final double screenY;
  final bool inFront;
  final double angularErrorDeg;
}
