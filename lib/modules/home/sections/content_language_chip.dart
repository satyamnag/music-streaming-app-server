import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/components/branding/brand_wordmark.dart';
import 'package:sangeet/modules/home/sections/content_language_picker.dart';
import 'package:sangeet/provider/content_language/content_language_provider.dart';

/// The content-language selector pill that sits on the home wallpaper, at the top
/// right under the logo row.
///
/// ## Why a persistent chip as well as the first-run prompt
/// The first-run prompt asks the question once; this chip is how the answer stays
/// visible and changeable without hunting through Settings. It shows the CURRENT
/// choice, so a listener always knows why the home screen shows what it shows -
/// which matters the moment they pick one language and wonder where the rest went.
///
/// Tapping it opens the SAME dialog as the first run, so there is one component
/// that decides what the options are.
///
/// ## Why it sits under the header row rather than inside it
/// The logo row already carries the 72dp wordmark, search and the bell on a 360dp
/// phone; a fourth control there would scale the wordmark down for everyone. On its
/// own line it overlaps the wallpaper exactly as the design shows, and the header
/// layout is untouched.
class ContentLanguageChip extends HookConsumerWidget {
  /// Colour of the label and the chevron.
  ///
  /// White is the reference look, and it is correct while the chip sits ON the
  /// wallpaper. The owner can remove the wallpaper, and then the page background
  /// behind this pill is the light themed surface, where white would be invisible —
  /// so the home screen passes the SAME adaptive colour it already gives the header
  /// row (white over artwork, the theme's foreground otherwise). The gold outline
  /// and globe are unaffected: gold reads on both.
  final Color color;

  /// Text shadows for the label, matching the header's treatment over artwork.
  final List<Shadow>? shadows;

  const ContentLanguageChip({
    super.key,
    this.color = Colors.white,
    this.shadows,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(contentLanguageProvider);
    // "All Languages" (not the bare "All") is what the owner's reference shows for
    // the no-filter state.
    final label = selected == null ? 'All Languages' : nativeLabelFor(selected);
    const gold = BrandWordmark.goldLight;

    return Tooltip(
      tooltip: TooltipContainer(
        child: Text(
          selected == null
              ? 'Content language: all languages'
              : 'Content language: ${nativeLabelFor(selected)}',
        ),
      ).call,
      child: Semantics(
        button: true,
        label: 'Content language, $label',
        child: GestureDetector(
          onTap: () => showContentLanguagePicker(context, firstRun: false),
          child: Container(
            height: 36,
            padding: const EdgeInsets.only(left: 11, right: 9),
            decoration: BoxDecoration(
              // NO fill of its own (owner reference, 2026-12-09): the pill is an
              // outline over the wallpaper, and its interior is the maroon artwork
              // showing through - the instruction was to match the reference's
              // outline, glyphs and text and to leave the background alone. The
              // soft shadow is kept so the outline still separates from a busy
              // image.
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(36 / 2),
              border: Border.all(color: gold, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.10),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Gold globe, bold label, chevron - the reference's three elements,
                // in that order.
                const Icon(SangeetIcons.language, size: 17, color: gold),
                const Gap(8),
                Text(
                  label,
                  style: theme.typography.small.copyWith(
                    fontWeight: FontWeight.w700,
                    color: color,
                    shadows: shadows,
                  ),
                ),
                const Gap(6),
                Icon(
                  SangeetIcons.angleDown,
                  size: 16,
                  color: color,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
