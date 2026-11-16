import 'dart:typed_data';

import 'package:bagistruk/core/utils/image_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  group('ImageCodec.downscaleToJpeg', () {
    test('caps the long edge at 1600px and keeps the aspect ratio', () async {
      final source = Uint8List.fromList(
        img.encodePng(img.Image(width: 2400, height: 1200)),
      );

      final encoded = await ImageCodec.downscaleToJpeg(source);
      final decoded = img.decodeJpg(encoded);

      expect(decoded, isNotNull);
      expect(decoded!.width, 1600);
      expect(decoded.height, 800);
      // JPEG magic bytes: the pipeline must re-encode, not pass PNG through.
      expect(encoded.sublist(0, 2), [0xFF, 0xD8]);
    });

    test('does not upscale an image already under the cap', () async {
      final source = Uint8List.fromList(
        img.encodePng(img.Image(width: 400, height: 200)),
      );

      final encoded = await ImageCodec.downscaleToJpeg(source);
      final decoded = img.decodeJpg(encoded);

      expect(decoded!.width, 400);
      expect(decoded.height, 200);
    });

    test('corrupt bytes throw FormatException', () async {
      await expectLater(
        ImageCodec.downscaleToJpeg(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
