// Item 18 (likes per user): the READ half's parser.
//
// The write path already existed; nothing ever read the account's likes back, so a
// second device or a reinstall showed an empty Liked Songs. `parseLikedTrackIds`
// turns the server's `{likes: [...]}` into the ids a restore iterates, and it must
// be forgiving - it feeds the Library screen, where a malformed body can only be
// allowed to mean "nothing to restore".
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/sync/user_data_api.dart';

void main() {
  test('keeps the server order, which is most-recently-liked first', () {
    expect(
      parseLikedTrackIds({
        'likes': ['c', 'a', 'b'],
      }),
      ['c', 'a', 'b'],
    );
  });

  test('drops blanks, nulls and duplicates', () {
    expect(
      parseLikedTrackIds({
        'likes': ['a', '', 'a', null, '   ', 'b'],
      }),
      ['a', 'b'],
    );
  });

  test('a malformed body means "nothing to restore", never a throw', () {
    expect(parseLikedTrackIds(null), isEmpty);
    expect(parseLikedTrackIds('not a map'), isEmpty);
    expect(parseLikedTrackIds(<String, dynamic>{}), isEmpty);
    expect(parseLikedTrackIds({'likes': 'nope'}), isEmpty);
    expect(parseLikedTrackIds({'likes': <dynamic>[]}), isEmpty);
  });

  test('the restore is bounded', () {
    final ids = List.generate(2500, (i) => 't$i');
    expect(parseLikedTrackIds({'likes': ids}).length, 2000);
  });

  test('numeric ids are accepted as strings, not dropped', () {
    expect(parseLikedTrackIds({'likes': [1, 2]}), ['1', '2']);
  });
}
