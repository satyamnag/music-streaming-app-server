# Admin Referrals → View: dated Day / Week / Month breakdown

In the admin panel's **Referrals & affiliate customers** view, clicking **View**
on an affiliate now opens their existing referred-customers drill-down **with a
dated breakdown above it**, matching the paid-user account card on the web.

## What is shown

```
Breakdown                               [ Day ] Week  Month
DATE                  FRIENDS JOINED  TOTAL EARNED  AWAITING SETTLEMENT
Sat, 02 Jan 2027                  0          ₹0                 ₹0
Mon, 23 Nov 2026                  0         ₹51                ₹51
Thu, 19 Nov 2026                  1          ₹0                 ₹0
Wed, 18 Nov 2026                  8          ₹0                 ₹0
Mon, 16 Nov 2026                  1         ₹51                ₹51
```

- **Day** = weekday + calendar date; **Week** = Monday–Sunday date range;
  **Month** = month + year. Dates use the admin browser's local timezone and the
  note shows the timezone name; weeks start Monday.
- The **current period** is always listed with honest zeros even when it has no
  activity; every period with activity is listed newest-first.
- **Friends joined** counts unique referred users by `attributed_at`
  (`referral_attributions.created_at`). A friend with more than one commission
  row (for example a Play and a web credit) is still counted once.
- **Total earned** sums every `commission_amount` by `credited_at`
  (`commissions.created_at`), all statuses.
- **Awaiting settlement** sums only `commission_status = 'pending'` on the same
  commission date.
- The sum of all breakdown rows reconciles with the affiliate row's
  `friends_joined`, `total_amount` and `pending_amount` (verified against the
  supplied screenshot data: 10 friends / ₹102 / ₹102).

## Implementation

Only `server/admin.html` changed (no API, SQL, migration, or Android app files):

- `buildReferralBreakdown(rows, grouping, now)` — local calendar-period
  aggregation from the rows already returned by
  `GET /api/admin/referrals/:referrerId` (`admin_affiliate_referrals`).
  Paise-based sums avoid floating-point drift; invalid/missing dates/amounts are
  ignored; the current period is always appended.
- `referralBreakdownHtml()` / `renderReferralDetail()` — renders the
  Day/Week/Month tabs and table plus the existing referred-customers table.
- `openReferralDetail()` — keeps a request sequence so a slow earlier View
  response cannot overwrite a later selection; resets the breakdown to Day.
- `setReferralBreakdownGrouping()` / `closeReferralDetail()` — switch tabs and
  clear state/HTML safely.
- **Existing bug fixed while wiring View:** the View button previously embedded
  `JSON.stringify(...)` values inside a double-quoted HTML `onclick`, producing
  malformed markup (`onclick="openReferralDetail("user_...")"`), so clicks could
  not run the detail handler. The button now calls
  `openReferralDetailAt(<row index>)`, which reads the already-loaded
  `referralRows` array; no user-controlled value is interpolated into HTML or
  JavaScript. This also removes an attribute-injection vector.
- Read-only; existing admin authentication (`requireAdmin`) and the existing
  per-affiliate API are unchanged.

## Verification

- New `server/test/referral-breakdown.test.cjs` — 7 tests against the **real**
  inline functions extracted from `server/admin.html`:
  - screenshot day layout + exact current/historical dates and values;
  - Monday–Sunday weeks;
  - month grouping;
  - duplicate friend rows with multiple commissions;
  - empty/invalid data and current-period zeros;
  - local midnight boundaries;
  - tab/table/render wiring.
- New `server/test/referral-breakdown.e2e.cjs` — 22 real-browser checks using
  the actual `admin.html` and mocked API responses: opens Referrals via the real
  nav button, clicks **View**, verifies Day/Week/Month tabs, all screenshot day
  rows/values, totals reconciliation, week and month rows, current-period zeros,
  and Close clearing the drill-down. Browser timezone in verification:
  `Asia/Calcutta`.
- Existing `node test/admin-static-verify.cjs` (inline script syntax) and
  `node test/admin-filters.test.cjs` (25 filters tests) still pass.
- Run:
  - `node test/referral-breakdown.test.cjs`
  - `node test/referral-breakdown.e2e.cjs`
  - `node test/admin-static-verify.cjs`
  - `node test/admin-filters.test.cjs`

No production data, API, database schema, or admin credentials were changed.
