import 'dart:math';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shadcn_flutter/shadcn_flutter_extension.dart';

import 'package:sangeet/collections/side_bar_tiles.dart';
import 'package:sangeet/components/image/universal_image.dart';
import 'package:sangeet/extensions/constrains.dart';
import 'package:sangeet/extensions/context.dart';
import 'package:sangeet/models/database/database.dart';
import 'package:sangeet/provider/auth/clerk_auth_provider.dart';
import 'package:sangeet/provider/user_preferences/user_preferences_provider.dart';

/// Height of the bottom navigation bar, in logical pixels — the bar's content PLUS
/// [kNavigationBarBottomGap], because this number is what the rest of the app treats as
/// "how much of the screen the bar occupies".
///
/// 50 was enough for icon-only tabs. A labelled tab adds the label line under
/// the icon, and at 50 the label was laid out but clipped away by the bar's own
/// height, so the bar showed four bare icons. 64 left room for icon + label.
///
/// 76 = 64 + the 12dp gap the owner asked for on 2026-12-12: the four labels were
/// sitting on the very bottom edge of the screen, with the system gesture bar drawn
/// over them. The gap is included HERE rather than added around the widget, so the
/// player's slide maths (which multiplies this constant — see `player_overlay.dart`
/// and `player_overlay_collapsed.dart`) keeps the mini player exactly on top of the
/// bar instead of 12dp inside it.
const double kNavigationBarHeight = 76;

/// Air between the tab labels and the bottom edge of the screen (owner request,
/// 2026-12-12). Part of [kNavigationBarHeight], not additional to it.
const double kNavigationBarBottomGap = 12;

/// The bar's own content height: everything in [kNavigationBarHeight] that is not the
/// bottom gap.
const double kNavigationBarContentHeight =
    kNavigationBarHeight - kNavigationBarBottomGap;

final navigationPanelHeight =
    StateProvider<double>((ref) => kNavigationBarHeight);

class SangeetNavigationBar extends HookConsumerWidget {
  const SangeetNavigationBar({
    super.key,
  });

  @override
  Widget build(BuildContext context, ref) {
    final mediaQuery = MediaQuery.of(context);

    final layoutMode =
        ref.watch(userPreferencesProvider.select((s) => s.layoutMode));

    final navbarTileList = useMemoized(
      () => getNavbarTileList(context.l10n),
      [context.l10n],
    );

    final panelHeight = ref.watch(navigationPanelHeight);

    final router = context.watchRouter;
    final selectedIndex = max(
      0,
      navbarTileList.indexWhere(
        (e) => router.currentPath.startsWith(e.pathPrefix),
      ),
    );

    if (layoutMode == LayoutMode.extended ||
        (mediaQuery.mdAndUp && layoutMode == LayoutMode.adaptive) ||
        panelHeight < 10) {
      return const SizedBox();
    }

    final theme = Theme.of(context);

    // The Profile tab carries the listener's identity: the generic person icon
    // while signed out, their own photo once signed in. Only the RENDERED tab
    // changes — the tile list, its labels and its order are untouched, so the
    // signed-out bar is exactly the four-tab bar it has always been.
    final authState = ref.watch(clerkAuthProvider).valueOrNull;
    final avatarUrl = authState?.imageUrl;
    final showAvatar = authState?.signedIn == true &&
        avatarUrl != null &&
        avatarUrl.isNotEmpty;

    /// One tab = icon above its label. The selected tab is tinted with the
    /// brand primary while the rest stay neutral, so the current section reads
    /// at a glance the way the reference design shows it.
    ///
    /// Returns NavigationButton (not Widget) on purpose: NavigationBar.children
    /// is a List<NavigationBarItem>, and NavigationButton implements that.
    NavigationButton tab(int index) {
      final tile = navbarTileList[index];
      final selected = index == selectedIndex;
      final isProfileTab = tile.id == 'profile';

      return NavigationButton(
        style: selected
            ? const ButtonStyle.fixed(density: ButtonDensity.icon)
            : const ButtonStyle.muted(density: ButtonDensity.icon),
        label: Text(
          tile.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onPressed: () {
          context.navigateTo(tile.route);
        },
        // `child` last, per the widget-constructor convention this repo lints
        // for.
        child: (isProfileTab && showAvatar)
            ? Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // A hairline ring keeps a photo legible against the bar and
                  // makes the selected tab read the same as the icon tabs.
                  border: Border.all(
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.border,
                    width: 1.5,
                  ),
                ),
                child: ClipOval(
                  child: UniversalImage(
                    path: avatarUrl,
                    fit: BoxFit.cover,
                  ),
                ),
              )
            : Icon(
                tile.icon,
                size: 22,
                color: selected ? theme.colorScheme.primary : null,
              ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 100),
      height: panelHeight,
      child: SingleChildScrollView(
        child: Column(
          children: [
            const Divider(),
            NavigationBar(
              index: selectedIndex,
              // Labels are always visible, under the icon: the bar shows
              // Home / Library / My Bhakti / Profile exactly as specified.
              labelType: NavigationLabelType.all,
              labelPosition: NavigationLabelPosition.bottom,
              labelSize: NavigationLabelSize.small,
              surfaceBlur: context.theme.surfaceBlur,
              surfaceOpacity: context.theme.surfaceOpacity,
              children: [
                for (var i = 0; i < navbarTileList.length; i++) tab(i),
              ],
            ),
            // The gap the owner asked for: the labels used to sit on the very bottom
            // edge, where the system gesture bar is drawn over them. It is part of
            // kNavigationBarHeight, so the bar's total footprint (and therefore the
            // mini player sitting on top of it) is unchanged in the maths.
            const SizedBox(height: kNavigationBarBottomGap),
          ],
        ),
      ),
    );
  }
}
