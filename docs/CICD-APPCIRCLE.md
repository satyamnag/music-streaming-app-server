> **RETIRED (2026-12-05).** The owner does not use Appcircle and never will, so
> .github/workflows/appcircle-distribute.yml has been deleted. Its workflow_run
> trigger fired it automatically after every Android Release Build and it failed
> every time (the two AC_* secrets were never created in the satyamnag repo), which
> put a red mark on main for a service nobody uses. The AWS secrets under
> ppcircle/ are left in place - they are the owner's resource - but nothing reads
> them any more. This document is kept for history only; the supported distribution
> path is the artifact the release workflow uploads.

# CI/CD: Appcircle standing rule and verified integration facts

## Standing rule (set by the product owner)

For **any CI/CD task**, use **Appcircle** unless the request explicitly names another
service (GitHub Actions, GitHub Copilot, etc.). This applies to builds, signing,
distribution, store publishing and any automation around them.

GitHub Actions remains in place where it already exists and works; it is not to be
removed as a side effect of adopting Appcircle. New CI/CD work goes to Appcircle.

## Credentials: where they live

Never in a file, never in git, never in chat.

| Name | Where | Purpose |
|---|---|---|
| `appcircle/personal-access-key` | AWS Secrets Manager, `ap-south-1` | exchanged for a session token (`POST /auth/v3/token`) |
| `appcircle/api-key` | AWS Secrets Manager, `ap-south-1` | organization API key |
| `AC_PERSONAL_ACCESS_KEY` | GitHub repo secret, `satyamnag/music-streaming-app-server` | so GitHub Actions can hand artifacts to Appcircle. **Moved on 2026-12-05**: the secret used to live in `FAMERELAY/SB-Android-App`, and repository secrets do not travel between repos — re-create it in the satyamnag repo before using this workflow |
| `AC_API_KEY` | GitHub repo secret, `satyamnag/music-streaming-app-server` | same, alternate credential (same move note) |

Both pairs were created from the temporary file the owner supplied, verified readable,
and **the plaintext temp file was deleted** afterwards.

## Verified against the live API (2026-12, this repo)

| Fact | Evidence |
|---|---|
| Session token exchange works | `POST https://auth.appcircle.io/auth/v3/token` with `personalAccessKey` → **HTTP 200**, `Bearer`, `expires_in=86400` |
| `AC_API_KEY` is **not** accepted as a bearer token | `GET /distribution/v2/profiles` with `Authorization: Bearer <api key>` → **401** |
| The Personal Access Key works | same call with the exchanged token → **HTTP 200** |
| Organization is reachable | body `[]` (empty list), not an error |
| **No distribution profile exists yet** | `GET /distribution/v2/profiles` → `200` with `[]` |
| No app / workflow configured yet | profiles empty; no app id known |

Consequence: **nothing can be uploaded to Appcircle until a distribution profile
exists.** That is a one-time setup step.

## Deliberately not guessed

The binary-upload and profile-creation endpoint shapes were **not** confirmed in this
session: `web_search` failed with an upstream 401 and the OpenAPI spec is not served at
`/openapi/swagger.json`, `/openapi/index.yaml` or `/openapi/openapi.json` (all 404).
Rather than invent an endpoint, the next session must confirm them from
`https://api.appcircle.io/openapi/index.html` (interactive spec) or the docs before
writing any request.

## Next steps, in order

1. Create a **distribution profile** in Appcircle (Testing Distribution → add profile).
   Either do it in the UI, or authorise me to create it through the API once the create
   endpoint is confirmed from the spec.
2. Confirm the upload endpoint from the OpenAPI page, then add a GitHub Actions job that
   uploads the already-built `app-stable-release.apk` / AAB to that profile, authenticating
   with `AC_PERSONAL_ACCESS_KEY`.
3. Prove it end to end: one real upload, one tester link, artifact visible in Appcircle.
4. Only after that, consider moving the *build* itself into Appcircle (compare build time,
   output, signing identity against the current GitHub Actions build before switching).

## Safety rules for this integration

- Least privilege: the API key is organization-scoped; the PAT is the owner's identity and
  must be rotated if ever exposed (Organization → Security).
- The keystore, `key.properties`, `.env` values and any Google Play service-account JSON
  belong in Appcircle's own UI (Signing Identities / Environment Variables / Publish),
  never in a repository file or in chat.
- Tokens are exchanged on demand and never written to disk.
