// Reads ONE ringtone MP3 with the app's OWN parser and reports exactly what the
// custom-ringtone sheet would decide from it.
//
// Run:  dart run tool/verify_ringtone_source.dart "<path to .mp3>"
//
// This is deliberately not a re-implementation: it imports
// lib/services/ringtone/mp3_frames.dart and lib/services/ringtone/ringtone_clip.dart,
// so if the app can cut a 25-30 s window from the file, this prints the plan it
// would use - and if it cannot, it prints the reason the sheet would show.
import 'dart:io';

import 'package:sangeet/services/ringtone/mp3_frames.dart';
import 'package:sangeet/services/ringtone/ringtone_clip.dart';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/verify_ringtone_source.dart <file.mp3>');
    exit(2);
  }
  final file = File(args.first);
  if (!file.existsSync()) {
    stderr.writeln('no such file: ${args.first}');
    exit(2);
  }

  final bytes = file.readAsBytesSync();
  stdout.writeln('file            : ${file.path}');
  stdout.writeln('bytes           : ${bytes.length}');
  stdout.writeln('first 3 bytes   : '
      '${bytes.take(3).map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}'
      '${bytes.length >= 3 && String.fromCharCodes(bytes.take(3)) == 'ID3' ? '  (ID3v2 tag)' : ''}');

  final stream = parseMp3(bytes);
  if (stream == null) {
    stdout.writeln();
    stdout.writeln('VERDICT: parseMp3() returned null - the app would show');
    stdout.writeln('         "This ringtone file cannot be edited on this device."');
    exit(1);
  }

  stdout.writeln('frames          : ${stream.frameCount}');
  stdout.writeln('sample rate     : ${stream.sampleRate} Hz');
  stdout.writeln('samples/frame   : ${stream.samplesPerFrame}');
  stdout.writeln('duration        : ${stream.durationMs} ms '
      '(${(stream.durationMs / 1000).toStringAsFixed(2)} s)');
  final first = stream.frames.first;
  final last = stream.frames.last;
  stdout.writeln('first frame     : offset ${first.offset}, ${first.length} bytes, '
      'layer ${first.layer}, version ${first.version}');
  stdout.writeln('last frame      : offset ${last.offset}, ${last.length} bytes');
  stdout.writeln('metadata frames : '
      '${stream.frames.where((f) => f.isMetadataFrame).length}');

  stdout.writeln();
  stdout.writeln('window rules    : min ${RingtoneRules.minDurationMs} ms, '
      'max ${RingtoneRules.maxDurationMs} ms, '
      'default ${RingtoneRules.defaultDurationMs} ms');

  final canCustom = stream.durationMs >= RingtoneRules.minDurationMs;
  stdout.writeln('canCreateCustom : $canCustom');

  // The window a listener would land on first: the default 27 s, starting at 0.
  final start = RingtoneRules.clampStartMs(
    startMs: 0,
    durationMs: RingtoneRules.defaultDurationMs,
    sourceDurationMs: stream.durationMs,
  );
  final plan = planRingtoneClip(
    stream: stream,
    startMs: start,
    durationMs: RingtoneRules.defaultDurationMs,
  );
  stdout.writeln('plan @ 0 ms     : '
      '${plan == null ? 'null (the sheet would say the window is unavailable)' : 'frames ${plan.startFrame}+${plan.frameCount}, ${plan.durationMs} ms, compliant=${RingtoneRules.isCompliantDuration(plan.durationMs)}'}');

  // And a window from the middle, which is the point of the whole feature.
  final midStart = (stream.durationMs - RingtoneRules.defaultDurationMs) ~/ 2;
  final midPlan = planRingtoneClip(
    stream: stream,
    startMs: midStart,
    durationMs: RingtoneRules.defaultDurationMs,
  );
  stdout.writeln('plan @ $midStart ms: '
      '${midPlan == null ? 'null' : 'frames ${midPlan.startFrame}+${midPlan.frameCount}, ${midPlan.durationMs} ms, sourceStart=${midPlan.sourceStartMs} ms'}');

  // Prove the cut really produces a compliant file, byte-wise: build it and
  // re-measure the result, exactly as RingtoneService does before Android sees it.
  if (plan != null) {
    final clip = buildRingtoneClip(bytes, stream, plan);
    if (clip == null) {
      stdout.writeln('buildRingtoneClip: null - the cut failed');
      exit(1);
    }
    final measured = parseMp3(clip)?.durationMs;
    stdout.writeln('cut result      : ${clip.length} bytes, '
        're-measured $measured ms, '
        'compliant=${measured != null && RingtoneRules.isCompliantDuration(measured)}');
    final ok = measured != null &&
        RingtoneRules.isCompliantDuration(measured) &&
        canCustom &&
        midPlan != null;
    stdout.writeln();
    stdout.writeln(ok
        ? 'VERDICT: yes - the whole-song window picker works for this file.'
        : 'VERDICT: no - see the values above.');
    if (!ok) exit(1);
  } else {
    stdout.writeln();
    stdout.writeln('VERDICT: no - no compliant 25-30 s window can be planned.');
    exit(1);
  }
}
