/// The ringtone length rule, and how a custom clip is planned and cut.
///
/// ## The rule
/// A custom ringtone MUST be **25-30 seconds, strictly**. This file is the only
/// place the numbers live, and every custom ringtone goes through
/// [planRingtoneClip], so there is one implementation of the rule rather than
/// one per screen. The native side re-checks the finished file as well (see
/// `RingtoneBridge.setRingtoneFile`), because a client-side rule alone is not a
/// guarantee once bytes leave Dart.
///
/// ## Why the window is planned in frames
/// The output is a whole number of MPEG frames (see `mp3_frames.dart`), and a
/// frame is 26.1 ms of audio at 44.1 kHz. The plan therefore converts the
/// requested window into a frame count and verifies that the frame count's own
/// duration is inside the rule - it never rounds a duration "close enough".
library;

import 'dart:typed_data';

import 'package:sangeet/services/ringtone/mp3_frames.dart';

/// The single source of truth for ringtone duration and window rules.
class RingtoneRules {
  RingtoneRules._();

  /// Shortest custom ringtone, in milliseconds.
  static const int minDurationMs = 25000;

  /// Longest custom ringtone, in milliseconds.
  static const int maxDurationMs = 30000;

  /// The length a custom ringtone starts at, comfortably inside the window.
  static const int defaultDurationMs = 27000;

  /// Whether [durationMs] is a legal custom-ringtone length.
  static bool isCompliantDuration(int durationMs) =>
      durationMs >= minDurationMs && durationMs <= maxDurationMs;

  /// Pins [durationMs] into the legal window.
  static int clampDurationMs(int durationMs) {
    if (durationMs < minDurationMs) return minDurationMs;
    if (durationMs > maxDurationMs) return maxDurationMs;
    return durationMs;
  }

  /// Pins [startMs] so a [durationMs] window still fits inside a source that is
  /// [sourceDurationMs] long.
  static int clampStartMs({
    required int startMs,
    required int durationMs,
    required int sourceDurationMs,
  }) {
    final latestStart = sourceDurationMs - durationMs;
    if (latestStart <= 0) return 0;
    if (startMs < 0) return 0;
    if (startMs > latestStart) return latestStart;
    return startMs;
  }
}

/// A concrete, verified cut: which frames to copy and how long the result is.
class RingtoneClipPlan {
  /// Index (into [Mp3Stream.frames]) of the first frame to copy. This includes
  /// the bit-reservoir pre-roll, so it can be slightly before the frame the
  /// listener chose.
  final int startFrame;

  /// How many frames the ringtone contains.
  final int frameCount;

  /// Duration of the finished ringtone, in milliseconds. Guaranteed to satisfy
  /// [RingtoneRules.isCompliantDuration].
  final int durationMs;

  /// Offset in the source where the copied frames begin.
  final int sourceStartMs;

  /// Duration of the source MP3, so a screen can scale its slider.
  final int sourceDurationMs;

  const RingtoneClipPlan({
    required this.startFrame,
    required this.frameCount,
    required this.durationMs,
    required this.sourceStartMs,
    required this.sourceDurationMs,
  });
}

/// Plans a cut of [stream] that starts around [startMs] and lasts about
/// [durationMs].
///
/// Returns null when no cut can satisfy the rule - the source is shorter than
/// the minimum window, or the window does not fit. Callers must report that to
/// the listener rather than setting a non-compliant ringtone.
///
/// [preRollFrames] extra frames are included in front of the chosen start, so
/// a Layer III decoder has the bit reservoir it needs before the audible window
/// (see `mp3_frames.dart`). They are part of [RingtoneClipPlan.frameCount], not
/// an addition to it, so the 25-30 second rule still holds.
RingtoneClipPlan? planRingtoneClip({
  required Mp3Stream stream,
  required int startMs,
  required int durationMs,
  int preRollFrames = kMp3ReservoirPreRollFrames,
}) {
  final sampleRate = stream.sampleRate;
  final samplesPerFrame = stream.samplesPerFrame;
  if (sampleRate <= 0 || samplesPerFrame <= 0 || stream.frameCount == 0) {
    return null;
  }

  // Whole frames are the unit of the cut, so the rule is converted to frame
  // bounds once: the fewest frames that still reach 25 s, and the most that
  // stay within 30 s.
  final lowestAllowed = _ceilDiv(
    RingtoneRules.minDurationMs * sampleRate,
    1000 * samplesPerFrame,
  );
  final highestAllowed =
      RingtoneRules.maxDurationMs * sampleRate ~/ (1000 * samplesPerFrame);
  if (highestAllowed < lowestAllowed) return null;
  if (stream.frameCount < lowestAllowed) return null;

  var frameCount =
      (RingtoneRules.clampDurationMs(durationMs) * sampleRate /
              (1000 * samplesPerFrame))
          .round();
  if (frameCount < lowestAllowed) frameCount = lowestAllowed;
  if (frameCount > highestAllowed) frameCount = highestAllowed;
  // A source that is itself only 25-30 s long is used whole; the frame count
  // can never exceed what the source actually has.
  if (frameCount > stream.frameCount) frameCount = stream.frameCount;

  int durationOf(int frames) => durationMsOfFrames(
        frames: frames,
        sampleRate: sampleRate,
        samplesPerFrame: samplesPerFrame,
      );
  if (!RingtoneRules.isCompliantDuration(durationOf(frameCount))) return null;

  // Land the window on the requested second, then keep the pre-roll in front of
  // it while staying inside the source.
  final contentFrame =
      (startMs * sampleRate / (1000 * samplesPerFrame)).round();
  var startFrame = contentFrame - (preRollFrames < 0 ? 0 : preRollFrames);
  final latestStart = stream.frameCount - frameCount;
  if (latestStart < 0) return null;
  if (startFrame < 0) startFrame = 0;
  if (startFrame > latestStart) startFrame = latestStart;

  // Never copy the source's Xing/Info/VBRI frame. That header describes the
  // ORIGINAL file, so a 25-second clip that contains it is reported by players
  // (and by Android) as the full song - measured on a real track: 297.8 s for a
  // 25 s clip. The frame holds no audio, so starting one frame later keeps the
  // planned duration exactly.
  if (startFrame == 0 && stream.frames.first.isMetadataFrame) {
    startFrame = 1;
  }
  if (startFrame + frameCount > stream.frameCount) return null;

  final actualDurationMs = durationOf(frameCount);
  if (!RingtoneRules.isCompliantDuration(actualDurationMs)) return null;

  return RingtoneClipPlan(
    startFrame: startFrame,
    frameCount: frameCount,
    durationMs: actualDurationMs,
    sourceStartMs: durationMsOfFrames(
      frames: startFrame,
      sampleRate: sampleRate,
      samplesPerFrame: samplesPerFrame,
    ),
    sourceDurationMs: stream.durationMs,
  );
}

/// Copies the frames [RingtoneClipPlan] selected out of [source].
///
/// Returns null when the plan does not fit [source]/[stream], so a caller can
/// never write a partial file.
Uint8List? buildRingtoneClip(
  Uint8List source,
  Mp3Stream stream,
  RingtoneClipPlan plan,
) =>
    buildFrameRun(
      source,
      stream,
      startFrame: plan.startFrame,
      frameCount: plan.frameCount,
    );

/// Duration of [frames] MPEG frames, floored to whole milliseconds.
int durationMsOfFrames({
  required int frames,
  required int sampleRate,
  required int samplesPerFrame,
}) =>
    frames * samplesPerFrame * 1000 ~/ sampleRate;

int _ceilDiv(int value, int divisor) => (value + divisor - 1) ~/ divisor;
