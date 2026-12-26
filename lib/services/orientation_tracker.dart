import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:vector_math/vector_math_64.dart';

/// Tracks 3D camera orientation as a smooth, drift-free [Quaternion]
/// (world space: +X right, +Y up, -Z forward) and angular speed in rad/s.
///
/// On Android, uses the hardware-fused `TYPE_GAME_ROTATION_VECTOR` sensor via
/// a native `EventChannel`. Falls back to complementary gyro+accel fusion on
/// other platforms.
class OrientationTracker extends ChangeNotifier {
  static const EventChannel _rotationChannel =
      EventChannel('com.spherecamera/rotation_vector');

  // Converts Android Z-up world (East +X, North +Y, Up +Z) to our Y-up world
  // (+X right, +Y up, -Z forward).
  static final Quaternion _androidToSphereWorld =
      Quaternion.axisAngle(Vector3(1, 0, 0), -math.pi / 2);

  Quaternion _orientation = Quaternion.identity();
  Quaternion _smoothedOrientation = Quaternion.identity();
  Quaternion _yawOffset = Quaternion.identity();
  double _angularSpeedRadPerSec = 0.0;

  StreamSubscription<dynamic>? _nativeRotSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;

  DateTime? _lastSampleTime;
  Vector3 _gravity = Vector3(0, 9.81, 0);
  bool _running = false;
  bool _hasInitialSample = false;

  /// Current smoothed camera orientation in world space, recentered by [_yawOffset].
  Quaternion get orientation => (_yawOffset * _smoothedOrientation)..normalize();

  /// Current angular speed magnitude in radians/sec (used to detect steady hold).
  double get angularSpeedRadPerSec => _angularSpeedRadPerSec;

  bool get isRunning => _running;

  void start() {
    if (_running) return;
    _running = true;
    _lastSampleTime = null;
    _hasInitialSample = false;

    if (!kIsWeb && Platform.isAndroid) {
      _nativeRotSub = _rotationChannel.receiveBroadcastStream().listen(
        _onNativeRotationVector,
        onError: (_) => _startFallbackSensors(),
      );
    } else {
      _startFallbackSensors();
    }
  }

  /// Converts a raw Android rotation vector quaternion into our Y-up world
  /// convention (+X right, +Y up, -Z forward).
  static Quaternion convertAndroidQuaternion(Quaternion rawQ) {
    return (_androidToSphereWorld * rawQ)..normalize();
  }

  void _onNativeRotationVector(dynamic event) {
    if (event is! List || event.length < 4) return;
    final now = DateTime.now();

    final rawQ = Quaternion(
      (event[0] as num).toDouble(),
      (event[1] as num).toDouble(),
      (event[2] as num).toDouble(),
      (event[3] as num).toDouble(),
    )..normalize();

    final sphereQ = convertAndroidQuaternion(rawQ);

    if (!_hasInitialSample) {
      _hasInitialSample = true;
      _orientation = sphereQ;
      _smoothedOrientation = sphereQ.clone();
      _lastSampleTime = now;
      recenter();
      return;
    }

    final dt = now.difference(_lastSampleTime!).inMicroseconds / 1e6;
    _lastSampleTime = now;

    // Measure angular change from current smoothed orientation to filter jitter.
    final smoothDot = (_smoothedOrientation.x * sphereQ.x +
            _smoothedOrientation.y * sphereQ.y +
            _smoothedOrientation.z * sphereQ.z +
            _smoothedOrientation.w * sphereQ.w)
        .abs()
        .clamp(0.0, 1.0);
    final diffRad = 2.0 * math.acos(smoothDot);

    if (dt > 0 && dt < 0.5) {
      final rawDot = (_orientation.x * sphereQ.x +
              _orientation.y * sphereQ.y +
              _orientation.z * sphereQ.z +
              _orientation.w * sphereQ.w)
          .abs()
          .clamp(0.0, 1.0);
      final rawSpeed = (2.0 * math.acos(rawDot)) / dt;
      // Low-pass filter angular speed so noise spikes don't break steady hold.
      _angularSpeedRadPerSec = _angularSpeedRadPerSec * 0.75 + rawSpeed * 0.25;
    }

    _orientation = sphereQ;

    // Tiny deadzone (< 0.12°) only when completely still; instant tracking when panning
    // so world-locked dots stay glued to the real world without dragging.
    const deadzoneRad = 0.0021; // ~0.12 degrees
    if (diffRad < deadzoneRad && _angularSpeedRadPerSec < 0.05) {
      notifyListeners();
      return;
    }

    _smoothedOrientation = sphereQ.clone();
    notifyListeners();
  }

  void _startFallbackSensors() {
    _nativeRotSub?.cancel();
    _nativeRotSub = null;

    _accelSub = accelerometerEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen((event) {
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
    if (_lastSampleTime == null) {
      _lastSampleTime = now;
      return;
    }

    final dt = now.difference(_lastSampleTime!).inMicroseconds / 1e6;
    _lastSampleTime = now;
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

    _applyGravityCorrection();
    _smoothedOrientation = _nlerp(_smoothedOrientation, _orientation, 0.35);
    notifyListeners();
  }

  void _applyGravityCorrection() {
    final gLen = _gravity.length;
    if (gLen < 1.0) return;

    final measuredUpLocal = _gravity / gLen;
    final predictedUpLocal = _orientation.conjugated().rotated(Vector3(0, 1, 0))
      ..normalize();

    final dot = predictedUpLocal.dot(measuredUpLocal).clamp(-1.0, 1.0);
    final angle = math.acos(dot);
    if (angle < 1e-3) return;

    // Negative feedback: rotate predictedUpLocal TOWARD measuredUpLocal.
    final axis = measuredUpLocal.cross(predictedUpLocal);
    if (axis.length2 < 1e-6) return;
    axis.normalize();

    const gain = 0.02;
    final correction = Quaternion.axisAngle(axis, angle * gain);
    _orientation = (_orientation * correction)..normalize();
  }

  static Quaternion _nlerp(Quaternion a, Quaternion b, double t) {
    final dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    final sign = dot < 0 ? -1.0 : 1.0;
    return Quaternion(
      a.x + (b.x * sign - a.x) * t,
      a.y + (b.y * sign - a.y) * t,
      a.z + (b.z * sign - a.z) * t,
      a.w + (b.w * sign - a.w) * t,
    )..normalize();
  }

  /// Recenters horizontal yaw so the current look direction becomes forward (-Z).
  void recenter() {
    final forward = _smoothedOrientation.rotated(Vector3(0, 0, -1));
    final yaw = math.atan2(forward.x, -forward.z);
    _yawOffset = Quaternion.axisAngle(Vector3(0, 1, 0), -yaw);
    notifyListeners();
  }

  /// Updates orientation directly (useful for tests or simulator controls).
  void setSimulatedOrientation(Quaternion q, {double angularSpeed = 0.0}) {
    _orientation = q.clone()..normalize();
    _smoothedOrientation = _orientation.clone();
    _angularSpeedRadPerSec = angularSpeed;
    notifyListeners();
  }

  void stop() {
    _running = false;
    _nativeRotSub?.cancel();
    _gyroSub?.cancel();
    _accelSub?.cancel();
    _nativeRotSub = null;
    _gyroSub = null;
    _accelSub = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
