# [34]: Pair scoping and purge

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 3). **Depends on:** [33]: Pairing lifecycle merged. **Blocks:** [41], [32], and the Hobbies backend (which must repeat the pattern).

Today a new partner would see the old partner's notes, sounds and calls, because they are visible by sender and caller, not by pair. This ticket scopes notes, sounds and calls to the pair they were made in. When a pair ends, its content disappears for both people at once. If the same two pair again within 7 days it comes back. After 7 days a daily job deletes the rows and the storage files.

## Summary
Adds `pair_id` to `notes`, `sounds` and `calls`, set by a shared trigger, and moves the select policies, storage read policies and two sound functions onto it. Adds the `purge-ended-pairs` Edge Function and its `pg_net` cron. Three items in [open-items.md](../open-items.md) (4, 5, 6) must be answered while building this; they are listed as the first steps in [Required Changes](#required-changes) and are not resolved here.

## Users
- **Primary**: two paired people, and the one who left, and their ex.
- **Not for**: the Hobbies tables. Their backend adds `pair_id` with `set_pair_id()` and joins the purge.

## Scope
**MVP**
- `pair_id` on `notes`, `sounds`, `calls`; `set_pair_id()`; backfill
- RLS and storage select changes; `set_sound_position()`; `reorder_sounds`
- `start-call` writes `calls.pair_id`
- `purge-ended-pairs` Edge Function and its cron
- pgTAP (paired, partner, stranger, ex) and Deno tests

**Out of scope**
- Hobbies tables: the Hobbies backend
- Immediate purge on account deletion: [32]
- Making the sound-delete storage policy row-based: arch Risks, only if the outbox order changes
- Offline notes cache: arch D16 (open item 7)

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Overview](#overview)
3. [Data Model](#data-model)
4. [Writers](#writers)
5. [Blast Radius](#blast-radius)
6. [File Reference](#file-reference)
7. [Acceptance Criteria](#acceptance-criteria)
8. [Required Changes](#required-changes)
9. [Open Questions](#open-questions)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| Arch D14 | Data on leave | Notes, sounds, calls (and later hobbies) hidden from both at once by `pair_id`, purged with rows and files 7 days after `ended_at`. Same-person re-pair within 7 days restores. Purge = `pg_cron` daily + an Edge Function using the Storage API | | User |
| Arch D12 | Hosted data | Start fresh. Only the local seed pair needs a backfill | | User |
| Arch D16 | Offline notes cache | Out of scope | | User |
| A1 | `set_pair_id()` source of truth | The **sender's** active pair, read from `sender_id` (not `auth.uid()`), overwriting any client value; raises `not_paired` when none | Seed inserts as superuser must work; a client can't attach a row to another pair | Claude — from the architecture |
| A2 | Trigger order on `sounds` | `sounds_pair_id` fires before `sounds_set_position` (alphabetical: `p` before `s`) | `set_sound_position` reads `pair_id` | Claude — from the architecture |
| A3 | Storage `sounds` delete policy | Unchanged (own or partner's folder via `is_paired_with`) | The outbox deletes the row before the file | Claude — from the architecture |
| A4 | Purge batching | Up to 20 pairs per run; storage removal in chunks of 100 until open item 6 is answered | The architecture's stated default | Claude — straightforward |

## Overview
`current_pair_id()` ([33]) is the one lookup every policy uses, written as `(select public.current_pair_id())` so Postgres runs it once per statement. A row is visible when its `pair_id` equals the caller's current pair. When the pair ends, `current_pair_id()` is null for both people, so nothing matches. A reactivation brings the same `pair_id` back.

Questions the data answers:
1. **Can I see this note, sound or call?** → `pair_id = (select current_pair_id())`.
2. **Which files belong to a pair?** → `notes.image_path` and `sounds.audio_path` where `pair_id = $1`.

Non-obvious design decisions:
1. **Storage reads follow the table rows.** The storage policy asks `exists (select 1 from public.notes n where n.image_path = name)`, and notes RLS answers it, so a hidden note's file is hidden too. Whether this behaves as expected for the ex is open item 4.
2. **The purge deletes files first, then the `pairs` row.** The row delete cascades to notes, favourites, sounds and calls. A crashed run leaves the row in place and is retried the next day; deleting a file twice is harmless.
3. **Re-pair and purge never race.** `accept_invite` reactivates only rows ended within 7 days; the purge touches only older ones ([33]).

## Data Model
### Scope columns (**new**)
| Table | Column | Set by | Index |
|---|---|---|---|
| `notes` | `pair_id uuid not null → pairs(id) on delete cascade` | `before insert` trigger `notes_pair_id` | `(pair_id, created_at desc)` |
| `sounds` | same | trigger `sounds_pair_id` | `(pair_id, position)` |
| `calls` | same | `start-call` (service role) | `(pair_id, created_at desc)` |

**Backfill:** local rows get the seed pair's id before `set not null`. **Reset needed:** yes.

### Policy and function changes
| Object | Change |
|---|---|
| RLS `notes select` | `pair_id = (select current_pair_id())`. Insert stays sender-only; the trigger enforces the pair |
| RLS `favourites select` | Adds `exists (select 1 from notes n where n.id = note_id)` (goes through notes RLS) |
| RLS `sounds select / update / delete` | `pair_id = (select current_pair_id())` |
| RLS `calls select` | `pair_id = (select current_pair_id())` |
| Storage `notes` select | Own folder, or `exists` against `public.notes` on `image_path` |
| Storage `sounds` select | Own folder, or `exists` against `public.sounds` on `audio_path` |
| `set_sound_position()` | `min(position)` over `where s.pair_id = new.pair_id` |
| `reorder_sounds(ordered_ids)` | Locks and checks `where s.pair_id = public.current_pair_id()` |
| **new** `set_pair_id()` | Shared trigger function, see [A1](#decision-log) |

### Scheduled job (**new**)
`purge-ended-pairs`, daily: `net.http_post` (`pg_net`) to the Edge Function, using the project URL and a service key read from Vault.

## Writers
### 1. Purge ended pairs → `purge-ended-pairs` Edge Function
> Source: `supabase/functions/purge-ended-pairs/index.ts` (**new**)

**Trigger:** the daily cron.

**What it does:**
1. Rejects any caller that isn't the service key.
2. Picks up to 20 pairs with `ended_at < now() - interval '7 days'`.
3. For each: collects `notes.image_path` and `sounds.audio_path` by `pair_id`, removes them with `storage.from(bucket).remove(paths)` in chunks, then runs `delete from pairs where id = $1 and ended_at < now() - interval '7 days'`.
4. Returns `{purged: n}`.

**Edge cases:** a missing file is fine. A failed chunk stops that pair and leaves its row for tomorrow. A pair reactivated mid-run is skipped by the `ended_at` guard on the delete.

**Does not write:** profiles (each user keeps theirs).

### 2. `start-call` writes `calls.pair_id`
> Source: `supabase/functions/start-call/index.ts`

Selects the active pair's `id` (already filtered in [33]) and adds it to the `calls` insert.

## Blast Radius
| Change | What breaks |
|---|---|
| `pair_id not null` on notes, sounds, calls | Any insert that bypasses the trigger or runs for an unpaired sender fails with `not_paired`. `Outbox` handles this in [41] |
| RLS by pair | Seed notes, sounds and calls need the backfill; `seed.sql` inserts run as superuser and rely on `sender_id` |
| Storage select by row | A file whose row is deleted becomes unreadable at once. The unsend and outbox order must keep deleting the row before the file |
| `sounds.test.sql`, `rls_rpc.test.sql`, `calls_rules.test.sql`, function tests | Update expectations; add the ex-partner cases |

## File Reference
| File | Role |
|---|---|
| `supabase/migrations/<timestamp>_pair_scoping.sql` | **new** |
| `supabase/functions/purge-ended-pairs/index.ts` | **new** |
| `supabase/functions/start-call/index.ts` | writes `pair_id` |
| `supabase/functions/_shared/` | storage-remove helper, shared with [32] |
| `supabase/seed.sql`, `supabase/tests/database/*.sql`, `supabase/functions/tests/` | backfill and cases |

---

## Acceptance Criteria
- [ ] AC1: A note, sound and call made by 1A show for 1A and 1B and not for 3A (stranger) or any user outside the pair.
- [ ] AC2: After 2A leaves the 2A↔2B pair, neither can read that pair's notes, sounds, calls or favourites, and neither can read the files in `storage.objects` (as 2B, as 3A, and as 2A the ex).
- [ ] AC3: Re-pairing 2A↔2B within 7 days brings all of it back with the same `pair_id`.
- [ ] AC4: A client-supplied `pair_id` is overwritten by the trigger; an unpaired sender gets `not_paired`.
- [ ] AC5: `set_sound_position` and `reorder_sounds` only see the caller's current pair; a new partner's sounds don't shift the old partner's order.
- [ ] AC6: `purge-ended-pairs` rejects a non-service caller, purges only pairs ended over 7 days ago (rows cascade, files gone from both buckets), leaves younger ended pairs and active pairs alone, and is safe to run twice.
- [ ] AC7: The cron runs the function locally through `pg_net` (shown by a manual `select cron.schedule` trigger or direct `net.http_post`).
- [ ] AC8: `start-call` stores `calls.pair_id` of the active pair.
- [ ] AC9: `supabase db reset && supabase test db && supabase db lint` and the function tests pass.

## Required Changes
- **First, before the migration (spikes; report each answer to the user and delete the open-items row it settles):**
  - Open item 4: pgTAP spike of the `exists` storage policies as partner, stranger (3A) and ex (2A).
  - Open item 5: `pg_net` URL and Vault secret setup, locally and on hosted. Local URL candidates in the architecture Risks: `http://host.docker.internal:54321/functions/v1/purge-ended-pairs` or the internal Kong host.
  - Open item 6: how many paths `storage.remove` accepts per call (chunks of 100 until confirmed).
- **Migration**: [Data Model](#data-model).
- **Edge Functions**: [Writers](#writers).
- **Tests**: pgTAP and Deno for paired, partner, stranger and ex.

## Features Catalog
- **Extends**: #1 Accounts and pairing. Also touches the notes, sounds and calls entries' visibility rules.
- **Closes known gaps**: none quoted yet.

## Open Questions
- [ ] Open item 4 (blocks this ticket): do the storage read rules hide files from an ex-partner? Spike in pgTAP. See [open-items.md](../open-items.md).
- [ ] Open item 5 (blocks the 7-day purge): `pg_net` URL and Vault secret setup, local and hosted.
- [ ] Open item 6 (blocks the purge and [32]): paths per `storage.remove` call.

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Storage `exists` policies don't apply table RLS as expected | Medium | An ex could still read files | Open item 4 spike first; fall back to a pair-folder rule if it fails |
| A new partner deletes old-pair sound files in your folder by guessing the UUID path | Low | Lost old files | Make the delete policy row-based if the outbox order changes |

---
*Status: READY — ticket [34]*
