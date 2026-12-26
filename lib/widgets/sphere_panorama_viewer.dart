import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Interactive 360° equirectangular panorama viewer supporting:
/// - Seamless 360° horizontal drag-to-look & vertical pitch clamping
/// - Pinch-to-zoom (adjusts horizontal/vertical FOV)
/// - Optional gyroscope look-around mode
class SpherePanoramaViewer extends StatefulWidget {
  const SpherePanoramaViewer({
    super.key,
    required this.imageFile,
  });

  final File imageFile;

  @override
  State<SpherePanoramaViewer> createState() => _SpherePanoramaViewerState();
}

class _SpherePanoramaViewerState extends State<SpherePanoramaViewer> {
  ui.Image? _image;
  String? _loadError;

  double _yawDeg = 0.0; // -180..180 (wraps seamlessly)
  double _pitchDeg = 0.0; // -75..75
  double _zoom = 1.0; // 0.7..2.5
  double _baseZoom = 1.0;

  bool _gyroEnabled = false;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  DateTime? _lastGyroTime;

  @override
  void initState() {
    super.initState();
    _decodeImage();
  }

  Future<void> _decodeImage() async {
    try {
      final bytes = await widget.imageFile.readAsBytes();
      final decoded = await decodeImageFromList(bytes);
      if (!mounted) {
        decoded.dispose();
        return;
      }
      setState(() => _image = decoded);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = 'Failed to load panorama: $e');
    }
  }

  void _toggleGyro() {
    setState(() => _gyroEnabled = !_gyroEnabled);
    if (_gyroEnabled) {
      _lastGyroTime = null;
      _gyroSub = gyroscopeEventStream(
        samplingPeriod: SensorInterval.gameInterval,
      ).listen((event) {
        final now = DateTime.now();
        if (_lastGyroTime == null) {
          _lastGyroTime = now;
          return;
        }
        final dt = now.difference(_lastGyroTime!).inMicroseconds / 1e6;
        _lastGyroTime = now;
        if (dt <= 0 || dt > 0.5 || !mounted) return;

        setState(() {
          _yawDeg = (_yawDeg - (event.y * 180 / math.pi) * dt) % 360.0;
          _pitchDeg = (_pitchDeg + (event.x * 180 / math.pi) * dt)
              .clamp(-75.0, 75.0);
        });
      });
    } else {
      _gyroSub?.cancel();
      _gyroSub = null;
    }
  }

  @override
  void dispose() {
    _gyroSub?.cancel();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) {
      return Center(
        child: Text(
          _loadError!,
          style: const TextStyle(color: Colors.white70),
          textAlign: TextAlign.center,
        ),
      );
    }

    if (_image == null) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.cyanAccent),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          onScaleStart: (details) {
            _baseZoom = _zoom;
          },
          onScaleUpdate: (details) {
            setState(() {
              // Pinch zoom
              if (details.pointerCount >= 2) {
                _zoom = (_baseZoom * details.scale).clamp(0.7, 2.5);
              }
              // Pan look-around
              final sensitivity = 0.25 / _zoom;
              _yawDeg =
                  (_yawDeg - details.focalPointDelta.dx * sensitivity) % 360.0;
              _pitchDeg = (_pitchDeg + details.focalPointDelta.dy * sensitivity)
                  .clamp(-75.0, 75.0);
            });
          },
          child: CustomPaint(
            painter: _EquirectangularPainter(
              image: _image!,
              yawDeg: _yawDeg,
              pitchDeg: _pitchDeg,
              zoom: _zoom,
            ),
          ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(
            heroTag: 'gyro_toggle',
            tooltip: _gyroEnabled ? 'Disable Gyro Look' : 'Enable Gyro Look',
            backgroundColor: _gyroEnabled ? Colors.cyanAccent : Colors.black54,
            foregroundColor: _gyroEnabled ? Colors.black : Colors.white,
            onPressed: _toggleGyro,
            child: const Icon(Icons.screen_rotation),
          ),
        ),
      ],
    );
  }
}

class _EquirectangularPainter extends CustomPainter {
  _EquirectangularPainter({
    required this.image,
    required this.yawDeg,
    required this.pitchDeg,
    required this.zoom,
  });

  final ui.Image image;
  final double yawDeg;
  final double pitchDeg;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();

    // Scale image height to cover viewport with zoom factor
    final drawH = size.height * 1.45 * zoom;
    final drawW = drawH * (imgW / imgH);

    // Map yaw (0..360) and pitch (-75..75) to pixel offsets
    final normYaw = ((yawDeg % 360.0) + 360.0) % 360.0 / 360.0;
    final normPitch = (pitchDeg + 90.0) / 180.0;

    final centerX = size.width / 2 - normYaw * drawW;
    final centerY = size.height / 2 - normPitch * drawH;

    final paint = Paint()..filterQuality = FilterQuality.medium;

    // Tile horizontally (-1, 0, +1) for seamless 360° wrap-around
    for (var tile = -1; tile <= 1; tile++) {
      final left = centerX + tile * drawW;
      if (left + drawW < 0 || left > size.width) continue;
      final dst = Rect.fromLTWH(left, centerY, drawW, drawH);
      final src = Rect.fromLTWH(0, 0, imgW, imgH);
      canvas.drawImageRect(image, src, dst, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _EquirectangularPainter oldDelegate) {
    return oldDelegate.yawDeg != yawDeg ||
        oldDelegate.pitchDeg != pitchDeg ||
        oldDelegate.zoom != zoom ||
        oldDelegate.image != image;
  }
}
