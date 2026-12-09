// The chip is the only place a listener sees WHY the home screen is filtered, so
// what it displays matters: "All Languages" when nothing is chosen, and the
// language's own script once one is. Both states are checked without a device,
// because a wrong label here reads as a wrong filter.
//
// The label was the bare "All" until the owner's 2026-12-09 reference, which shows
// "All Languages"; this file moved with it.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sangeet/modules/home/sections/content_language_chip.dart';
import 'package:sangeet/services/kv_store/kv_store.dart';

Future<void> _pumpChip(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      child: ShadcnApp(
        // No Scaffold: shadcn's Scaffold takes a child, not a body, and the chip
        // needs nothing from one - ShadcnApp already supplies the theme, the
        // directionality and a Navigator for the Tooltip.
        home: const Center(child: ContentLanguageChip()),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('with no choice it shows "All Languages"', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await KVStoreService.initialize();

    await _pumpChip(tester);

    expect(find.text('All Languages'), findsOneWidget);
  });

  testWidgets('with Telugu stored it shows the native script', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'contentLanguage': 'Telugu',
    });
    await KVStoreService.initialize();

    await _pumpChip(tester);

    expect(find.text('తెలుగు'), findsOneWidget);
    expect(find.text('All Languages'), findsNothing);
  });

  testWidgets('with Sanskrit stored it shows संस्कृतम्', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'contentLanguage': 'Sanskrit',
    });
    await KVStoreService.initialize();

    await _pumpChip(tester);

    expect(find.text('संस्कृतम्'), findsOneWidget);
  });

  testWidgets('a language with no mapped script still renders its name',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'contentLanguage': 'Tulu',
    });
    await KVStoreService.initialize();

    await _pumpChip(tester);

    expect(find.text('Tulu'), findsOneWidget);
  });
}
