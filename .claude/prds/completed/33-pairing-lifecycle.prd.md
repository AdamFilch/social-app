# [33]: Pairing lifecycle

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 2). **Replaces:** the pairing half of [PRD 2](completed/2-foundation-sign-in-pairing.prd.md). **Blocks:** [34], [39], [40], [41].

A pair stops being permanent. This ticket gives `pairs` a soft end (`ended_at`), swaps the 96-bit invite for a 6-character code that lives one hour, adds a rate limit on guessing codes, and adds the RPCs the Pair screen and Settings will call: `pair_invite`, `invite_preview`, `accept_invite` (reworked), and `leave_pair`. `start-call` stops finding ended pairs. It also adds the three extra seed users the later tickets test with. No screens change here.

## Summary
One new migration. Hosted starts fresh (arch D12), so there is no hosted data to migrate. The local backfill covers only the seed pair. Everything here is invisible to the app until [39] and [41] call it, but the old `createInvite()` and `accept_invite` call in `SessionStore` stop working once this merges, because the invite insert policy is dropped and `accept_invite` changes its return type. Ticket [39] fixes the client; until then the pair screen is broken on `main`, so build [33] and [39] back to back.

## Users
- **Primary**: the developer agent building [34], [39], [40], [41]; two paired people using the app (indirectly).
- **Not for**: anyone needing group pairs. Scoping content to the pair is [34].

## Scope
**MVP**
- `pairs.ended_at`, the partial unique indexes, `is_paired_with` and `current_pair_id`
- `new_invite_code()`, `pair_invites` changes, `pair_code_attempts`
- RPCs `pair_invite`, `invite_preview`, `accept_invite` (jsonb, reactivation, `23505`), `leave_pair`
- `start-call` filters on the active pair
- `purge-pairing-leftovers` daily SQL job
- Seed users 2A, 2B (paired) and 3B (unpaired), and the 2A↔2B pair
- pgTAP and Deno tests

**Out of scope**
- `pair_id` on notes, sounds, calls, RLS scope and the 7-day file purge: [34]
- Sign in with Apple, hosted provider settings, the README tables: [36]
- Push when a pair ends: arch D15
- Global or IP rate limit on `invite_preview`: arch Scaling triggers, not needed under about 10,000 users

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Overview](#overview)
3. [Data Model](#data-model)
4. [State Machine](#state-machine)
5. [Writers](#writers)
6. [Contract for frontend](#contract-for-frontend)
7. [Blast Radius](#blast-radius)
8. [File Reference](#file-reference)
9. [Acceptance Criteria](#acceptance-criteria)
10. [Required Changes](#required-changes)
11. [Open Questions](#open-questions)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| Arch D1 | Audience | Public App Store. Rate limiting is needed now | Guessable short code | User |
| Arch D3 | Pairing method | One invite carries link, QR and the 6-character short code | One code means one column, one check, one rate limit | User |
| Arch D4 | Short code | 6 characters, no 0/O/1/I/L, displayed `K7M-Q2P`. At most 5 failed attempts per user per 10 minutes, logged so the log persists | A raised exception rolls back the log insert, so the code RPCs return `{error}` | User |
| Arch D5 | Invite life | 1 hour. "New code" cancels the old one. One live invite per user | | User |
| Arch D7 | Receiver confirms | `invite_preview(code)` before `accept_invite` | The receiver sees the name before committing | User |
| Arch D12 | Existing hosted accounts | Start fresh | | User |
| Arch D13 | Leave | Soft end with `pairs.ended_at` | | User |
| Arch D14 | Re-pair window | Same two people within 7 days reactivate the old row | Restores their data | User |
| Arch D11 | Test users | Seed 2A↔2B (paired) and 3B (unpaired) alongside 1A, 1B, 3A | Leaving and ex-partner tests must not touch 1A↔1B's seed content | User |
| A1 | Seed users move here from architecture ticket 4 | 2A, 2B, 3B are added in this ticket, not in [36] | [34]'s pgTAP needs 2A as the "ex" and runs before [36] | Claude — straightforward |
| A2 | Seed UUIDs | 2A `5555…`, 2B `6666…`, 3B `7777…`; `1111`, `2222`, `3333` unchanged, `4444` stays test-only | Fixed in the architecture's seed table; `seed-notes/`, `seed-sounds/` and pgTAP use the old ones | User |

## Overview
`pairs` keeps one row per couple-period. An **active** pair has `ended_at is null`; the two partial unique indexes allow one active pair per user. `unique (user_a, user_b)` goes away so an ended row waiting for the purge can sit next to a new active row for the same two people. `accept_invite` reactivates only rows that ended within 7 days, and [34]'s purge only touches older ones, so the two sets never overlap.

`pair_invites.code` is generated on the server only. The client can no longer insert invites, so it can't choose a code.

Questions the data answers:
1. **Am I paired right now?** → `exists (select 1 from pairs where ended_at is null and (user_a = me or user_b = me))`, wrapped by `current_pair_id()`.
2. **Is this code guessable by this user right now?** → 5 or more rows in `pair_code_attempts` for the user in the last 10 minutes.

Non-obvious design decisions:
1. **Code RPCs return errors instead of raising.** A raised exception rolls back the attempt-log insert, so the limit would never trip (Arch D4). Only `not_authenticated` raises.
2. **Parse failures never reach the server.** The client's `InviteCode.parse` rejects bad input first, so only a well-formed unknown code counts as an attempt.
3. **`is_paired_with` adds `ended_at is null`.** That one change hides the ex-partner's profile, items, logs, checkins and sounds-bucket deletes without editing those policies.
4. **`23505` from `accept_invite` becomes `already_paired`.** Two people accepting each other's code at the same moment hit the partial unique index; the loser gets a clean error.

## Data Model
### `pairs` table (changed)
> Source: `supabase/migrations/20261019102934_init.sql`

| Column | Type | Stored | Default | Description |
|---|---|---|---|---|
| `ended_at` | timestamptz null | yes | null | **new.** Set by `leave_pair`, cleared on reactivation |

**Constraints:**
- Dropped: `unique (user_a)`, `unique (user_b)`, `unique (user_a, user_b)`.
- **New** `pairs_active_a` unique on `(user_a) where ended_at is null`. **New** `pairs_active_b` unique on `(user_b) where ended_at is null`.
- **New** index `pairs_ended_idx` on `(ended_at) where ended_at is not null`, for [34]'s purge.
- Kept: `check (user_a < user_b)` and RLS "pairs select own". The client filters `ended_at is null`.

**Reset needed:** yes, `supabase db reset`.

### `pair_invites` table (changed)
| Change | Detail |
|---|---|
| `code` default | Server-generated only, via `new_invite_code()`: 6 characters from `23456789ABCDEFGHJKMNPQRSTUVWXYZ`, `gen_random_bytes` with rejection sampling (bytes ≥ 248 dropped). Stored without the dash. Still the primary key |
| `expires_at` default | `now() + interval '1 hour'` |
| **new** `pair_invites_one_open` | Unique on `(created_by) where used_by is null` |
| dropped | Policy "pair_invites insert own". Select-own and delete-own stay |

### `pair_code_attempts` table (**new**)
| Column | Type | Description |
|---|---|---|
| `user_id` | uuid → `profiles` on delete cascade | Who failed |
| `created_at` | timestamptz default `now()` | When |

Index on `(user_id, created_at)`. RLS enabled with **no policies**, so only the `security definer` RPCs touch it.

### Functions
| Object | Change |
|---|---|
| `current_pair_id() returns uuid` | **new.** `stable security definer`: the caller's pair where `ended_at is null` |
| `is_paired_with(other)` | Adds `and p.ended_at is null` |
| `new_invite_code()` | **new** |

### Scheduled job (**new**)
`purge-pairing-leftovers`, daily, SQL only: deletes `pair_code_attempts` older than 1 day and `pair_invites` that expired more than 1 day ago. `pg_cron` is already enabled by `20261020082738_calls_rules.sql`.

## State Machine
```
(no row) ──accept_invite──► [active: ended_at null] ──leave_pair──► [ended: ended_at set]
                                      ▲                                   │
                                      └── accept_invite, same two people, ended < 7 days ago
```

| Condition | State |
|---|---|
| Row exists, `ended_at is null` | Paired |
| Row exists, `ended_at` set, under 7 days | Hidden, restorable |
| Row exists, `ended_at` over 7 days ago | Waiting for [34]'s purge. Never restored |

**Pairing is blocked when:** the caller or the inviter already has an active pair (`already_paired`).

## Writers
All are `security definer`, `set search_path = ''`, executable by `authenticated` only.

### 1. Show my invite → `pair_invite(p_new boolean default false) returns jsonb`
**Trigger:** the Pair screen appearing ([39]), "New code", and the poll replacing a code under 5 minutes from expiry.

**What it does:**
1. Locks the caller's `profiles` row so two calls can't race.
2. Active pair: returns `{"error":"already_paired"}`.
3. `p_new` false and the open invite has more than 5 minutes left: returns it.
4. Otherwise deletes the caller's open invites, inserts a new one (retrying a code collision up to 5 times) and returns it.

**Returns:** `{"code":"K7MQ2P","expires_at":"2026-11-16T15:04:05Z"}`. **Raises:** `not_authenticated` only.

### 2. Preview a code → `invite_preview(p_code text) returns jsonb`
**What it does, in order:**
1. Not signed in: raises `not_authenticated`.
2. Caller paired: `{"error":"already_paired"}`.
3. 5 or more attempts in the last 10 minutes: `{"error":"rate_limited"}`, nothing logged.
4. Normalises (strips non-alphanumerics, upper-cases) and looks up. Missing, expired or used: logs an attempt and returns `{"error":"invite_not_found" | "invite_expired" | "invite_used"}`.
5. Own invite: `{"error":"cannot_pair_self"}`, nothing logged.
6. Success: `{"code":"K7MQ2P","inviter_name":"Adam","inviter_tint":"NotePaperBlue"}`. Read-only.

### 3. Accept → `accept_invite(p_code text) returns jsonb`
The return type changes from `pairs` to `jsonb`, so the function is dropped and recreated.

1. Steps 1–5 of `invite_preview`, on the invite row locked `for update`.
2. Inviter has an active pair: `{"error":"already_paired"}`.
3. Looks for a row for this couple (`least`/`greatest`) that ended within 7 days: sets `ended_at = null`. Otherwise inserts a new pair.
4. Marks the invite used and deletes both people's other open invites.
5. A `unique_violation` is caught and returned as `{"error":"already_paired"}`.
6. Success: `{"pair_id":"…","created_at":"…","restored":true|false}`. A reactivated pair keeps its original `created_at`.

### 4. Leave → `leave_pair() returns void`
1. Sets `ended_at = now()` on the caller's active pair.
2. Ends any `ringing` or `answered` call of that pair (`status = 'ended'`, `ended_at = now()`).
3. With no active pair it does nothing, so repeating is safe. Raises `not_authenticated`.

**Does not write:** notes, sounds, files. Hiding them is [34]'s scope; deleting them is [34]'s purge.

### 5. `start-call` Edge Function (changed)
> Source: `supabase/functions/start-call/index.ts`

The pair lookup adds `.is("ended_at", null)` and still returns 403 `not_paired`. It does not write `calls.pair_id` yet ([34]).

## Contract for frontend
| Screen element | Call | Returns | Used by |
|---|---|---|---|
| My code, QR, Share, "New code", expiry | `pair_invite(p_new)` | `{code, expires_at}` or `{error: already_paired}` | [39] |
| 2 s poll | `select id from pairs where ended_at is null` (existing RLS) | row or none | [39] |
| Field, paste, scan, link | `invite_preview(p_code)` | `{code, inviter_name, inviter_tint}` or `{error}` (`already_paired`, `rate_limited`, `invite_not_found`, `invite_expired`, `invite_used`, `cannot_pair_self`) | [39], [40] |
| "Pair" in the confirm sheet | `accept_invite(p_code)` | `{pair_id, created_at, restored}` or `{error}` (same set as above) | [39] |
| Leave pair | `leave_pair()` | void | [41] |
| `refresh()` | `pairs` select filtered `ended_at is null` | active row | [37], [41] |

## Blast Radius
| Change | What breaks |
|---|---|
| `accept_invite` returns `jsonb` | `SessionStore.acceptInvite` (decodes a `Pair`) until [39] |
| Insert policy dropped | `SessionStore.createInvite()` until [39] replaces it with `invite()` |
| `unique (user_a)` / `(user_b)` gone | Any code assuming at most one `pairs` row per user. Always filter `ended_at is null` |
| `is_paired_with` stricter | A user with only an ended pair loses read access to their ex's profile and sounds. Intended |
| `rls_rpc.test.sql`, `calls_rules.test.sql`, `sounds.test.sql`, function tests | Update where they assume the old invite insert or `accept_invite` result |

## File Reference
| File | Role |
|---|---|
| `supabase/migrations/<timestamp>_pairing_lifecycle.sql` | **new** |
| `supabase/seed.sql` | 2A, 2B, 3B users, profiles and the 2A↔2B pair |
| `supabase/functions/start-call/index.ts` | active-pair filter |
| `supabase/tests/database/rls_rpc.test.sql` | new cases and fixes for the removed behaviour; new file `pairing.test.sql` is fine |
| `supabase/functions/tests/calls.test.ts` | `start-call` with an ended pair |

---

## Acceptance Criteria
- [x] AC1: `pair_invite` returns a 6-character code from the allowed alphabet with `expires_at` about 1 hour ahead; a second call returns the same code; with `p_new` true it returns a different one and only one open invite exists.
- [x] AC2: `pair_invite` with under 5 minutes left replaces the invite. Paired caller gets `{error: already_paired}`.
- [x] AC3: Direct `insert into pair_invites` as an authenticated user is denied.
- [x] AC4: `invite_preview` returns `inviter_name` and `inviter_tint` for a live code, accepts `k7m-q2p` style input, and returns each of `invite_not_found`, `invite_expired`, `invite_used`, `cannot_pair_self`, `already_paired` for the matching case.
- [x] AC5: After 5 failed previews or accepts the 6th returns `rate_limited` and the attempt rows are still present afterwards; `cannot_pair_self` and success log nothing; the limit lifts after 10 minutes (shift `created_at` in the test).
- [x] AC6: `accept_invite` creates a pair and returns `{pair_id, created_at, restored: false}`; the invite is marked used and both users' other open invites are gone.
- [x] AC7: After `leave_pair`, accepting the same couple's invite within 7 days returns `restored: true` with the original `pair_id` and `created_at`; after 8 days (shift `ended_at`) it creates a new row.
- [x] AC8: Two simultaneous accepts of each other's codes leave one active pair and return `already_paired` to the loser, never a raw `23505`.
- [x] AC9: `leave_pair` sets `ended_at`, ends a ringing and an answered call of the pair, and is a no-op when repeated or unpaired.
- [x] AC10: `is_paired_with` and `current_pair_id()` are false/null for a user whose only pair has ended; the ex can no longer read the other person's profile.
- [x] AC11: `start-call` returns 403 `not_paired` for a user whose pair ended (Deno test).
- [x] AC12: `purge-pairing-leftovers` removes attempts older than 1 day and invites expired over 1 day ago, and keeps newer ones.
- [x] AC13: Seed users 2A, 2B, 3B exist with password `password`; 2A↔2B are paired, 3B is unpaired, 1A↔1B content is untouched.
- [x] AC14: `supabase db reset && supabase test db && supabase db lint` and the function tests pass.

## Required Changes
- **Migration**: [Data Model](#data-model), `new_invite_code`, the four RPCs, the cron job, grants to `authenticated` only.
- **Seed**: [A1](#decision-log), [A2](#decision-log); reset and re-run `seed-notes.sh` and `seed-sounds.sh` afterwards.
- **Edge Function**: [Writers §5](#writers).
- **Tests**: pgTAP for the paired user, the partner, `stranger@example.com` (denied) and 2A after leaving; fix the existing tests listed in [Blast Radius](#blast-radius).

## Features Catalog
- **Extends**: #1 Accounts and pairing ([features.md](../context/features.md#1-accounts-and-pairing)). The developer rewrites that entry after [41] lands (spec §11).
- **Closes known gaps**: none quoted yet.

## Open Questions
- [ ] Open item 2: expected users in one year and the hosted Supabase plan. Needed to confirm the Scaling baseline and the rate-limit triggers. Does not block this build. See [open-items.md](../open-items.md).

---
*Status: COMPLETED — PR #PENDING*
