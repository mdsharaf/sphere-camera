import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// Status codes mirroring `StitchStatus` in `native/stitcher.h`.
enum StitchStatus {
  ok(0, 'Stitching completed successfully.'),
  invalidArgs(1, 'At least 2 valid frames are required to stitch.'),
  loadFailed(2, 'One or more captured frames could not be loaded.'),
  notEnoughFeatures(
    3,
    'Not enough visual overlap between frames. Try capturing with steadier rotation.',
  ),
  cameraParams(4, 'Camera alignment failed during spherical bundle adjustment.'),
  opencvUnavailable(
    5,
    'Native OpenCV library is not linked yet. Set OpenCV_DIR in native/CMakeLists.txt.',
  ),
  writeFailed(6, 'Failed to write stitched equirectangular JPEG.'),
  libraryNotLoaded(
    7,
    'Native libsphere_stitcher library is not bundled in this build.',
  );

  const StitchStatus(this.code, this.message);

  final int code;
  final String message;

  static StitchStatus fromCode(int code) {
    return StitchStatus.values.firstWhere(
      (s) => s.code == code,
      orElse: () => StitchStatus.notEnoughFeatures,
    );
  }
}

class StitchResult {
  const StitchResult({
    required this.status,
    this.outputPath,
  });

  final StitchStatus status;
  final String? outputPath;

  bool get isSuccess => status == StitchStatus.ok && outputPath != null;
}

typedef _NativeStitchFn = Int32 Function(
  Pointer<Pointer<Utf8>> framePaths,
  Pointer<Double> quaternions,
  Int32 frameCount,
  Pointer<Utf8> outputPath,
  Int32 maxInputDim,
);

typedef _DartStitchFn = int Function(
  Pointer<Pointer<Utf8>> framePaths,
  Pointer<Double> quaternions,
  int frameCount,
  Pointer<Utf8> outputPath,
  int maxInputDim,
);

/// Bridges Dart to `libsphere_stitcher` via Dart FFI on a background [Isolate]
/// so heavy OpenCV spherical stitching never blocks the UI thread.
class NativeStitcher {
  /// Runs spherical stitching in a background isolate.
  ///
  /// [quaternions] is an optional flat list of `4 * framePaths.length` doubles
  /// (`[x, y, z, w]` per frame) used for quaternion-seeded spherical fallback.
  static Future<StitchResult> stitchFrames({
    required List<String> framePaths,
    required String outputPath,
    List<double>? quaternions,
    int maxInputDim = 2400,
  }) async {
    if (framePaths.length < 2) {
      return const StitchResult(status: StitchStatus.invalidArgs);
    }

    final code = await Isolate.run(
      () => _stitchSync(
        framePaths: framePaths,
        quaternions: quaternions,
        outputPath: outputPath,
        maxInputDim: maxInputDim,
      ),
    );

    final status = StitchStatus.fromCode(code);
    return StitchResult(
      status: status,
      outputPath: status == StitchStatus.ok ? outputPath : null,
    );
  }

  static DynamicLibrary? _openLibrary() {
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        return DynamicLibrary.open('libsphere_stitcher.so');
      }
      if (Platform.isIOS || Platform.isMacOS) {
        return DynamicLibrary.process();
      }
      if (Platform.isWindows) {
        return DynamicLibrary.open('sphere_stitcher.dll');
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static int _stitchSync({
    required List<String> framePaths,
    required List<double>? quaternions,
    required String outputPath,
    required int maxInputDim,
  }) {
    final lib = _openLibrary();
    if (lib == null) {
      return StitchStatus.libraryNotLoaded.code;
    }

    final _DartStitchFn stitchFn;
    try {
      stitchFn = lib
          .lookup<NativeFunction<_NativeStitchFn>>('stitch_sphere_frames')
          .asFunction<_DartStitchFn>();
    } catch (_) {
      return StitchStatus.libraryNotLoaded.code;
    }

    final arena = Arena();
    try {
      final pathArray = arena<Pointer<Utf8>>(framePaths.length);
      for (var i = 0; i < framePaths.length; i++) {
        pathArray[i] = framePaths[i].toNativeUtf8(allocator: arena);
      }

      Pointer<Double> quatPtr = nullptr;
      if (quaternions != null && quaternions.length == framePaths.length * 4) {
        quatPtr = arena<Double>(quaternions.length);
        for (var i = 0; i < quaternions.length; i++) {
          quatPtr[i] = quaternions[i];
        }
      }

      final outPtr = outputPath.toNativeUtf8(allocator: arena);

      return stitchFn(
        pathArray,
        quatPtr,
        framePaths.length,
        outPtr,
        maxInputDim,
      );
    } finally {
      arena.releaseAll();
    }
  }
}
