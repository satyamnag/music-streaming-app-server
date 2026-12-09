/// The single set of measurements for the full-screen player.
///
/// WHY THIS FILE EXISTS
/// --------------------
/// The player's controls had drifted apart: the transport icons were auto-sized
/// by their `ButtonSize`, the shuffle glyph was hard-coded to 22, the action row
/// mixed `ButtonSize.normal` with `xSmall`, and the download glyph derived its
/// size from its own box. The result was a row of icons at visibly different
/// sizes on the same screen.
///
/// Every control on this screen now renders through [PlayerGlyph], which pins the
/// painted em box to [kPlayerIconSize] regardless of the button it sits in, and
/// every circular control uses [playerButtonSize], so the glyphs are equal by
/// construction rather than by coincidence - and stay equal when the theme or the
/// platform scaling changes.
///
/// This file holds measurements and one rendering primitive. No behaviour, no
/// state, no callbacks.
library;

import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/utils/platform.dart';

/// Icon size for every glyph on the full-screen player: transport (shuffle,
/// previous, play/pause, next, repeat) and actions (download, like, add to
/// playlist, ringtone, sleep timer) alike.
///
/// 22 is what the previous/next controls already resolved to, and what the
/// shuffle glyph was hard-coded to, so adopting it keeps the row's existing
/// weight while making the rest match it.
///
/// ## Why the NUMBER alone was not enough
/// Measured on a 2x device, at this size, the glyphs were NOT equally sized: the
/// like (heart) control rendered its glyph from a `ButtonSize` and painted ~30
/// logical pixels tall, while the primary play button's glyph painted ~16. Both
/// were "22" as written in the source, and both were wrong, because an `Icon`
/// inside a shadcn button takes its size from the BUTTON's `IconTheme`, not from
/// the number beside it. That is the real cause of "the icons do not look the
/// same size", and [PlayerGlyph] is what removes it.
const double kPlayerIconSize = 22;

/// The circular tap target used by those controls.
///
/// Unchanged from the value the transport row already used, so the hit areas
/// (and therefore the layout and touch behaviour) stay exactly as they were.
ButtonSize get playerButtonSize =>
    kIsMobile ? const ButtonSize(1.5) : const ButtonSize(1.2);

/// Diameter of the download control's circular shell.
///
/// Chosen so the shell matches the transport buttons while the glyph inside is
/// [kPlayerIconSize], like every other control on the row.
const double kPlayerDownloadButtonSize = 38;

/// One player glyph, painted at EXACTLY [size] whatever button surrounds it.
///
/// ## Why this is a widget and not just `Icon(size: kPlayerIconSize)`
/// An `Icon` that sits inside a shadcn `IconButton` inherits that button's
/// `IconTheme`, and the button derives that theme from its own `ButtonSize`
/// (`button.dart`: `iconSize * size.scale`). The glyphs on this screen are
/// rendered by buttons of different sizes - the transport row uses
/// [playerButtonSize], the like control used to use its own - so identical `Icon`
/// sizes produced different painted sizes. Two of them were visibly wrong: the
/// heart at roughly 30 logical pixels and the primary play/pause glyph at roughly
/// 16, in a row where everything else was 22.
///
/// A [FittedBox] fixes it at the layout level instead of the font level: the icon
/// is laid out at whatever size its ancestors want, then SCALED to fill a
/// [size]-square box, `contain` so the aspect ratio is kept. The painted em box is
/// therefore exactly [size] for every glyph, from every font family, in every
/// button - which is the equality the row needs. `Icon` is deliberately given no
/// explicit size: its resolved size is what [FittedBox] measures and scales, so
/// piping the number through as well would only fight the ancestor theme.
class PlayerGlyph extends StatelessWidget {
  final IconData icon;

  /// Painted size. Defaults to [kPlayerIconSize].
  final double size;

  /// Glyph colour. Null keeps the surrounding `IconTheme` colour (which is how
  /// the transport row's active/inactive tint works).
  final Color? color;

  const PlayerGlyph(
    this.icon, {
    this.size = kPlayerIconSize,
    this.color,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Icon(icon, color: color),
      ),
    );
  }
}

/// One row of player controls laid out on EQUAL slots.
///
/// ## Why this exists (owner request, 2026-12-09)
/// The transport row and the action row were both `Row(spaceEvenly)`, over
/// children of DIFFERENT widths - the primary play button is larger than the skip
/// icons, and the download control is a fixed [kPlayerDownloadButtonSize] while
/// its neighbours take their width from `ButtonSize`. `spaceEvenly` distributes
/// the free SPACE equally, not the CENTRES, so the two rows resolved to different
/// centre positions:
///
///   download sat under shuffle only because both were the FIRST child, and every
///   pair after it drifted further out of line - which is exactly what was
///   reported (timer under previous, heart under play, add-to-playlist under next
///   and share under repeat were all off).
///
/// [PlayerSlotRow] gives every child an equal [Expanded] slot and centres it, so a
/// child's centre is ALWAYS `width * (i + 0.5) / count` - independent of how wide
/// the child is, of glyph size, of button size and of the theme. Two rows built
/// with the same number of children therefore have identical centres by
/// construction, which is the alignment that was asked for and which cannot drift
/// again when a control changes size.
///
/// Passing a placeholder (`SizedBox.shrink()`) keeps the grid intact when an
/// action is unavailable, so the remaining icons never shift.
class PlayerSlotRow extends StatelessWidget {
  /// One widget per slot. The count fixes the geometry, so keep it stable.
  final List<Widget> children;

  const PlayerSlotRow({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final child in children) Expanded(child: Center(child: child)),
      ],
    );
  }
}
