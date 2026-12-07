import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/ringtone/mp3_frames.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';
import 'package:sangeet/services/ringtone/ringtone_service.dart';

/// One MPEG-1 Layer III frame: 128 kbps, 44 100 Hz, stereo, no CRC, no padding
/// -> `144 * 128000 / 44100` = 417 bytes, 1152 samples.
Uint8List _frame() {
  final bytes = Uint8List(417);
  bytes[0] = 0xFF;
  bytes[1] = 0xFB; // MPEG-1, Layer III, no CRC
  bytes[2] = 0x90; // 128 kbps, 44 100 Hz, no padding
  return bytes;
}

/// A synthetic MPEG stream of [frames] frames (31.3 s at 1200 frames).
Uint8List _mp3Stream(int frames) {
  final builder = BytesBuilder(copy: false);
  for (var i = 0; i < frames; i++) {
    builder.add(_frame());
  }
  return builder.takeBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.soulfulbhakti.app/ringtone');

  setUp(() {
    // The test runner is not Android, so default every test to the Android
    // path unless it explicitly opts out. Production behaviour is unchanged.
    RingtoneService.isSupportedOverride = () => true;
  });

  tearDown(() {
    RingtoneService.isSupportedOverride = () => false;
    RingtoneService.sourceLoaderOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  test('setFromStoragePath forwards the R2 url and the sound type', () async {
    MethodCall? captured;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      captured = call;
      return true;
    });

    final ok = await RingtoneService.instance.setFromStoragePath(
      'song-ringtone.mp3',
      RingtoneType.notification,
    );

    expect(ok, isTrue);
    expect(captured, isNotNull);
    expect(captured!.method, 'setRingtone');
    expect(captured!.arguments['url'], endsWith('/song-ringtone.mp3'));
    expect(captured!.arguments['type'], 'notification');
  });

  test('setFromStoragePath maps each RingtoneType to its wire name', () async {
    final seen = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setRingtone') {
        seen.add(call.arguments['type'] as String);
      }
      return true;
    });

    for (final t in RingtoneType.values) {
      await RingtoneService.instance.setFromStoragePath('clip.mp3', t);
    }
    expect(seen, ['ringtone', 'notification', 'alarm']);
  });

  test('setFromStoragePath refuses an empty path without calling native', () async {
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      called = true;
      return true;
    });

    final ok = await RingtoneService.instance.setFromStoragePath('', RingtoneType.ringtone);
    expect(ok, isFalse);
    expect(called, isFalse, reason: 'must not call native with an empty path');
  });

  test('setFromStoragePath refuses when the R2 CDN base is unconfigured', () async {
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      called = true;
      return true;
    });

    final ok = await RingtoneService.instance.setFromStoragePath(
      'song-ringtone.mp3',
      RingtoneType.ringtone,
    );

    // Only assert the no-call branch when the build really has no CDN base.
    if (!r2ConfiguredForTest) {
      expect(ok, isFalse);
      expect(called, isFalse, reason: 'must not call native without a URL');
    }
  });

  test('canWrite reflects the native result', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => true);
    expect(await RingtoneService.instance.canWrite(), isTrue);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => false);
    expect(await RingtoneService.instance.canWrite(), isFalse);
  });

  test('canWrite returns false when the channel throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });
    expect(await RingtoneService.instance.canWrite(), isFalse);
  });

  test('setFromStoragePath returns false when the channel throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });
    final ok = await RingtoneService.instance.setFromStoragePath(
      'song-ringtone.mp3',
      RingtoneType.alarm,
    );
    expect(ok, isFalse, reason: 'errors must never propagate to the player');
  });

  test('every method is a no-op on non-Android platforms', () async {
    RingtoneService.isSupportedOverride = () => false;
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      called = true;
      return true;
    });

    expect(await RingtoneService.instance.canWrite(), isFalse);
    expect(
      await RingtoneService.instance.setFromStoragePath(
        'clip.mp3',
        RingtoneType.ringtone,
      ),
      isFalse,
    );
    expect(
      await RingtoneService.instance.setDefaultFromStoragePath(
        'clip.mp3',
        RingtoneType.ringtone,
      ),
      RingtoneResult.unsupportedPlatform,
    );
    await RingtoneService.instance.requestWrite();
    expect(called, isFalse, reason: 'no native calls on unsupported platforms');
  });

  group('custom 25-30 second ringtone', () {
    late List<MethodCall> calls;
    const pathProviderChannel =
        MethodChannel('plugins.flutter.io/path_provider');

    setUp(() {
      calls = [];
      RingtoneService.isSupportedOverride = () => true;
      RingtoneService.sourceLoaderOverride = (path) async => _mp3Stream(2400);
      // The test runner has no plugins, so the temp directory it would ask the
      // platform for has to be answered here. Everything after this point is
      // the production code path: a real file is written and read back.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        if (call.method == 'getTemporaryDirectory') {
          return Directory.systemTemp.path;
        }
        return null;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'canWrite') return true;
        return true;
      });
    });

    test('cuts a compliant clip and hands Android a 25-30 s file', () async {
      Uint8List? handedOver;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'canWrite') return true;
        if (call.method == 'setRingtoneFile') {
          handedOver = File(
            call.arguments['path'] as String,
          ).readAsBytesSync();
        }
        return true;
      });

      final result = await RingtoneService.instance.setCustomFromStoragePath(
        'song-ringtone.mp3',
        startMs: 10000,
        durationMs: 27000,
      );

      expect(result, RingtoneResult.success);
      expect(handedOver, isNotNull, reason: 'native must receive the clip');
      final parsed = parseMp3(handedOver!);
      expect(parsed, isNotNull, reason: 'the clip must be real MPEG audio');
      expect(
        RingtoneRules.isCompliantDuration(parsed!.durationMs),
        isTrue,
        reason: 'Android must never be handed a ringtone outside 25-30 s '
            '(got ${parsed.durationMs} ms)',
      );
      expect(
        calls.where((c) => c.method == 'setRingtoneFile').length,
        1,
      );
    });

    test('forwards the sound type and never the source bytes', () async {
      MethodCall? applied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'canWrite') return true;
        if (call.method == 'setRingtoneFile') applied = call;
        return true;
      });

      await RingtoneService.instance.setCustomFromStoragePath(
        'song-ringtone.mp3',
        startMs: 0,
        durationMs: 25000,
        type: RingtoneType.alarm,
      );

      expect(applied, isNotNull);
      expect(applied!.arguments['type'], 'alarm');
      expect(applied!.arguments['path'], isA<String>());
      expect(
        applied!.arguments.containsKey('url'),
        isFalse,
        reason: 'a custom clip is local bytes, not a download URL',
      );
      // Android cannot measure a cut MP3 accurately, so the frame-exact length
      // travels with the file and is written to the media store row.
      final forwarded = applied!.arguments['durationMs'];
      expect(forwarded, isA<int>());
      expect(
        RingtoneRules.isCompliantDuration(forwarded as int),
        isTrue,
        reason: 'the duration handed to Android must itself be 25-30 s',
      );
    });

    test('refuses a source that cannot reach 25 seconds', () async {
      RingtoneService.sourceLoaderOverride = (path) async =>
          _mp3Stream(900); // 23.5 s

      final result = await RingtoneService.instance.setCustomFromStoragePath(
        'short-ringtone.mp3',
        startMs: 0,
        durationMs: 27000,
      );

      expect(result, RingtoneResult.sourceTooShort);
      expect(calls.where((c) => c.method == 'setRingtoneFile'), isEmpty);
    });

    test('refuses audio it cannot measure', () async {
      RingtoneService.sourceLoaderOverride = (path) async =>
          Uint8List.fromList(List.filled(4096, 0x41));

      final result = await RingtoneService.instance.setCustomFromStoragePath(
        'not-audio.mp3',
        startMs: 0,
        durationMs: 27000,
      );

      expect(result, RingtoneResult.unsupportedAudio);
      expect(calls.where((c) => c.method == 'setRingtoneFile'), isEmpty);
    });

    test('refuses when WRITE_SETTINGS has not been granted', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'canWrite') return false;
        return true;
      });

      final result = await RingtoneService.instance.setCustomFromStoragePath(
        'song-ringtone.mp3',
        startMs: 0,
        durationMs: 27000,
      );

      expect(result, RingtoneResult.noPermission);
      expect(calls.where((c) => c.method == 'setRingtoneFile'), isEmpty);
    });

    test('reports a native refusal instead of silently succeeding', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'canWrite') return true;
        return false;
      });

      final result = await RingtoneService.instance.setCustomFromStoragePath(
        'song-ringtone.mp3',
        startMs: 0,
        durationMs: 27000,
      );

      expect(result, RingtoneResult.nativeFailed);
    });

    test('never throws when the channel throws', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canWrite') return true;
        throw PlatformException(code: 'boom');
      });

      final result = await RingtoneService.instance.setCustomFromStoragePath(
        'song-ringtone.mp3',
        startMs: 0,
        durationMs: 27000,
      );

      expect(result, RingtoneResult.nativeFailed);
    });

    test('can be used again and again - there is no counter', () async {
      // The requirement is explicitly "no matter how many times", so repeated
      // use over the SAME track at the SAME window must keep succeeding.
      for (var attempt = 0; attempt < 5; attempt++) {
        final result = await RingtoneService.instance.setCustomFromStoragePath(
          'song-ringtone.mp3',
          startMs: 4000,
          durationMs: 26000,
        );
        expect(result, RingtoneResult.success, reason: 'attempt $attempt');
      }
      expect(calls.where((c) => c.method == 'setRingtoneFile').length, 5);
    });

    test('is a no-op on non-Android platforms', () async {
      RingtoneService.isSupportedOverride = () => false;
      final result = await RingtoneService.instance.setCustomFromStoragePath(
        'song-ringtone.mp3',
        startMs: 0,
        durationMs: 27000,
      );
      expect(result, RingtoneResult.unsupportedPlatform);
      expect(calls, isEmpty);
    });

    test('inspectSource measures the track ringtone', () async {
      final source = await RingtoneService.instance.inspectSource(
        'song-ringtone.mp3',
      );
      expect(source, isNotNull);
      expect(source!.durationMs, 2400 * 1152 * 1000 ~/ 44100);
      expect(source.canCreateCustom, isTrue);
    });

    test('inspectSource reports a too-short ringtone as unusable', () async {
      RingtoneService.sourceLoaderOverride = (path) async => _mp3Stream(900);
      final source = await RingtoneService.instance.inspectSource(
        'short-ringtone.mp3',
      );
      expect(source, isNotNull);
      expect(source!.canCreateCustom, isFalse);
    });

    test('inspectSource returns null when the file cannot be fetched', () async {
      RingtoneService.sourceLoaderOverride = (path) async => null;
      expect(
        await RingtoneService.instance.inspectSource('missing.mp3'),
        isNull,
      );
    });
  });
}
