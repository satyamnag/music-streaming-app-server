/// The thin circular outline drawn around one player control.
///
/// HISTORY, because this widget has been through three states and the reasons matter:
///
///  1. it drew a soft FILLED disc behind each secondary control;
///  2. the discs were removed, because each inherited its own button's internal
///     padding, so the like control's circle was visibly larger than the download and
///     sleep-timer circles and the row read as inconsistent. The wrapper was left in
///     place as a no-op precisely so the treatment could return in ONE place;
///  3. the owner's reference of 2026-12-12 brings a **thin outline ring** back, which is
///     what this file now draws.
///
/// ## Why the ring is a FIXED size
/// The old discs were sized by their child, which is exactly why they ended up unequal:
/// the download control's button is 38px, the transport buttons use `playerButtonSize`,
/// and several controls used another size again. The ring here is always
/// [kPlayerRingSize] with the child centred inside it, so every ring on the screen is
/// identical whichever button it holds. A child larger than the ring (the transport
/// buttons are) simply overflows symmetrically - a [Stack] allows that - and since those
/// buttons paint only their glyph, what the listener sees is one ring with one glyph in
/// the middle.
///
/// `ring` defaults to FALSE so the top-bar controls (collapse and info), which the
/// reference does not show ringed, keep their plain look.
library;

import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Diameter of the outline ring, at scale 1.
///
/// 44 leaves the 22px glyph comfortably centred with air around it and still fits the
/// player's equal-slot grid (72dp per slot on a 360dp phone).
const double kPlayerRingSize = 44;

/// Stroke width of the ring. Hairline, as the reference shows it.
const double kPlayerRingStroke = 1;

class PlayerCircleShell extends StatelessWidget {
  const PlayerCircleShell({
    super.key,
    required this.child,
    this.ring = false,
    this.size = kPlayerRingSize,
  });

  final Widget child;

  /// Whether to draw the ring. Off keeps the bare icon, which is what the top bar uses.
  final bool ring;

  /// Ring diameter. Fixed on purpose - see the class comment.
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!ring) return child;

    final theme = Theme.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                // Transparent fill: the reference shows the ring ONLY, so whatever is
                // behind the player (cover artwork, wallpaper, gradient) still shows
                // through exactly as it did before the ring existed.
                color: const Color(0x00000000),
                border: Border.all(
                  color: theme.colorScheme.border,
                  width: kPlayerRingStroke,
                ),
              ),
            ),
          ),
          Center(child: child),
        ],
      ),
    );
  }
}
