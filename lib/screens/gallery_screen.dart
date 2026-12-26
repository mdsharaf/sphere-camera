import 'dart:io';

import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../widgets/sphere_panorama_viewer.dart';

/// Displays all locally stitched 360° spheres and opens them in the interactive
/// 360° viewer with Save to Photos, Share, and Delete actions.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  List<File> _spheres = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadSpheres();
  }

  Future<void> _loadSpheres() async {
    setState(() => _loading = true);
    final docsDir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${docsDir.path}/sphere_outputs');
    if (await outDir.exists()) {
      final files = outDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.jpg'))
          .toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      _spheres = files;
    } else {
      _spheres = [];
    }
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('360° Gallery'),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: Colors.cyanAccent),
            )
          : _spheres.isEmpty
              ? const Center(
                  child: Text(
                    'No stitched spheres yet.\nCapture a 360° sphere to see it here.',
                    style: TextStyle(color: Colors.white60),
                    textAlign: TextAlign.center,
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 1.5,
                  ),
                  itemCount: _spheres.length,
                  itemBuilder: (context, index) {
                    final file = _spheres[index];
                    return GestureDetector(
                      onTap: () async {
                        final deleted = await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => _SphereDetailScreen(file: file),
                          ),
                        );
                        if (deleted == true) {
                          _loadSpheres();
                        }
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.file(file, fit: BoxFit.cover),
                            const Positioned(
                              right: 8,
                              bottom: 8,
                              child: Icon(
                                Icons.threesixty,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

class _SphereDetailScreen extends StatelessWidget {
  const _SphereDetailScreen({required this.file});

  final File file;

  Future<void> _saveToPhotos(BuildContext context) async {
    try {
      await Gal.putImage(file.path);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved 360° photo to Photos gallery!')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save to gallery: $e')),
        );
      }
    }
  }

  Future<void> _share(BuildContext context) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: '360° Photo Sphere captured with Sphere Camera',
      ),
    );
  }

  Future<void> _delete(BuildContext context) async {
    if (await file.exists()) {
      await file.delete();
    }
    if (context.mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('360° Viewer'),
        actions: [
          IconButton(
            tooltip: 'Save to Photos',
            icon: const Icon(Icons.save_alt),
            onPressed: () => _saveToPhotos(context),
          ),
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share),
            onPressed: () => _share(context),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _delete(context),
          ),
        ],
      ),
      body: SpherePanoramaViewer(imageFile: file),
    );
  }
}
