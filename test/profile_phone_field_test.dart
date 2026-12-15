// Optional phone number on Profile (owner request, 2026-12-14).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/pages/profile/profile_phone_field.dart';

void main() {
  final profile = File('lib/pages/profile/profile.dart').readAsStringSync();
  final field = File('lib/pages/profile/profile_phone_field.dart').readAsStringSync();
  final routes = File('server/user_data_routes.mjs').readAsStringSync();
  final api = File('lib/services/sync/user_data_api.dart').readAsStringSync();

  group('the number is cleaned before it is stored', () {
    test('keeps digits only and caps at the ITU 15', () {
      expect(ProfilePhoneField.cleanPhone('98765 43210'), '9876543210');
      expect(ProfilePhoneField.cleanPhone('+91-98765-43210'), '919876543210');
      expect(ProfilePhoneField.cleanPhone('abc'), '');
      expect(ProfilePhoneField.cleanPhone('12345678901234567890').length, 15);
    });
  });

  group('the field is on the Profile screen, under the e-mail, signed-in only', () {
    test('inserted right after the identity header', () {
      expect(profile.contains('ProfilePhoneField()'), isTrue);
      expect(profile.contains('if (isSignedIn) const ProfilePhoneField()'), isTrue);
    });

    test('India is the default country code', () {
      expect(field.contains("useState('+91')"), isTrue);
      expect(field.contains("(code: '+91', label: 'India')"), isTrue);
    });

    test('a saved number locks the box and shows the edit icon', () {
      expect(field.contains('final locked = useState(false);'), isTrue);
      expect(field.contains('Ignoring:'), isFalse);
      expect(field.contains('ignoring: locked.value'), isTrue);
      expect(field.contains('Icons.edit'), isTrue);
      expect(field.contains('onPressed: () => locked.value = false'), isTrue);
      expect(field.contains('locked.value = digits.isNotEmpty;'), isTrue);
    });

    test('it is optional: empty clears the number', () {
      expect(field.contains("'Phone number removed'"), isTrue);
      expect(field.contains("'Phone number saved'"), isTrue);
    });
  });

  group('it is stored in Supabase, not on the device', () {
    test('a migration creates the user_phone table', () {
      final mig = File('server/migrations/064_user_phone.sql').readAsStringSync();
      expect(mig.contains('create table if not exists public.user_phone'), isTrue);
      expect(mig.contains('enable row level security'), isTrue);
    });

    test('the server exposes GET and PUT /api/me/phone', () {
      expect(routes.contains("app.get('/api/me/phone', requireClerkUser"), isTrue);
      expect(routes.contains("app.put('/api/me/phone', requireClerkUser"), isTrue);
      expect(routes.contains(".from('user_phone')"), isTrue);
    });

    test('it is NOT behind the analytics consent gate', () {
      final at = routes.indexOf("app.get('/api/me/phone'");
      final block = routes.substring(at, (at + 700).clamp(at, routes.length));
      expect(block.contains('requireConsent'), isFalse,
          reason: 'a phone number typed into the profile is contact data, not analytics');
    });

    test('the client calls the route', () {
      expect(api.contains('/api/me/phone'), isTrue);
    });
  });
}