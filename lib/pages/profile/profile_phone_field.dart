import 'package:flutter/material.dart'
    show Material, MaterialType, PopupMenuButton, PopupMenuItem;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/services/sync/user_data_sync.dart';

/// The optional phone-number box on the Profile screen (owner request, 2026-12-14).
///
/// Behaviour, after the owner's 2026-12-14 follow-up:
///
///  * before saving it is a normal field with a Save button;
///  * once a number is SAVED successfully the Save button becomes an EDIT (pencil) icon
///    and the field - and the country-code chip - stop responding: the phone box is not
///    clickable until the edit icon is tapped;
///  * tapping the pencil turns the icon back into a Save button and unlocks the field for
///    editing;
///  * saving an empty field clears the number again, which also unlocks the field.
///
/// The value is stored server-side in `public.user_phone` through `/api/me/phone` - not
/// in shared_preferences - so it follows the account across devices, and it is NOT
/// analytics-consent gated: a phone number typed into the listener's own profile is
/// contact data, not listening data.
const String _prefPhone = 'profile_phone';
const String _prefCountry = 'profile_phone_country';

class ProfilePhoneField extends HookConsumerWidget {
  const ProfilePhoneField({super.key});

  /// Codes offered in the picker. India is first and the default.
  static const List<({String code, String label})> codes = [
    (code: '+91', label: 'India'),
    (code: '+1', label: 'USA / Canada'),
    (code: '+44', label: 'United Kingdom'),
    (code: '+61', label: 'Australia'),
    (code: '+971', label: 'UAE'),
    (code: '+65', label: 'Singapore'),
    (code: '+60', label: 'Malaysia'),
    (code: '+49', label: 'Germany'),
    (code: '+33', label: 'France'),
  ];

  /// Digits only, capped at the ITU maximum of 15. Pure, so it is unit-tested.
  static String cleanPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length <= 15 ? digits : digits.substring(0, 15);
  }

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final country = useState('+91');
    final controller = useTextEditingController();
    final busy = useState(false);

    // True when a saved number is on screen and the box is LOCKED (edit icon showing).
    final locked = useState(false);

    // Load the stored number once; a failure leaves the field empty and editable.
    useEffect(() {
      var cancelled = false;
      Future<void>(() async {
        // LOCAL FIRST (owner instruction, 2026-12-17): the number is cached on the
        // device too, so the field is filled instantly and does not wait for the
        // database on every open. The server read below still runs and wins if the
        // two ever disagree.
        try {
          final prefs = await SharedPreferences.getInstance();
          final localPhone = prefs.getString(_prefPhone);
          final localCountry = prefs.getString(_prefCountry);
          if (!cancelled && localPhone != null) {
            country.value = (localCountry == null || localCountry.isEmpty)
                ? '+91'
                : localCountry;
            controller.text = localPhone;
            if (localPhone.trim().isNotEmpty) locked.value = true;
          }
        } catch (_) {}
        final stored = await UserDataSync.instance.fetchPhone();
        if (cancelled || stored == null) return;
        country.value = stored.countryCode.isEmpty ? '+91' : stored.countryCode;
        controller.text = stored.phone;
        if (stored.phone.trim().isNotEmpty) locked.value = true;
      });
      return () => cancelled = true;
    }, const []);

    Future<void> save() async {
      busy.value = true;
      final digits = cleanPhone(controller.text);
      final ok = await UserDataSync.instance.savePhone(
        countryCode: country.value,
        phone: digits,
      );
      busy.value = false;
      if (!context.mounted) return;
      if (ok) {
        controller.text = digits;
        // Saved locally as well as in Supabase, so the next open does not wait on
        // the database.
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_prefPhone, digits);
          await prefs.setString(_prefCountry, country.value);
        } catch (_) {}
        // A saved number locks the box; clearing it leaves the field open so the
        // listener can type a new number straight away.
        locked.value = digits.isNotEmpty;
      }
      // The local prefs await above is a new async gap; the context must be checked
      // again before it is used by showToast.
      if (!context.mounted) return;
      showToast(
        context: context,
        builder: (context, _) => Text(
          ok
              ? (digits.isEmpty
                  ? 'Phone number removed'
                  : 'Phone number saved')
              : 'Could not save the phone number',
        ),
      );
    }

    final entry = codes.firstWhere(
      (c) => c.code == country.value,
      orElse: () => codes.first,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Gap(10 * theme.scaling),
        Row(
          children: [
            // Country code, +91 by default. Not clickable while locked.
            IgnorePointer(
              ignoring: locked.value,
              // Material ancestor: PopupMenuButton needs one; shadcn's Scaffold does not
              // provide it in every tree (a widget test pumping this screen crashed).
              child: Material(
                type: MaterialType.transparency,
                child: PopupMenuButton<String>(
                tooltip: 'Country code',
                initialValue: country.value,
                onSelected:
                    locked.value ? null : (value) => country.value = value,
                itemBuilder: (context) => [
                  for (final c in codes)
                    PopupMenuItem<String>(
                      value: c.code,
                      child: Text('${c.code}  ${c.label}'),
                    ),
                ],
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: theme.colorScheme.border,
                    ),
                    color: locked.value
                        ? theme.colorScheme.muted.withValues(alpha: 0.35)
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.code,
                        style: theme.typography.small.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.foreground,
                        ),
                      ),
                      const Gap(4),
                      Icon(
                        Icons.arrow_drop_down,
                        size: 18,
                        color: theme.colorScheme.mutedForeground,
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ),
            const Gap(8),
            Expanded(
              // Not clickable while locked: the listener taps the pencil first.
              child: IgnorePointer(
                ignoring: locked.value,
                child: TextField(
                  controller: controller,
                  readOnly: locked.value,
                  keyboardType: TextInputType.phone,
                  placeholder: const Text('Phone number (optional)'),
                ),
              ),
            ),
            const Gap(8),
            // Save while editing; the pencil once a number is saved.
            if (locked.value)
              Button.secondary(
                onPressed: () => locked.value = false,
                child: const Icon(Icons.edit, size: 18),
              )
            else
              Button.primary(
                onPressed: busy.value ? null : save,
                child: const Text('Save'),
              ),
          ],
        ),
        const Gap(4),
        Text(
          'Optional. Used only to reach you about your account.',
          style: theme.typography.xSmall.copyWith(
            color: theme.colorScheme.mutedForeground,
          ),
        ),
      ],
    );
  }
}
