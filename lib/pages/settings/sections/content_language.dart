import 'package:flutter/material.dart' show ListTile;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/modules/home/sections/content_language_picker.dart';
import 'package:sangeet/modules/settings/section_card_with_heading.dart';
import 'package:sangeet/provider/content_language/content_language_provider.dart';

/// Settings → Content → "Show bhajans in".
///
/// ## Why this is separate from "Language & Country"
/// That section sets the **app's** language: the wording of buttons, menus and
/// labels. This one sets which **bhajans** the home screen shows. A listener may
/// read English UI and want only Telugu songs, so the two sit next to each other
/// but are deliberately not merged - and the subtitles say which is which.
///
/// It reuses the first-run picker, so there is exactly one place that decides what
/// the options are and how a choice is stored.
class SettingsContentLanguageSection extends HookConsumerWidget {
  const SettingsContentLanguageSection({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(contentLanguageProvider);

    return SectionCardWithHeading(
      heading: 'Content',
      children: [
        ListTile(
          leading: const Icon(SangeetIcons.language),
          title: const Text('Show bhajans in'),
          subtitle: Text(
            selected == null
                ? 'All languages - the home screen shows the whole catalogue'
                : 'Only ${nativeLabelFor(selected)} bhajans',
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                selected == null ? 'All' : nativeLabelFor(selected),
                style: theme.typography.small
                    .copyWith(color: theme.colorScheme.mutedForeground),
              ),
              const Gap(4),
              const Icon(SangeetIcons.angleRight),
            ],
          ),
          onTap: () => showContentLanguagePicker(context, firstRun: false),
        ),
      ],
    );
  }
}
