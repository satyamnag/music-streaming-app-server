import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:sangeet/services/images/cover_renditions.dart';

class UniversalImage extends HookWidget {
  final String path;
  final double? height;
  final double? width;
  final double scale;
  final String? placeholder;
  final BoxFit? fit;

  /// Rendition size for cover art, in pixels.
  ///
  /// When set, a cover from the Supabase `thumbnails` bucket or the R2 CDN is
  /// fetched from its generated rendition instead of the 1024 original, and the
  /// image is decoded at that size at most. When null (the default) the widget
  /// behaves exactly as before and the original URL is used untouched.
  ///
  /// If the rendition is missing, the original URL is rendered instead, so a
  /// cover can never end up blank because of this.
  final int? coverPixels;
  const UniversalImage({
    required this.path,
    this.height,
    this.width,
    this.placeholder,
    this.fit,
    this.scale = 1,
    this.coverPixels,
    super.key,
  });

  static ImageProvider imageProvider(
    String path, {
    final double? height,
    final double? width,
    final double scale = 1,
    final int? coverPixels,
  }) {
    if (path.startsWith("http")) {
      final url = coverPixels == null
          ? path
          : CoverRendition.urlFor(path, pixels: coverPixels);
      return CachedNetworkImageProvider(
        url,
        maxHeight: (height ?? coverPixels?.toDouble())?.toInt(),
        maxWidth: (width ?? coverPixels?.toDouble())?.toInt(),
        cacheKey: url,
        scale: scale,
      );
    } else if (path.startsWith("assets/")) {
      return AssetImage(path);
    } else if (Uri.tryParse(path) != null) {
      return FileImage(File(path), scale: scale);
    }
    return MemoryImage(base64Decode(path), scale: scale);
  }

  @override
  Widget build(BuildContext context) {
    // DECODE BOUNDS, IN PHYSICAL PIXELS — the one place every cover on every
    // screen is decoded, so the rule here decides the app's memory and scroll cost.
    // Two problems were live:
    //
    //  1. `maxWidth/maxHeight` were set only when `coverPixels` was passed, and no
    //     call site passes it — so a cover decoded at source resolution (a
    //     1024x1024 cover = 4 MB of RGBA) even when painted at 110dp.
    //  2. When a logical size WAS given it was used raw, i.e. 110 *pixels* on a
    //     2-3x screen: too few, which softens the artwork.
    //
    // Both are fixed by converting the widget's logical box to DEVICE pixels —
    // `MediaQuery.devicePixelRatioOf` is the documented way to size a bitmap for
    // the display — and passing that as the decode bound. A cover drawn at 110dp on
    // a 2x phone now decodes at 220px instead of 1024px: roughly 1/21st of the
    // memory for that image, and a far cheaper texture upload on every scroll.
    //
    // `coverPixels` still wins when a caller asks for a specific rendition, and a
    // widget with neither a size nor a rendition keeps decoding at source size
    // (unchanged) because there is nothing to compute from.
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    int? decodeBound(double? logical, int? explicit) {
      if (explicit != null) return explicit;
      if (logical == null || logical <= 0 || !logical.isFinite) return null;
      return (logical * dpr).ceil();
    }

    final int? maxDecodeWidth = decodeBound(width, coverPixels);
    final int? maxDecodeHeight = decodeBound(height, coverPixels);

    if (path.startsWith("http")) {
      final url = coverPixels == null
          ? path
          : CoverRendition.urlFor(path, pixels: coverPixels!);
      return FadeInImage(
        image: CachedNetworkImageProvider(
          // Percent-encode spaces: 79 of 105 stored cover URLs contain them
          // (...Margasira Maasa Manchi Rojulu Track Cover.webp), and a raw space is
          // not a legal URI character. Cache key stays the raw url below.
          url.replaceAll(' ', '%20'),
          maxHeight: maxDecodeHeight,
          maxWidth: maxDecodeWidth,
          cacheKey: url,
          scale: scale,
        ),
        height: height,
        width: width,
        placeholder: AssetImage(placeholder ?? kArtworkPlaceholder),
        imageErrorBuilder: (context, error, stackTrace) {
          // The rendition is missing or failed: fall back to the untouched
          // original before giving up, so a cover is never blank because of the
          // rendition switch.
          if (url != path) {
            return UniversalImage(
              path: path,
              width: width,
              height: height,
              scale: scale,
              fit: fit,
              placeholder: placeholder,
            );
          }
          return Image.asset(
            placeholder ?? kArtworkPlaceholder,
            width: width,
            height: height,
            cacheHeight: height?.toInt(),
            cacheWidth: width?.toInt(),
            scale: scale,
          );
        },
        fit: fit,
      );
    } else if (Uri.tryParse(path) != null && !path.startsWith("assets")) {
      return Image.file(
        File(path),
        width: width,
        height: height,
        cacheHeight: height?.toInt(),
        cacheWidth: width?.toInt(),
        scale: scale,
        fit: fit,
        errorBuilder: (context, error, stackTrace) {
          return Image.asset(
            placeholder ?? kArtworkPlaceholder,
            width: width,
            height: height,
            cacheHeight: height?.toInt(),
            cacheWidth: width?.toInt(),
            scale: scale,
          );
        },
      );
    } else if (path.startsWith("assets")) {
      return Image.asset(
        path,
        width: width,
        height: height,
        cacheHeight: height?.toInt(),
        cacheWidth: width?.toInt(),
        scale: scale,
        fit: fit,
        errorBuilder: (context, error, stackTrace) {
          return Image.asset(
            placeholder ?? kArtworkPlaceholder,
            width: width,
            height: height,
            cacheHeight: height?.toInt(),
            cacheWidth: width?.toInt(),
            scale: scale,
          );
        },
      );
    }

    return Image.memory(
      base64Decode(path),
      width: width,
      height: height,
      cacheHeight: height?.toInt(),
      cacheWidth: width?.toInt(),
      scale: scale,
      fit: fit,
      errorBuilder: (context, error, stackTrace) {
        return Image.asset(
          placeholder ?? kArtworkPlaceholder,
          width: width,
          height: height,
          cacheHeight: height?.toInt(),
          cacheWidth: width?.toInt(),
          scale: scale,
        );
      },
    );
  }
}

/// The artwork shown while an image is still loading, or when it has none.
///
/// Owner instruction (2026-12-12): the grey headset placeholder is replaced by the brand
/// mark ON ITS OWN - the SB monogram with the flame, with NO text - so a cover that has
/// not loaded yet still reads as Soulful Bhakti instead of a generic music glyph.
///
/// The asset is PRE-COMPOSED (cream surface, mark tinted brand maroon at ~42%, held to
/// the central 36% of a square canvas) rather than the raw white watermark, for two
/// reasons the raw file cannot satisfy: it is white on transparent, so it would be
/// invisible on a light placeholder, and the placeholder is drawn with the COVER's fit,
/// so a mark near the edge would be cropped away on a wide banner. Central 36% survives
/// any crop up to about 3:1, which covers every cover and banner in the app.
///
/// A literal path rather than a generated `Assets.images.*` getter on purpose: the
/// generated accessors only know the files that existed when codegen last ran, and this
/// asset does not need a full codegen run to ship - `assets/images/` is declared as a
/// folder in `pubspec.yaml`, so the file is bundled either way.
const String kArtworkPlaceholder = 'assets/images/cover_watermark.png';
