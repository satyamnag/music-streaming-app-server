# Ringtones: entitlements and custom 25-30 second clips

This document records what the ringtone feature does, who may use it, how the
25-30 second rule is guaranteed, and what was verified. It is the reference for
anyone changing `lib/services/ringtone/**`, `lib/modules/player/ringtone_*`,
`lib/modules/monetization/ringtone_access.dart`, or
`android/app/src/main/kotlin/com/sangeet/app/RingtoneBridge.kt`.

## 1. The product rule

Both ringtone actions - "use the track's available ringtone" and "create a
custom 25-30 second ringtone" - follow the **same** entitlement:

| Listener             | Free track         | Paid track             |
| -------------------- | ------------------ | ---------------------- |
| Signed out           | no - sign in first | no - sign in first     |
| Signed in, free plan | yes, unlimited     | no - paid plan needed  |
| Signed in, paid plan | yes, unlimited     | yes, unlimited         |

**"Unlimited" is literal.** There is no counter, no daily cap, no once-per-track
restriction and no rate limit anywhere in the Dart service, the native bridge or
the screens. Repeating the action - even on the same track with the same window -
always starts from the same state.

The rule lives in exactly one place: `canUseTrackForRingtone` in
`lib/modules/monetization/ringtone_access.dart`. `RingtoneAccess.isPremiumUser`
comes from the app's existing `PremiumAccess` (Superwall OR the Razorpay web
rail, both ANDed with a signed-in account), so ringtones agree with playback:
a free listener cannot play a paid track, and cannot set its ringtone either.

## 2. The 25-30 second rule, and why it cannot drift

A custom ringtone is a contiguous run of **MPEG audio frames** cut out of the
track's ringtone MP3. Nothing is decoded or re-encoded:

* `lib/services/ringtone/mp3_frames.dart` parses the frame stream (frame sync,
  MPEG version, layer, bitrate/samplerate indices, padding, ID3v2 tags).
* `lib/services/ringtone/ringtone_clip.dart` converts the requested window into
  a **frame count**, verifies that count's own duration is inside 25 000-30 000
  ms, and copies those frames.

Because a frame is a fixed number of samples, the duration of the result is
exactly `frames x samplesPerFrame / sampleRate` - it is computed, not measured
after the fact. `RingtoneRules.minDurationMs` / `maxDurationMs` are the only
place the numbers appear, and every plan is re-checked against them.

Three independent gates stand between a listener and a non-compliant ringtone:

1. **Plan** - `planRingtoneClip` returns null when no window fits (for example a
   source shorter than 25 s), so nothing is cut.
2. **Verify** - the finished bytes are re-parsed in Dart before they leave the
   process; a clip whose frames do not add up to 25-30 s is never sent.
3. **Native sanity check** - `RingtoneBridge.applyRingtoneFile` requires the
   frame-exact duration from Dart (written into the media store row) and refuses
   anything outside a plausible 10-60 s clip band, so a whole song or a
   fraction of a second can never be adopted. It is deliberately NOT a
   millisecond-exact re-check: Android only *estimates* an MP3's length from
   bitrate and Xing headers, and a cut clip has no header describing itself -
   measured with ffprobe on real ffmpeg-encoded VBR files, a true 25.0 s clip
   reports 24.5 s and a true 30.0 s clip reports 35.2 s. The strict 25-30 s
   guarantee is the frame count in Dart, which is unit tested and validated
   against real audio.

### The source's Xing/Info/VBRI header must never be copied

A real defect found only by validating against real audio: the first MPEG frame
of an encoded file often carries a `Xing`/`Info` (or `VBRI`) header that
describes **the file it was written for**. A 25 s clip cut from a five-minute
track while keeping that frame was reported by ffprobe - and is reported by
Android's `MediaMetadataRetriever` - as **297.8 s**. `Mp3Frame.isMetadataFrame`
now detects the header (using the layer's side-information size, the optional
CRC and the channel mode) and `planRingtoneClip` starts one frame past it. The
frame holds no audio, so the planned duration is unchanged, and the tests assert
that `Xing`, `Info` and `VBRI` bytes appear nowhere in a clip.

### Bit-reservoir pre-roll

Layer III frames are not fully independent: the reference warns that "in the
worst case, 9 input frames may be needed before being able to decode one single
frame" (MP3'Tech, *MPEG Audio Layer I/II/III frame header*, from ISO/IEC
11172-3 / 13818-3). A cut therefore keeps up to 9 extra frames **in front of**
the chosen start - inside the 25-30 s budget, never added to it - so a decoder
has the reservoir it needs when the audible window begins.

## 3. What the listener sees

The player's ringtone icon is unchanged until the track offers a ringtone file.
Tapping it now opens a small chooser:

* **Use available ringtone** - the exact previous behaviour: the track's
  ringtone MP3 is downloaded and set as the device ringtone.
* **Create custom ringtone** - measures the track's ringtone MP3, offers a
  25-30 s length slider and a start slider, then cuts and sets that window.

The chooser is one extra tap compared with the old immediate-set button, which
is unavoidable once there are two actions. Everything else - the glyph, the
tooltip, where the icon appears (max player and mini player) - is unchanged.

New UI copy is literal English, matching
`lib/modules/player/wallpaper_action_button.dart`: the generated localizations
are per-locale classes and adding keys would regenerate ~30 of them for a
handful of strings. Result toasts reuse the existing localized
`ringtone_set` / `ringtone_failed` strings.

## 4. Fixed in passing: the ringtone action was hidden for every track

`lib/provider/server/routes/supabase_data.dart` has carried
`ringtoneStoragePath` since migration 019, but `SangeetFullTrackObject` never
declared the field, so `fromJson` silently dropped it and the player's dynamic
read threw and was swallowed. The action was therefore hidden for every track.

`lib/models/metadata/track.dart` now declares `ringtoneStoragePath`, the code
was regenerated (`dart run build_runner build`), and
`test/models/metadata/ringtone_storage_path_test.dart` guards it.

## 5. Storage hygiene

Each set writes a new file into the shared `Ringtones` collection. Setting a
custom ringtone repeatedly would otherwise leave one ~0.5 MB MP3 per attempt, so
the bridge remembers the previous **custom** clip it inserted and deletes it once
it is no longer the platform default for ringtone, notification or alarm. It
never deletes a sound the system is still using, and it never touches files it
did not create. A failed cleanup can never fail a successful set.

## 6. Source material and its limit

A custom clip is cut from the track's ringtone MP3 (`ringtone_storage_path`),
not from the streamed `.opus` original: `RingtoneManager` cannot use `.opus`,
and transcoding it on device would mean a decoder/encoder pipeline on every
Android version instead of a lossless frame copy.

Consequence, stated plainly: **a track whose ringtone MP3 is shorter than 25 s
cannot produce a custom ringtone.** The dialog says so and offers the available
ringtone instead. The operator guide already asks for 20-40 s ringtone clips; to
allow a custom window at any offset, the uploaded ringtone MP3 should be at
least 30 s long.

Devices on API 28 and below need `WRITE_EXTERNAL_STORAGE` to insert into the
media store, which this app does not declare. That is pre-existing behaviour of
the feature (and unchanged by this work), so setting a ringtone can fail on
those devices; API 29+ is unaffected.

## 7. Verification performed

### Against real audio (ffmpeg + ffprobe, on this machine)

Synthetic frames prove the parser's arithmetic; only real files prove the
feature. A catalogue original was fetched from the public CDN
(`https://music.soulfulbhakti.com/...opus`, 297.8 s, Ogg/Opus) and turned into the
variants an operator/admin can actually produce:

| Source | What it exercises |
| --- | --- |
| 30 s, 48 kHz, CBR 128k, ID3v2.3 | the normal case |
| 297.8 s (whole song), CBR | the "long file" case |
| 30 s, 48 kHz, VBR | variable bitrate frames |
| 30 s, 22.05 kHz, mono | MPEG-2 Layer III, mono side info |
| 40 s, 44.1 kHz, CBR, Xing header | an operator-style ringtone clip |

Results, for every start/length combination (75 windows in total):

* every clip is 25.000-30.000 s **by frame count**, and re-parses to exactly the
  planned duration;
* `ffprobe` agrees for CBR and MPEG-2 files (25.008 / 25.025 / 28.003 / 29.988 /
  30.000 s) and every clip passes a full `ffmpeg -f null` decode with no errors;
* on the 40 s operator file, 21 windows across starts 0-15 s all land inside the
  window (25.025 / 28.003 / 29.988 s) and none contains the source's `Xing`
  header;
* before the header fix, the same 25 s cut from the whole-song file reported
  **297.8 s** - which is exactly the defect section 2 describes.

VBR clips are the one place where a player's *reported* duration disagrees with
the audio (24.5-35.2 s for a true 25-30 s clip), because a cut VBR stream carries
no header describing itself. The frame count is exact, Android is told the exact
length for the media store row, and the native guard is a plausibility band
rather than a strict re-check for that reason.

### Automated

* `flutter analyze` on every touched Dart file: **No issues found**.
* `flutter test test/services/ringtone/ test/modules/monetization/ringtone_access_test.dart test/models/metadata/ringtone_storage_path_test.dart`:
  **63 tests, all pass**, covering:
  * frame geometry for Layer I/II/III, MPEG-1/2, 44.1 kHz and 48 kHz;
  * ID3v2 (including a v2.4 footer), junk prefixes, ID3v1 trailers;
  * `Xing`, `Info` and `VBRI` detection (stereo, mono and CRC-protected
    offsets), and their absence from every clip;
  * rejection of non-MPEG data, free-format/reserved headers, and a lone frame;
  * a plan inside 25-30 s for every requested length and every start position;
  * a source shorter than 25 s never producing a plan;
  * the cut clip re-parsing to the planned duration;
  * the full entitlement matrix, including repeated use;
  * the service refusing too-short, unmeasurable and unpermitted input, mapping
    native refusal, forwarding the frame-exact duration, never throwing, and
    repeating use with no counter;
  * the model carrying `ringtoneStoragePath` through `fromJson`/`toJson`.
* Full `flutter test` suite: 716 passed, with one pre-existing Windows-only
  `catalog_cache_test` teardown failure (temp-directory deletion race, unrelated).

### Not verified here

The Kotlin is not compiled on this machine: there is no JDK on `PATH` (one
exists at `D:\dev\.gradle\jdks\...` but the Flutter/Gradle invocation is not
set up for it) and the project path contains `&`, which the repository's own
`AGENTS.md` records as breaking the local build. Per the repository rule that
every release artifact is produced in CI, the compile check is:

```
gh workflow run android-release.yml --repo satyamnag/music-streaming-app-server \
  --ref main -f channel=stable -f format=apk -f flavor=stable
```

## 8. Catalogue content: the one thing the app cannot supply

Measured against the live Supabase project (`ngemrcsdfxufxnazeqke`) on
2026-12-07:

| Fact | Value |
| --- | --- |
| tracks | 104 (94 free, 10 paid) |
| tracks with `ringtone_storage_path` | **0** |
| tracks with a karaoke file (for comparison) | 23 |

So the app is ready, but **no track currently offers a ringtone**: both actions
stay hidden until at least one track gets a ringtone MP3. Producing that content
is an operator action, and a 40 s CBR MP3 is the shape the feature expects:

```
ffmpeg -ss <start> -t 40 -i <track>.opus \
  -c:a libmp3lame -b:a 128k -ar 44100 -ac 2 -id3v2_version 3 \
  -metadata title="<track title>" -metadata artist="Soulful Bhakti" <track>.mp3
```

then upload it in the admin panel (Tracks -> edit -> *Ringtone File (.mp3)*) or
via `POST /api/admin/upload` with `kind=ringtone`, and save the track. A 40 s
clip leaves a 0-15 s start range for custom windows; a longer clip widens it, and
anything under 25 s supports the available ringtone only.

### Pilot content attached on 2026-12-07 (3 tracks)

Owner-approved pilot: two free tracks and one paid track, so both entitlement
rows can be exercised on a device. Each file is 40.00 s, 44.1 kHz stereo,
CBR 128 kbps, MP3 with ID3v2.3, and was verified byte-identical after upload and
fully compliant (21/21 custom windows) when fetched back from the public CDN.

| Track | Tier | Ringtone object |
| --- | --- | --- |
| Gopala Baala | free | `1796639801337-ringtone-1.mp3` |
| Saati Neekevaru | free | `1796639906278-ringtone-2.mp3` |
| Haaratulettare Sreeraamuniki | paid | `1796639915330-ringtone-3.mp3` |

They are served at `https://music.soulfulbhakti.com/<object>` - open that URL to
listen before deciding on the remaining 101 tracks.

### First full-length source attached on 2026-12-09: Gopala Baala

The custom picker works over the WHOLE song only when a track carries the optional
full-length MP3 (`ringtone_source_storage_path`, migration 066). **Gopala Baala**
is the first one:

| Fact | Value |
| --- | --- |
| `ringtone_storage_path` (short clip) | `1796639801337-ringtone-1.mp3` (641,242 B, 40 s) |
| `ringtone_source_storage_path` (whole song) | `1796787772339-Gopala Baala.mp3` |
| object size on the CDN | 14,306,066 B (13.64 MB), `audio/mpeg`, `accept-ranges: bytes` (206 on a ranged GET) |
| parsed by the app's own parser | **18,942 frames**, 48 kHz, 1152 samples/frame → **454,608 ms (7:34)**, which matches the row's `duration = 454` |
| first frame / last frame | offset 146 (after the ID3v2 tag) / offset 14,305,298 + 768 B = **exactly the file length** |
| custom window possible | **yes** - `canCreateCustom = true`; a 27 s window plans at 0 ms **and** at 213,600 ms (mid-song) |
| cut result | 724,128 B, re-measured **27,000 ms**, compliant |

The last-frame arithmetic is the useful part: the final frame ends on the file's
last byte, so the object is complete and frame-consistent - nothing missing, no
padding, no re-encode. That also means the 13.64 MB upload itself arrived intact
(it was the file that could not be uploaded before
`docs/ADMIN-LARGE-UPLOADS.md`).

Check any future source file BEFORE uploading it, with the app's own parser:

```
dart run tool/verify_ringtone_source.dart "<path to the .mp3>"
```

It prints the frame count, the measured duration, whether a 25-30 s window can be
planned (at the start and mid-song), and the byte length + re-measured duration of
the actual cut. A file that fails it would also fail on the device.

**One experience note for this track:** the sheet measures the source by
downloading it, so the FIRST time *Create custom ringtone* is opened for a
whole-song source the spinner stays up while ~14 MB is fetched; it is then cached
in the app's temp directory, so later opens are instant. Playback of the audition
itself streams (range requests), it does not download.

To undo one, clear the column (this does not delete the object, and the app
simply hides the action for that track again):

```
curl -X PUT https://admin.soulfulbhakti.com/api/admin/tracks/<track-id> \
  -H "Content-Type: application/json" \
  -d '{"ringtone_storage_path": null}'
```

Observed while doing this: a track update can answer `500 Internal Server Error`
while the row HAS been updated (the write commits, then something after it fails
on the deployed function). Always confirm with a read before retrying, or a retry
will simply re-apply the same value.

## 9. On-device check list

1. Sign in with a free account, play a **free** track that has a ringtone, tap
   the ringtone icon, grant "modify system settings" when asked, tap again.
2. Choose **Use available ringtone** - the device ringtone changes; repeat it
   several times.
3. Choose **Create custom ringtone** - the length slider is limited to 25-30 s,
   the start slider stops where the window would overrun the file. Set it, then
   check `Settings > Sound > Phone ringtone` and confirm the clip plays and is
   between 25 and 30 seconds.
4. With a paid plan, repeat on a **paid** track. With a free account, the paid
   track's ringtone action reports that a paid plan is required.
5. Confirm the previous custom clip disappears from `Ringtones` once a new one
   is set (the platform's own default is never deleted).
