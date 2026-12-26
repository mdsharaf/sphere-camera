import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sphere_camera/services/capture_session.dart';
import 'package:sphere_camera/services/gpano_xmp.dart';
import 'package:sphere_camera/services/native_stitcher.dart';
import 'package:sphere_camera/services/sphere_math.dart';
import 'package:vector_math/vector_math_64.dart';

void main() {
  group('SphereMath', () {
    test('generates 30 unit-length sphere targets', () {
      final targets = SphereMath.generateSphereTargets();
      expect(targets.length, 30);
      for (final t in targets) {
        expect(t.direction.length, closeTo(1.0, 1e-6));
      }
    });

    test('projects straight-ahead target to viewport center', () {
      final targets = SphereMath.generateSphereTargets();
      final forwardTarget = targets.first; // yaw 0, pitch 0 -> (0, 0, -1)

      final projected = SphereMath.projectTarget(
        target: forwardTarget,
        cameraOrientation: Quaternion.identity(),
        viewportWidth: 400,
        viewportHeight: 800,
      );

      expect(projected.inFront, isTrue);
      expect(projected.angularErrorDeg, closeTo(0.0, 1e-3));
      expect(projected.screenX, closeTo(200.0, 1e-2));
      expect(projected.screenY, closeTo(400.0, 1e-2));
    });
  });

  group('CaptureSession', () {
    test('triggers auto-capture after steady dwell on aligned target', () {
      final session = CaptureSession(
        alignmentThresholdDeg: 3.0,
        maxAngularSpeedRadPerSec: 0.25,
        dwellDuration: const Duration(milliseconds: 250),
      );

      final t0 = DateTime(2026, 1, 1, 12, 0, 0);
      // Aligned at identity orientation (forward target is id 0)
      final firstCheck = session.evaluateAlignment(
        orientation: Quaternion.identity(),
        angularSpeedRadPerSec: 0.05,
        now: t0,
      );
      expect(firstCheck, isNull);
      expect(session.alignedTarget?.id, 0);

      // Still holding after 300ms -> should trigger
      final readyTarget = session.evaluateAlignment(
        orientation: Quaternion.identity(),
        angularSpeedRadPerSec: 0.05,
        now: t0.add(const Duration(milliseconds: 300)),
      );
      expect(readyTarget?.id, 0);

      session.recordCapture(
        target: readyTarget!,
        imagePath: '/tmp/frame_0.jpg',
        orientation: Quaternion.identity(),
      );
      expect(session.capturedCount, 1);

      // Undo restores count to 0
      expect(session.undoLastCapture(), isTrue);
      expect(session.capturedCount, 0);
    });
  });

  group('NativeStitcher', () {
    test('rejects fewer than 2 frames without invoking native library', () async {
      final result = await NativeStitcher.stitchFrames(
        framePaths: ['/tmp/only_one.jpg'],
        outputPath: '/tmp/out.jpg',
      );
      expect(result.isSuccess, isFalse);
      expect(result.status, StitchStatus.invalidArgs);
    });

    test('handles missing native library gracefully', () async {
      final result = await NativeStitcher.stitchFrames(
        framePaths: ['/tmp/a.jpg', '/tmp/b.jpg'],
        outputPath: '/tmp/out.jpg',
      );
      expect(result.isSuccess, isFalse);
      expect(result.status, StitchStatus.libraryNotLoaded);
    });
  });

  group('GPanoXmp', () {
    test('injects APP1 GPano XMP segment right after JPEG SOI', () {
      final fakeJpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
      final updated = GPanoXmp.injectIntoJpegBytes(
        jpegBytes: fakeJpeg,
        width: 4096,
        height: 2048,
      );

      // SOI preserved
      expect(updated[0], 0xFF);
      expect(updated[1], 0xD8);
      // APP1 marker inserted
      expect(updated[2], 0xFF);
      expect(updated[3], 0xE1);
      // EOI preserved at end
      expect(updated[updated.length - 2], 0xFF);
      expect(updated[updated.length - 1], 0xD9);

      final text = utf8.decode(updated.sublist(6, updated.length - 2));
      expect(text, contains('GPano:ProjectionType="equirectangular"'));
      expect(text, contains('GPano:FullPanoWidthPixels="4096"'));
      expect(text, contains('GPano:FullPanoHeightPixels="2048"'));
    });

    test('throws FormatException for non-JPEG bytes', () {
      expect(
        () => GPanoXmp.injectIntoJpegBytes(
          jpegBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
          width: 100,
          height: 50,
        ),
        throwsFormatException,
      );
    });
  });

  group('Directional Tracking', () {
    test('turning phone right brings right-side target into center', () {
      final targets = SphereMath.generateSphereTargets();
      // Target 1 is at yaw = +36 deg (to the right of straight ahead)
      final rightTarget = targets[1];

      final beforeTurn = SphereMath.projectTarget(
        target: rightTarget,
        cameraOrientation: Quaternion.identity(),
        viewportWidth: 400,
        viewportHeight: 800,
      );
      expect(beforeTurn.screenX, greaterThan(200.0));

      // Turning camera right = rotating around +Y by -30 deg
      final turnedRight = Quaternion.axisAngle(Vector3(0, 1, 0), radians(-30));
      final afterTurn = SphereMath.projectTarget(
        target: rightTarget,
        cameraOrientation: turnedRight,
        viewportWidth: 400,
        viewportHeight: 800,
      );
      expect(afterTurn.angularErrorDeg, closeTo(0.0, 1e-2));
      expect(afterTurn.screenX, closeTo(200.0, 1.0));
    });

    test('tilting phone up brings upper target into center', () {
      final targets = SphereMath.generateSphereTargets();
      // Zenith target is at pitch = +90 deg (directly above)
      final zenith = targets.firstWhere((t) => t.pitchDeg == 90);

      // Tilting camera up by 90 deg = rotating around +X by +90 deg
      final tiltedUp = Quaternion.axisAngle(Vector3(1, 0, 0), radians(90));
      final afterTilt = SphereMath.projectTarget(
        target: zenith,
        cameraOrientation: tiltedUp,
        viewportWidth: 400,
        viewportHeight: 800,
      );
      expect(afterTilt.angularErrorDeg, closeTo(0.0, 1e-2));
      expect(afterTilt.screenY, closeTo(400.0, 1.0));
    });
  });
}
