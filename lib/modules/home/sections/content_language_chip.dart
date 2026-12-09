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
  /// The pill's colours.
  ///
  /// Owner request, 2026-12-09: "same colour and theme as the Play Now button on a
  /// banner" - so the pill is now the SAME solid maroon with the SAME gold outline
  /// as that button (`colorScheme.primary` + `BrandWordmark.goldLight`, 1.5 dp),
  /// with the label and chevron in `primaryForeground`. The gold globe is kept: it
  /// was in the owner's own reference, and it is the app's accent on maroon.
  ///
  /// This removes the adaptive text colour the pill needed while it was transparent:
  /// an opaque maroon fill reads the same on artwork and on the plain page, so there
  /// is nothing left to adapt.
  const ContentLanguageChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(contentLanguageProvider);
    // "All Languages" (not the bare "All") is what the owner's reference shows for
    // the no-filter state.
    final label = selected == null ? 'All Languages' : nativeLabelFor(selected);
    const gold = BrandWordmark.goldLight;
    final onPill = theme.colorScheme.primaryForeground;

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
              // The Play Now treatment: solid maroon, gold outline, soft shadow.
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(36 / 2),
              border: Border.all(color: gold, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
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
                    color: onPill,
                  ),
                ),
                const Gap(6),
                Icon(
                  SangeetIcons.angleDown,
                  size: 16,
                  color: onPill,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
