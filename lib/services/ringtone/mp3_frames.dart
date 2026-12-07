/// Reading, measuring and re-cutting MPEG audio (MP3) frame streams.
///
/// ## Why this exists
/// A custom ringtone is a 25-30 second file that Android's `RingtoneManager`
/// can play. The catalogue's streamed originals are `.opus`, which
/// `RingtoneManager` cannot use, so every track that offers a ringtone also
/// offers a separate MP3 (`tracks.ringtone_storage_path`). A custom ringtone is
/// therefore a contiguous RUN OF MPEG FRAMES cut out of that MP3.
///
/// ## Why frames, and not decoded audio
/// An MPEG audio file is "just built up from a succession of smaller parts
/// called frames. Each frame is a datablock with its own header and audio
/// information" (MP3'Tech, "MPEG Audio Layer I/II/III frame header", derived
/// from ISO/IEC 11172-3 and 13818-3). Copying whole frames produces a valid
/// MP3 without decoding or re-encoding anything, so the cut is lossless,
/// instant, and needs no audio codec - no `MediaCodec`, no FFmpeg, no new
/// dependency.
///
/// The payoff is precision: the duration of the result is exactly
/// `frames * samplesPerFrame / sampleRate`. That makes "the custom ringtone
/// MUST be 25-30 seconds" a property this code can compute, assert and unit
/// test, instead of hoping a transcoder lands inside the window.
///
/// ## Bit reservoir (why a cut keeps a pre-roll)
/// The same reference warns that Layer III frames are not always independent:
/// "Due to the possible use of the 'byte reservoir' ... frames are often
/// dependent of each other. In the worst case, 9 input frames may be needed
/// before being able to decode one single frame." A decoder handed a run that
/// starts exactly at the chosen second can therefore decode the first frames
/// with missing main data. [kMp3ReservoirPreRollFrames] extra frames are
/// therefore kept in front of the chosen start, *inside* the 25-30 s budget, so
/// the reservoir is populated before the audible window begins.
library;

import 'dart:typed_data';

/// How many extra frames a cut keeps in front of the chosen start so Layer III
/// bit-reservoir data is present before the audible window (see the library
/// comment). Nine is the worst case stated by the frame-header reference.
const int kMp3ReservoirPreRollFrames = 9;

/// One MPEG audio frame found in a byte stream.
class Mp3Frame {
  /// Byte offset of the frame's 4-byte header.
  final int offset;

  /// Total frame size in bytes, header included.
  final int length;

  /// Sampling rate in Hz.
  final int sampleRate;

  /// Samples contained in this frame (384/1152, or 576 for MPEG-2 Layer III).
  final int samplesPerFrame;

  /// MPEG audio layer: 1, 2 or 3.
  final int layer;

  /// MPEG version: 1, 2 or 25 (the 2.5 extension).
  final int version;

  /// Whether this frame is a metadata carrier rather than audio.
  ///
  /// The first frame of an encoded file may hold a `Xing`/`Info` or `VBRI`
  /// header. That header describes THE FILE IT WAS WRITTEN FOR, so copying it
  /// into a 25-second clip makes players (ffprobe, Android's
  /// `MediaMetadataRetriever`) report the original song's length - measured on
  /// a real five-minute track, a 25 s clip reported 297.8 s. A clip must
  /// therefore never contain it; `planRingtoneClip` starts past it. Since the
  /// frame carries no audio, dropping it changes the audio duration by nothing.
  final bool isMetadataFrame;

  const Mp3Frame({
    required this.offset,
    required this.length,
    required this.sampleRate,
    required this.samplesPerFrame,
    required this.layer,
    required this.version,
    required this.isMetadataFrame,
  });

  int get end => offset + length;
}

const List<int> _tagXing = [0x58, 0x69, 0x6E, 0x67]; // 'Xing'
const List<int> _tagInfo = [0x49, 0x6E, 0x66, 0x6F]; // 'Info'
const List<int> _tagVbri = [0x56, 0x42, 0x52, 0x49]; // 'VBRI'

bool _hasAsciiAt(Uint8List bytes, int offset, List<int> tag) {
  if (offset < 0 || offset + tag.length > bytes.length) return false;
  for (var i = 0; i < tag.length; i++) {
    if (bytes[offset + i] != tag[i]) return false;
  }
  return true;
}

/// A parsed MPEG audio stream: every audio frame, in order.
class Mp3Stream {
  final List<Mp3Frame> frames;
  final int sampleRate;
  final int samplesPerFrame;

  const Mp3Stream({
    required this.frames,
    required this.sampleRate,
    required this.samplesPerFrame,
  });

  int get frameCount => frames.length;

  /// Duration of the audio, floored to whole milliseconds.
  ///
  /// Computed from the frame count, so it is exact for a stream this parser
  /// produced and identical for a stream cut from it.
  int get durationMs => frames.length * samplesPerFrame * 1000 ~/ sampleRate;
}

/// Parses [bytes] into its MPEG audio frames, or returns null when the file is
/// not MPEG audio this parser can measure.
///
/// The parser is deliberately tolerant about everything that is not audio -
/// ID3v2 tags (possibly several), ID3v1 trailers, APE tags, encoder padding -
/// and deliberately strict about what it accepts as audio: a header only counts
/// once it is followed by more valid, consistent frames.
Mp3Stream? parseMp3(Uint8List bytes) {
  if (bytes.length < 8) return null;

  final firstFrame = _findFirstFrame(bytes);
  if (firstFrame == null) return null;

  final firstHeader = _readHeader(bytes, firstFrame)!;
  final frames = <Mp3Frame>[];

  var offset = firstFrame;
  while (offset + 4 <= bytes.length) {
    final header = _readHeader(bytes, offset);
    if (header == null) break;
    // A stream that changes sampling rate or layer mid-file is not something a
    // single contiguous cut can represent; stop rather than mix two clocks.
    if (header.sampleRate != firstHeader.sampleRate ||
        header.samplesPerFrame != firstHeader.samplesPerFrame) {
      break;
    }
    if (offset + header.length > bytes.length) break;
    frames.add(
      Mp3Frame(
        offset: offset,
        length: header.length,
        sampleRate: header.sampleRate,
        samplesPerFrame: header.samplesPerFrame,
        layer: header.layer,
        version: header.version,
        isMetadataFrame:
            _isMetadataFrame(bytes, offset, header),
      ),
    );
    offset += header.length;
  }

  if (frames.isEmpty) return null;
  return Mp3Stream(
    frames: frames,
    sampleRate: firstHeader.sampleRate,
    samplesPerFrame: firstHeader.samplesPerFrame,
  );
}

/// Concatenates frames `[startFrame, startFrame + frameCount)` of [stream] into
/// a standalone MP3 file body.
///
/// Returns null when the range is out of bounds, so a caller can never write a
/// truncated or empty clip.
Uint8List? buildFrameRun(
  Uint8List source,
  Mp3Stream stream, {
  required int startFrame,
  required int frameCount,
}) {
  if (startFrame < 0 || frameCount <= 0) return null;
  if (startFrame + frameCount > stream.frames.length) return null;

  final builder = BytesBuilder(copy: false);
  for (var i = startFrame; i < startFrame + frameCount; i++) {
    final frame = stream.frames[i];
    if (frame.end > source.length) return null;
    builder.add(Uint8List.sublistView(source, frame.offset, frame.end));
  }
  return builder.takeBytes();
}

// ---------------------------------------------------------------------------
// Header tables (ISO/IEC 11172-3 for MPEG-1, ISO/IEC 13818-3 for MPEG-2 and the
// 2.5 extension), as tabulated by the frame-header reference.
// ---------------------------------------------------------------------------

// Index 0 (free format) and 15 (unallowed) are rejected before these are used,
// so the tables start at index 1.
const List<int> _kBitrateV1L1 = [32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448];
const List<int> _kBitrateV1L2 = [32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384];
const List<int> _kBitrateV1L3 = [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
const List<int> _kBitrateV2L1 = [32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256];
const List<int> _kBitrateV2L23 = [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];

const List<int> _kSampleRateV1 = [44100, 48000, 32000];
const List<int> _kSampleRateV2 = [22050, 24000, 16000];
const List<int> _kSampleRateV25 = [11025, 12000, 8000];

int _bitrateKbps(int version, int layer, int bitrateIndex) {
  final i = bitrateIndex - 1;
  if (version == 1) {
    if (layer == 1) return _kBitrateV1L1[i];
    if (layer == 2) return _kBitrateV1L2[i];
    return _kBitrateV1L3[i];
  }
  if (layer == 1) return _kBitrateV2L1[i];
  return _kBitrateV2L23[i];
}

int _sampleRateOf(int version, int rateIndex) => switch (version) {
      1 => _kSampleRateV1[rateIndex],
      2 => _kSampleRateV2[rateIndex],
      _ => _kSampleRateV25[rateIndex],
    };

int _samplesPerFrameOf(int version, int layer) {
  if (layer == 1) return 384;
  if (layer == 2) return 1152;
  return version == 1 ? 1152 : 576;
}

/// Skips ID3v2 tags at the start of [bytes] (there may be more than one) and
/// returns the offset where audio may begin.
///
/// The tag size is four *syncsafe* bytes: "most significant bit (bit 7) is set
/// to zero in every byte", i.e. 28 bits of size, excluding the 10-byte header
/// (ID3v2.3.0, section 3.1). ID3v2.4 may append a 10-byte footer.
int _skipLeadingTags(Uint8List bytes) {
  var offset = 0;
  while (offset + 10 <= bytes.length) {
    final isId3 = bytes[offset] == 0x49 && // 'I'
        bytes[offset + 1] == 0x44 && // 'D'
        bytes[offset + 2] == 0x33; // '3'
    if (!isId3) break;

    final majorVersion = bytes[offset + 3];
    final flags = bytes[offset + 5];
    final size = ((bytes[offset + 6] & 0x7F) << 21) |
        ((bytes[offset + 7] & 0x7F) << 14) |
        ((bytes[offset + 8] & 0x7F) << 7) |
        (bytes[offset + 9] & 0x7F);
    final hasFooter = majorVersion >= 4 && (flags & 0x10) != 0;
    final total = 10 + size + (hasFooter ? 10 : 0);
    if (total <= 10 || offset + total > bytes.length) break;
    offset += total;
  }
  return offset;
}

/// How many consecutive, mutually consistent frames start at [offset]
/// (capped at [limit]).
int _chainLength(Uint8List bytes, int offset, int limit) {
  final first = _readHeader(bytes, offset);
  if (first == null) return 0;
  var count = 1;
  var cursor = offset + first.length;
  while (count < limit) {
    final header = _readHeader(bytes, cursor);
    if (header == null) break;
    if (header.sampleRate != first.sampleRate ||
        header.samplesPerFrame != first.samplesPerFrame) {
      break;
    }
    count++;
    cursor += header.length;
  }
  return count;
}

/// The first offset that starts a run of at least [_kMinChainFrames]
/// consistent frames, or null.
///
/// Requiring a chain is what stops a stray 0xFF byte (inside tag padding, for
/// example) from being mistaken for the start of the audio.
const int _kMinChainFrames = 3;

int? _findFirstFrame(Uint8List bytes) {
  final start = _skipLeadingTags(bytes);
  for (var offset = start; offset + 4 <= bytes.length; offset++) {
    if (bytes[offset] != 0xFF) continue;
    if (_chainLength(bytes, offset, _kMinChainFrames) >= _kMinChainFrames) {
      return offset;
    }
  }
  return null;
}

class _Header {
  final int length;
  final int sampleRate;
  final int samplesPerFrame;
  final int layer;
  final int version;

  /// Channel mode bits: 0 stereo, 1 joint stereo, 2 dual channel, 3 mono.
  final int channelMode;

  /// True when a 16-bit CRC follows the header (protection bit cleared).
  final bool crcProtected;

  const _Header({
    required this.length,
    required this.sampleRate,
    required this.samplesPerFrame,
    required this.layer,
    required this.version,
    required this.channelMode,
    required this.crcProtected,
  });
}

/// Whether the frame at [offset] carries a `Xing`/`Info`/`VBRI` header instead
/// of audio (see [Mp3Frame.isMetadataFrame]).
bool _isMetadataFrame(Uint8List bytes, int offset, _Header header) {
  // "Xing"/"Info" start the frame's main data: header (4) + optional CRC (2) +
  // side information (17/32 bytes for MPEG-1 mono/stereo, 9/17 for MPEG-2/2.5).
  final sideInfoBytes = header.version == 1
      ? (header.channelMode == 3 ? 17 : 32)
      : (header.channelMode == 3 ? 9 : 17);
  final mainData =
      offset + 4 + (header.crcProtected ? 2 : 0) + sideInfoBytes;
  return _hasAsciiAt(bytes, mainData, _tagXing) ||
      _hasAsciiAt(bytes, mainData, _tagInfo) ||
      // VBRI is always 32 bytes after the frame header.
      _hasAsciiAt(bytes, offset + 4 + 32, _tagVbri);
}

_Header? _readHeader(Uint8List bytes, int index) {
  if (index < 0 || index + 4 > bytes.length) return null;

  // Frame sync: eleven bits, all set.
  if (bytes[index] != 0xFF || (bytes[index + 1] & 0xE0) != 0xE0) return null;

  // MPEG Audio version ID: 00 = 2.5, 01 = reserved, 10 = 2, 11 = 1.
  final versionBits = (bytes[index + 1] >> 3) & 0x03;
  if (versionBits == 1) return null;
  final version = switch (versionBits) {
    0 => 25,
    2 => 2,
    _ => 1,
  };

  // Layer description: 00 = reserved, 01 = III, 10 = II, 11 = I.
  final layerBits = (bytes[index + 1] >> 1) & 0x03;
  if (layerBits == 0) return null;
  final layer = 4 - layerBits;

  // Protection bit: 0 means a 16-bit CRC follows the header.
  final crcProtected = (bytes[index + 1] & 0x01) == 0;

  // Bitrate index: 0000 = free format (length is unknowable here), 1111 = bad.
  final bitrateIndex = (bytes[index + 2] >> 4) & 0x0F;
  if (bitrateIndex == 0 || bitrateIndex == 15) return null;

  // Sampling rate index: 11 = reserved.
  final rateIndex = (bytes[index + 2] >> 2) & 0x03;
  if (rateIndex == 3) return null;

  // Padding bit: one extra slot, which is 1 byte for Layers II/III and 4 bytes
  // for Layer I (the slot size of each layer).
  final padding = (bytes[index + 2] >> 1) & 0x01;

  // Channel mode, needed to find the side information (and therefore whether
  // this frame is a metadata carrier).
  final channelMode = (bytes[index + 3] >> 6) & 0x03;

  final sampleRate = _sampleRateOf(version, rateIndex);
  final bitrateKbps = _bitrateKbps(version, layer, bitrateIndex);
  if (sampleRate <= 0 || bitrateKbps <= 0) return null;

  final int length;
  if (layer == 1) {
    length = ((12 * bitrateKbps * 1000) ~/ sampleRate + padding) * 4;
  } else if (layer == 3 && version != 1) {
    length = (72 * bitrateKbps * 1000) ~/ sampleRate + padding;
  } else {
    length = (144 * bitrateKbps * 1000) ~/ sampleRate + padding;
  }
  if (length < 4) return null;

  return _Header(
    length: length,
    sampleRate: sampleRate,
    samplesPerFrame: _samplesPerFrameOf(version, layer),
    layer: layer,
    version: version,
    channelMode: channelMode,
    crcProtected: crcProtected,
  );
}
