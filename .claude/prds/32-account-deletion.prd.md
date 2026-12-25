# [32]: Account deletion

**Depends on:** [33]: Pairing lifecycle (`leave_pair` and `ended_at`), [34]: Pair scoping and purge (the `pair_id` scoping and the `purge-ended-pairs` Edge Function), [36]: Sign in with Apple, [38]: Settings sheet and avatar button (the Settings sheet its row goes in), and [44]: Spike: storage.remove paths per call (the chunk size for its storage delete). **Blocks:** public App Store release.

App Store Guideline 5.1.1(v) says an app that lets people create an account must also let them delete it from inside the app. When the account was made with Sign in with Apple, the app must also revoke the Apple token. This ticket adds **Settings › Delete account**. You can only delete while unpaired: leave your pair first, then delete. Deleting removes your account and everything you made.

## Summary
- A destructive Settings row (disabled while paired, with the hint "Leave your pair first to delete your account") opens a confirm dialog, then asks you to Sign in with Apple once more. That gives a fresh `authorizationCode`, which revoking needs.
- The new `delete-account` Edge Function, using the service role:
  1. exchanges the code at `https://appleid.apple.com/auth/token` and revokes the token at `/auth/revoke`;
  2. refuses with `still_paired` if the user has an active pair; otherwise purges **right away** the content of every ended pair still in its 7-day window: rows and storage files;
  3. deletes the auth user. That cascades to `profiles`, `pairs`, `pair_invites`, `devices`, `calls`, `notes` and `sounds`.
- The app clears its local data with the same reset as leaving and sign out, then shows the Welcome screen.

**Why the purge has to happen in the function.** Every table cascades from `profiles` (`supabase/migrations/20261019102934_init.sql`). Deleting the user removes the `pairs` row, so the 7-day `purge-ended-pairs` job could no longer find that pair's storage files, and the files would be left behind for good. The function must delete the files first, then the user.

## Users
- **Primary:** anyone with an account who wants it gone.
- **Not for:** Debug seed users. The row still shows in Debug, but the Apple step is skipped for seed users.

## Scope
**MVP**
- Settings "Delete account" row, a confirm dialog, then re-authenticating with Sign in with Apple
- `supabase/functions/delete-account/index.ts` (Apple revoke, immediate purge, `auth.admin.deleteUser`)
- Reuse the storage-delete helper from `purge-ended-pairs` (move it into `_shared/` if it isn't there already), with the chunk size found by [44] (100, see [34] A4)
- Client: `SessionStore.deleteAccount()`, then `onPairEnded`'s reset, then `.signedOut`
- Deno tests; pgTAP cases if a SQL helper is added

**Out of scope**
- A grace period or undo for deleting an account
- Exporting data before deleting
- Deleting from a web page

## Manual setup (Adam)
1. In Certificates, IDs & Profiles, create a **Sign in with Apple key** (`.p8`) for the app ID, and note the Key ID and Team ID. The APNs key from [8] can't be reused unless it has Sign in with Apple turned on.
2. `supabase secrets set APPLE_SIWA_KEY_ID=… APPLE_TEAM_ID=… APPLE_CLIENT_ID=<bundle id> APPLE_SIWA_PRIVATE_KEY="$(cat AuthKey_XXXX.p8)"`
3. Keep the `.p8` outside the repo.

## Decision Log
| # | Decision | Choice | Why | Decided by |
|---|---|---|---|---|
| D1 | Separate ticket | Yes, its own PRD so it isn't lost | Stated by user | User |
| D2 | Apple token revoke | Re-authenticate at delete time and send the `authorizationCode` to the function, which exchanges it and then revokes. No Apple refresh token is ever stored | Supabase doesn't keep the Apple refresh token; storing one adds a secret to look after | Claude — straightforward |
| D3 | Deleting while paired | Not allowed: leave first, then delete. The server refuses with `still_paired`; the row is disabled with a hint while paired | Avoids deleting the partner's data out from under them | User |
| D6 | Where the row goes | In the Settings sheet from [38]; the "Paired with" and "Leave pair" rows come from [38] and [41]. This ticket adds only the Delete account row, its footers and the dialog | Settings is now a sheet opened from the avatar (spec R7), not a tab | User |
| D5 | Ended pair still in its 7-day window | Purged right away on delete | Deleting the user cascades the pair row, so the daily purge could no longer find its files | Claude — straightforward |
| D4 | Dialog copy (body updated by spec revision R6) | Title "Delete your account?", body "This deletes your account, notes, sounds and calls for good. This can't be undone.", buttons "Delete account" (destructive) / "Cancel" | Matches the leave dialog's tone | Claude — veto at review; body text changed to the approved spec's state 19 |

## End-to-end flow
```
Settings › Delete account ─► confirm dialog ─► Sign in with Apple (fresh authorizationCode)
  └─► POST delete-account { authorization_code }   (JWT identifies the user)
        ├─ Apple: /auth/token (code → refresh_token) ─► /auth/revoke
        ├─ active pair? ─► 400 still_paired, nothing changes
        ├─ for each ended pair still < 7 days: delete storage files, then the rows
        └─ auth.admin.deleteUser(uid)  → cascade
  └─► app: onPairEnded reset ─► signOut ─► WelcomeView
```
If the Apple revoke fails, the request stops with an error and nothing is deleted. Revoke is idempotent, so retrying is safe. If the purge fails part way, the function returns an error before deleting the user, so a retry finishes the job.

## Acceptance criteria
1. Settings shows "Delete account" as a destructive row. Cancelling the dialog or the Apple sheet changes nothing.
2. After confirming, the user's auth row, profile, invites, devices, calls, notes and sounds are gone, and so are the rows and storage files of any ended pair still in its 7-day window.
3. The Apple token is revoked (Deno test against a stubbed Apple endpoint: the revoke is called with the exchanged token).
4. A revoke failure returns an error and deletes nothing.
5. Running the function again after a partial failure finishes cleanly.
6. The deleting device clears its local data (outbox, sounds cache, notes cache, call history) and shows the Welcome screen.
7. While paired, the row is disabled with the hint, and calling `delete-account` returns `still_paired` and deletes nothing.
8. The stranger can't call `delete-account` on anyone else: the uid always comes from the JWT, never from the request body.
9. `supabase db reset && supabase test db && supabase db lint` and the function tests pass. The app build check passes.

## File reference
- `supabase/functions/delete-account/index.ts` (new), `supabase/functions/_shared/` (Apple client-secret JWT, storage delete)
- `supabase/functions/tests/` (new cases)
- `ButtercupKit/Sources/ButtercupKit/SessionStore.swift` (`deleteAccount()`)
- `Buttercup/SettingsView.swift` (row and dialog)
