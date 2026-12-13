// Library matches the owner's reference (2026-12-12): three named sections and a
// magnifier on the filter field.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final page = File('lib/pages/library/user_playlists.dart').readAsStringSync();

  test('all three sections are named', () {
    expect(page.contains("'Downloaded Songs'"), isTrue);
    expect(page.contains('context.l10n.liked_tracks'), isTrue);
    expect(page.contains("'Your Playlists'"), isTrue);
  });

  test('the filter field shows a magnifier', () {
    expect(page.contains('SangeetIcons.search'), isTrue);
    expect(page.contains('SangeetIcons.filter'), isFalse);
  });

  test('the behaviour is untouched', () {
    // The field still filters through the same state, and the tile still opens downloads.
    expect(page.contains('onChanged: (value) => searchText.value = value'), isTrue);
    expect(page.contains('DownloadsLibraryTile()'), isTrue);
    expect(page.contains('context.l10n.filter_playlists'), isTrue);
  });
}
