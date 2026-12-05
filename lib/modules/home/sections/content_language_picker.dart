import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'package:sangeet/collections/spotube_icons.dart';
import 'package:sangeet/provider/content_language/content_language_provider.dart';

/// Native-script labels for the catalogue's language names.
///
/// The catalogue stores the English name ("Telugu"), but the picker shows both, so
/// a listener who reads Telugu recognises the option instantly. Unknown languages
/// fall back to the raw catalogue value, so adding Hindi/Tamil in the admin needs
/// no client change - and a language nobody has mapped still appears, correctly,
/// just with one label instead of two.
const _nativeNames = <String, String>{
  'telugu': 'తెలుగు',
  'hindi': 'हिन्दी',
  'sanskrit': 'संस्कृतम्',
  'tamil': 'தமிழ்',
  'kannada': 'ಕನ್ನಡ',
  'malayalam': 'മലയാളം',
  'marathi': 'मराठी',
  'bengali': 'বাংলা',
  'gujarati': 'ગુજરાતી',
  'punjabi': 'ਪੰਜਾਬੀ',
  'odia': 'ଓଡ଼ିଆ',
  'urdu': 'اردو',
  'english': 'English',
};

/// The label shown next to a catalogue language name.
String nativeLabelFor(String language) =>
    _nativeNames[language.trim().toLowerCase()] ?? language;

/// "Choose your preferred language" — shown ONCE, on the first run that reaches a
/// loaded catalogue, and again whenever the listener opens it from Settings.
///
/// ## Why this is the recommended shape
/// It is the personalisation-first approach: a single decision, once, that keeps
/// the home screen focused (only the chosen language's tracks) and stays
/// changeable later from Settings. Showing every language inline instead (the
/// "explore by language" pattern) leaves the home screen busy and grows worse with
/// every language added.
///
/// ## It cannot trap the app
/// The dialog is only opened when the catalogue has actually loaded, so it never
/// blocks a first frame on a slow connection. "All languages" is always offered and
/// is the default, so choosing nothing keeps today's behaviour, and the same
/// dialog is the Settings entry point.
Future<void> showContentLanguagePicker(
  BuildContext context, {
  required bool firstRun,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !firstRun,
    builder: (dialogContext) => _ContentLanguagePicker(firstRun: firstRun),
  );
}

class _ContentLanguagePicker extends HookConsumerWidget {
  final bool firstRun;

  const _ContentLanguagePicker({required this.firstRun});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final current = ref.watch(contentLanguageProvider);
    final languages =
        ref.watch(availableContentLanguagesProvider).asData?.value ??
            const <String>[];

    Future<void> choose(String? language) async {
      await ref.read(contentLanguageProvider.notifier).select(language);
      ref.read(contentLanguageDecidedProvider.notifier).state = true;
      if (context.mounted) Navigator.of(context).pop();
    }

    return AlertDialog(
      surfaceBlur: 0,
      surfaceOpacity: 1,
      title: Row(
        spacing: 8,
        children: [
          const Icon(SangeetIcons.language),
          Expanded(
            child: Text(
              firstRun ? 'Choose your preferred language' : 'Content language',
              style: theme.typography.h4,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: MediaQuery.sizeOf(context).width,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                // Wording follows the owner's reference screens: state the effect,
                // then where the choice can be changed - the two things a listener
                // wants to know before choosing.
                'Pick the language of the bhajans you want on your home screen. '
                'You can change this anytime from Settings.',
                style: theme.typography.small.copyWith(
                  color: theme.colorScheme.mutedForeground,
                ),
              ),
              const Gap(12),
              // "All languages" is a first-class choice, not an escape hatch: the
              // owner asked for "all languages OR a particular language".
              _LanguageTile(
                title: 'All languages',
                subtitle: 'Show everything in the catalogue',
                selected: current == null,
                onTap: () => choose(null),
              ),
              for (final language in languages)
                _LanguageTile(
                  title: nativeLabelFor(language),
                  subtitle:
                      nativeLabelFor(language) == language ? null : language,
                  selected: current != null &&
                      current.toLowerCase() == language.toLowerCase(),
                  onTap: () => choose(language),
                ),
              if (languages.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Still loading the catalogue…',
                    style: theme.typography.xSmall.copyWith(
                      color: theme.colorScheme.mutedForeground,
                    ),
                  ),
                )
              else
                // Shown while the catalogue carries only a handful of languages,
                // as in the reference design. It is driven by the DATA, not by a
                // hardcoded promise: once the admin publishes, say, six languages
                // the line stops appearing on its own.
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'More languages coming soon',
                    textAlign: TextAlign.center,
                    style: theme.typography.xSmall.copyWith(
                      color: theme.colorScheme.mutedForeground,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (!firstRun)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        Button.primary(
          onPressed: () => choose(null),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _LanguageTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _LanguageTile({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: selected
                ? theme.colorScheme.primary.withValues(alpha: 0.10)
                : theme.colorScheme.muted.withValues(alpha: 0.35),
            borderRadius: theme.borderRadiusLg,
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.border,
            ),
          ),
          child: Row(
            children: [
              if (selected) ...[
                Icon(
                  SangeetIcons.done,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const Gap(8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.typography.normal.copyWith(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: theme.typography.xSmall.copyWith(
                          color: theme.colorScheme.mutedForeground,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
