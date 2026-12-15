import 'package:flutter/material.dart' show PopupMenuButton, PopupMenuItem;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/services/sync/user_data_sync.dart';

/// The optional phone-number box on the Profile screen (owner request, 2026-12-14).
///
/// Sits directly under the e-mail address with a country code, defaulting to India
/// (+91), and a free-text number field. The value is OPTIONAL: it starts empty, a
/// listener can save a number at any time and can clear it again by saving an empty
/// field. It is stored server-side in `public.user_phone` through
/// `/api/me/phone` - not in shared_preferences - so it follows the account across
/// devices, and it is NOT analytics-consent gated: a phone number the listener typed
/// into their own profile is contact data, not listening data.
///
/// Only digits are kept from the number field; the server also enforces the ITU
/// maximum of 15 digits.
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

  /// Digits only, capped at the ITU maximum. Pure, so it is unit-tested.
  static String cleanPhone(String raw) =>
      raw.replaceAll(RegExp(r'[^0-9]'), '').substring(
            0,
            raw.replaceAll(RegExp(r'[^0-9]'), '').length.clamp(0, 15),
          );

  @override
  Widget build(BuildContext context, ref) {
    final theme = Theme.of(context);
    final country = useState('+91');
    final controller = useTextEditingController();
    final busy = useState(false);

    // Load the stored number once the screen opens; a failure leaves the field
    // empty rather than blocking the profile.
    useEffect(() {
      var cancelled = false;
      Future<void>(() async {
        final stored = await UserDataSync.instance.fetchPhone();
        if (cancelled || stored == null) return;
        country.value = stored.countryCode.isEmpty ? '+91' : stored.countryCode;
        controller.text = stored.phone;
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
            // Country code, +91 by default.
            PopupMenuButton<String>(
              tooltip: 'Country code',
              initialValue: country.value,
              onSelected: (value) => country.value = value,
              itemBuilder: (context) => [
                for (final c in codes)
                  PopupMenuItem<String>(
                    value: c.code,
                    child: Text('${c.code}  ${c.label}'),
                  ),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: theme.colorScheme.border),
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
            const Gap(8),
            Expanded(
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.phone,
                placeholder: const Text('Phone number (optional)'),
              ),
            ),
            const Gap(8),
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
