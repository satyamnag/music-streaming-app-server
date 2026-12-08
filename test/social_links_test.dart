// Item 24 (social icons on the About screen): the response parser.
//
// The parser is the only non-UI logic in this feature, so it is pinned here. The rule
// that matters most is the URL check: these icons open an EXTERNAL application, so a
// non-http scheme must never get through, whatever the admin form allows.
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/provider/about/social_links.dart';

void main() {
  test('keeps the admin order and reads platform + url', () {
    final links = parseSocialLinks({
      'links': [
        {'platform': 'youtube', 'url': 'https://youtube.com/@a'},
        {'platform': 'instagram', 'url': 'https://instagram.com/b'},
      ],
    });
    expect(links.map((l) => l.platform).toList(), ['youtube', 'instagram']);
    expect(links.first.url, 'https://youtube.com/@a');
  });

  test('only http(s) urls survive, whatever else is in the payload', () {
    final links = parseSocialLinks({
      'links': [
        {'platform': 'evil', 'url': 'javascript:alert(1)'},
        {'platform': 'file', 'url': 'file:///etc/passwd'},
        {'platform': 'ok', 'url': 'https://ok.example'},
        {'platform': 'plain', 'url': 'ok.example'},
      ],
    });
    expect(links.map((l) => l.platform).toList(), ['ok']);
  });

  test('entries without a platform or url are skipped, not rendered blank', () {
    final links = parseSocialLinks({
      'links': [
        {'url': 'https://a.example'},
        {'platform': 'x'},
        'nonsense',
        {'platform': 'good', 'url': 'https://b.example'},
      ],
    });
    expect(links.single.platform, 'good');
  });

  test('an odd body means no icons rather than an error', () {
    expect(parseSocialLinks(null), isEmpty);
    expect(parseSocialLinks('nope'), isEmpty);
    expect(parseSocialLinks(<String, dynamic>{}), isEmpty);
    expect(parseSocialLinks({'links': 'nope'}), isEmpty);
    expect(parseSocialLinks({'links': <dynamic>[]}), isEmpty);
  });

  test('the list is bounded', () {
    final links = parseSocialLinks({
      'links': [
        for (var i = 0; i < 40; i++)
          {'platform': 'p$i', 'url': 'https://x$i.example'},
      ],
    });
    expect(links.length, maxSocialLinks);
  });
}
