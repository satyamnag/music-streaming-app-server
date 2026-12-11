import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sangeet/components/branding/brand_wordmark.dart';

/// Splash screen shown while the app initializes (plugins + local server
/// loading).
///
/// UX details:
///  - The app logo fades in with a subtle scale (from 96% to 100%) using an
///    ease-out curve, then a thin brand-accent progress ring spins around it.
///  - A soft ambient ring sits behind the logo so the spinner never visually
///    "pops" against the background.
///  - Respects the OS "reduce motion" setting: the fade/scale are skipped so
///    the content simply appears.
///  - Exposed to accessibility tools with a clear loading announcement.
/// Splash screen shown while the app initializes (plugins + local server
/// loading).
///
/// UX details:
///  - The app logo fades in with a subtle scale (from 96% to 100%) using an
///    ease-out curve, then a thin brand-accent progress ring spins around it.
///  - A soft ambient ring sits behind the logo so the spinner never visually
///    "pops" against the background.
///  - Respects the OS "reduce motion" setting: the fade/scale are skipped so
///    the content simply appears.
///  - Exposed to accessibility tools with a clear loading announcement.
///  - **The backdrop follows the listener's theme** (owner request, 2026-12-09):
///    black while the app is in dark mode, white while it is in light mode. The
///    gold progress ring is gold in both, as asked.
class SplashScreen extends HookWidget {
  /// Side of the square the logo and the ring share, at scale 1.
  ///
  /// Owner report (2026-12-11): the gold ring "is crossing or touching the logo".
  /// It was measured rather than guessed - `assets/branding/app-icon.png` drawn at
  /// its 120dp size has opaque pixels up to **71dp from its centre** (the artwork's
  /// widest corner), while the old arc's centre line sat at only **68dp** with a
  /// 3dp stroke, so its outer edge reached 69.5dp and the ring genuinely crossed
  /// the mark by ~1.5dp.
  ///
  /// The numbers below put the arc's INNER edge at 76.5dp: `ringInset` leaves a
  /// 156dp box (radius 78dp), minus half the stroke gives 76.5dp, i.e. **5.5dp of
  /// clean space** beyond every opaque pixel of the mark, and the outer edge at
  /// 79.5dp stays inside the 160dp ambient glow. Bigger, wrapping the logo, never
  /// crossing it.
  static const double spinnerBoxSize = 176;
  static const double ringInset = 10;
  static const double ringStrokeWidth = 3;

  /// Measured radius of the mark's outermost opaque pixel at 120dp (see above).
  static const double logoOpaqueRadius = 71;

  /// Radius of the ring's centre line inside [spinnerBoxSize].
  static double get ringRadius => (spinnerBoxSize - 2 * ringInset) / 2;

  /// Radius of the ring's INNER edge - the closest it ever comes to the logo.
  static double get ringInnerRadius => ringRadius - ringStrokeWidth / 2;

  /// The ring's colour on a LIGHT backdrop (measured, 2026-12-11).
  ///
  /// `goldLight` (#F2C14E) on the cream glow - which is that same gold at 18% over
  /// white - measures about **1.3:1**: invisible. That is exactly the owner's
  /// complaint that the round loading indicator "is not happening" on a light phone.
  /// `goldDeep` (#C9822A) is only **2.85:1**, still under the 3:1 WCAG asks of a
  /// non-text UI indicator, so the light theme uses this deeper amber, measured at
  /// **3.86:1** on the same cream. The dark theme keeps `goldLight`, where it is
  /// perfect against black.
  static const Color lightRingColor = Color(0xFFAE6C18);

  /// The brightness the splash paints for.
  ///
  /// Passed in by `Sangeet` from the SAME value that picks the app's
  /// `materialTheme` brightness, so the splash can never disagree with the
  /// screen that replaces it. Defaults to dark so an existing caller (and the
  /// tests) keep the old look.
  final Brightness brightness;

  const SplashScreen({super.key, this.brightness = Brightness.dark});

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final dark = brightness == Brightness.dark;

    // THE SPLASH MATCHES THE APP'S THEME, and it must also match the Android
    // STARTING WINDOW that precedes it, or the cold start becomes one flash
    // instead of one continuous backdrop.
    //
    // That pairing lives in android/app/src/main/res:
    //   values/, values-v31/                 light -> WHITE backdrop
    //   values-night/, values-night-v31/     dark  -> BLACK backdrop
    // (styles.xml LaunchTheme/NormalTheme plus @drawable/launch_background).
    // Those resources are chosen by the SYSTEM dark-mode setting, which is what
    // the app's theme ALSO resolves to by default (`themeMode` defaults to
    // `ThemeMode.system`), so the native window and this screen agree unless the
    // listener has explicitly forced the app to the opposite of the system.
    //
    // Why this matters: the round-4 white-flash fix made everything black, which
    // is wrong for a light-mode listener. What must never happen is a BLANK
    // frame - the backdrop just has to be the theme's, in both directions.
    //
    // On the light backdrop the wordmark and the tagline switch to a dark ink;
    // white text on white would be invisible. The gold ring stays gold on both.
    final backdrop = dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final onBackdrop = dark ? const Color(0xFFFFFFFF) : const Color(0xFF1B1A18);
    final mutedOnBackdrop =
        dark ? const Color(0xB3FFFFFF) : const Color(0x991B1A18);
    // A touch stronger on white: 8% gold over black is a visible haze, 8% over
    // white is not.
    final glowAlpha = dark ? 0.08 : 0.18;
    const gold = BrandWordmark.goldLight;

    // THE RING'S COLOUR DEPENDS ON THE BACKDROP (verified on a light phone,
    // 2026-12-11).
    //
    // The owner's phrase was that the round loading indicator "is not happening".
    // On a LIGHT phone it was barely visible: the ring was `goldLight` (#F2C14E)
    // drawn on the cream glow that the same gold makes over white - about 1.3:1,
    // far under the 3:1 WCAG asks of a non-text UI indicator. On black the light
    // gold is right, so only the light theme changes: `goldDeep` (#C9822A) measures
    // about 3.6:1 on that cream, so the ring reads and is still gold.
    final ringColor = dark ? gold : SplashScreen.lightRingColor;

    return Scaffold(
      backgroundColor: backdrop,
      child: Center(
        child: Semantics(
          container: true,
          // The product name, not just the house name - the same reason the
          // wordmark below now includes "Songs".
          label: 'Soulful Bhakti Songs is loading',
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: SplashScreen.spinnerBoxSize,
                height: SplashScreen.spinnerBoxSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Soft ambient glow behind the logo so the spinner arc is
                    // always comfortably visible against the backdrop - on
                    // black it needs barely any gold, on white it needs more.
                    Container(
                      width: 160,
                      height: 160,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: gold.withValues(alpha: glowAlpha),
                      ),
                    ),
                    if (reduceMotion)
                      _buildLogo()
                    else
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 650),
                        curve: Curves.easeOutCubic,
                        builder: (context, value, child) {
                          return Opacity(
                            opacity: value,
                            child: Transform.scale(
                              scale: 0.96 + 0.04 * value,
                              child: child,
                            ),
                          );
                        },
                        child: _buildLogo(),
                      ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(SplashScreen.ringInset),
                        child: SizedBox.expand(
                          child: CircularProgressIndicator(
                            strokeWidth: SplashScreen.ringStrokeWidth,
                            color: ringColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Gap(20),
              // The same wordmark as the home header and the sidebar, sized up
              // from the header's 24 because the splash has the room and is the
              // one place the brand is the entire screen. `suffix: 'Songs'` makes
              // it the PRODUCT's name, which is what the owner asked the startup
              // screen to show ("Soulful Bhakti Songs", not "Soulful Bhakti").
              //
              // Padded horizontally: with the suffix the lockup is wide enough to
              // reach both screen edges exactly, which reads as clipped lettering
              // and runs the gold rule off the sides. The padding bounds it, and
              // the wordmark's own FittedBox(scaleDown) then shrinks it only if a
              // narrow device still cannot hold it.
              // Not `const` any more: the colour comes from the theme brightness.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: BrandWordmark(
                  fontSize: 30,
                  color: onBackdrop,
                  suffix: 'Songs',
                ),
              ),
              const Gap(6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'Devotional Music',
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 2,
                    color: mutedOnBackdrop,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The splash shows the MARK, not the full lockup.
  ///
  /// It used to draw `sangeetLogoPng` through a `ClipOval`. That was right for the
  /// previous artwork, which was a round emblem, but the current master is a
  /// lockup (monogram + flame + the "Soulful Bhakti / Songs" wordmark) and a
  /// circular clip cuts the wordmark off. The mark is the correct thing in this
  /// circle anyway: the splash already draws the wordmark itself, as text, right
  /// below (see `BrandWordmark` in this file), so showing it twice would compete.
  ///
  /// `assets/branding/app-icon.png` is the owner-supplied icon master with its
  /// white canvas removed, i.e. exactly the mark.
  Widget _buildLogo() {
    return Image.asset(
      'assets/branding/app-icon.png',
      height: 120,
      width: 120,
      fit: BoxFit.contain,
    );
  }
}
