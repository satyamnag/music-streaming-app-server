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
/// Every control on this screen now takes its icon size from [kPlayerIconSize]
/// and its circular button metric from [playerButtonSize], so they are equal by
/// construction rather than by coincidence - and stay equal when the theme or the
/// platform scaling changes.
///
/// This file holds measurements only. No behaviour, no state, no callbacks.
library;

import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/utils/platform.dart';

/// Icon size for every glyph on the full-screen player: transport (shuffle,
/// previous, play/pause, next, repeat) and actions (download, like, add to
/// playlist, sleep timer) alike.
///
/// 22 is what the previous/next controls already resolved to, and what the
/// shuffle glyph was hard-coded to, so adopting it keeps the row's existing
/// weight while making the rest match it.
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
