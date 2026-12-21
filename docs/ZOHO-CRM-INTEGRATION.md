# Zoho CRM Plus integration

How the Soulful Bhakti website and **Zoho CRM Plus** share data.

- Org: `org60101530978` (id `1507134000000020813`) on the **India** data centre
- API host: `https://www.zohoapis.in/crm/v8`
- Token host: `https://accounts.zoho.in/oauth/v2/token`
- Document map: the CRM API reference lives at
  <https://www.zoho.com/crm/developer/docs/api/v3/> (the older
  `/crm/api/docs/api/v8/*` URLs are dead and return 404)

---

## 1. What it does

| Direction | Website event | CRM object | Trigger |
|---|---|---|---|
| Website → CRM | A partner submits an application | **Lead** | `POST /api/partner/submit` |
| Website → CRM | An admin records a decision | **Lead** (updated) | `POST /api/admin/partners/:id/decision` |
| Website → CRM | An admin approves a partner | **Lead** (updated) | `POST /api/admin/partners/:id/approve` |
| Website → CRM | A web subscription is paid for | **Deal** | `POST /api/razorpay/verify` |
| Website → CRM | Someone sends the contact form | **Lead** | `POST /api/zoho/contact` (called by the website) |
| CRM → Website | A CRM user changes a Lead's status | partner application status | `POST /api/zoho/webhook` (Zoho's Notification API) |

---

## 2. Where it lives in the code

| File | Role |
|---|---|
| `server/libs/zohoCrm.mjs` | The client. Token refresh, request/retry, field sanitising, the mappers, webhook registration. |
| `server/libs/contactIngest.mjs` | The contact form's trust boundary: payload allowlist, Turnstile verification, hostname check. |
| `server/test/zoho-crm.test.mjs` | 32 unit tests for the client. No network, no account. |
| `server/test/contact-ingest.test.mjs` | 15 unit tests for the contact ingest. No network, no account. |
| `server/partner_routes.mjs` | Partner → Lead hooks + `POST /api/admin/zoho/resync`. |
| `server/app.js` | `secrets`, the three CRM routes, the subscription → Deal hook. |
| `server/libs/awsSecrets.mjs` | Maps the internal secret names to the account's `zoho/*` names. |
| `D:\Soulful Bhakti\_tools\zoho_get_refresh_token.ps1` | Builds the consent URL, exchanges the code, stores the token. |
| `D:\Soulful Bhakti\_tools\zoho_store_secrets.ps1` | Writes the four secrets to Secrets Manager and proves them. |
| `D:\Soulful Bhakti\_tools\zoho_e2e_verify.mjs` | End-to-end proof against the live CRM. |
| `D:\Soulful Bhakti\_tools\zoho_register_webhook.ps1` | Registers the CRM → website webhook (run AFTER the deploy). |

---

## 3. The safety contract

These are the properties the unit tests pin down. Read this section before
changing anything in `libs/zohoCrm.mjs`.

1. **Off by default.** Nothing happens unless `ZOHO_CRM_ENABLED=1` **and** the
   credentials are present. A deployment that has not opted in behaves exactly
   as it did before.
2. **Never throws.** Every public method resolves to `{ ok, ... }`. A CRM
   outage, a bad token or a DNS failure cannot break a partner application, a
   payment or an admin decision.
3. **Never blocks.** The website → CRM calls are fire-and-forget **after** the
   response is sent. The buyer is never delayed by the CRM.
4. **Never logs a secret.** Only names, lengths and short error codes.
5. **Allowlist, not denylist.** The mappers (`partnerToLead`,
   `subscriptionToDeal`) name every field they may send. There is no generic
   "send this object" path, so a field cannot leak by being added to a row.
   **Aadhaar numbers, PAN numbers, dates of birth, gender, home addresses and
   uploaded KYC documents are never sent to Zoho.** The partner lookup even
   restricts the SQL `select` to the nine columns the mapper may use.
6. **Metadata-validated.** A field Zoho does not know, a value longer than the
   field allows, and a picklist value the org does not permit are **dropped**,
   not sent. A write that Zoho would reject is never attempted.
7. **Idempotent.** A Lead is looked up by email (COQL) before it is written, so
   a repeated submission updates the same Lead instead of creating a second one.
8. **The CRM cannot approve.** Only the admin portal can approve a partner.
   The CRM can mark an application `rejected` or `under_review`, and only while
   the application is still open.

---

## 4. Field mapping

### Partner application → Lead

| Website column | Lead field | Note |
|---|---|---|
| `legal_name` | `First_Name`, `Last_Name` | split on the first space |
| `email` | `Email` | also the idempotency key |
| `phone` | `Phone` | max 30 chars |
| `city` | `City` | |
| `legal_name` | `Company` | |
| — | `Description` | contains `SB-PARTNER:<uuid>` + the status + applicant/entity type |
| `status` | `Lead_Status` | mapped through `PARTNER_STATUS_TO_LEAD_STATUS` |
| — | `Lead_Source` | `ZOHO_LEAD_SOURCE`, default `Web Research` |

Status mapping (every target value exists in the org's `Lead_Status`
picklist, verified live):

| Website status | CRM `Lead_Status` |
|---|---|
| `submitted` | `Pre-Qualified` |
| `under_review`, `needs_info` | `Not Contacted` |
| `approved` | `Contacted` |
| `rejected` | `Lost Lead` |
| `withdrawn` | `Junk Lead` |

### Subscription → Deal

| Website value | Deal field |
|---|---|
| plan slug + customer email | `Deal_Name` |
| amount | `Amount` |
| — | `Description` (plan, customer, subscription id) |

### Contact form → Lead

A website enquiry becomes a **Lead**, which is what Zoho's own web capture forms
create: an unqualified enquiry is exactly a Lead, and the sales team works the
Leads module.

| Form field | Lead field |
|---|---|
| name | `First_Name` + `Last_Name` (the last word is the surname) |
| email | `Email` |
| phone (optional) | `Phone` |
| company (optional) | `Company` |
| topic | inside `Description` |
| message | inside `Description` |
| — | `Lead_Status` = `Not Contacted` |
| — | `Lead_Source` = `ZOHO_CONTACT_LEAD_SOURCE` (default `Web Research`) |

The Description is the message, then a separator, then the topic, the page it
came from and the time it arrived. A Lead is looked up **by email** first, so
the same person writing twice updates one Lead rather than creating two.

**Nothing sensitive can be sent.** The form asks for a name, an email, an
optional phone and company, a topic and a message. There is no field for an
Aadhaar number, a PAN, a date of birth or a document, and both the website and
this service validate against an allowlist, so a crafted payload cannot smuggle
anything extra into the CRM.

---

## 4b. The contact form's trust boundary

The website posts to `POST /api/zoho/contact`. This service is where the human
check happens, and the order is deliberate:

1. **The CRM integration must be on** — otherwise 503 and nothing is written.
2. **`TURNSTILE_SECRET_KEY` must exist** — otherwise 503. Fail closed: no
   secret means no verification, and no verification means no write.
3. **The payload is validated** against the allowlist in
   `server/libs/contactIngest.mjs`.
4. **The Turnstile token is verified** with Cloudflare's Siteverify API, and the
   token's hostname must be one of ours.
5. **Only then** is a Lead written.

**Why the token is verified HERE and not on the website.** A Turnstile token is
redeemed exactly once (Cloudflare's own rule), so exactly one service may check
it. This one, because this is where the CRM write happens; checking it in both
places would make the second check fail with `timeout-or-duplicate`. It also
means the website needs **no CRM credential at all** — the four Zoho secrets
stay in this service, in AWS Secrets Manager.

**`TURNSTILE_SECRET_KEY` is the website's own Turnstile secret** — the same
value the site already holds in its environment. Copy it from the website's
deployment settings into this service's deployment settings.

The per-IP limit is a **coarse abuse floor**, not the boundary: the key is the
visitor address forwarded by the website, which a caller could forge. The real
boundary is the single-use Turnstile token, which only a human can obtain.

---

## 5. The CRM → website direction

Zoho's Notification API posts to `POST /api/zoho/webhook`.

**The trust boundary:** Zoho signs nothing. The only thing that proves a
callback came from Zoho is the shared `token` registered with the webhook,
which Zoho echoes back on every notification. It is compared in constant time
(`crypto.timingSafeEqual`), and a request without it changes nothing.

The token lives in Secrets Manager as `zoho/webhook-token` (Zoho caps it at 50
characters; the client refuses to register a longer one).

What a Lead change may do:

| CRM `Lead_Status` | Website decision |
|---|---|
| `Lost Lead`, `Junk Lead` | `reject` |
| `Contacted`, `Attempted to Contact`, `Contact in Future`, `Pre-Qualified`, `Not Contacted` | `under_review` |
| `Not Qualified` | **nothing** (a judgement, not a decision) |
| any | **never `approved`** |

**The echo guard.** This integration writes a `Lead_Status` of its own
(`submitted` → `Pre-Qualified`, `needs_info` → `Not Contacted`, …), and Zoho then
fires the webhook for **our own write**. A CRM value that is exactly the value
we would have written for the current website status is therefore **ignored**.
Without that guard every submitted application would immediately become
`under_review`, and a `needs_info` application — which is waiting for documents
from the applicant — would be silently downgraded and lose its meaning.

A real edit by a sales user (any other value) is applied.

The change is applied through the sanctioned `partner_decide` SQL function, not
by writing the column directly. That means it is validated, it writes the audit
row (`actor = 'zoho-crm'`), and it schedules the purge exactly like an admin
decision. A closed application is never reopened: the webhook only acts while
the website status is one of `draft`, `submitted`, `under_review`, `needs_info`.

The rules live in `libs/zohoCrm.mjs` (`decideFromCrmLeadStatus`) so they are
unit tested rather than living in the route handler.

---

## 6. Credentials

| Secret | AWS Secrets Manager (`ap-south-1`) | Env fallback | Secret? |
|---|---|---|---|
| client id | `zoho/client-id` | `ZOHO_CLIENT_ID` | yes |
| client secret | `zoho/client-secret` | `ZOHO_CLIENT_SECRET` | yes |
| refresh token | `zoho/refresh-token` | `ZOHO_REFRESH_TOKEN` | yes |
| webhook token | `zoho/webhook-token` | `ZOHO_WEBHOOK_TOKEN` | yes |
| — | — | `ZOHO_CRM_ENABLED` | no (a flag) |
| — | — | `ZOHO_API_DOMAIN` | no |
| — | — | `ZOHO_ACCOUNTS_DOMAIN` | no |
| — | — | `ZOHO_WEBHOOK_BASE_URL` | no |
| — | — | `ZOHO_LEAD_SOURCE` | no |

Resolution order is the same as every other credential in this service:
**AWS Secrets Manager → Supabase Vault → environment → absent (fail closed).**

The OAuth client is a **Server-based Applications** client, because the
integration runs on the admin server rather than in a browser. Its registered
redirect URI is `https://admin.soulfulbhakti.com/api/zoho/oauth/callback`.

### Scopes (narrow on purpose, no `modules.ALL`)

```
ZohoCRM.modules.leads.CREATE,UPDATE,READ
ZohoCRM.modules.deals.CREATE,UPDATE,READ
ZohoCRM.modules.contacts.CREATE,UPDATE,READ
ZohoCRM.notifications.ALL
ZohoCRM.settings.fields.READ
ZohoCRM.settings.modules.READ
ZohoCRM.coql.READ
ZohoCRM.org.READ
```

`ZohoCRM.notifications.ALL` is the only group scope, and it covers the
**notification channels only** — it can register, list, refresh and remove this
org's webhook channels, and it cannot touch a single record. There is **no
delete scope** for records: a wrong write cannot delete a partner record, and
a test record has to be removed by hand in the CRM UI.

### The webhook has to be refreshed

A Zoho notification channel lives for at most one day (the registration asks
for ~23 hours). When it lapses, Zoho simply stops posting and **nothing fails
outwardly** — the CRM looks connected and no status ever changes again. So
the channel is refreshed automatically:

- **`.github/workflows/zoho-webhook-refresh.yml`** runs `server/tools/zoho_refresh_webhook.mjs` **daily** (03:23 UTC). It re-registers the SAME numeric channel id with a fresh expiry, which extends the existing channel rather than adding subscriptions.
- The job needs no GitHub secrets of its own: it reads the four Zoho secrets from AWS Secrets Manager with the AWS credentials the repository already carries, and it uses the preinstalled AWS CLI plus the built-in `fetch`, so CI needs no `npm install` and there is no dependency that can break it.
- It can also be run by hand at any time:
  ```bash
  node server/tools/zoho_refresh_webhook.mjs
  ```

`MODE=disable` on the standalone script removes the channel instead.

### Rotating the token

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Soulful Bhakti\_tools\zoho_get_refresh_token.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Soulful Bhakti\_tools\zoho_store_secrets.ps1"
```

The first builds the consent URL (with the scopes above), waits for the
operator to click **Allow**, exchanges the one-time code and writes the new
refresh token to the file; the second pushes it to Secrets Manager and proves
it with `GET /crm/v8/org`.

---

## 7. Deployment order (important)

The webhook must NOT be registered before the code is deployed, or Zoho will
post to a route that does not exist yet.

1. Push `server/**` to `satyamnag/music-streaming-app-server` (that is the
   repository Vercel builds `admin.soulfulbhakti.com` from).
2. Set `ZOHO_CRM_ENABLED=1` and `ZOHO_WEBHOOK_BASE_URL=https://admin.soulfulbhakti.com`
   in the deployment environment.
3. For the **contact form** only, also set `TURNSTILE_SECRET_KEY` to the
   website's own Turnstile secret. Until that is set the endpoint refuses every
   submission (fail closed) and the form tells the visitor to email instead —
   so the site keeps working either way.
4. Confirm `GET /health/auth` still answers and the boot log says
   `[zoho] enabled: partner applications and subscriptions sync to CRM`.
5. **Then** register the webhook:
   ```bash
   powershell -NoProfile -ExecutionPolicy Bypass -File "D:\Soulful Bhakti\_tools\zoho_register_webhook.ps1"
   ```

---

## 8. API facts verified against the live CRM (2026-12-21)

These are not assumptions; each was checked with a live call.

| Fact | Detail |
|---|---|
| Auth header | `Authorization: Zoho-oauthtoken <access_token>` |
| Token refresh | `POST https://accounts.zoho.in/oauth/v2/token`, `grant_type=refresh_token` → `{ access_token, expires_in, scope }` |
| Read records | `GET /crm/v8/{Module}?fields=a,b&limit=N` — **`fields` is mandatory** in CRM Plus |
| Query records | `POST /crm/v8/coql?fields=...` with body `{"select_query":"select ... from ... where ..."}`, JSON **without a byte-order mark**, and a **WHERE clause is required** |
| Create records | `POST /crm/v8/{Module}` body `{"data":[{...}]}` — `Last_Name` is mandatory for Leads |
| Update records | `PUT /crm/v8/{Module}/{id}` body **`{"data":[{...}]}`** — a bare object is rejected with `MANDATORY_NOT_FOUND` |
| Created id | The new id is at `data[0].details.id`, **not** `data[0].id` |
| Field metadata | `GET /crm/v8/settings/fields?module={Module}` → `data_type`, `length`, `pick_list_values` |
| `pick_list_values` | CRM Plus returns **`[]`** for non-picklist fields. An empty array is truthy in JavaScript, so it must be normalised to `null` or every text field is silently dropped. (This bug cost a real record before it was caught.) |
| `?email=` filter | **Ignored** by CRM Plus — it returns every record. Lookups must use COQL. |
| Webhook registration | `POST /crm/v8/actions/watch` body `{ watch: [{ channel_id, events, notify_url, token }] }`; the `token` is echoed back on every callback and must be ≤ 50 characters |
| `channel_id` | **Must be a NUMBER.** A text id is rejected with `INVALID_DATA` — *"expected_data_type: bigint"*. |
| `channel_expiry` | Must be a **datetime with a timezone offset** (`2026-12-22T16:04:50+05:30`); the ISO `Z` form is rejected with *"expected_data_type: datetime"*. Zoho allows at most one day and **defaults to one hour** — so a channel must be refreshed, or the callbacks stop silently. |
| Deleting a channel | `DELETE /crm/v8/actions/watch?channel_ids=<id>` — the parameter is plural, and it needs the `ZohoCRM.notifications.DELETE` scope. |
| Reading a channel | `GET /crm/v8/actions/watch?channel_id=<id>` — needs `ZohoCRM.notifications.READ`. |
| Accounts rate limit | `https://accounts.zoho.in/oauth/v2/token` answers `{"error":"Access Denied","error_description":"You have made too many requests continuously..."}` after too many refreshes. Each new process costs one refresh, so scripts should reuse a single token. |
| Modules in this org | Leads, Contacts, Accounts, Deals, Activities, Tasks, Events, Calls, Products, Quotes, Sales_Orders, Invoices, Campaigns, Cases, Documents, Forecasts, plus custom `talents`, `artists`, `sponsorships`, `content_calendar` |

---

## 9. Operating it

**Re-sync a partner application** (if the CRM was down when it was submitted):

```bash
curl -X POST https://admin.soulfulbhakti.com/api/admin/zoho/resync \
  -H 'Content-Type: application/json' -b '<admin session cookie>' \
  -d '{"partnerId":"<uuid>"}'
```

It accepts up to 50 ids and reports what happened to each.

**Check the boot log:**

```
[zoho] enabled: partner applications and subscriptions sync to CRM
[zoho] lead updated for partner <uuid>
[zoho] deal created for subscription <id>
```

A failure is logged as a short code only, e.g. `[zoho] lead sync failed for
partner <uuid>: OAUTH_SCOPE_MISMATCH`.

**Prove the credential end to end:**

```bash
node "D:\Soulful Bhakti\_tools\zoho_e2e_verify.mjs"
```

This creates one clearly-marked test Lead and reads it back. It has no delete
scope, so the record stays; delete it in the CRM UI afterwards.
