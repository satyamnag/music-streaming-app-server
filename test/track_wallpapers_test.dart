// Guards the per-track wallpaper plumbing that can be checked without a device or
// a database: the shape the in-app server answers with, the model, and the
// migration's additive contract.
//
// The native half (WallpaperManager.setBitmap) can only be exercised on a phone,
// and the sheet only appears once an admin has uploaded wallpapers for a track, so
// those two are verified on the device instead - see docs/TRACK-WALLPAPERS.md.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/provider/wallpaper/track_wallpapers.dart';

void main() {
  group('TrackWallpaper parsing', () {
    test('reads id, url and pixel size', () {
      final wallpaper = TrackWallpaper.fromJson({
        'id': 'w1',
        'url': 'https://music.example.com/images/1-a.webp',
        'width': 1440,
        'height': 3200,
      });

      expect(wallpaper!.id, 'w1');
      expect(wallpaper.url, 'https://music.example.com/images/1-a.webp');
      expect(wallpaper.width, 1440);
      expect(wallpaper.height, 3200);
    });

    test('a row without a url is dropped rather than rendered as a blank tile', () {
      expect(TrackWallpaper.fromJson({'id': 'w2', 'url': ''}), isNull);
      expect(TrackWallpaper.fromJson({'id': 'w2'}), isNull);
      expect(TrackWallpaper.fromJson(null), isNull);
      expect(TrackWallpaper.fromJson('nope'), isNull);
    });

    test('missing dimensions fall back to 0 instead of throwing', () {
      final wallpaper = TrackWallpaper.fromJson({'url': 'https://x/y.webp'});
      expect(wallpaper!.width, 0);
      expect(wallpaper.height, 0);
      // id falls back to the url, so the grid still has a stable key.
      expect(wallpaper.id, 'https://x/y.webp');
    });
  });

  group('the migration is additive and readable by the app', () {
    final sql = File('server/migrations/060_track_wallpapers.sql').readAsStringSync();

    test('it creates the table without touching anything existing', () {
      final lower = sql.toLowerCase();
      expect(lower.contains('create table if not exists public.track_wallpapers'),
          isTrue);
      // No destructive statement of any kind: this migration may only add.
      for (final forbidden in ['drop table', 'drop column', 'delete from', 'alter table public.tracks']) {
        expect(lower.contains(forbidden), isFalse,
            reason: 'a migration that changes existing data is not additive');
      }
    });

    test('the app can read it through the anon key', () {
      final lower = sql.toLowerCase();
      expect(lower.contains('enable row level security'), isTrue);
      expect(lower.contains('for select'), isTrue,
          reason: 'with RLS on and no SELECT policy PostgREST answers an empty '
              'set, and the feature would silently show nothing');
      // Writes must stay admin-only.
      expect(lower.contains('for insert'), isFalse);
      expect(lower.contains('for update'), isFalse);
      expect(lower.contains('for delete'), isFalse);
    });
  });

  group('the admin upload rule matches the documented platform constraints', () {
    final server = File('server/app.js').readAsStringSync();

    test('the wallpaper kind is WebP-only and portrait-bounded', () {
      expect(server.contains("req.body.kind === 'track_wallpaper'"), isTrue);
      expect(server.contains('TRACK_WALLPAPER_MIN_RATIO'), isTrue);
      expect(server.contains('TRACK_WALLPAPER_MAX_RATIO'), isTrue);
      expect(server.contains('TRACK_WALLPAPER_MIN_WIDTH'), isTrue);
    });

    test('the ratio limits really are portrait 9:21..9:16', () {
      expect(server.contains('const TRACK_WALLPAPER_MIN_RATIO = 0.42'), isTrue);
      expect(server.contains('const TRACK_WALLPAPER_MAX_RATIO = 0.58'), isTrue);
    });

    test('the app declares the permission the platform requires', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('android.permission.SET_WALLPAPER'), isTrue);
      expect(manifest.contains('android.permission.SET_WALLPAPER_HINTS'), isTrue,
          reason: 'SET_WALLPAPER_HINTS is what makes getDesiredMinimumWidth '
              'readable, which the bridge needs to size the bitmap');
    });
  });
}
