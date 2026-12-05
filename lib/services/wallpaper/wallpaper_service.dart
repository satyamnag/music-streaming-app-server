import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:sangeet/utils/platform.dart';

/// Which wallpaper(s) to replace.
///
/// Android keeps the home and lock-screen wallpapers separately
/// (`WallpaperManager.FLAG_SYSTEM` / `FLAG_LOCK`, API 24+), so the sheet offers
/// all three sensible outcomes.
enum WallpaperTarget { home, lock, both }

/// Dart side of the native wallpaper bridge.
///
/// Wallpapers are an Android-only concept: iOS has no public API to set one, and
/// desktop platforms have no equivalent, so every call returns false there.
///
/// Unlike the ringtone bridge there is NO permission prompt: `SET_WALLPAPER` is a
/// normal, install-time permission (see AndroidManifest.xml and
/// `WallpaperBridge.kt` for the platform-source quotes), so the only failure modes
/// are "the download failed" and "the OEM refused the call" - both reported as
/// `false`, never as an exception.
class WallpaperService {
  WallpaperService._();
  static final WallpaperService instance = WallpaperService._();

  static const _channel = MethodChannel('com.soulfulbhakti.app/wallpaper');

  /// Overridable so tests can exercise the bridge on a host, where the platform
  /// check would otherwise make every method a no-op.
  ///
  /// ignore: avoid_setters_without_getters
  @visibleForTesting
  static bool Function() isSupportedOverride = () => kIsAndroid;

  bool get isSupported => isSupportedOverride();

  /// The size the platform asks for, or null when it cannot be read.
  ///
  /// This is `getDesiredMinimumWidth/Height()` on the native side - the documented
  /// way to size a wallpaper, which is why the UI can tell the listener what the
  /// image will be scaled to.
  Future<({int width, int height})?> desiredSize() async {
    if (!isSupported) return null;
    try {
      final raw =
          await _channel.invokeMapMethod<String, Object?>('desiredSize');
      if (raw == null) return null;
      final width = (raw['width'] as num?)?.toInt() ?? 0;
      final height = (raw['height'] as num?)?.toInt() ?? 0;
      if (width <= 0 || height <= 0) return null;
      return (width: width, height: height);
    } catch (_) {
      return null;
    }
  }

  /// Sets [url] (a full CDN URL) as the wallpaper. Returns false on any failure.
  Future<bool> setFromUrl(String url, WallpaperTarget target) async {
    if (!isSupported) return false;
    if (url.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('setWallpaper', {
            'url': url,
            'which': target.name,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
