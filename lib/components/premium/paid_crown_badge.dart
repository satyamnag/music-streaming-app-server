import 'package:flutter/material.dart' as material;

/// A golden crown marker for paid tracks, replacing the earlier centred lock.
///
/// The crown is drawn with a [material.CustomPainter] (matching the app's other
/// painted glyphs in `featured_playlist_chips.dart`) rather than an icon-font
/// glyph, so its silhouette and its gold fill `#E0A000` stay exact across
/// platforms. It sits at the TOP-RIGHT corner of a cover.
///
/// Two widgets are provided:
///   * [PaidCrown] — the bare crown, sized to [size] (in logical pixels).
///   * [PaidCrownBadge] — a [material.Positioned] overlay that pins the crown to
///     the top-right corner of a cover [material.Stack], with an optional inset.
class PaidCrown extends material.StatelessWidget {
  final double size;

  const PaidCrown({super.key, this.size = 20});

  @override
  material.Widget build(material.BuildContext context) {
    // THE OWNER'S PREMIUM BADGE (2026-12-12, second revision): a maroon pennant with a
    // gold crown on a gold ribbon, supplied as an image. It replaced the drawn crown and
    // then the rosette.
    //
    // The art is PORTRAIT (2:3), so the box is taller than it is wide - a square box
    // would shrink the pennant to the width that fits and leave it looking small and
    // floating. Width stays [size]; the height follows the artwork.
    //
    // The gate is unchanged and already covers every case the owner named: the badge is
    // shown wherever `paid` is true, which HomeTrackCard/TrackCard compute as
    // `PremiumAccess.isTrackLocked` = "this is a paid track AND this viewer is not an
    // active subscriber". A signed-out viewer is not premium (`isPremiumUser` requires
    // `isSignedIn`), so logged-out users see it too; only active subscribers do not.
    return material.SizedBox(
      width: size,
      // The trimmed art is 133x247 (1 : 1.85). Matching the box to it means the ribbon
      // fills its box instead of being letterboxed inside a ratio it does not have -
      // which is what made it read as a small patch.
      height: size * 1.85,
      child: material.Image.asset(
        'assets/images/premium_ribbon.png',
        fit: material.BoxFit.contain,
        filterQuality: material.FilterQuality.medium,
      ),
    );
  }
}

/// Positions a [PaidCrown] at the top-right corner of the enclosing
/// [material.Stack]. Use inside a cover's `Stack(fit: StackFit.expand, ...)`
/// (the track card) or the cover `Stack` of a track row.
class PaidCrownBadge extends material.StatelessWidget {
  final bool paid;
  final double size;
  final material.EdgeInsets inset;

  const PaidCrownBadge({
    super.key,
    required this.paid,
    // 1.5x the previous 20dp (owner instruction, 2026-12-12): the ribbon now reads at a
    // glance on a 110dp card. The box follows: 30 wide x 45 tall.
    this.size = 22.5,
    // FLUSH TO THE CORNER (same instruction): "its upper side on the upper side of the
    // album cover". With the old 4dp inset the badge floated just inside the artwork's
    // edge; at zero its top and right edges sit exactly on the cover's own top and right
    // edges, so the ribbon hangs off the corner the way the reference shows.
    // HANGS FROM THE TOP BORDER (owner reference, 2026-12-12): top 0 so the ribbon is
    // attached to the cover's upper edge, with a small right gap so it reads as a ribbon
    // hanging over the artwork rather than a patch glued into the corner.
    this.inset = const material.EdgeInsets.only(top: 0, right: 6),
  });

  /// Fraction of the cover's height the ribbon sits ABOVE the cover's top edge.
  ///
  /// Owner instruction (2026-12-12): "lift it a little bit up and make its upper side 5%
  /// outside the song box". The card paints its cover inside a `Clip.antiAlias`
  /// container, so this 5% is the part that tucks behind the card's top border - which is
  /// exactly the "falling from the border" look, now with the body of the ribbon lifted.
  static const double liftFraction = 0.05;

  @override
  material.Widget build(material.BuildContext context) {
    if (!paid) return const material.SizedBox.shrink();
    // The lift is a fraction of the COVER, not of the badge, so the badge has to know the
    // box it is sitting in. Positioned.fill + LayoutBuilder gives it that without
    // changing what the caller does: it is still one Stack child.
    return material.Positioned.fill(
      child: material.LayoutBuilder(
        builder: (context, constraints) {
          final lift =
              (constraints.maxHeight.isFinite ? constraints.maxHeight : 0) *
                  liftFraction;
          return material.Stack(
            children: [
              material.Positioned(
                top: inset.top - lift,
                // inset.left > 0 pins the ribbon to the LEFT edge instead of the
                // right one, which is where the owner wants the premium badge now.
                left: inset.left > 0 ? inset.left : null,
                right: inset.left > 0 ? null : inset.right,
                child: PaidCrown(size: size),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The crown painter exposed for tests: rasterises the real glyph so a test
/// can assert it is not blank, not a blob, and the right way up.
final material.CustomPainter paidCrownPainter = _CrownPainter();

/// Paints the crown in the app's brand gold with a thin dark halo so it stays
/// legible on light artwork. Designed in a 24x24 canvas and scaled to the
/// requested size.
class _CrownPainter extends material.CustomPainter {
  static const material.Color gold = material.Color(0xFFE0A000);
  static const material.Color outline = material.Color(0x66000000);

  @override
  void paint(material.Canvas canvas, material.Size size) {
    final s = size.width / 24.0; // design-space scale

    // A three-spike crown: centre spike tallest, two side spikes, then a band.
    final path = material.Path()
      ..moveTo(3.0 * s, 18.5 * s)
      ..lineTo(3.0 * s, 8.0 * s)
      ..lineTo(7.0 * s, 12.0 * s)
      ..lineTo(12.0 * s, 4.5 * s)
      ..lineTo(17.0 * s, 12.0 * s)
      ..lineTo(21.0 * s, 8.0 * s)
      ..lineTo(21.0 * s, 18.5 * s)
      ..close();

    final fill = material.Paint()
      ..style = material.PaintingStyle.fill
      ..color = gold;
    final halo = material.Paint()
      ..style = material.PaintingStyle.stroke
      ..strokeWidth = 1.2 * s
      ..strokeJoin = material.StrokeJoin.round
      ..color = outline;

    canvas.drawPath(path, fill);
    canvas.drawPath(path, halo);

    // Three small jewels on the spike tips.
    final jewel = material.Paint()
      ..style = material.PaintingStyle.fill
      ..color = gold;
    canvas.drawCircle(
      material.Offset(12.0 * s, 4.5 * s),
      1.6 * s,
      jewel,
    );
    canvas.drawCircle(
      material.Offset(7.0 * s, 12.0 * s),
      1.4 * s,
      jewel,
    );
    canvas.drawCircle(
      material.Offset(17.0 * s, 12.0 * s),
      1.4 * s,
      jewel,
    );
  }

  @override
  bool shouldRepaint(_CrownPainter oldDelegate) => false;
}
