/// A no-op wrapper kept so the player's controls need no call-site churn.
///
/// HISTORY
/// -------
/// The player briefly drew a soft disc behind each secondary control. The discs
/// could not be made equal: each inherited its child button's internal padding,
/// so the like control's circle was visibly larger than the download and
/// sleep-timer circles, and the top-bar circles were larger again.
///
/// The decision was to REMOVE the discs rather than chase their sizing, so this
/// widget now simply returns the child. It performs no layout, paints nothing,
/// and adds no gesture: the button inside keeps its own tap target, enabled
/// state and semantics, and the screen shows the icons alone.
///
/// It is kept (instead of deleting the call sites) so that removing the discs
/// stays a pure paint change: if a unified disc is ever wanted again, it is
/// reintroduced in one place -- here -- and every control picks it up.
library;

import 'package:flutter/widgets.dart';

class PlayerCircleShell extends StatelessWidget {
  const PlayerCircleShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
