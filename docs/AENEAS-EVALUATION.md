# Aeneas evaluation for sync lyrics — and what the language model adds

**Status:** rejected. The current deterministic pipeline remains the timing source.
**Nothing was written to the database.** Evaluated 2026-11-02 on *Gopala Baala*
(`9f2a7923-142f-49e5-bd3b-bff886b8d7a5`, 454 s).

## Why this was tested rather than assumed

Requested: use [aeneas](https://github.com/readbeyond/aeneas) to build the three
sync-lyric SRTs for Gopala Baala and make them 100% correct.

## Official facts, from the sources

| Fact | Source |
| --- | --- |
| Version 1.7.3, dated **2017-03-15**; licence **AGPL v3** (strong copyleft) | https://github.com/readbeyond/aeneas |
| Requires Python 2.7 / 3.5+, **ffmpeg** and **eSpeak**; only Debian 64-bit + Python 2.7/3.5 officially supported | same README → System Requirements |
| **"Confirmed working on 38 languages"** — AFR, ARA, BUL, CAT, CYM, CES, DAN, DEU, ELL, ENG, EPO, EST, FAS, FIN, FRA, GLE, GRC, HRV, HUN, ISL, ITA, JPN, LAT, LAV, LIT, NLD, NOR, RON, RUS, POL, POR, SLK, SPA, SRP, SWA, SWE, TUR, UKR. **Telugu is not among them.** | same README → Supported Features |
| Limitations: **"Audio is assumed to be spoken: not suitable for song captioning"** | same README → Limitations |
| PyPI publishes **source tarballs only — no wheels at all**, so it must compile from source | https://pypi.org/simple/aeneas/ |
| How it works: synthesise the text with a TTS engine, then DTW over MFCCs against the audio. A *monotone* fragment sequence, each fragment getting one contiguous slice. | README → How it works / Goal |

The last point is structural: aeneas assigns **one slice per text fragment, in
order**. The plain lyrics list the refrain once; the recording sings it **eight
times**. A monotone aligner cannot represent that, no matter how good the audio
matching is.

## What was actually run

`.github/workflows/aeneas-poc.yml` (job `aeneas attempt`), read-only, on
`ubuntu-22.04` with Python 3.7 and `espeak` + `libespeak-dev` + `ffmpeg`:

- `pip install numpy<1.22 && pip install aeneas==1.7.3.0` → **compiled and installed
  successfully** ("Successfully built aeneas").
- `python -m aeneas.diagnostics` → **exit 0**, `ffmpeg OK`, `espeak OK`.
- `task_language=te` → **exit 1**:
  `Unexpected error while executing task : Language 'te' is not supported by the selected TTS engine`
- `task_language=eng` (forced, over Telugu text) → **exit 0**, produced 20 cues.

So aeneas **cannot align Telugu at all**; it only ran when lied to about the language.

## Measured result against the shipped timeline

Same coverage / suspect tests used for certification:

| | aeneas (`eng`) | shipped pipeline |
| --- | --- | --- |
| cues | 20 | 50 (36 sung + 14 music) |
| sung cues for a refrain sung 8× | **20** | 36 |
| cues containing **no** sung words | **2** | 0 |
| **suspect** cues | **20 of 20** | **0 of 36** |
| mean anchored-onset coverage | **0.2093** | **0.9341** |
| gaps / overlaps | 0 | 0 |
| runs to the track end (454 s) | 454.56 s | 454.00 s |

Every single aeneas cue is suspect, and its accuracy is roughly one fifth of the
shipped timeline. Typical failure:

```
aeneas cue 1   0.00 –  9.36 s  pallavi          (audio here is instrumental; the
                                                 first sung word is at 20.82 s)
aeneas cue 4  46.28 – 62.36 s  "opika naavai"   (actually sung at 59.00 s)
```

## What the language model adds — this part is a genuine improvement

`openai_verify_timeline.mjs` asks `gpt-4o-mini` (official `/v1/responses` with
strict JSON schema, the contract already used by
`server/libs/openaiLyricSecondOpinion.mjs`) **which measured segment sings each
lyric line**, and it may only choose among segments we supply — it is never asked
to invent timing.

Result on the shipped timeline: **20 of 20 lyric lines agree (100%)**.

```
agrees L 0 model seg 0 @20.8s   ours [0,2,6,10,16,22,28,34]   gopaala baala govinda naamaa
agrees L 3 model seg 5 @59.0s   ours [5,9]                    opika naavai okasaari raavaa
agrees L19 model seg 33 @411.9s ours [33]                     tiruvenkatesaa thappincha raavaa
```

This is an **independent** confirmation of the shipped artifact from a different
kind of model. It is adopted as a verifier (evidence in the certification record),
never as a timing source: earlier measurement in this project showed the model can
say *which* segment sings a line but returns the whole segment span, not a boundary.

## Decision

1. **Do not adopt aeneas.** It cannot process Telugu, its own documentation says it
   is unsuitable for songs, it has had no release since 2017, it ships only source
   tarballs, and its output measures 0.21 vs 0.93 coverage against what we ship.
2. **Keep the deterministic pipeline** as the single timing source.
3. **Adopt the language model as an independent verifier**, and record its 20/20
   agreement in the certification for this track.

## Licensing note (safety, not performance)

aeneas is **AGPL v3**. Running it as an offline build tool is one thing; linking or
bundling it into a distributed product would impose AGPL obligations on the whole
work. That alone is a reason to keep it out of the shipping pipeline.

## Reproduce

```bash
gh workflow run aeneas-poc.yml -f ids=9f2a7923-142f-49e5-bd3b-bff886b8d7a5
# artifacts: aeneas-evaluation (log + aeneas-eng.srt), openai-verification
```

Read-only: neither job writes to the database.
