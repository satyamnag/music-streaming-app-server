// The splash must follow the listener's theme (owner request, 2026-12-09):
// black backdrop with the gold ring in dark mode, white backdrop with the gold
// ring in light mode.
//
// Two things can go wrong, and both are tested here:
//
//  1. the Flutter splash paints ONE colour whatever the theme - the old
//     behaviour, which was right as a white-flash fix and wrong for a light-mode
//     listener;
//  2. the Android STARTING WINDOW stops matching the Flutter splash, which turns
//     the cold start into a flash (black window -> white splash, or the reverse).
//     Those resources are chosen by the SYSTEM dark-mode setting, so the pairing
//     is asserted from the actual XML rather than trusted.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/modules/splash/splash_screen.dart';

const Color _black = Color(0xFF000000);
const Color _white = Color(0xFFFFFFFF);

Widget _harness(Widget child) {
  return Theme(
    data: ThemeData(
      radius: .5,
      iconTheme: const IconThemeProperties(),
      colorScheme: BhaktiTestScheme.light(),
      surfaceOpacity: .8,
      surfaceBlur: 10,
    ),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(size: Size(360, 800)),
        child: child,
      ),
    ),
  );
}

/// The backdrop the splash actually paints.
Color _backdrop(WidgetTester tester) {
  final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
  return scaffold.backgroundColor!;
}

/// The colour of a text string the splash draws.
Color? _textColour(WidgetTester tester, String text) {
  final widget = tester.widget<Text>(find.text(text));
  return widget.style?.color;
}

void main() {
  testWidgets('dark mode paints a BLACK backdrop with a gold ring',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _harness(const SplashScreen(brightness: Brightness.dark)),
    );
    await tester.pump(const Duration(milliseconds: 700));

    expect(_backdrop(tester), _black);
    expect(_textColour(tester, 'Devotional Music'), isNotNull);
    // The ring is gold in BOTH modes - the owner asked for that explicitly - so
    // it is asserted here rather than left implicit.
    final ring = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(ring.color, const Color(0xFFF2C14E));
  });

  testWidgets('light mode paints a WHITE backdrop, still with a gold ring',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _harness(const SplashScreen(brightness: Brightness.light)),
    );
    await tester.pump(const Duration(milliseconds: 700));

    expect(_backdrop(tester), _white);
    final ring = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(
      ring.color,
      // The ring stays GOLD, but not the pale gold (measured 2026-12-11):
      // `goldLight` on the cream glow came out at about 1.3:1 - invisible, which is
      // exactly what the owner reported on a light phone. The light theme uses the
      // deeper amber that measures 3.86:1 on the same cream; dark mode keeps
      // goldLight, where it is perfect against black.
      SplashScreen.lightRingColor,
      reason: 'light mode needs a ring that actually reads on white',
    );
  });

  testWidgets('the tagline is legible on each backdrop', (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _harness(const SplashScreen(brightness: Brightness.dark)),
    );
    await tester.pump(const Duration(milliseconds: 700));
    final onDark = _textColour(tester, 'Devotional Music')!;

    await tester.pumpWidget(
      _harness(const SplashScreen(brightness: Brightness.light)),
    );
    await tester.pump(const Duration(milliseconds: 700));
    final onLight = _textColour(tester, 'Devotional Music')!;

    // White text on white would be invisible, which is the whole risk of
    // switching the backdrop; the two colours must differ and each must be
    // legible on its own backdrop.
    expect(onDark, isNot(equals(onLight)));
    expect(
      onDark.computeLuminance(),
      greaterThan(0.5),
      reason: 'the tagline is light text on the black backdrop',
    );
    expect(
      onLight.computeLuminance(),
      lessThan(0.2),
      reason: 'the tagline is dark ink on the white backdrop',
    );
  });

  group('the Android starting window matches the splash', () {
    String read(String path) => File(path).readAsStringSync();

    /// The window background declared by NormalTheme - the window Flutter draws
    /// over, and the one visible between the launch screen and the first frame.
    String normalThemeBackground(String path) {
      final match = RegExp(
        r'name="NormalTheme"[\s\S]*?windowBackground">([^<]+)<',
      ).firstMatch(read(path));
      return match?.group(1) ?? '';
    }

    test('every theme keeps the LAUNCH ARTWORK behind Flutter, not a flat colour',
        () {
      // Measured on a device: the medallion is on screen at 1.4 s and Flutter's
      // first frame lands at 5.9 s, so this window is visible for about a second.
      // With a flat colour it showed nothing at all - a blank WHITE screen on the
      // light theme, which is exactly what the owner forbade. The launch drawable
      // carries the medallion through the whole gap in both themes.
      for (final path in [
        'android/app/src/main/res/values/styles.xml',
        'android/app/src/main/res/values-night/styles.xml',
        'android/app/src/main/res/values-v31/styles.xml',
        'android/app/src/main/res/values-night-v31/styles.xml',
      ]) {
        expect(
          normalThemeBackground(path),
          '@drawable/launch_background',
          reason: path,
        );
      }
    });

    test('the launch screen itself stays white in light mode and black in dark',
        () {
      // The drawable NormalTheme now points at is the same one LaunchTheme uses, so
      // its own colour split is what makes the two themes look right.
      expect(
        read('android/app/src/main/res/values-v31/styles.xml'),
        contains('<item name="android:windowSplashScreenBackground">#FFFFFFFF</item>'),
      );
      expect(
        read('android/app/src/main/res/values-night-v31/styles.xml'),
        contains('<item name="android:windowSplashScreenBackground">#FF000000</item>'),
      );
      // The disc the platform draws behind the icon must match the backdrop,
      // otherwise the light splash shows a hard black circle.
      expect(
        read('android/app/src/main/res/values-v31/styles.xml'),
        contains(
          '<item name="android:windowSplashScreenIconBackgroundColor">#FFFFFFFF</item>',
        ),
      );
      expect(
        read('android/app/src/main/res/values-night-v31/styles.xml'),
        contains(
          '<item name="android:windowSplashScreenIconBackgroundColor">#FF000000</item>',
        ),
      );
    });

    test('the launch drawables follow the same split', () {
      for (final light in [
        'android/app/src/main/res/drawable/launch_background.xml',
        'android/app/src/main/res/drawable-v21/launch_background.xml',
      ]) {
        expect(read(light), contains('@android:color/white'), reason: light);
        expect(read(light), isNot(contains('@android:color/black')), reason: light);
      }
      for (final night in [
        'android/app/src/main/res/drawable-night/launch_background.xml',
        'android/app/src/main/res/drawable-night-v21/launch_background.xml',
      ]) {
        expect(read(night), contains('@android:color/black'), reason: night);
        expect(read(night), isNot(contains('@android:color/white')), reason: night);
      }
    });

    test('the medallion art is transparent, so it reads on either backdrop', () {
      // A PNG whose colour type is 6 (RGBA) or 4 (grey+alpha) carries alpha; a
      // white-background bitmap would put a white square on the black splash.
      for (final dir in ['drawable-mdpi', 'drawable-xhdpi', 'drawable-xxhdpi']) {
        final file = File('android/app/src/main/res/$dir/splash.png');
        if (!file.existsSync()) continue;
        final bytes = file.readAsBytesSync();
        // IHDR colour type is byte 25 of the file (8-byte signature + length +
        // type + width/height + bit depth).
        final colourType = bytes[25];
        expect(
          colourType == 6 || colourType == 4,
          isTrue,
          reason: '$dir/splash.png has PNG colour type $colourType, i.e. no alpha '
              'channel - it would paint a solid rectangle instead of a medallion',
        );
      }
    });
  });
}

/// A minimal colour scheme for the harness: the splash does not read the theme
/// (it takes its colours from the brightness it is given), so this only has to
/// be valid.
class BhaktiTestScheme {
  static ColorScheme light() => const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFF7B1E1E),
        primaryForeground: Color(0xFFFFFFFF),
        secondary: Color(0xFFEFE3D0),
        secondaryForeground: Color(0xFF1B1A18),
        background: Color(0xFFFFFFFF),
        foreground: Color(0xFF1B1A18),
        card: Color(0xFFFFFFFF),
        cardForeground: Color(0xFF1B1A18),
        popover: Color(0xFFFFFFFF),
        popoverForeground: Color(0xFF1B1A18),
        muted: Color(0xFFF3F0EC),
        mutedForeground: Color(0xFF6B6560),
        accent: Color(0xFFF2C14E),
        accentForeground: Color(0xFF1B1A18),
        destructive: Color(0xFFB3261E),
        destructiveForeground: Color(0xFFFFFFFF),
        border: Color(0xFFE2DED8),
        input: Color(0xFFE2DED8),
        ring: Color(0xFF7B1E1E),
        chart1: Color(0xFF7B1E1E),
        chart2: Color(0xFFC9822A),
        chart3: Color(0xFFF2C14E),
        chart4: Color(0xFF6B6560),
        chart5: Color(0xFF1B1A18),
        sidebar: Color(0xFFFFFFFF),
        sidebarForeground: Color(0xFF1B1A18),
        sidebarPrimary: Color(0xFF7B1E1E),
        sidebarPrimaryForeground: Color(0xFFFFFFFF),
        sidebarAccent: Color(0xFFF2C14E),
        sidebarAccentForeground: Color(0xFF1B1A18),
        sidebarBorder: Color(0xFFE2DED8),
        sidebarRing: Color(0xFF7B1E1E),
      );
}
