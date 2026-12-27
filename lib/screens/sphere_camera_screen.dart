import 'dart:async';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/sphere_target.dart';
import '../services/capture_session.dart';
import '../services/orientation_tracker.dart';
import '../widgets/sphere_hud_painter.dart';
import 'gallery_screen.dart';
import 'stitch_result_screen.dart';

class SphereCameraScreen extends StatefulWidget {
  const SphereCameraScreen({super.key});

  @override
  State<SphereCameraScreen> createState() => _SphereCameraScreenState();
}

class _SphereCameraScreenState extends State<SphereCameraScreen>
    with WidgetsBindingObserver {
  CameraController? _cameraController;
  final OrientationTracker _tracker = OrientationTracker();
  final CaptureSession _session = CaptureSession();

  bool _cameraReady = false;
  bool _exposureLocked = false;
  bool _showShutterFlash = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tracker.addListener(_onOrientationUpdate);
    _tracker.start();
    _initCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _tracker.stop();
      final controller = _cameraController;
      _cameraController = null;
      if (mounted) {
        setState(() => _cameraReady = false);
      } else {
        _cameraReady = false;
      }
      controller?.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _tracker.start();
      if (_cameraController == null) {
        _initCamera();
      }
    }
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() => _errorMessage = 'No camera found on this device.');
        return;
      }

      final backCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await controller.initialize();
      await controller.setFlashMode(FlashMode.off);

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _cameraController = controller;
        _cameraReady = true;
        _errorMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Camera initialization failed: $e');
    }
  }

  void _onOrientationUpdate() {
    if (!_cameraReady || _session.isCapturing) return;

    final readyTarget = _session.evaluateAlignment(
      orientation: _tracker.orientation,
      angularSpeedRadPerSec: _tracker.angularSpeedRadPerSec,
    );

    if (readyTarget != null) {
      _captureTarget(readyTarget);
    }
  }

  Future<void> _captureTarget(SphereTarget target) async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    if (_session.isCapturing) return;

    _session.setCapturing(true);
    try {
      await HapticFeedback.lightImpact();

      // Lock exposure & focus after the first shot to avoid brightness seams.
      if (!_exposureLocked) {
        await controller.setExposureMode(ExposureMode.locked);
        await controller.setFocusMode(FocusMode.locked);
        _exposureLocked = true;
      }

      final file = await controller.takePicture();
      _session.recordCapture(
        target: target,
        imagePath: file.path,
        orientation: _tracker.orientation,
      );

      // Brief flash + haptic cue so the user knows it's safe to move to the next dot.
      if (mounted) {
        setState(() => _showShutterFlash = true);
        unawaited(HapticFeedback.selectionClick());
        Future<void>.delayed(const Duration(milliseconds: 120), () {
          if (mounted) setState(() => _showShutterFlash = false);
        });
      }

      if (_session.isComplete && mounted) {
        await HapticFeedback.mediumImpact();
        _finishSession();
      }
    } catch (e) {
      _session.setCapturing(false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e')),
        );
      }
    }
  }

  Future<void> _finishSession() async {
    if (_session.capturedCount == 0) return;

    try {
      final manifestFile = await _session.exportSessionManifest();
      final capturedTargets = _session.targets
          .where((t) => t.isCaptured && t.imagePath != null)
          .toList();
      final framePaths = capturedTargets.map((t) => t.imagePath!).toList();
      final quaternions = <double>[];
      for (final t in capturedTargets) {
        final q = t.capturedOrientation;
        if (q != null) {
          quaternions.addAll([q.x, q.y, q.z, q.w]);
        } else {
          quaternions.addAll([0.0, 0.0, 0.0, 1.0]);
        }
      }

      if (!mounted) return;
      final startNew = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => StitchResultScreen(
            framePaths: framePaths,
            quaternions: quaternions,
            manifestPath: manifestFile.path,
          ),
        ),
      );
      if (startNew == true && mounted) {
        await _resetSession();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to export session: $e')),
      );
    }
  }

  Future<void> _resetSession() async {
    _session.reset();
    _exposureLocked = false;
    final controller = _cameraController;
    if (controller != null && controller.value.isInitialized) {
      await controller.setExposureMode(ExposureMode.auto);
      await controller.setFocusMode(FocusMode.auto);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tracker.removeListener(_onOrientationUpdate);
    _tracker.dispose();
    _session.dispose();
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Live Camera Preview
          if (_cameraReady && _cameraController != null)
            CameraPreview(_cameraController!)
          else
            Center(
              child: _errorMessage != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(color: Colors.white70),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : const CircularProgressIndicator(color: Colors.cyanAccent),
            ),

          // 2. 3D Guided Sphere HUD Overlay
          AnimatedBuilder(
            animation: Listenable.merge([_tracker, _session]),
            builder: (context, _) {
              return CustomPaint(
                painter: SphereHudPainter(
                  targets: _session.targets,
                  orientation: _tracker.orientation,
                  holdProgress: _session.holdProgress,
                  isAligned: _session.alignedTarget != null,
                  isCapturing: _session.isCapturing,
                ),
              );
            },
          ),

          // 2b. Brief white shutter flash after capture completes
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: _showShutterFlash ? 0.45 : 0.0,
              duration: const Duration(milliseconds: 100),
              child: const ColoredBox(color: Colors.white),
            ),
          ),

          // 3. Top Status Bar
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: AnimatedBuilder(
                  animation: _session,
                  builder: (context, _) {
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _PillBadge(
                          icon: Icons.camera_alt_outlined,
                          label:
                              '${_session.capturedCount} / ${_session.totalCount}',
                        ),
                        Text(
                          _session.isCapturing
                              ? 'Hold still — capturing...'
                              : _session.alignedTarget != null
                                  ? 'Hold steady...'
                                  : 'Align dot in circle',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            shadows: [
                              Shadow(blurRadius: 6, color: Colors.black87),
                            ],
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'Recenter horizon',
                          onPressed: _tracker.recenter,
                          icon: const Icon(Icons.my_location),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),

          // 4. Bottom Controls
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 24, left: 24, right: 24),
                child: AnimatedBuilder(
                  animation: _session,
                  builder: (context, _) {
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton.filledTonal(
                          tooltip: '360° Gallery',
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const GalleryScreen(),
                            ),
                          ),
                          icon: const Icon(Icons.photo_library_outlined),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'Undo last shot',
                          onPressed: _session.capturedCount > 0
                              ? _session.undoLastCapture
                              : null,
                          icon: const Icon(Icons.undo),
                        ),
                        FilledButton.icon(
                          onPressed: _session.capturedCount > 0
                              ? _finishSession
                              : null,
                          icon: const Icon(Icons.check),
                          label: const Text('Finish'),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'Reset sphere',
                          onPressed:
                              _session.capturedCount > 0 ? _resetSession : null,
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PillBadge extends StatelessWidget {
  const _PillBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.cyanAccent),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
