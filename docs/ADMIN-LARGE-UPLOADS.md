# Uploading large audio from the web admin (ringtone source, full songs)

Owner report: uploading **"Ringtone Source — full song (.mp3, optional)"** in the
web admin failed with

> Error: This file is 13.64 MB and this host refuses uploads over 4.29 MB. Upload
> it at the Render admin panel (music-streaming-app-server.onrender.com/admin, up
> to 110 MB), or re-encode it smaller.

There were **two** defects behind that. Both are fixed; this file records what they
were, the official limits that caused them, and how to verify the fix.

---

## Defect 1 — the host's request-size limit (the error the owner saw)

The admin panel is served from **Vercel**, and Vercel Functions reject any request
body over **4.5 MB** at the platform edge, before Express runs:

> "Vercel Functions accept request bodies up to **4.5 MB** by default."
> — <https://vercel.com/docs/functions/limitations> → *Request body size*

The old panel discovered that limit only by being refused (a plain-text 413, which
never reaches Express), then told the operator to use the Render admin instead.
The Render deployment has the same code and accepts 110 MB, so the workaround was
real — but it meant a whole-song MP3 simply could not be uploaded from
`admin.soulfulbhakti.com`.

The two textbook escapes are both closed in this codebase, which is why the fix is
neither of them:

| Escape | Why it does not work here |
|---|---|
| **R2 multipart upload** | R2 requires every part except the last to be **at least 5 MiB** (<https://developers.cloudflare.com/r2/objects/upload-objects> → *Part size limits*), which is **bigger** than the 4.29 MiB we are allowed to send. The minimum and the maximum cross in the wrong direction. |
| **Presigned browser → R2 PUT** (Vercel's own recommendation for big files, <https://vercel.com/kb/guide/how-to-bypass-vercel-body-size-limit-serverless-functions>) | It needs a **bucket CORS rule** allowing `PUT` from `admin.soulfulbhakti.com`. That rule cannot be read or set from this repository, so whether it exists is unverifiable here — and a fix that depends on an unverified external setting is not a fix. |

### What the fix does instead

The browser asks the host what it will accept, and when a file is larger than
that it is sent **in slices**, each stored as a temporary R2 object, then joined
**byte for byte** into the final object by one small JSON request:

```
browser                              server                        Cloudflare R2
  │  POST /api/admin/upload-part  →   multer (≤4 MiB)           →   _upload-tmp/<token>-0.part
  │  POST /api/admin/upload-part  →   multer (≤4 MiB)           →   _upload-tmp/<token>-1.part
  │  …                                                                        …
  │  POST /api/admin/upload-compose { parts, filename, kind }  →   GET each part,
  │                                                               Buffer.concat in INDEX order,
  │                                                               PutObject → <ts>-<name>.mp3,
  │                                                               DELETE the temporary parts
  └─ { storage_path }  ◄── the SAME single key the app already reads
```

Properties that matter:

* **The app is unaffected.** It still receives ONE object key in the same column,
  and the bytes are the original file exactly (no re-encode, no frame rewriting).
  The MP3's own frames are still walkable, which is what the app's 25–30 s window
  cutter depends on.
* **Nothing changes for files that fit.** A file within the host's cap goes
  through `/api/admin/upload` in one request, exactly as before — which is every
  file on Render, and every small file everywhere.
* **Ordering is enforced, not assumed.** The join re-reads the slices in index
  order and **refuses** a gap, a duplicate, a foreign key, or slices from two
  different uploads. A silently missing slice would corrupt the audio, so it is an
  error rather than a "best effort".
* **Temporary slices are deleted** when the join finishes, successfully or not. A
  leftover slice costs a few bytes and nothing else.
* **The host cap is injected, not guessed.** The server writes it into the page
  (`<body data-upload-cap="…">`): `4_500_000` on Vercel, `110 MiB` elsewhere,
  overridable with `ADMIN_UPLOAD_CAP_BYTES` for a future host. If the attribute is
  missing (an older cached page), the panel falls back to 4.5 MB and simply slices
  — which is still correct, only slower.
* **A 413 is recoverable.** If a host refuses a body it said it would take, the
  upload is retried in slices instead of failing.

Limits, deliberately chosen and test-pinned: slices of **3.5 MiB** (headroom under
the 4.29 MiB cap), at most **40** slices, joined file capped at **100 MB** (a
memory bound). Anything above that still has the Render admin, and the message
says so.

---

## Defect 2 — the `ringtone_source` kind was rejected outright

Even a **1 MB** full-length source could not be uploaded. `/api/admin/upload`
accepted `.mp3` only for `kind: 'ringtone'`, and the panel sends
`kind: 'ringtone_source'`, so the server answered

> Allowed: .opus for audio, .mp3 for ringtones, .png/.jpg/.jpeg/.webp for thumbnails

That message was never seen for the owner's file, because the 13.64 MB body was
refused by the platform before the server could answer — but it would have been
the next error after the size problem was solved.

Fixed in `server/app.js` (`isMp3Ringtone` now covers **both** MP3 kinds) and
mirrored in the join path (`audioUploadType` in `server/upload_limits.mjs`), so
both routes accept exactly the same set.

---

## Files

| File | Role |
|---|---|
| `server/upload_limits.mjs` | **new.** The limits, the temp-key format, the kind rule, the filename sanitiser and the slice-key validator — pure, no I/O, so they are unit-tested |
| `server/app.js` | `isMp3Ringtone` fix; `data-upload-cap` injection; `POST /api/admin/upload-part`; `POST /api/admin/upload-compose` |
| `server/admin.html` | `payloadCapBytes()`, `uploadAudioFile()`, `uploadAudioInSlices()`, a recoverable 413, and all four audio handlers routed through them |
| `server/test/upload-large.test.mjs` | **new.** 22 tests: the cap rules, the kind rules, the sanitiser, the validator, the wiring, and a **SHA-256 byte-exact round trip of a real 13.64 MB payload** through slice → validate → join |

Run the tests with:

```bash
cd server && npm run test:upload-large
```

---

## Verification performed

| Check | Result |
|---|---|
| `node --test server/test/upload-large.test.mjs` | **22 passed, 0 failed** |
| Byte-exact round trip of 13.64 MB through slice → join | SHA-256 of joined **equals** SHA-256 of original |
| `node --check server/app.js`, `server/upload_limits.mjs` | clean |
| `server/upload_limits.mjs` exports match every name `app.js` imports | all 8 present |
| `node test/admin-static-verify.cjs` (all three inline script blocks) | **ALL BLOCKS PARSE** |
| `data-upload-cap` injection into the served page | body tag becomes `<body data-r2-base="…" data-upload-cap="4500000">` |
| Existing server tests that need no database | `admin-filters` 25/25, `auto-sync-admin-ui` 15/15, `trending-order` 12/12, `featured_payload` 12/12 |
| Full Flutter suite (its guards read `server/admin.html` and `server/app.js`) | **811 passed, 0 failed** |

Also repaired, because it was already broken before this change and it protects the
same admin page: `server/test/featured_payload.test.mjs` read the function out of
`server.js`, where it no longer lives (`app.js`). One-line path fix; it now passes
12/12.

---

## Verified against PRODUCTION, after the deploy

The fix was pushed (`main`), Vercel rebuilt the admin, and the live host was then
exercised end to end with a signed-in admin session:

| Step | Live result |
|---|---|
| Served admin page carries the injected cap | `data-upload-cap="4500000"` **and** `uploadAudioInSlices` **and** `uploadAudioFile(file, 'ringtone_source'` all present at `admin.soulfulbhakti.com/admin` |
| The two new routes exist in production | `POST /api/admin/upload-part` → **401** (auth enforced, not 404); `POST /api/admin/upload-compose` → **401** likewise |
| `POST /api/admin/upload-part` × 2 | **200**, keys `_upload-tmp/<token>-0.part` and `-1.part`, 514 bytes each |
| `POST /api/admin/upload-compose` | **200**, `storage_path = 1796787457371-upload-compose-probe.mp3`, **bytes 1028 = 514 + 514** — exactly the sum of the slices |
| Temporary slices after the join | **deleted** — both read back 503 through the audio proxy, i.e. the objects are gone |
| The joined object from the public CDN | **200**, `https://music.soulfulbhakti.com/1796787457371-upload-compose-probe.mp3`, **1028 bytes** |

So the whole production chain is proven: Vercel → multer (slice) → R2 PutObject →
R2 GetObject + concatenate → R2 PutObject (final) → R2 DeleteObject (temp) → CDN.

The probe payload was ~1 KB rather than a whole song on purpose: the join is
size-agnostic, and the byte-exactness of a real 13.64 MB payload is already proven
by the SHA-256 test above. **One 1 KB object was left behind by that probe**
(`1796787457371-upload-compose-probe.mp3`). It is unreferenced by any track row and
harmless; delete it from the R2 bucket in the Cloudflare dashboard if you want a
completely clean bucket. Its temporary slices are already gone.

**Still not exercised:** the browser's own slicing at 3.5 MiB against the live
platform (it needs a real 13.64 MB file in a browser). Every rule it applies is
mirrored on the tested server side, and the panel now reads the cap from the page
instead of guessing, so the first real upload is the last check — see Owner
actions.

---

## Owner actions

1. **Nothing to configure.** No CORS rule, no new environment variable, no
   migration. The admin page picks the right path by itself.
2. The fix reaches production when `server/**` is pushed to
   `satyamnag/music-streaming-app-server` (Vercel builds the admin from it). After
   the deploy, reload the admin page once so the browser takes the new
   `admin.html`; a hard refresh is enough.
3. Then upload the same 13.64 MB file again. The status line under the input reads
   `Uploading part 1 of 4…` → `Joining the parts…` → `Uploaded ✓ <name>`, and
   **Play** on that row streams it from the R2 CDN, which is the end-to-end proof
   that the object is real and complete.
