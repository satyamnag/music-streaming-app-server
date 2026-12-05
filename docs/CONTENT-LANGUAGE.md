# Content language: which bhajans the home screen shows

Owner request: let the listener pick **all languages or one particular language**,
and show only that language's content. The recommended shape — a single choice on
first run, changeable later — is what is implemented.

## The decision: Approach 1 (first-time choice, switchable)

Chosen over "show every language inline with a switcher" because:

* one decision, once, keeps the home screen focused on what the listener came for;
* it does not grow worse as languages are added (the inline pattern adds a row of
  chips, a banner per language and a busier feed for every new language);
* it is reversible: the same dialog is one tap away in Settings.

## What the listener sees

1. **First run**, once the catalogue has actually loaded: *"Choose your preferred
   language"* — **All languages** plus one row per language in the catalogue, each
   with its native script (Telugu → తెలుగు).
2. **Home** then shows that language's tracks only: newest arrivals, top trending,
   albums, the "<Language> Songs" shelves and the specials carousels all follow,
   because they are all built from one filtered list.
3. **A selector chip on the home wallpaper** (top right, under the logo row) shows
   the current choice — `All`, or the language's own script such as `తెలుగు` — and
   opens the same dialog. This is the always-available entry point: it answers
   "why am I seeing only these bhajans?" without a trip to Settings, and it sits on
   its own line so the 72dp wordmark, search and the bell keep their room on a
   360dp phone.
4. **Settings → Content → "Show bhajans in"** shows the current choice and reopens
   the same dialog. This is deliberately a SEPARATE section from *Language &
   Country*, which sets the app's own UI language — a listener may read English
   menus and want only Telugu bhajans.

All three open ONE dialog, so the options and the storage rule cannot drift apart.

### The new-user path
A fresh install (and therefore a new sign-up) has no `contentLanguageDecided` flag,
so the dialog appears the first time the home screen has a loaded catalogue — the
first screen a new listener can actually act on. It is never shown again after a
choice, and answering "All languages" counts as a choice.

## Rules that keep it safe

| Rule | Why |
|---|---|
| Unset = **all languages** | A build shipped before anyone chooses behaves exactly as it does today. Nothing filters until a listener decides. |
| **An empty result returns everything** | A stored language that no longer exists (renamed by an admin, track removed, old preference) would otherwise blank the home. Showing all is the honest degradation, and Settings still displays what is stored so it can be corrected. |
| The prompt only opens **after the catalogue loads** | On a cold start or with no connection the home screen paints as before; the prompt waits rather than blocking the first frame. |
| `contentLanguageDecided` is stored **separately** from the value | "I chose All languages" must not look like "never asked", or the prompt would return on every launch. |
| Only `homeSectionsProvider` filters | `homeTracksProvider` stays complete, so a shared deep link, search, the library and the player still resolve tracks in any language. |
| Local files carry no catalogue language | They are not shown under a chosen language, which is the truthful answer. |

## Storage

`SharedPreferences` via `KVStoreService` (`contentLanguage`,
`contentLanguageDecided`), **not** a column on the Drift preferences table: that
would need a schema version bump, a migration step, regenerated `database.g.dart`
and a new `drift_schemas` snapshot, which the release workflow verifies — a lot of
blast radius for one nullable string. `kv_store.dart` already sets this precedent
for `analyticsConsent`. The accessors are null-safe so widget tests that build the
home screen without `main()` see "no preference" instead of crashing.

## Files

| File | Role |
|---|---|
| `lib/provider/content_language/content_language_provider.dart` | the preference notifier, the pure filter, the language list |
| `lib/modules/home/sections/content_language_picker.dart` | the dialog (first run AND Settings), native labels |
| `lib/pages/settings/sections/content_language.dart` | the Settings row |
| `lib/pages/home/home.dart` | opens the prompt once, after the catalogue loads |
| `lib/provider/home_tracks/home_tracks.dart` | applies the filter in one place |
| `test/content_language_test.dart` | 16 tests: the rule, the fallback, the storage, the labels |

## Not done (deliberate)

* No filtering of **search** — a listener searching a title expects to find it.
* No filtering of **library/likes/playlists** — that is the listener's own content.
* No "language" concept in the admin beyond the existing `tracks.language` field;
  adding Hindi or Tamil there makes the option appear in the picker with no client
  change, because the list is derived from the catalogue.
