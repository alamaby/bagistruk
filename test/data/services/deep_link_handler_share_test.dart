import 'package:bagistruk/data/services/deep_link_handler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeepLinkHandler.parseShareToken', () {
    test('extracts token from bagistruk://share/<token>', () {
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('bagistruk://share/abc123XYZ'),
        ),
        'abc123XYZ',
      );
    });

    test('extracts token from https public links', () {
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('https://bagistruk.alamaby.com/s/abc123XYZ'),
        ),
        'abc123XYZ',
      );
      // Landing i18n prefix.
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('https://bagistruk.alamaby.com/id/s/abc123XYZ'),
        ),
        'abc123XYZ',
      );
    });

    test('extracts token from path-only /s/<token> and /id/s/<token> URIs', () {
      expect(
        DeepLinkHandler.parseShareToken(Uri.parse('/s/abc123XYZ')),
        'abc123XYZ',
      );
      expect(
        DeepLinkHandler.parseShareToken(Uri.parse('/id/s/abc123XYZ')),
        'abc123XYZ',
      );
    });

    test('rejects unrelated paths containing an s segment', () {
      expect(
        DeepLinkHandler.parseShareToken(Uri.parse('/foo/s/bar')),
        isNull,
      );
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('https://bagistruk.alamaby.com/foo/s/bar'),
        ),
        isNull,
      );
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('https://bagistruk.alamaby.com/s/abc/extra'),
        ),
        isNull,
      );
    });

    test('rejects auth callbacks and other schemes/hosts', () {
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('bagistruk://auth/callback?code=xyz'),
        ),
        isNull,
      );
      expect(
        DeepLinkHandler.parseShareToken(Uri.parse('https://x.test/share/abc')),
        isNull,
      );
      expect(
        DeepLinkHandler.parseShareToken(Uri.parse('bagistruk://share/')),
        isNull,
      );
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('https://bagistruk.alamaby.com/s/'),
        ),
        isNull,
      );
      expect(
        DeepLinkHandler.parseShareToken(
          Uri.parse('https://bagistruk.alamaby.com/'),
        ),
        isNull,
      );
      expect(
        DeepLinkHandler.parseShareToken(Uri.parse('bagistruk://share')),
        isNull,
      );
    });

    test('stashShareToken bumps shareLinkRevision and consumeShareToken is one-shot', () {
      // Drain any leftover token from previous tests.
      DeepLinkHandler.consumeShareToken();

      final before = DeepLinkHandler.shareLinkRevision.value;
      var notified = 0;
      void listener() => notified++;
      DeepLinkHandler.shareLinkRevision.addListener(listener);
      addTearDown(
        () => DeepLinkHandler.shareLinkRevision.removeListener(listener),
      );

      DeepLinkHandler.stashShareToken('warmStartTok99');

      expect(DeepLinkHandler.shareLinkRevision.value, before + 1);
      expect(notified, 1);
      expect(DeepLinkHandler.consumeShareToken(), 'warmStartTok99');
      expect(DeepLinkHandler.consumeShareToken(), isNull);
    });
  });
}
