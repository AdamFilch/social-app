# Onboarding, splash and partner pairing

Architecture for signing up, pairing two people and leaving a pair. Built on the decisions D1–D17 confirmed with the user on 2026-11-16 (Decision Log at the end). Feature catalog entry: [features.md §1](../context/features.md). Earlier spec: [PRD 2](../prds/completed/2-foundation-sign-in-pairing.prd.md).

## Summary

buttercup becomes a public App Store app (D1). A new user signs in with Apple, gives their name and pairs with exactly one partner. A user is in at most one active pair. To pair with someone else they first leave the current pair.

**Launch.** The app shows cached state first. A signed-in, paired user lands on the tabs at once, even offline, and the app checks the server in the background. A signed-out user sees a Welcome screen with "Get started". A signed-in user with no cache sees the logo while the first refresh runs.

**Pairing.** Both people see the same Pair screen. It shows *their own* invite in three forms that all carry one code:

- a 6-character short code shown as `K7M-Q2P`, to read aloud or type,
- a QR code of `buttercup://invite/K7MQ2P`, to scan with the iPhone Camera,
- a Share button that sends the same link in Messages.

Below that is "Enter their code". Whoever acts first is the receiver. Entering a code, scanning the QR or tapping the link shows a sheet, "Pair with {name}?", and tapping Pair creates the pair. The other screen polls every 2 s and moves to the tabs by itself.

An invite lives 1 hour. Each user has one live invite at a time, and "New code" cancels the old one. Five failed code attempts within 10 minutes lock a user out of code checks until the window passes.

**Leaving.** Settings › Leave pair works online only. It ends the pair softly: `pairs.ended_at` is set and the row stays. Notes, sounds, calls and (later) hobbies of that pair are hidden from both people at once. If the same two people pair again within 7 days, everything comes back. Otherwise a daily job deletes the pair's rows and storage files 7 days after it ended.

The partner learns about it on their next refresh: the app comes to the front, the connection returns, or a write fails with `not_paired`. Their app then clears its local data and shows the Pair screen with "{name} ended your pair".

## Current state (verified in the repo)

| Piece | Where | Today | This design |
|---|---|---|---|
| Sign-in | `Buttercup/Onboarding.swift` `SignInView`, `SessionStore.sendCode/verify` | Email OTP | Removed. Sign in with Apple in Release, seed-user buttons in Debug (D10, D11) |
| `pairs` | `supabase/migrations/20261019102934_init.sql` | Hard rows. `user_a` unique, `user_b` unique, `unique (user_a, user_b)` | Soft end with `ended_at`. Uniqueness only for active pairs |
| `pair_invites` | same | 96-bit base64url code, 24 h, any number per user, direct client insert | 6-char code, 1 h, one open invite per user, created only through an RPC |
| `accept_invite` | same | Raises errors. A simultaneous accept of each other's code returns a raw `23505` | Returns a result and logs failed attempts. `23505` maps to `already_paired` |
| `is_paired_with` | same | Any `pairs` row counts | Only active pairs count |
| Notes, sounds, calls visibility | RLS by `sender_id` / caller and callee | A new partner would see the old partner's notes and sounds | Scoped to `pair_id` |
| `PairView` | `Buttercup/Onboarding.swift` | Creates a new invite every time it appears. Polls the full `refresh()` every 5 s | Reuses the one live invite. Polls one `pairs` query every 2 s |
| `pendingInviteCode` | `SessionStore.swift` | In memory only, so it's lost if iOS kills the app during sign-in | Saved to `UserDefaults.standard` |
| Launch | `SessionStore.refresh()`, `restore()` | Restores from cache only after a network failure, so there are 2–3 requests behind a spinner on every launch | Restore first, then refresh |
| Sounds cache | `SoundsStore.swift` (`Sounds/list.json` and files in the App Group) | Survives sign out | Cleared on sign out and when a pair ends |
| `start-call` | `supabase/functions/start-call/index.ts:7` | Finds any `pairs` row | Only the active pair. Writes `calls.pair_id` |
| Apple Sign In config | `supabase/config.toml` `[auth.external.apple]` | `enabled = false` | Enabled on hosted with the bundle id `com.adamfilchoir.buttercup` |
| Entitlements | `Buttercup/Buttercup.entitlements` | App Group only | Adds `com.apple.developer.applesignin` (needs the paid account, D2) |

## Pairing options considered

These hold for all options:
- Creating a pair needs both phones online.
- iOS has no deferred deep link, so a `buttercup://` link tapped before the app is installed is lost. The receiver then types the short code.

| Option | Inviter | Receiver (has app / no app) | Security | Verdict |
|---|---|---|---|---|
| Link `buttercup://invite/<code>` | Share in Messages | Tap / install, then type the code | Interception = whoever opens it first, but D7's confirm sheet and the inviter seeing who joined limit the harm | **Chosen**, part of one invite (D3) |
| QR of the link | Nothing to do, it's on screen | Camera scan / install, then scan | Same as the link | **Chosen**. Spike: does the iOS 18 Camera open `buttercup://` QR codes? |
| Short code (6 chars) | Read aloud | Type 6 characters | Guessable, so needs rate limiting (D4) | **Chosen** |
| Both enter each other's code | Extra step | Extra step | Little gain over the confirm sheet | Rejected: doubles the steps |
| Universal Link + web page | Share https link | Web page shows the code and the App Store link | Same | **Later**, once a domain exists (D6) |
| App Clip | — | — | — | Rejected: its own target and App Store setup, for a one-time action |
| MultipeerConnectivity / NearbyInteraction tap-to-pair | Hold phones close | Same, app needed | Local radio | Rejected: flaky discovery, Local Network prompt, same-room only |
| Invite by email | Type partner's email | Sign in, accept | Tied to a verified email | Rejected: Sign in with Apple can hide the email (private relay) |

**One code, not two.** The link and QR carry the same 6-character code. A separate long code in the link would add nothing, because an attacker can always guess the short code instead. One code means one column, one check and one rate limit.

## Flows

### Launch

```
launch
  ├─ no stored session (client.auth.currentSession == nil) ─► Welcome ─"Get started"─► SignIn
  ├─ stored session + cached state ─► show cached screen now (tabs / name / pair)
  │      └─► refresh() in background ─► correct the screen if the server disagrees
  └─ stored session, no cache ─► Splash (logo, same as the launch screen) ─► refresh()
         └─ network failure ─► "Couldn't connect" (existing)
```

- **Splash** is the `.loading` view. It renders the same logo as the launch screen, so nothing flashes. It has no logic.
- **Welcome** shows the logo, one line and "Get started", which opens SignIn.

### Sign-in (D10, D11)

```
Release: SignIn ─► SignInWithAppleButton (nonce, SHA-256 hashed in the request)
           └─► client.auth.signInWithIdToken(.apple, idToken, nonce) ─► refresh()
                 └─ new user ─► NameView, prefilled with fullName.givenName when Apple sends it
Debug:   SignIn ─► one-tap buttons 1A 1B 2A 2B 3A 3B ─► client.auth.signIn(email:, password: "password")
```

Apple sends the name only on the very first authorisation, so `NameView` stays as the fallback.

### Pairing

```
unpaired ─► PairView
  ├─ invite() ─► my live invite (reused if > 5 min left, otherwise replaced)
  │      └─► shows K7M-Q2P, QR, Share, "New code", "Expires in 52 min"
  ├─ every 2 s: select id from pairs where ended_at is null ─► row found ─► refresh() ─► ready
  │      (the same tick replaces my invite once it's < 5 min from expiry)
  └─ receiver path (code typed / pasted / QR / link):
        normalise ─► invite_preview(code)
          ├─ {error} ─► inline message (rate_limited shows "Too many tries. Wait a few minutes.")
          └─ {inviter_name, inviter_tint} ─► sheet "Pair with {name}?"
                 ├─ Cancel ─► back
                 └─ Pair ─► accept_invite(code) ─► refresh() ─► ready

link / QR opened while signedOut / needsName ─► code saved in UserDefaults ─► previewed on reaching unpaired
link / QR opened while ready ─► alert "You're paired with {name}. Leave the pair in Settings first."
```

**Normalising a code.** On both client and server: take the last path part if it's a URL, upper-case it, and strip anything that isn't A–Z or 0–9. So `k7m-q2p`, `K7M Q2P` and `buttercup://invite/K7MQ2P` are all `K7MQ2P`.

**Entry field.** It accepts 6 characters, inserts the dash for display, and uses `.textInputAutocapitalization(.characters)` with autocorrect off. A SwiftUI `PasteButton` pastes without the paste-permission prompt. Preview runs on its own when the 6th character arrives.

**How the inviter learns of the pair (D8).** A poll every 2 s while PairView is visible, plus the existing refresh when the app becomes active. The poll is one `pairs` select; the full `refresh()` runs only once a row appears.

### Leaving (D13–D15)

```
Settings ─► "Leave pair" (destructive; disabled offline) ─► confirm "Leave {name}? …restore within 7 days"
  └─► if a call is active: CallStore.end() (the LiveKit room empties, so the partner's call ends)
  └─► leave_pair()
        ├─ pairs.ended_at = now()
        └─ any ringing/answered call of the pair ─► status 'ended', ended_at = now()
  └─► refresh() ─► unpaired ─► onPairEnded ─► local reset ─► PairView
```

**How the partner finds out.**

| Partner's situation | What happens |
|---|---|
| App in front | The next write fails with `not_paired` (outbox note or sound insert, `start-call` 403) and that triggers `refresh()`. Or the next return to the front does |
| App closed | The next launch shows the cached tabs, then `refresh()` sees no active pair and switches to `unpaired` |
| Offline | The cached tabs stay and writes queue up. When `NWPathMonitor` reports a connection, `onOnline` runs `refresh()`, which switches to `unpaired` and resets. Queued inserts that fail with `not_paired` are dropped |

**Banner.** The app shows "{name} ended your pair" on the Pair screen, using the name from the cached `partner` before the reset. It stays until the user dismisses it or pairs. If the leaver re-pairs with the same person, both see their old data again.

**Reset only when the server confirms.** `refresh()` calls `onPairEnded` only when the server answers that there is no active pair. Network failures keep the cache, because they still go through `restore()`.

**What the local reset clears** (`onPairEnded`; sign out runs the same reset):
- every `OutboxAction`,
- `Note` rows and the App Group `notes/` files,
- `SoundsStore`: `list.json`, the `Sounds/` folder, `pending` and the queued edits,
- the `NotesStore` `NSCache`,
- `CallStore.history`,
- the saved session JSON.

Widgets aren't built yet. When they are, they must reload their timelines here too.

### Data of an ended pair (D14)

| Data | At leave | Same two re-pair within 7 days | 7 days after `ended_at` |
|---|---|---|---|
| Notes and files | Hidden from both | Back (same `pair_id`) | Rows and files deleted |
| Favourites | Hidden with their notes | Back | Deleted (cascade from notes) |
| Sounds and files | Hidden from both | Back | Rows and files deleted |
| Calls | Hidden from both | Back | Rows deleted |
| Hobbies (future) | Hidden from both: the Hobbies backend adds `pair_id` with the same trigger | Back | Deleted |
| Profiles | Each keeps their own. The ex's profile becomes unreadable (`is_paired_with`) | — | Kept |
| `pairs` row | `ended_at` set | `ended_at` back to null | Deleted last |

## Data model

One new migration. Hosted starts fresh (D12), so there are no hosted-data migration worries. The local backfill only covers the seed pair.

### `pairs` (changed)

| Change | Detail |
|---|---|
| **new** `ended_at timestamptz null` | Set by `leave_pair`, cleared on reactivation |
| **dropped** `unique (user_a)`, `unique (user_b)`, `unique (user_a, user_b)` | Replaced by the next two indexes |
| **new** `pairs_active_a` unique on `(user_a) where ended_at is null` | One active pair per user |
| **new** `pairs_active_b` unique on `(user_b) where ended_at is null` | Same |
| **new** index `pairs_ended_idx` on `(ended_at) where ended_at is not null` | For the purge |
| kept | `check (user_a < user_b)`. RLS "pairs select own" stays as is, so the client filters `ended_at is null` |

Dropping `unique (user_a, user_b)` lets an old ended row (waiting to be purged) sit next to a new active row for the same couple. `accept_invite` only reactivates rows that ended within 7 days, and the purge only touches older ones. The two sets never overlap, so a re-pair can't race the purge.

### `pair_invites` (changed)

| Change | Detail |
|---|---|
| **changed** `code` default | Server-generated only, through `new_invite_code()`: 6 characters from `23456789ABCDEFGHJKMNPQRSTUVWXYZ` (31 symbols, no 0 O 1 I L; 31⁶ ≈ 8.9 × 10⁸), drawn with `gen_random_bytes` and rejection sampling (bytes ≥ 248 dropped) so there is no bias. Stored without the dash. Still the primary key |
| **changed** `expires_at` default | `now() + interval '1 hour'` (D5) |
| **new** `pair_invites_one_open` unique on `(created_by) where used_by is null` | One live invite per user (D5) |
| **dropped** policy "pair_invites insert own" | Clients create invites only through `pair_invite()`, so they can't pick their own code |
| kept | The select-own and delete-own policies |

### `pair_code_attempts` (new)

| Column | Type | Notes |
|---|---|---|
| user_id | uuid | → profiles, on delete cascade |
| created_at | timestamptz | default `now()` |

- Index on `(user_id, created_at)`.
- RLS is enabled with **no policies**, so only the `security definer` RPCs touch it.
- Each failed preview or accept (`invite_not_found`, `invite_expired`, `invite_used`) adds a row.
- **Why it persists:** a raised exception would roll back the insert, so the two RPCs *return* their errors as `{error}` instead of raising (D4).
- Rows older than 1 day are deleted daily.

### `pair_id` scope (new columns)

| Table | Column | Set by | Index |
|---|---|---|---|
| `notes` | `pair_id uuid not null → pairs(id) on delete cascade` | `before insert` trigger `notes_pair_id` | `(pair_id, created_at desc)` |
| `sounds` | same | `before insert` trigger `sounds_pair_id` | `(pair_id, position)` |
| `calls` | same | `start-call` (service role) writes it | `(pair_id, created_at desc)` |

- **Shared trigger** `set_pair_id()`: it sets `new.pair_id` to the **sender's** active pair and raises `not_paired` when there is none.
  - It always overwrites whatever value the client sent, so a client can't attach a row to another pair.
  - It reads `sender_id`, not `auth.uid()`, so seed inserts made as superuser work.
- **Trigger order.** `sounds_pair_id` must fire before `sounds_set_position`. Postgres runs same-event triggers alphabetically, and `p` comes before `s`.
- **Backfill.** Existing local rows get the seed pair's id before `set not null`.

### Functions and policies (changed)

| Object | Change |
|---|---|
| **new** `current_pair_id() returns uuid` | `stable security definer`. The caller's pair where `ended_at is null`. Policies call it as `(select public.current_pair_id())`, so it runs once per statement |
| `is_paired_with(other)` | Adds `and p.ended_at is null`. That covers the profiles, items, logs, checkins and sounds-bucket delete policies without editing them |
| RLS `notes select` | `pair_id = (select current_pair_id())`. Insert stays sender-only, and the trigger enforces the pair |
| RLS `favourites select` | Adds `exists (select 1 from notes n where n.id = note_id)`, which goes through notes RLS |
| RLS `sounds select / update / delete` | `pair_id = (select current_pair_id())` |
| RLS `calls select` | `pair_id = (select current_pair_id())` |
| Storage `notes` select | Own folder, or `exists (select 1 from public.notes n where n.image_path = name)` (row-based, so it follows the pair scope) |
| Storage `sounds` select | Own folder, or `exists (select 1 from public.sounds s where s.audio_path = name)` |
| Storage `sounds` delete | Unchanged (own or partner's folder through `is_paired_with`), because the outbox deletes the row before the file |
| `set_sound_position()` | `min(position)` over `where s.pair_id = new.pair_id` |
| `reorder_sounds(ordered_ids)` | Locks and checks `where s.pair_id = public.current_pair_id()` |

### Scheduled jobs (new)

| Job | Schedule | Does |
|---|---|---|
| `purge-pairing-leftovers` | daily | SQL: deletes `pair_code_attempts` older than 1 day, and `pair_invites` that expired more than 1 day ago |
| `purge-ended-pairs` | daily | `net.http_post` (`pg_net`) to the Edge Function `purge-ended-pairs`, using the project URL and a service key read from Vault |

## Services and APIs

### RPCs (all `security definer`, `set search_path = ''`, executable by `authenticated` only)

**`pair_invite(p_new boolean default false) returns jsonb`** (new)
- Locks the caller's `profiles` row so two calls can't race.
- If the caller has an active pair: `{"error":"already_paired"}`.
- If `p_new` is false and the caller's open invite has more than 5 minutes left, it returns that invite.
- Otherwise it deletes the caller's open invites, inserts a new one (retrying a code collision up to 5 times) and returns it.
- Success: `{"code":"K7MQ2P","expires_at":"2026-11-16T15:04:05Z"}`.
- Raises only `not_authenticated`.

**`invite_preview(p_code text) returns jsonb`** (new)
1. If not signed in, it raises `not_authenticated`.
2. If the caller is paired: `{"error":"already_paired"}`.
3. If the caller has 5 or more attempts in the last 10 minutes: `{"error":"rate_limited"}`. Nothing is logged.
4. It normalises the code and looks it up. Missing, expired or used: it logs an attempt and returns `{"error":"invite_not_found" | "invite_expired" | "invite_used"}`.
5. If it's the caller's own invite: `{"error":"cannot_pair_self"}`. Nothing is logged.
6. Success: `{"code":"K7MQ2P","inviter_name":"Adam","inviter_tint":"NotePaperBlue"}`. Read-only, nothing is logged.

**`accept_invite(p_code text) returns jsonb`** (changed: the return type changes from `pairs` to `jsonb`, so the function is dropped and recreated)
1. Steps 1–5 of `invite_preview`, on the invite row locked `for update`.
2. If the inviter has an active pair: `{"error":"already_paired"}`.
3. **Reactivate or create.** It looks for a row for this couple (`least`/`greatest`) that ended within the last 7 days:
   - if found, it sets `ended_at = null`;
   - otherwise it inserts a new pair.
4. It marks the invite used and deletes both people's other open invites.
5. A `unique_violation` (both accepted each other's code at the same moment) is caught and returned as `{"error":"already_paired"}`.
6. Success: `{"pair_id":"…","created_at":"…","restored":true|false}`.

**`leave_pair() returns void`** (new)
- Sets `ended_at = now()` on the caller's active pair.
- Ends any `ringing` or `answered` call of that pair.
- With no active pair it does nothing and returns, so it's safe to repeat.
- Raises `not_authenticated`.

**Unchanged signatures:** `reorder_sounds`, `unsend_note` and the hobby RPCs.

### Edge Functions

| Function | Status | Detail |
|---|---|---|
| `start-call` | changed | Pair lookup adds `.is("ended_at", null)` and selects `id`. The insert adds `pair_id`. It still returns 403 `not_paired` |
| `purge-ended-pairs` | new | Service role. Picks up to 20 pairs with `ended_at < now() - 7 days`. For each pair: it collects `notes.image_path` and `sounds.audio_path` by `pair_id`, removes them with `storage.from(bucket).remove(paths)` in chunks, then runs `delete from pairs where id = $1 and ended_at < now() - interval '7 days'`, which cascades to notes, favourites, sounds and calls. Deleting a file that's already gone is harmless, so a crashed run is simply retried the next day. It rejects any caller that isn't the service key. Returns `{purged: n}` |

### Swift (`ButtercupKit`)

| API | Status | Detail |
|---|---|---|
| `SessionStore.signInWithApple(idToken: String, nonce: String, givenName: String?) async throws` | new | `client.auth.signInWithIdToken(credentials: .init(provider: .apple, idToken:, nonce:))`, then `refresh()`. Keeps `givenName` to prefill `NameView` |
| `SessionStore.signIn(email: String, password: String) async throws` | new, `#if DEBUG` | Seed-user buttons |
| `sendCode`, `verify` | removed | Email OTP goes away (D10) |
| `struct Invite { code: String; expiresAt: Date; url: URL; display: String }` | new | `display` = `K7M-Q2P`, `url` = `buttercup://invite/K7MQ2P` |
| `SessionStore.invite(new: Bool = false) async throws -> Invite` | replaces `createInvite()` | Calls `pair_invite` |
| `struct InvitePreview { code: String; inviterName: String; inviterTint: String? }` | new | |
| `SessionStore.preview(_ input: String) async -> InvitePreview?` | new | Normalises the input (raw code or URL), calls `invite_preview`, and sets `inviteError` on `{error}` |
| `SessionStore.acceptInvite(_ code: String) async` | changed | Decodes `{error}` instead of catching `PostgrestError`. Adds the messages for `rate_limited` and the "leave first" case |
| `SessionStore.openInvite(_ url: URL) async` | changed | Saves the pending code in `UserDefaults.standard`. When `unpaired`, it sets `pendingPreview`, which PairView shows as the confirm sheet. When `ready`, it sets an alert message |
| `SessionStore.pendingPreview: InvitePreview?` | new | Drives the confirm sheet |
| `SessionStore.isPaired() async -> Bool?` | new | One `pairs` select for the 2 s poll. Returns `nil` on network failure |
| `SessionStore.leavePair() async throws` | new | |
| `SessionStore.onPairEnded: (() -> Void)?` | new | `ButtercupApp` wires it to the resets below. Sign out calls it too |
| `SessionStore.endedPartnerName: String?` | new | Banner text. Cleared when the user dismisses the banner or pairs |
| `SessionStore.refresh()` | changed | Restore first at launch. The `pairs` query filters `ended_at is null`. Calls `onPairEnded` when cached paired becomes server-confirmed unpaired |
| `Outbox.reset()`, `SoundsStore.reset()`, `NotesStore.reset()`, `CallStore.reset()` | new | Clear what's listed under "What the local reset clears" |
| `Outbox` | changed | An insert failing with Postgres message `not_paired`: delete the action, remove the uploaded file from the caller's own folder, call `onNotPaired`, which `ButtercupApp` wires to `session.refresh()` |

### UI (`Buttercup`)

| View | Status | Detail |
|---|---|---|
| `WelcomeView` | new | Logo, one line, "Get started" |
| `SignInView` | rewritten | Release: `SignInWithAppleButton`. Debug: six seed buttons |
| `NameView` | changed | Prefilled from Apple's given name |
| `PairView` | rewritten | Code, QR (Core Image `CIQRCodeGenerator`), Share, New code, expiry, "Enter their code" with `PasteButton`, confirm sheet, banner, the 2 s poll |
| `SettingsView` | changed | "Leave pair" in the Account section, above Sign out |
| `ButtercupApp` | changed | `.loading` shows the splash. The `signedOut` state shows Welcome. Wires `onPairEnded` and `onNotPaired`. An alert for links opened while paired |

### Seed and test users (D11)

| Button | Email | UUID | State |
|---|---|---|---|
| 1A | `adam@example.com` | `1111…` (kept) | Paired with 1B, plus the seed notes and sounds |
| 1B | `partner@example.com` | `2222…` (kept) | Paired with 1A |
| 2A | `2a@example.com` | `5555…` (new) | Paired with 2B, no content |
| 2B | `2b@example.com` | `6666…` (new) | Paired with 2A |
| 3A | `stranger@example.com` | `3333…` (kept) | Unpaired |
| 3B | `3b@example.com` | `7777…` (new) | Unpaired |

- UUIDs `1111`, `2222` and `3333` stay as they are, because `supabase/seed-notes/`, `supabase/seed-sounds/` and the pgTAP tests use them. `4444` stays the test-only new user.
- The second couple, 2A↔2B, is there to test leaving and the ex-partner checks (D14) without touching 1A↔1B's seed content.
- The `claude.md` and `README.md` sign-in sections and seed tables are rewritten: no Mailpit codes, one-tap buttons instead.

## Dependencies

- **Needs first:**
  - the paid Apple Developer account (D2), for the Sign in with Apple capability and the hosted Apple provider;
  - `pg_net` and Vault on the stack (both ship with Supabase).
- **Builds on:** PRD 2 (pairing), PRD 3 (calls backend), PRD 17 (notes read path), PRD 21 (sounds backend).
- **Must change with it:** `start-call`, `SoundsStore`, `NotesStore`, `CallStore`, `Outbox`, `seed.sql`, `rls_rpc.test.sql`, `sounds.test.sql`, `calls_rules.test.sql` and the function tests.
- **Depends on this:**
  - the Hobbies backend, which must add `pair_id` with `set_pair_id()` to `items`, `logs` and `checkins`, include them in the purge, and scope their RLS;
  - Widgets, which must reload on the reset;
  - Universal Links (later PRD);
  - account deletion (see Open questions).

## Scaling and lifespan

**Baseline.** Public App Store (D1). Designed for up to about 10,000 users, at most about 100 on the Pair screen at once, and one live invite per user. Expected users in 1 year: TBD — needs validation by asking the user. Hosted plan and its limits: TBD — needs validation in the Supabase dashboard. The free-plan figures below are marked as such.

**Growth formulas:**
- `pair_invites` rows ≤ `users × ~1.2` (one live invite, plus used or expired ones kept ≤ 1 day) × about 200 B.
- `pair_code_attempts` rows ≤ `daily failed attempts`, purged after 1 day. Worst case is `users × 720/day`.
- Poll load = `users on the Pair screen at once × 0.5 requests/s`.
- Purge work per day = `pairs ended 7 days ago × (notes + sounds per pair)` file deletions.
- Brute-force odds per account per day = `live invites / 31⁶ × 720` (5 tries per 10 min). At 10,000 live invites that's about 0.8 %. A hit is useless unless the victim isn't paired yet and the attacker's name appears on the confirm sheet.

**Triggers:**

| Change | Why | Trigger (measurable) | Expected at | Effort | Watch |
|---|---|---|---|---|---|
| Global or IP rate limit on `invite_preview` (Edge Function front or `pg` per-IP table) | Many-account guessing gets around the per-user limit | `pair_code_attempts` > 1,000 rows/day, or one user hits `rate_limited` > 10×/day | Several thousand users | M | Daily count of `pair_code_attempts` |
| 7-character codes | Guessing odds rise as more invites are live | Live invites > 50,000 | ~100k users | S. Display and check only; existing rows expire in 1 h | Count of open invites |
| Realtime on `pairs` instead of the 2 s poll | Request load | > 500 users on the Pair screen at once, or > 5 % of the plan's request quota | ~50k users | S | API request graph |
| Parallel or larger purge batches | Backlog of ended pairs | Pairs waiting > 1 day past their 7 days, or the function nears its timeout (free plan: TBD) | High churn | S | `purge-ended-pairs` result `purged`, and the count of overdue pairs |
| Universal Links + web page (D6) | Receivers without the app; links that work outside Messages | A domain exists | Launch, or soon after | M | — |
| Push "{name} ended your pair" | The partner finds out while the app is closed | `push-partner` built | With notifications | S | — |
| `pairs` → friendships or groups | Group calls | Product decision | Later | L, **hard-to-reverse migration** (`pair_id` on every content table) | — |

**Verdict.** The design holds to about 10,000–50,000 users without change. The first thing to break is guessing with many accounts against the per-user rate limit. The 2 s poll and the purge batch size come after that.

**Cheap now, expensive later:**
- **The code is the last part of the URL path.** The later `https://<domain>/invite/K7MQ2P` link works with the same client parser and the same RPCs.
- **`pair_id` on every pair-shared table now.** It costs one trigger per table, and it is the key the purge, the restore and any future groups model all use.
- **Soft end with a 7-day window and no `unique (user_a, user_b)`.** Restore and purge never race, and re-pairing never needs a manual cleanup.
- **Errors returned as `{error}` from the code RPCs.** This keeps the attempt log, and the same shape works if an Edge Function moves in front later.

## Risks

| Risk | Plan |
|---|---|
| The iOS 18 Camera app might not offer to open `buttercup://` QR codes | **Spike** (PRD 1) on an iPhone 11. Fallback: an in-app scanner with VisionKit `DataScannerViewController`, behind a "Scan" button (S) |
| Messages might not make `buttercup://` links tappable | Checked in the same spike. Fallback: the short code is in the share message text, e.g. "Pair with me on buttercup: K7M-Q2P buttercup://invite/K7MQ2P" |
| Storage policies with `exists` against `public.notes` / `public.sounds` might not apply the table RLS the way expected | **Spike in pgTAP**: query `storage.objects` as the partner, the stranger (3A) and the ex (2A after leaving) |
| `pg_net` reaching `functions serve` from the local DB container, and the Vault secret setup locally and hosted | TBD — needs validation by a local run (URL `http://host.docker.internal:54321/functions/v1/purge-ended-pairs` or the internal Kong host) |
| `storage.remove` limit on paths per call | TBD — needs validation against the Storage API. Chunks of 100 until confirmed |
| Realtime only delivers rows the user can read after commit, so the partner may not receive the `ended` call update from `leave_pair` | The leaver's app ends the call and leaves the LiveKit room first. The partner's `CallStore` already ends the call when the remote participant leaves |
| Restore first shows the tabs for a moment, then the Pair screen, after the partner left | Accepted. The banner explains it |
| A note or sound queued just before the pair ended is dropped | Accepted. The outbox removes its file. The send toast had already shown |
| The preview shows the inviter's first name to anyone holding a valid code | Accepted by D7. Rate limited, and codes live 1 h |
| The new partner in a later pair could delete old-pair sound files in your folder if they knew the UUID path (folder-based delete policy) | Low. They can't list or read them. Make the delete policy row-based if the outbox order ever changes |
| App Store review: an app with account creation must offer account deletion and revoke the Sign in with Apple token (Guideline 5.1.1(v)) | Not in this design. See Open questions. It blocks public release, not this work |
| Apple gives `fullName` only on the first authorisation | `NameView` stays as the fallback |

## Suggested PRD split

Ordered. "∥" marks tickets that can run in parallel.

| # | Ticket | Single purpose | After | ∥ |
|---|---|---|---|---|
| 1 | Spike: QR and link | Does the iOS 18 Camera open a `buttercup://invite/…` QR in the app, and are such links tappable in Messages? Decide whether an in-app scanner is needed | — | ∥ 2, 3, 4, 5, 6 |
| 2 | Backend: end pair + short code + rate limit + preview | `pairs.ended_at` and the partial indexes, `is_paired_with`, `current_pair_id`, `new_invite_code`, `pair_invites` changes, `pair_code_attempts`, `pair_invite`, `invite_preview`, `accept_invite` (jsonb, reactivation, `23505`), `leave_pair`, `start-call` active-pair filter, `purge-pairing-leftovers` cron, pgTAP | — | ∥ 1, 4, 5, 6 |
| 3 | Backend: pair scoping + 7-day purge | `pair_id` on notes, sounds and calls with `set_pair_id()`, backfill, RLS and storage select changes, `set_sound_position`, `reorder_sounds`, `start-call` writes `pair_id`, `purge-ended-pairs` Edge Function and the `pg_net` cron, pgTAP (paired / partner / stranger / ex) and Deno tests | 2 | ∥ 4, 5, 6 |
| 4 | Client: Sign in with Apple + debug test users + seed | Apple capability, `signInWithApple`, `NameView` prefill, `#if DEBUG` seed buttons, removing the email-code UI, seed users 2A/2B/3B, hosted Apple provider settings, **turn off the Email provider (sign-ups and sign-ins) on the hosted project** so Release is Apple-only, `claude.md` / `README.md` tables | — (paid account for the Release path) | ∥ 1, 2, 3, 5, 6 |
| 5 | Client: welcome + splash + restore first | `WelcomeView`, splash `.loading`, restore-first `refresh()`, pending code saved to `UserDefaults` | 6 for visuals | ∥ 1–4 |
| 6 | Design: welcome, Pair, confirm sheet, Leave | Screens and copy for Welcome, the Pair screen (code, QR, Share, New code, expiry, entry, banner), the "Pair with {name}?" sheet, Settings "Leave pair" and its confirm dialog | — | ∥ 1–4 |
| 7 | Client: Pair screen | `invite()`, QR, Share text with the code, "New code", expiry, entry with normalisation and `PasteButton`, `preview()` + confirm sheet, `acceptInvite` with jsonb errors, the 2 s `isPaired()` poll, the link-while-paired alert | 1, 2, 6 | ∥ 8 |
| 8 | Client: Leave + reset + banner | Settings "Leave pair", `leavePair()`, ending an active call first, `onPairEnded` with the store resets (also on sign out), `not_paired` handling in the outbox, `endedPartnerName` banner. **Leave confirm dialog copy:** title "Leave your pair with {name}?", body "You'll both lose access to your notes, sounds and calls. Pair with {name} again within 7 days to get them back.", buttons "Leave pair" (destructive) / "Cancel" | 2, 3, 6 | ∥ 7 |
| 9 | Later: Universal Links + web page | Domain, AASA, associated-domains entitlement, `https://<domain>/invite/<code>` that opens the app or shows the code and the App Store link, QR and Share switch to https | A domain (D6) | — |
| 10 | Account deletion ([32]) | Settings › Delete account; Apple token revoke; immediate purge of the pair's content. Required by App Store Guideline 5.1.1(v); blocks public release. See `.claude/prds/32-account-deletion.prd.md` | 2, 3, 4 | ∥ 7, 8 |

## Open questions

These were not part of the Decision Log and are left for the user:

1. ~~**Account deletion.**~~ Moved to PRD [32]. App Store Guideline 5.1.1(v) requires in-app account deletion for apps that create accounts, plus revoking the Sign in with Apple token.
   - **Recommended:** a separate PRD before public release: Settings › Delete account → `leave_pair` + an Edge Function that deletes the auth user (cascades to profiles) and calls Apple's revoke endpoint. Own storage files are purged with the pair, or right away if unpaired.
2. ~~**Email sign-in on hosted.**~~ Moved into ticket 4. Debug uses seed passwords locally.
   - **Recommended:** disable the email provider (sign-ups and sign-ins) on the hosted project, so only Apple works in Release.
3. **Expected users in 1 year, and the hosted Supabase plan.** These are needed to fill in the Baseline and to confirm the Triggers.
4. ~~**Leave confirm copy.**~~ Moved into ticket 8 with the recommended wording. Should it say the data can be restored within 7 days?
   - **Recommended:** yes, "You'll both lose access to your notes, sounds and calls. Pair with {name} again within 7 days to get them back."

## Decision Log (confirmed 2026-11-16)

| # | Topic | Decision |
|---|---|---|
| D1 | Audience | Public App Store. Rate limiting is needed now |
| D2 | Apple account | Paid, coming soon |
| D3 | Pairing method | One invite = link + QR + 6-char short code. "Enter their code" on the same Pair screen. Same screen for both people |
| D4 | Short code | 6 chars, no lookalikes (no 0/O/1/I/L), shown `K7M-Q2P`. At most 5 failed accept attempts per user per 10 min, logged so the log persists |
| D5 | Invite life | 1 hour. "New code" cancels the old one. One live invite per user |
| D6 | Domain | None yet. Ship `buttercup://` + QR + short code now. Universal Links + AASA + web page later |
| D7 | Receiver confirms | "Pair with {name}?" via `invite_preview(code)` before `accept_invite` |
| D8 | Inviter learns of the pair | Poll every 2 s on the Pair screen |
| D9 | Splash | Welcome with "Get started" when signed out. Logo loading view otherwise. Cached state shown first |
| D10 | Sign-in | Sign in with Apple only in Release (`signInWithIdToken`). Email-code UI removed |
| D11 | Test sign-in | `#if DEBUG` one-tap buttons for 1A↔1B, 2A↔2B (paired), 3A, 3B (unpaired), password sign-in on the local stack |
| D12 | Existing hosted accounts | Start fresh |
| D13 | Leave | Settings › Leave pair, online only. Soft end with `pairs.ended_at` |
| D14 | Data on leave | Notes, sounds, calls and hobbies (future) hidden from both at once (`pair_id` scope) and purged, rows and files, 7 days after `ended_at`. Same-person re-pair within 7 days restores them. Purge = `pg_cron` daily + an Edge Function using the Storage API |
| D15 | Partner notice | Banner "{name} ended your pair" on the next refresh. No push |
| D16 | Offline notes cache | Out of scope, separate feature |
| D17 | decisions.md Q8 | Updated to Sign in with Apple + invite link/QR/short code |
