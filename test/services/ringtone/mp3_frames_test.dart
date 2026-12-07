import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sangeet/services/ringtone/mp3_frames.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';

// Frame sizes below are the ones the MPEG audio frame header defines, worked
// out by hand from the bitrate/sampling-rate tables so this test does not share
// arithmetic with the implementation it is checking:
//
//   Layer III, MPEG-1, 128 kbps, 44 100 Hz -> 144 * 128000 / 44100 = 417 bytes
//   Layer III, MPEG-2,  64 kbps, 22 050 Hz ->  72 *  64000 / 22050 = 208 bytes
//   Layer II,  MPEG-1, 128 kbps, 44 100 Hz -> 144 * 128000 / 44100 = 417 bytes
//   Layer I,   MPEG-1,  96 kbps, 44 100 Hz -> (12 * 96000 / 44100) * 4 = 104 bytes
const int layer3V1FrameLength = 417;
const int layer3V2FrameLength = 208;
const int layer2V1FrameLength = 417;
const int layer1V1FrameLength = 104;

Uint8List frame({
  required int length,
  int versionBits = 3, // 3 = MPEG-1, 2 = MPEG-2, 0 = MPEG-2.5
  int layerBits = 1, // 1 = Layer III, 2 = Layer II, 3 = Layer I
  int bitrateIndex = 9, // 9 = 128 kbps (MPEG-1 Layer III)
  int rateIndex = 0, // 0 = 44 100 Hz (MPEG-1)
  int padding = 0,
  int channelMode = 0, // 0 = stereo, 3 = mono
  bool crc = false,
  String? tag, // "Xing" / "Info" / "VBRI" written at the metadata offset
}) {
  final bytes = Uint8List(length);
  bytes[0] = 0xFF;
  bytes[1] = 0xE0 | (versionBits << 3) | (layerBits << 1) | (crc ? 0 : 1);
  bytes[2] = (bitrateIndex << 4) | (rateIndex << 2) | (padding << 1);
  bytes[3] = channelMode << 6;
  if (tag != null) {
    // "Xing"/"Info" start the main data: header + CRC + side info. VBRI is
    // always 32 bytes after the header.
    final isMono = channelMode == 3;
    final sideInfo = versionBits == 3
        ? (isMono ? 17 : 32)
        : (isMono ? 9 : 17);
    final at = tag == 'VBRI' ? 4 + 32 : 4 + (crc ? 2 : 0) + sideInfo;
    for (var i = 0; i < tag.length && at + i < bytes.length; i++) {
      bytes[at + i] = tag.codeUnitAt(i);
    }
  }
  return bytes;
}

Uint8List stream(
  int frameCount, {
  int length = layer3V1FrameLength,
  int versionBits = 3,
  int layerBits = 1,
  int bitrateIndex = 9,
  int rateIndex = 0,
}) {
  final builder = BytesBuilder(copy: false);
  for (var i = 0; i < frameCount; i++) {
    builder.add(
      frame(
        length: length,
        versionBits: versionBits,
        layerBits: layerBits,
        bitrateIndex: bitrateIndex,
        rateIndex: rateIndex,
      ),
    );
  }
  return builder.takeBytes();
}

/// A syncsafe ID3v2 tag (10-byte header + [bodyLength] payload).
Uint8List id3v2({int bodyLength = 100, int majorVersion = 3, int flags = 0}) {
  // ID3v2.4 may append a 10-byte footer when flag 0x10 is set, and that footer
  // is part of the tag's on-disk size.
  final hasFooter = majorVersion >= 4 && (flags & 0x10) != 0;
  final bytes = Uint8List(10 + bodyLength + (hasFooter ? 10 : 0));
  bytes[0] = 0x49; // I
  bytes[1] = 0x44; // D
  bytes[2] = 0x33; // 3
  bytes[3] = majorVersion;
  bytes[4] = 0;
  bytes[5] = flags;
  bytes[6] = (bodyLength >> 21) & 0x7F;
  bytes[7] = (bodyLength >> 14) & 0x7F;
  bytes[8] = (bodyLength >> 7) & 0x7F;
  bytes[9] = bodyLength & 0x7F;
  return bytes;
}

Uint8List concat(List<List<int>> parts) {
  final builder = BytesBuilder(copy: false);
  for (final part in parts) {
    builder.add(part);
  }
  return builder.takeBytes();
}

void main() {
  group('parseMp3', () {
    test('reads every MPEG-1 Layer III frame and its exact duration', () {
      final parsed = parseMp3(stream(1200))!;
      expect(parsed.frameCount, 1200);
      expect(parsed.sampleRate, 44100);
      expect(parsed.samplesPerFrame, 1152);
      // 1200 * 1152 / 44100 s = 31.346... s
      expect(parsed.durationMs, 31346);
      expect(parsed.frames.first.offset, 0);
      expect(parsed.frames.first.length, layer3V1FrameLength);
      expect(parsed.frames.first.end, layer3V1FrameLength);
    });

    test('reads MPEG-2 Layer III (576 samples per frame, 72*kbps/rate)', () {
      final parsed = parseMp3(
        stream(
          1200,
          length: layer3V2FrameLength,
          versionBits: 2,
          bitrateIndex: 8, // 64 kbps for MPEG-2 Layer III
          rateIndex: 0, // 22 050 Hz for MPEG-2
        ),
      )!;
      expect(parsed.frameCount, 1200);
      expect(parsed.sampleRate, 22050);
      expect(parsed.samplesPerFrame, 576);
      expect(parsed.durationMs, 31346);
    });

    test('reads Layer II and Layer I frames with their own geometry', () {
      final layer2 = parseMp3(
        // MPEG-1 Layer II, bitrate index 8 = 128 kbps: 144*128000/44100 = 417.
        stream(1200, length: layer2V1FrameLength, layerBits: 2, bitrateIndex: 8),
      )!;
      expect(layer2.samplesPerFrame, 1152);
      expect(layer2.frameCount, 1200);

      final layer1 = parseMp3(
        stream(
          1200,
          length: layer1V1FrameLength,
          layerBits: 3,
          bitrateIndex: 3, // 96 kbps for MPEG-1 Layer I
        ),
      )!;
      expect(layer1.samplesPerFrame, 384);
      expect(layer1.frameCount, 1200);
      // 1200 * 384 / 44100 s = 10.448... s
      expect(layer1.durationMs, 10448);
    });

    test('skips a leading ID3v2 tag and starts at the first audio frame', () {
      final tag = id3v2(bodyLength: 100);
      final parsed = parseMp3(concat([tag, stream(1200)]))!;
      expect(parsed.frameCount, 1200);
      expect(parsed.frames.first.offset, tag.length);
    });

    test('skips an ID3v2.4 tag that carries a footer', () {
      final tag = id3v2(bodyLength: 50, majorVersion: 4, flags: 0x10);
      final parsed = parseMp3(concat([tag, stream(600)]))!;
      // 10 header + 50 body + 10 footer
      expect(parsed.frames.first.offset, 70);
      expect(parsed.frameCount, 600);
    });

    test('skips junk in front of the first frame', () {
      final parsed = parseMp3(concat([Uint8List(20), stream(600)]))!;
      expect(parsed.frames.first.offset, 20);
      expect(parsed.frameCount, 600);
    });

    test('stops at trailing data instead of counting it as audio', () {
      // Stationary 128-byte ID3v1 tag, which must not extend the audio.
      final trailer = Uint8List(128)..[0] = 0x54; // 'T'
      final parsed = parseMp3(concat([stream(600), trailer]))!;
      expect(parsed.frameCount, 600);
      expect(parsed.durationMs, 600 * 1152 * 1000 ~/ 44100);
    });

    test('rejects data that is not MPEG audio', () {
      expect(parseMp3(Uint8List(8192)), isNull);
      expect(parseMp3(Uint8List.fromList(List.filled(64, 0x41))), isNull);
    });

    test('requires a chain of frames, so a stray sync byte is not audio', () {
      // One valid frame followed by nothing: not enough evidence.
      expect(parseMp3(stream(1)), isNull);
      expect(parseMp3(stream(2)), isNull);
      expect(parseMp3(stream(3)), isNotNull);
    });

    test('rejects free-format and reserved bitrate indices', () {
      expect(parseMp3(stream(600, bitrateIndex: 0)), isNull);
      expect(parseMp3(stream(600, bitrateIndex: 15)), isNull);
    });

    test('rejects a reserved sampling rate', () {
      expect(parseMp3(stream(600, rateIndex: 3)), isNull);
    });
  });

  group('buildFrameRun', () {
    test('copies exactly the requested frames, byte for byte', () {
      final source = stream(1200);
      final parsed = parseMp3(source)!;
      final run = buildFrameRun(source, parsed, startFrame: 10, frameCount: 20)!;
      expect(run.length, 20 * layer3V1FrameLength);
      expect(
        run.sublist(0, layer3V1FrameLength),
        source.sublist(
          parsed.frames[10].offset,
          parsed.frames[10].end,
        ),
      );
      final reparsed = parseMp3(run)!;
      expect(reparsed.frameCount, 20);
    });

    test('refuses ranges outside the stream', () {
      final source = stream(600);
      final parsed = parseMp3(source)!;
      expect(
        buildFrameRun(source, parsed, startFrame: -1, frameCount: 10),
        isNull,
      );
      expect(
        buildFrameRun(source, parsed, startFrame: 0, frameCount: 0),
        isNull,
      );
      expect(
        buildFrameRun(source, parsed, startFrame: 590, frameCount: 20),
        isNull,
      );
    });
  });

  group('planRingtoneClip enforces 25-30 seconds strictly', () {
    Mp3Stream sourceOf(int frames) => parseMp3(stream(frames))!;

    test('every requested length lands inside the rule', () {
      final source = sourceOf(2400);
      for (final requested in [1, 10000, 20000, 24999, 25000, 27000, 30000, 30001, 45000, 900000]) {
        final plan = planRingtoneClip(
          stream: source,
          startMs: 0,
          durationMs: requested,
        );
        expect(plan, isNotNull, reason: 'requested $requested ms');
        expect(
          RingtoneRules.isCompliantDuration(plan!.durationMs),
          isTrue,
          reason: 'requested $requested ms produced ${plan.durationMs} ms',
        );
      }
    });

    test('every start position keeps the same compliant duration', () {
      final source = sourceOf(2400);
      for (var start = 0; start <= source.durationMs; start += 500) {
        final plan = planRingtoneClip(
          stream: source,
          startMs: start,
          durationMs: 27000,
        )!;
        expect(RingtoneRules.isCompliantDuration(plan.durationMs), isTrue);
        expect(plan.startFrame + plan.frameCount, lessThanOrEqualTo(2400));
      }
    });

    test('keeps the bit-reservoir pre-roll in front of the chosen start', () {
      final source = sourceOf(2400);
      final plan = planRingtoneClip(
        stream: source,
        startMs: 10000,
        durationMs: 27000,
      )!;
      expect(plan.startFrame, greaterThan(0));
      expect(plan.sourceStartMs, lessThan(10000));
      // ... and the pre-roll is part of the budget, not extra audio.
      expect(RingtoneRules.isCompliantDuration(plan.durationMs), isTrue);
    });

    test('a source shorter than 25 s can never produce a plan', () {
      // 900 frames = 23.5 s, clearly below the minimum.
      expect(planRingtoneClip(stream: sourceOf(900), startMs: 0, durationMs: 27000), isNull);
      // 958 frames = 25.025 s is the first frame count that reaches 25 s.
      expect(planRingtoneClip(stream: sourceOf(958), startMs: 0, durationMs: 27000), isNotNull);
    });

    test('a source that is exactly the minimum uses the whole file', () {
      final plan = planRingtoneClip(
        stream: sourceOf(958),
        startMs: 0,
        durationMs: 27000,
      )!;
      expect(plan.startFrame, 0);
      expect(plan.frameCount, 958);
      expect(plan.durationMs, 25025);
    });

    test('clamps a start past the end instead of overflowing', () {
      final source = sourceOf(1200);
      final plan = planRingtoneClip(
        stream: source,
        startMs: 999999,
        durationMs: 27000,
      )!;
      expect(plan.startFrame + plan.frameCount, 1200);
    });

    test('works at 48 kHz where the frame geometry differs', () {
      // 128 kbps at 48 000 Hz is exactly 384 bytes per frame.
      final source = parseMp3(stream(2400, length: 384, rateIndex: 1))!;
      expect(source.sampleRate, 48000);
      final plan = planRingtoneClip(
        stream: source,
        startMs: 5000,
        durationMs: 30000,
      )!;
      expect(RingtoneRules.isCompliantDuration(plan.durationMs), isTrue);
    });

    test('the cut clip re-parses to the planned duration', () {
      final bytes = stream(2400);
      final source = parseMp3(bytes)!;
      for (final requested in [25000, 27500, 30000]) {
        final plan = planRingtoneClip(
          stream: source,
          startMs: 20000,
          durationMs: requested,
        )!;
        final clip = buildRingtoneClip(bytes, source, plan)!;
        final reparsed = parseMp3(clip)!;
        expect(reparsed.durationMs, plan.durationMs);
        expect(RingtoneRules.isCompliantDuration(reparsed.durationMs), isTrue);
      }
    });
  });

  group('the source Xing/Info/VBRI header never reaches a clip', () {
    // Why this matters, measured on real audio: a 25 s clip cut from a
    // five-minute MP3 whose first frame carried a Xing header was reported by
    // ffprobe - and is reported by Android's MediaMetadataRetriever - as
    // 297.8 s. The header describes the file it was written for, not the clip.
    for (final tag in ['Xing', 'Info', 'VBRI']) {
      test('$tag is detected and skipped', () {
        final head = frame(length: layer3V1FrameLength, tag: tag);
        final source = concat([head, stream(1200)]);
        final parsed = parseMp3(source)!;

        expect(parsed.frames.first.isMetadataFrame, isTrue);
        expect(parsed.frames[1].isMetadataFrame, isFalse);

        final plan = planRingtoneClip(
          stream: parsed,
          startMs: 0,
          durationMs: 27000,
        )!;
        expect(plan.startFrame, 1, reason: 'must start past the $tag frame');
        expect(RingtoneRules.isCompliantDuration(plan.durationMs), isTrue);

        final clip = buildRingtoneClip(source, parsed, plan)!;
        final reparsed = parseMp3(clip)!;
        expect(reparsed.durationMs, plan.durationMs);
        expect(reparsed.frames.first.isMetadataFrame, isFalse);

        // The header must not survive anywhere in the clip.
        final ascii = String.fromCharCodes(clip);
        expect(ascii.contains(tag), isFalse);
      });
    }

    test('a mono frame is detected with its shorter side information', () {
      final head = frame(
        length: layer3V1FrameLength,
        channelMode: 3,
        tag: 'Xing',
      );
      final parsed = parseMp3(concat([head, stream(1200)]))!;
      expect(parsed.frames.first.isMetadataFrame, isTrue);
    });

    test('a CRC-protected frame is detected after the extra two bytes', () {
      final head = frame(
        length: layer3V1FrameLength,
        crc: true,
        tag: 'Xing',
      );
      final parsed = parseMp3(concat([head, stream(1200)]))!;
      expect(parsed.frames.first.isMetadataFrame, isTrue);
    });

    test('an ordinary first frame is NOT treated as metadata', () {
      final parsed = parseMp3(stream(1200))!;
      expect(parsed.frames.first.isMetadataFrame, isFalse);
      final plan = planRingtoneClip(
        stream: parsed,
        startMs: 0,
        durationMs: 27000,
      )!;
      expect(plan.startFrame, 0);
    });
  });

  group('RingtoneRules', () {
    test('the window is exactly 25 000-30 000 ms', () {
      expect(RingtoneRules.isCompliantDuration(24999), isFalse);
      expect(RingtoneRules.isCompliantDuration(25000), isTrue);
      expect(RingtoneRules.isCompliantDuration(30000), isTrue);
      expect(RingtoneRules.isCompliantDuration(30001), isFalse);
    });

    test('clamping pins values into the window', () {
      expect(RingtoneRules.clampDurationMs(0), 25000);
      expect(RingtoneRules.clampDurationMs(20000), 25000);
      expect(RingtoneRules.clampDurationMs(27000), 27000);
      expect(RingtoneRules.clampDurationMs(60000), 30000);
    });

    test('a start never pushes the window past the source', () {
      expect(
        RingtoneRules.clampStartMs(
          startMs: 5000,
          durationMs: 25000,
          sourceDurationMs: 30000,
        ),
        5000,
      );
      expect(
        RingtoneRules.clampStartMs(
          startMs: 20000,
          durationMs: 25000,
          sourceDurationMs: 30000,
        ),
        5000,
      );
      expect(
        RingtoneRules.clampStartMs(
          startMs: -10,
          durationMs: 25000,
          sourceDurationMs: 30000,
        ),
        0,
      );
      expect(
        RingtoneRules.clampStartMs(
          startMs: 0,
          durationMs: 25000,
          sourceDurationMs: 20000,
        ),
        0,
      );
    });
  });
}
