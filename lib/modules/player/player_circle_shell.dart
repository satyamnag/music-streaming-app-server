/// The soft circular shell behind the player's secondary controls.
///
/// The full-screen player shows its non-primary controls as glyphs on a subtle
/// dark disc, while the play button keeps the solid primary circle. This widget
/// paints exactly that disc and nothing else: it has no tap handler of its own,
/// so the button inside keeps owning its gesture, its enabled state and its
/// semantics.
library;

import 'package:flutter/material.dart';

class PlayerCircleShell extends StatelessWidget {
  /// Padding added around the button so the disc reads as a ring, not a crop.
  final double padding;

  const PlayerCircleShell({
    super.key,
    required this.child,
    this.padding = 6,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        // Deliberately faint: the disc groups the controls without competing
        // with the artwork behind them.
        color: scheme.onSurface.withValues(alpha: 0.10),
        shape: BoxShape.circle,
      ),
      child: child,
    );
  }
}
