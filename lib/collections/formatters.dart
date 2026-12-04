import 'package:intl/intl.dart';

final compactNumberFormatter = NumberFormat.compact();
final usdFormatter = NumberFormat.compactCurrency(
  locale: 'en-US',
  symbol: r"$",
  decimalDigits: 2,
);

/// Listening time in DECIMAL HOURS, one decimal place, e.g. `1.8`.
///
/// The Analytics screen ("My Bhakti Journey") reports listening time in hours
/// now instead of minutes, so a listener with 108 minutes reads `1.8 h` rather
/// than `108 min`. The arithmetic is a plain `minutes / 60` on the same nominal
/// minutes the screen already sums (the full length of every track played, see
/// `listening_activity.dart`), so no total changes — only how it is presented.
///
/// One decimal place is deliberate: 6 minutes is 0.1 h, so anything finer would
/// be noise, and anything coarser would make distinct totals read alike.
///
/// `toStringAsFixed(1)` rather than `NumberFormat` because this must NOT be
/// grouped/abbreviated by locale: the value is displayed next to a plain `h`
/// unit (and the number is at most a few thousand), while `compactNumberFormatter`
/// would turn 1200 into "1.2K h" and lose the meaning. 0 minutes is `0.0`, not
/// `0`, so the card always shows the same shape.
String decimalHours(num minutes) => (minutes / 60).toStringAsFixed(1);
