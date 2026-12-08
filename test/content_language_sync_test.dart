// Content-language account sync: the pure rules, unit-tested without a network.
//
// The network half (`fetch`/`save`) needs a Clerk token and the API base, so it
// is exercised only through `transportOverride` where the request/response shape
// matters. These tests cover the rule that actually protects the catalogue: an
// unusable language value must never be stored, because it would filter the home
// screen to nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/content_language/content_language_sync.dart';

void main() {
  group('normalizeContentLanguage', () {
    test('null and blank mean "All languages"', () {
      expect(normalizeContentLanguage(null), isNull);
      expect(normalizeContentLanguage(''), isNull);
      expect(normalizeContentLanguage('   '), isNull);
    });

    test('a catalogue language is kept, trimmed', () {
      expect(normalizeContentLanguage('Telugu'), 'Telugu');
      expect(normalizeContentLanguage('  Sanskrit  '), 'Sanskrit');
      expect(normalizeContentLanguage('తెలుగు'), 'తెలుగు');
    });

    test('a value the picker could not show is refused outright', () {
      // Truncating would silently point at a different language, and a control
      // character would render as an unreadable option.
      expect(normalizeContentLanguage('x' * (maxLanguageLength + 1)), isNull);
      expect(normalizeContentLanguage('Tel\u0000ugu'), isNull);
      expect(normalizeContentLanguage('Tel\nugu'), isNull);
    });

    test('the boundary length is accepted', () {
      final atLimit = 'x' * maxLanguageLength;
      expect(normalizeContentLanguage(atLimit), atLimit);
    });
  });

  group('ContentLanguageSync over an injected transport', () {
    tearDown(() {
      ContentLanguageSync.transportOverride = null;
    });

    test('fetch reads the stored value and normalizes it', () async {
      String? seenMethod;
      String? seenPath;
      ContentLanguageSync.transportOverride =
          (method, path, token, body) async {
        seenMethod = method;
        seenPath = path;
        return (status: 200, body: '{"contentLanguage":"Telugu"}');
      };

      expect(await ContentLanguageSync.instance.fetch(), 'Telugu');
      expect(seenMethod, 'GET');
      expect(seenPath, '/api/me/content-language');
    });

    test('fetch treats "no preference" as All languages', () async {
      ContentLanguageSync.transportOverride =
          (method, path, token, body) async =>
              (status: 200, body: '{"contentLanguage":null}');
      expect(await ContentLanguageSync.instance.fetch(), isNull);
    });

    test('fetch never throws on a server error', () async {
      ContentLanguageSync.transportOverride =
          (method, path, token, body) async => (status: 503, body: '{}');
      expect(await ContentLanguageSync.instance.fetch(), isNull);
    });

    test('save sends the normalized value', () async {
      Map<String, dynamic>? sent;
      ContentLanguageSync.transportOverride =
          (method, path, token, body) async {
        sent = body;
        return (status: 200, body: '{"contentLanguage":"Telugu"}');
      };

      expect(await ContentLanguageSync.instance.save('  Telugu '), isTrue);
      expect(sent?['contentLanguage'], 'Telugu');
    });

    test('save sends null for All languages', () async {
      Map<String, dynamic>? sent;
      ContentLanguageSync.transportOverride =
          (method, path, token, body) async {
        sent = body;
        return (status: 200, body: '{}');
      };

      expect(await ContentLanguageSync.instance.save('   '), isTrue);
      expect(sent?.containsKey('contentLanguage'), isTrue);
      expect(sent?['contentLanguage'], isNull);
    });
  });
}
