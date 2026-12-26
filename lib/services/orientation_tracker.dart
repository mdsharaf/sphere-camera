import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:vector_math/vector_math_64.dart';

/// Fuses gyroscope and accelerometer streams into a smooth 3D camera orientation
/// [Quaternion] (world space: +X right, +Y up, -Z forward) and tracks angular speed
/// for motion-blur stability detection.
class OrientationTracker extends ChangeNotifier {
  Quaternion _orientation = Quaternion.identity();
  Quaternion _yawOffset = Quaternion.identity();
  double _angularSpeedRadPerSec = 0.0;

  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;

  DateTime? _lastGyroTime;
  Vector3 _gravity = Vector3(0, 9.81, 0);
  bool _running = false;

  /// Current camera orientation in world space, recentered by [_yawOffset].
  Quaternion get orientation => (_yawOffset * _orientation)..normalize();

  /// Current angular speed magnitude in radians/sec (used to detect steady hold).
  double get angularSpeedRadPerSec => _angularSpeedRadPerSec;

  bool get isRunning => _running;

  void start() {
    if (_running) return;
    _running = true;
    _lastGyroTime = null;

    _accelSub = accelerometerEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen((event) {
      // Low-pass filter gravity vector.
      const alpha = 0.15;
      _gravity = Vector3(
        _gravity.x * (1 - alpha) + event.x * alpha,
        _gravity.y * (1 - alpha) + event.y * alpha,
        _gravity.z * (1 - alpha) + event.z * alpha,
      );
    });

    _gyroSub = gyroscopeEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen(_onGyro);
  }

  void _onGyro(GyroscopeEvent event) {
    final now = DateTime.now();
    if (_lastGyroTime == null) {
      _lastGyroTime = now;
      return;
    }

    final dt = now.difference(_lastGyroTime!).inMicroseconds / 1e6;
    _lastGyroTime = now;
    if (dt <= 0 || dt > 0.5) return;

    final wx = event.x;
    final wy = event.y;
    final wz = event.z;
    final speed = math.sqrt(wx * wx + wy * wy + wz * wz);
    _angularSpeedRadPerSec = speed;

    if (speed > 1e-4) {
      final axis = Vector3(wx / speed, wy / speed, wz / speed);
      final deltaQ = Quaternion.axisAngle(axis, speed * dt);
      _orientation = (_orientation * deltaQ)..normalize();
    }

    // Complementary pitch/roll drift correction toward measured gravity.
    _applyGravityCorrection();

    notifyListeners();
  }

  void _applyGravityCorrection() {
    final gLen = _gravity.length;
    if (gLen < 1.0) return;

    // Measured up vector in device space.
    final measuredUpLocal = _gravity / gLen;
    // Predicted up vector in device space from current orientation.
    final predictedUpLocal = _orientation.conjugated().rotated(Vector3(0, 1, 0))
      ..normalize();

    final dot = predictedUpLocal.dot(measuredUpLocal).clamp(-1.0, 1.0);
    final angle = math.acos(dot);
    if (angle < 1e-3) return;

    final axis = predictedUpLocal.cross(measuredUpLocal);
    if (axis.length2 < 1e-6) return;
    axis.normalize();

    // Small complementary gain (2%) to gently eliminate tilt drift without jitter.
    const gain = 0.02;
    final correction = Quaternion.axisAngle(axis, angle * gain);
    _orientation = (_orientation * correction)..normalize();
  }

  /// Recenters horizontal yaw so the current look direction becomes forward (-Z).
  void recenter() {
    final forward = _orientation.rotated(Vector3(0, 0, -1));
    final yaw = math.atan2(forward.x, -forward.z);
    _yawOffset = Quaternion.axisAngle(Vector3(0, 1, 0), -yaw);
    notifyListeners();
  }

  /// Updates orientation directly (useful for tests or simulator controls).
  void setSimulatedOrientation(Quaternion q, {double angularSpeed = 0.0}) {
    _orientation = q.clone()..normalize();
    _angularSpeedRadPerSec = angularSpeed;
    notifyListeners();
  }

  void stop() {
    _running = false;
    _gyroSub?.cancel();
    _accelSub?.cancel();
    _gyroSub = null;
    _accelSub = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
