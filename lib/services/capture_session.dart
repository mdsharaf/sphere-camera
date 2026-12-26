import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vector_math/vector_math_64.dart';

import '../models/sphere_target.dart';
import 'sphere_math.dart';

/// Manages a 360° capture session: target tracking, alignment dwell timer,
/// undo/reset, and exporting the capture manifest for Phase 3 OpenCV stitching.
class CaptureSession extends ChangeNotifier {
  CaptureSession({
    this.alignmentThresholdDeg = 3.0,
    this.maxAngularSpeedRadPerSec = 0.25,
    this.dwellDuration = const Duration(milliseconds: 280),
  }) : _targets = SphereMath.generateSphereTargets();

  final double alignmentThresholdDeg;
  final double maxAngularSpeedRadPerSec;
  final Duration dwellDuration;

  List<SphereTarget> _targets;
  final List<int> _captureHistory = [];

  SphereTarget? _alignedTarget;
  DateTime? _alignmentStartedAt;
  double _holdProgress = 0.0;
  bool _isCapturing = false;

  List<SphereTarget> get targets => List.unmodifiable(_targets);
  int get capturedCount => _captureHistory.length;
  int get totalCount => _targets.length;
  bool get isComplete => capturedCount == totalCount;
  bool get isCapturing => _isCapturing;
  SphereTarget? get alignedTarget => _alignedTarget;

  /// Progress from 0.0 to 1.0 while holding steady on an aligned target.
  double get holdProgress => _holdProgress;

  /// Evaluates current camera orientation against uncaptured targets.
  /// Returns a [SphereTarget] when it is ready for auto-capture, otherwise null.
  SphereTarget? evaluateAlignment({
    required Quaternion orientation,
    required double angularSpeedRadPerSec,
    DateTime? now,
  }) {
    if (_isCapturing || isComplete) {
      _resetDwell();
      return null;
    }

    final currentTime = now ?? DateTime.now();
    final invOrientation = orientation.conjugated();

    SphereTarget? closest;
    var bestErrorDeg = double.infinity;

    for (final target in _targets) {
      if (target.isCaptured) continue;
      final localDir = invOrientation.rotated(target.direction.clone())
        ..normalize();
      final dot = (-localDir.z).clamp(-1.0, 1.0);
      final errorDeg = degrees(math.acos(dot));
      if (errorDeg < bestErrorDeg) {
        bestErrorDeg = errorDeg;
        closest = target;
      }
    }

    final isAligned = closest != null && bestErrorDeg <= alignmentThresholdDeg;
    final isSteady = angularSpeedRadPerSec <= maxAngularSpeedRadPerSec;

    if (isAligned && isSteady) {
      if (_alignedTarget?.id != closest.id) {
        _alignedTarget = closest;
        _alignmentStartedAt = currentTime;
        _holdProgress = 0.0;
      } else {
        final elapsed = currentTime.difference(_alignmentStartedAt!);
        _holdProgress =
            (elapsed.inMilliseconds / dwellDuration.inMilliseconds).clamp(0.0, 1.0);
        if (elapsed >= dwellDuration) {
          _holdProgress = 1.0;
          notifyListeners();
          return closest;
        }
      }
      notifyListeners();
    } else if (_alignedTarget != null || _holdProgress > 0) {
      _resetDwell();
      notifyListeners();
    }

    return null;
  }

  void setCapturing(bool value) {
    _isCapturing = value;
    if (value) {
      _resetDwell();
    }
    notifyListeners();
  }

  void recordCapture({
    required SphereTarget target,
    required String imagePath,
    required Quaternion orientation,
  }) {
    target.imagePath = imagePath;
    target.capturedOrientation = orientation.clone();
    _captureHistory.add(target.id);
    _isCapturing = false;
    _resetDwell();
    notifyListeners();
  }

  /// Removes the most recently captured shot so the user can retake it.
  bool undoLastCapture() {
    if (_captureHistory.isEmpty || _isCapturing) return false;
    final lastId = _captureHistory.removeLast();
    final target = _targets.firstWhere((t) => t.id == lastId);
    target.imagePath = null;
    target.capturedOrientation = null;
    _resetDwell();
    notifyListeners();
    return true;
  }

  void reset() {
    _targets = SphereMath.generateSphereTargets();
    _captureHistory.clear();
    _isCapturing = false;
    _resetDwell();
    notifyListeners();
  }

  /// Writes a JSON manifest of all captured frames and their 3D quaternions
  /// for the Phase 3 native OpenCV stitcher.
  Future<File> exportSessionManifest() async {
    final dir = await getApplicationDocumentsDirectory();
    final sessionDir = Directory(
      '${dir.path}/sphere_sessions/session_${DateTime.now().millisecondsSinceEpoch}',
    );
    await sessionDir.create(recursive: true);

    final manifestFile = File('${sessionDir.path}/manifest.json');
    final payload = {
      'createdAt': DateTime.now().toIso8601String(),
      'capturedCount': capturedCount,
      'totalCount': totalCount,
      'frames': _targets
          .where((t) => t.isCaptured)
          .map((t) => t.toJson())
          .toList(),
    };
    await manifestFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return manifestFile;
  }

  void _resetDwell() {
    _alignedTarget = null;
    _alignmentStartedAt = null;
    _holdProgress = 0.0;
  }
}
