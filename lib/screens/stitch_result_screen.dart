import 'dart:io';

import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/gpano_xmp.dart';
import '../services/native_stitcher.dart';
import '../widgets/sphere_panorama_viewer.dart';

/// Displays on-device stitching progress and previews the resulting
/// equirectangular 360° panorama in an interactive sphere viewer with
/// Save to Photos and Share actions.
class StitchResultScreen extends StatefulWidget {
  const StitchResultScreen({
    super.key,
    required this.framePaths,
    required this.manifestPath,
    this.quaternions,
  });

  final List<String> framePaths;
  final String manifestPath;
  final List<double>? quaternions;

  @override
  State<StitchResultScreen> createState() => _StitchResultScreenState();
}

class _StitchResultScreenState extends State<StitchResultScreen> {
  bool _isStitching = true;
  StitchResult? _result;

  @override
  void initState() {
    super.initState();
    _runStitch();
  }

  Future<void> _runStitch() async {
    setState(() {
      _isStitching = true;
      _result = null;
    });

    final docsDir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${docsDir.path}/sphere_outputs');
    await outDir.create(recursive: true);
    final outputPath =
        '${outDir.path}/sphere_${DateTime.now().millisecondsSinceEpoch}.jpg';

    final result = await NativeStitcher.stitchFrames(
      framePaths: widget.framePaths,
      quaternions: widget.quaternions,
      outputPath: outputPath,
    );

    if (result.isSuccess && result.outputPath != null) {
      final outFile = File(result.outputPath!);
      final bytes = await outFile.readAsBytes();
      final decoded = await decodeImageFromList(bytes);
      await GPanoXmp.injectIntoFile(
        jpegFile: outFile,
        width: decoded.width,
        height: decoded.height,
      );
      decoded.dispose();
    }

    if (!mounted) return;
    setState(() {
      _isStitching = false;
      _result = result;
    });
  }

  Future<void> _saveToPhotos(String path) async {
    try {
      await Gal.putImage(path);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved 360° photo to Photos gallery!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save to gallery: $e')),
        );
      }
    }
  }

  Future<void> _share(String path) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path)],
        text: '360° Photo Sphere captured with Sphere Camera',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final outputPath = _result?.outputPath;
    return Scaffold(
      appBar: AppBar(
        title: const Text('360° Stitch Result'),
        actions: [
          if (!_isStitching && _result?.isSuccess == true && outputPath != null) ...[
            IconButton(
              tooltip: 'Save to Photos',
              icon: const Icon(Icons.save_alt),
              onPressed: () => _saveToPhotos(outputPath),
            ),
            IconButton(
              tooltip: 'Share',
              icon: const Icon(Icons.share),
              onPressed: () => _share(outputPath),
            ),
          ],
        ],
      ),
      body: _isStitching
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _buildProgress(),
              ),
            )
          : _buildResult(),
    );
  }

  Widget _buildProgress() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(color: Colors.cyanAccent),
        const SizedBox(height: 20),
        Text(
          'Stitching ${widget.framePaths.length} frames on-device...',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'Running spherical warping & multiband blending in background.',
          style: TextStyle(color: Colors.white60, fontSize: 13),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _buildResult() {
    final res = _result;
    if (res == null) return const SizedBox.shrink();

    if (res.isSuccess && res.outputPath != null) {
      return Column(
        children: [
          Expanded(
            child: SpherePanoramaViewer(imageFile: File(res.outputPath!)),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _saveToPhotos(res.outputPath!),
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Save'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _share(res.outputPath!),
                    icon: const Icon(Icons.share),
                    label: const Text('Share'),
                  ),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).pop(true),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('New Sphere'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.amberAccent, size: 52),
            const SizedBox(height: 16),
            Text(
              res.status.message,
              style: const TextStyle(fontSize: 15),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              'Captured frames (${widget.framePaths.length}) are preserved in:\n${widget.manifestPath}',
              style: const TextStyle(color: Colors.white60, fontSize: 12),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Back to Capture'),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: _runStitch,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
