import 'dart:convert';
import 'dart:typed_data';

import 'package:bagistruk/data/services/ocr_payload_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OcrPayloadBuilder', () {
    test('encodes at most two images concurrently', () async {
      var activeLoads = 0;
      var activeEncodes = 0;
      var peakLoads = 0;
      var peakEncodes = 0;

      List<Uint8List> sources() => List.generate(
        8,
        (i) => Uint8List.fromList([i, i, i]),
      );

      final builder = OcrPayloadBuilder(
        encoder: (bytes) async {
          activeEncodes++;
          if (activeEncodes > peakEncodes) peakEncodes = activeEncodes;
          await Future<void>.delayed(Duration.zero);
          activeEncodes--;
          return bytes;
        },
      );

      final payload = await builder.build([
        for (final bytes in sources())
          () async {
            activeLoads++;
            if (activeLoads > peakLoads) peakLoads = activeLoads;
            await Future<void>.delayed(Duration.zero);
            activeLoads--;
            return bytes;
          },
      ]);

      expect(peakLoads, lessThanOrEqualTo(2));
      expect(peakEncodes, lessThanOrEqualTo(2));
      expect(payload.images, hasLength(8));
    });

    test('preserves input order and base64-encodes the encoded bytes', () async {
      final builder = OcrPayloadBuilder(
        encoder: (bytes) async => bytes,
      );

      final payload = await builder.build([
        () async => Uint8List.fromList([1]),
        () async => Uint8List.fromList([2]),
        () async => Uint8List.fromList([3]),
      ]);

      expect(
        payload.images.map(base64Decode).map((b) => b.single),
        [1, 2, 3],
      );
      expect(payload.totalBytes, 3);
    });

    test('rejects a payload over the total byte limit before upload', () async {
      final builder = OcrPayloadBuilder(
        maxTotalBytes: 10,
        encoder: (bytes) async => bytes,
      );

      await expectLater(
        builder.build([
          () async => Uint8List.fromList([1, 1, 1, 1, 1, 1]),
          () async => Uint8List.fromList([2, 2, 2, 2, 2, 2]),
        ]),
        throwsA(
          isA<OcrPayloadTooLargeException>()
              .having((e) => e.totalBytes, 'totalBytes', 12)
              .having((e) => e.maxBytes, 'maxBytes', 10),
        ),
      );
    });

    test('empty input produces an empty payload', () async {
      final payload = await OcrPayloadBuilder().build(const []);

      expect(payload.images, isEmpty);
      expect(payload.totalBytes, 0);
    });
  });
}
