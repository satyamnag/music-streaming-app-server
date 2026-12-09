import 'package:flutter/widgets.dart';

/// The "NEW" pennant badge (owner's reference icon, 2026-12-09).
///
/// ## Geometry, measured from the reference PNG rather than approximated
/// The reference is a 128x128 image; the drawn shape occupies x 2..125, y 25..103.
/// Scanned pixel by pixel, which is where every number below comes from:
///
///  * the BODY is a band 61px tall, spanning x 28..125, with a **left-pointing
///    chevron**: its left edge runs from (28, 43) to the apex at (2, 73) and back
///    out to (28, 103) - a notch 26px deep at the vertical centre;
///  * the FOLD is a triangle **above the top-right corner**: apex (108, 25),
///    vertical left edge down to (108, 43), hypotenuse to (125, 43);
///  * body colour **#F91F3E**, fold **#A61C1C**, label white.
///
/// Those become the fractions below, so the badge is exact at any size and cannot
/// drift from the reference the way a hand-tuned widget would.
///
/// ## Why a painter and not an image asset
/// A bitmap would have to ship at several densities and would still blur at the
/// small sizes the cards use; the shape is four straight edges, so painting it is
/// both sharper and free of assets. The label is a real [Text] (not painted text),
/// so it scales with the platform text scale and is announced to screen readers.
class NewBadge extends StatelessWidget {
  /// Total width of the badge. Height follows the reference's aspect ratio.
  final double width;

  /// Shown inside the pennant. "NEW" everywhere; a parameter so a future locale
  /// can translate it without touching the geometry.
  final String label;

  const NewBadge({
    super.key,
    this.width = 40,
    this.label = 'NEW',
  });

  /// Width : height of the reference's drawn bounds (123 x 78).
  static const double aspectRatio = 123 / 78;

  /// Body colour, sampled from the reference.
  static const Color bodyColor = Color(0xFFF91F3E);

  /// Fold colour, sampled from the reference.
  static const Color foldColor = Color(0xFFA61C1C);

  // ---- fractions of the reference's 123 x 78 drawn box ----------------------
  /// Where the body's top edge sits (the fold occupies the space above it).
  static const double bodyTopFraction = 18 / 78;

  /// The chevron apex, vertically (the body's own centre).
  static const double tipYFraction = 48 / 78;

  /// Depth of the chevron notch.
  static const double notchFraction = 26 / 123;

  /// Where the fold's vertical edge sits.
  static const double foldFraction = 106 / 123;

  @override
  Widget build(BuildContext context) {
    final height = width / aspectRatio;

    return Semantics(
      container: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // The painter takes no inputs, so both the fill and the paint are const.
            const Positioned.fill(
              child: CustomPaint(painter: _NewBadgePainter()),
            ),
            // The label sits in the BODY, so it is centred in the band rather than
            // in the taller box the fold makes.
            Positioned(
              left: width * notchFraction,
              top: height * bodyTopFraction,
              right: 0,
              bottom: 0,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: width * 0.05),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        // No explicit family: keeps the platform's own bold sans,
                        // which is what the reference's lettering is.
                        fontSize: width * 0.34,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        letterSpacing: width * 0.012,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewBadgePainter extends CustomPainter {
  const _NewBadgePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final bodyTop = h * NewBadge.bodyTopFraction;
    final notchX = w * NewBadge.notchFraction;
    final foldX = w * NewBadge.foldFraction;

    final body = Paint()
      ..color = NewBadge.bodyColor
      ..isAntiAlias = true;

    // The body: a band whose left edge is a chevron pointing left. Drawn
    // clockwise from the notch's top corner.
    final bodyPath = Path()
      ..moveTo(notchX, bodyTop)
      ..lineTo(w, bodyTop)
      ..lineTo(w, h)
      ..lineTo(notchX, h)
      ..lineTo(0, h * NewBadge.tipYFraction)
      ..close();
    canvas.drawPath(bodyPath, body);

    // The fold: apex above the body's top-right, vertical edge on its inside,
    // hypotenuse down to the body's top-right corner.
    final fold = Paint()
      ..color = NewBadge.foldColor
      ..isAntiAlias = true;
    final foldPath = Path()
      ..moveTo(foldX, 0)
      ..lineTo(foldX, bodyTop)
      ..lineTo(w, bodyTop)
      ..close();
    canvas.drawPath(foldPath, fold);
  }

  // Painted from constants only: no inputs can change the drawing, so it never
  // needs to repaint.
  @override
  bool shouldRepaint(covariant _NewBadgePainter oldDelegate) => false;
}
