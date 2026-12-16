// The catalogue must never drop its newest tracks behind a row cap (owner report,
// 2026-12-16: a freshly published track was missing from Newest Arrivals because the
// catalogue query took the OLDEST 100 rows of a 105-track table).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src =
      File('lib/provider/server/routes/supabase_data.dart').readAsStringSync();

  test('the catalogue query pages through the table', () {
    expect(src.contains('const pageSize = 100;'), isTrue);
    expect(src.contains('.range(offset, offset + pageSize - 1)'), isTrue);
    expect(src.contains('if (page.length < pageSize) break;'), isTrue);
  });

  test('no caller is left with the old 100-row cap', () {
    expect(src.contains('_fetchAllTracks(limit: 100)'), isFalse);
  });

  test('the default cap covers the whole catalogue', () {
    expect(src.contains('Future<List<Map<String, dynamic>>> _fetchAllTracks({int limit = 500})'),
        isTrue);
  });
}
