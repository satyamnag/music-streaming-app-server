import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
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
  const ContentLanguageChip({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(contentLanguageProvider);
    final label = selected == null ? 'All' : nativeLabelFor(selected);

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
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              // Nearly opaque rather than translucent: this sits on photographic
              // wallpaper, and a 50%-alpha pill would pick up the artwork's hue and
              // lose the label. 0.95 keeps the wallpaper visible around it while
              // the text stays fully legible on any image.
              color: theme.colorScheme.background.withValues(alpha: 0.95),
              borderRadius: theme.borderRadiusMd,
              border: Border.all(color: theme.colorScheme.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Icon(
                  SangeetIcons.language,
                  size: 16,
                  color: theme.colorScheme.foreground,
                ),
                Text(
                  label,
                  style: theme.typography.small.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.foreground,
                  ),
                ),
                Icon(
                  SangeetIcons.angleDown,
                  size: 14,
                  color: theme.colorScheme.mutedForeground,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
