import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Injects Google Photo Sphere (GPano) XMP metadata into an equirectangular JPEG
/// so 360° viewers (Google Photos, Facebook, etc.) automatically recognize it.
class GPanoXmp {
  static const String _xmpHeader = 'http://ns.adobe.com/xap/1.0/\x00';

  /// Builds the standard GPano XMP XML packet for an equirectangular image.
  static String buildXmpPacket({
    required int width,
    required int height,
    String software = 'Sphere Camera',
  }) {
    return '''<?xpacket begin="\uFEFF" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
  <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
    <rdf:Description rdf:about=""
      xmlns:GPano="http://ns.google.com/photos/1.0/panorama/"
      GPano:UsePanoramaViewer="True"
      GPano:ProjectionType="equirectangular"
      GPano:CaptureSoftware="$software"
      GPano:StitchingSoftware="$software"
      GPano:CroppedAreaImageWidthPixels="$width"
      GPano:CroppedAreaImageHeightPixels="$height"
      GPano:FullPanoWidthPixels="$width"
      GPano:FullPanoHeightPixels="$height"
      GPano:CroppedAreaLeftPixels="0"
      GPano:CroppedAreaTopPixels="0" />
  </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>''';
  }

  /// Inserts a JPEG APP1 XMP segment immediately after the SOI (`0xFF 0xD8`) marker.
  static Uint8List injectIntoJpegBytes({
    required Uint8List jpegBytes,
    required int width,
    required int height,
  }) {
    if (jpegBytes.length < 2 || jpegBytes[0] != 0xFF || jpegBytes[1] != 0xD8) {
      throw const FormatException('Input bytes are not a valid JPEG image.');
    }

    final payload = utf8.encode(
      '$_xmpHeader${buildXmpPacket(width: width, height: height)}',
    );
    // APP1 length field includes the 2 length bytes themselves.
    final segmentLength = payload.length + 2;
    if (segmentLength > 0xFFFF) {
      throw StateError('XMP payload exceeds maximum JPEG APP1 segment size.');
    }

    final builder = BytesBuilder(copy: false)
      ..add(const [0xFF, 0xD8]) // SOI
      ..add(const [0xFF, 0xE1]) // APP1 marker
      ..add([(segmentLength >> 8) & 0xFF, segmentLength & 0xFF])
      ..add(payload)
      ..add(jpegBytes.sublist(2));

    return builder.toBytes();
  }

  /// Injects GPano XMP metadata into [jpegFile] in-place.
  static Future<void> injectIntoFile({
    required File jpegFile,
    required int width,
    required int height,
  }) async {
    final original = await jpegFile.readAsBytes();
    final updated = injectIntoJpegBytes(
      jpegBytes: original,
      width: width,
      height: height,
    );
    await jpegFile.writeAsBytes(updated, flush: true);
  }
}
