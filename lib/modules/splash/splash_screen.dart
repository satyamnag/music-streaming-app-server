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
class SplashScreen extends HookWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    // The splash is BLACK, deliberately, on every theme.
    //
    // The Android starting window (values*/styles.xml, @drawable/launch_background)
    // is black with the medallion, and Flutter takes over from it. While the
    // engine and plugins initialise, the activity's NormalTheme window is what the
    // listener sees: it used to be ?android:colorBackground - WHITE on a light
    // device - and on a cold start that filled the screen with a blank white
    // rectangle for seconds (measured on a real device: ~4.3 s). Painting the
    // splash black too makes the whole cold start one continuous brand backdrop,
    // so there is no white flash and no "blank screen" at any moment.
    const backdrop = Color(0xFF000000);
    const onBackdrop = Color(0xFFFFFFFF);
    const mutedOnBackdrop = Color(0xB3FFFFFF);
    const gold = BrandWordmark.goldLight;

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
                width: 172,
                height: 172,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Soft ambient glow behind the logo so the spinner arc is
                    // always comfortably visible against the black backdrop.
                    Container(
                      width: 160,
                      height: 160,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: gold.withValues(alpha: 0.08),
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
                    const Positioned.fill(
                      child: Padding(
                        padding: EdgeInsets.all(18),
                        child: SizedBox.expand(
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: gold,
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
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24),
                child: BrandWordmark(
                  fontSize: 30,
                  color: onBackdrop,
                  suffix: 'Songs',
                ),
              ),
              const Gap(6),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24),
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
