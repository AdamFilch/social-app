# [34]: Pair scoping and purge

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 3). **Depends on:** [33]: Pairing lifecycle merged, and the spikes [42], [43] and [44] answered. **Blocks:** [41] and [32].

Today a new partner would see the old partner's notes, sounds and calls, because they are visible by sender and caller, not by pair. This ticket scopes notes, sounds and calls to the pair they were made in. When a pair ends, its content disappears for both people at once. If the same two pair again within 7 days it comes back. After 7 days a daily job deletes the rows and the storage files.

## Summary
Adds `pair_id` to `notes`, `sounds` and `calls`, set by a shared trigger, and moves the select policies, storage read policies and two sound functions onto it. Adds the `purge-ended-pairs` Edge Function and its `pg_net` cron. Three questions must be answered before this is built; they are the spikes [42], [43] and [44].

## Users
- **Primary**: two paired people, and the one who left, and their ex.

## Scope
**MVP**
- `pair_id` on `notes`, `sounds`, `calls`; `set_pair_id()`; backfill
- RLS and storage select changes; `set_sound_position()`; `reorder_sounds`
- `start-call` writes `calls.pair_id`
- `purge-ended-pairs` Edge Function and its cron
- pgTAP (paired, partner, stranger, ex) and Deno tests

**Out of scope**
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
| Arch D14 | Data on leave | Notes, sounds and calls hidden from both at once by `pair_id`, purged with rows and files 7 days after `ended_at`. Same-person re-pair within 7 days restores. Purge = `pg_cron` daily + an Edge Function using the Storage API | | User |
| Arch D12 | Hosted data | Start fresh. Only the local seed pair needs a backfill | | User |
| Arch D16 | Offline notes cache | Out of scope | | User |
| A1 | `set_pair_id()` source of truth | The **sender's** active pair, read from `sender_id` (not `auth.uid()`), overwriting any client value; raises `not_paired` when none | Seed inserts as superuser must work; a client can't attach a row to another pair | Claude — from the architecture |
| A2 | Trigger order on `sounds` | `sounds_pair_id` fires before `sounds_set_position` (alphabetical: `p` before `s`) | `set_sound_position` reads `pair_id` | Claude — from the architecture |
| A3 | Storage `sounds` delete policy | Unchanged (own or partner's folder via `is_paired_with`) | The outbox deletes the row before the file | Claude — from the architecture |
| A4 | Purge batching | Up to 20 pairs per run; storage removal in chunks of 100 | [44]: a tenth of the documented limit of 1,000 paths per call. Check `error` and never send an empty list, see the [architecture Risks](../architecture/onboarding-pairing.md#risks) | Claude — from the [44] spike |
| [42] D3 | Signed URL minted while paired | Accepted: it keeps working after the pair ends. No extra work here | The app creates no signed links, an ex could already have saved the files, and the 7-day purge removes them | User |

## Overview
`current_pair_id()` ([33]) is the one lookup every policy uses, written as `(select public.current_pair_id())` so Postgres runs it once per statement. A row is visible when its `pair_id` equals the caller's current pair. When the pair ends, `current_pair_id()` is null for both people, so nothing matches. A reactivation brings the same `pair_id` back.

Questions the data answers:
1. **Can I see this note, sound or call?** → `pair_id = (select current_pair_id())`.
2. **Which files belong to a pair?** → `notes.image_path` and `sounds.audio_path` where `pair_id = $1`.

Non-obvious design decisions:
1. **Storage reads follow the table rows.** The read policy stays folder-based (own or current partner) and also hides any file whose row belongs to another pair. A `check` on `notes.image_path` ties each file to one row in its sender's folder, as `sounds` already does. A file with no row (before the insert, or after the delete) is readable by the folder's owner and their current partner. [42] tested this.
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

`notes` also gains `check (image_path = sender_id::text || '/' || id::text || '.heic')`, and `notes (image_path)` and `sounds (audio_path)` get indexes for the storage policies.

### Policy and function changes
| Object | Change |
|---|---|
| RLS `notes select` | `pair_id = (select current_pair_id())`. Insert stays sender-only; the trigger enforces the pair |
| RLS `favourites select` | Adds `exists (select 1 from notes n where n.id = note_id)` (goes through notes RLS) |
| RLS `sounds select / update / delete` | `pair_id = (select current_pair_id())` |
| RLS `calls select` | `pair_id = (select current_pair_id())` |
| Storage `notes` select | Today's own-or-partner rule, plus `not has_hidden_row(...)`. See [Storage read policies](#storage-read-policies) |
| Storage `sounds` select | The same |
| **new** `has_hidden_row(p_bucket, p_name)` | `stable security definer`, executable by `authenticated`. See below |
| `set_sound_position()` | `min(position)` over `where s.pair_id = new.pair_id` |
| `reorder_sounds(ordered_ids)` | Locks and checks `where s.pair_id = public.current_pair_id()` |
| **new** `set_pair_id()` | Shared trigger function, see [A1](#decision-log) |

### Storage read policies
Text that passed the [42] spike, to copy into the migration after the scope columns:

```sql
alter table public.notes add check (image_path = sender_id::text || '/' || id::text || '.heic');
create index notes_image_path_idx on public.notes (image_path);
create index sounds_audio_path_idx on public.sounds (audio_path);

create function public.has_hidden_row(p_bucket text, p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case p_bucket
    when 'notes' then exists (select 1 from public.notes n where n.image_path = p_name and n.pair_id is distinct from public.current_pair_id())
    when 'sounds' then exists (select 1 from public.sounds s where s.audio_path = p_name and s.pair_id is distinct from public.current_pair_id())
    else true
  end;
$$;
revoke execute on function public.has_hidden_row(text, text) from public, anon;
grant execute on function public.has_hidden_row(text, text) to authenticated;

alter policy "notes bucket select own or partner" on storage.objects using (
  bucket_id = 'notes' and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or case
      when (storage.foldername(name))[1] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then public.is_paired_with(((storage.foldername(name))[1])::uuid)
      else false
    end
  )
  and not public.has_hidden_row(bucket_id, name)
);
alter policy "sounds bucket select own or partner" on storage.objects using (
  bucket_id = 'sounds' and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or case
      when (storage.foldername(name))[1] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then public.is_paired_with(((storage.foldername(name))[1])::uuid)
      else false
    end
  )
  and not public.has_hidden_row(bucket_id, name)
);
```

| Caller | Reads the pair's files |
|---|---|
| Partner, while paired | Yes |
| Stranger | No |
| Either person after the pair ended, files that have a row, their own uploads included | No |
| Either person after a re-pair within 7 days | Yes |
| The folder's owner, a file with no row | Yes, always |
| The owner's current partner, a file with no row | Yes, **even a new partner** |

Why each part is there:
- Without the `has_hidden_row` condition, the ex reads and lists everything they uploaded.
- Without the `check` on `image_path`, someone in a new pair can insert a note that points at an old pair's file, their own or their ex's, and purging the new pair would delete that file.
- A policy that needs a visible row hides a partner's file once its row is deleted, so `storage.remove` returns an empty list and leaves the file behind. Sounds delete the row first ([A3](#decision-log)). `has_hidden_row` is false for a deleted row, so removal still works.

`has_hidden_row` repeats the `pair_id` rule of the table policies. If `notes` or `sounds` select ever hides rows for another reason, change it too. It is also callable as an RPC, where for `notes` and `sounds` it only says whether a path the caller already knows has a row outside their current pair.

A file has no row if its row was deleted and the removal failed, or if it was uploaded and its row was never inserted. Either way it stays readable by the folder's owner and by whoever is their partner later, a new one included, and the purge never finds it (open item 44).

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
| Storage select by row | A file with a row is unreadable by anyone outside that pair, and by everyone once it ends. A file whose row is deleted stays readable by the folder's owner and their current partner. The owner can remove it, and for sounds so can the partner, so the existing delete-row-then-file order keeps working |
| `check` on `notes.image_path` | The `'old'` path in `rls_rpc.test.sql` line 78 must become `<sender_id>/<id>.heic`; that is the only existing test the constraint breaks. The app and the seed already write this form |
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
- **Spike answers**: build with the answers recorded by [42] (storage read policy text), [43] (`pg_net` URL and Vault steps) and [44] (chunk size).
- **Migration**: [Data Model](#data-model).
- **Edge Functions**: [Writers](#writers).
- **Tests**: pgTAP and Deno for paired, partner, stranger and ex. For storage also cover: the ex cannot read their own uploads; a note insert by a caller who is in a new pair (an unpaired one gets `not_paired` first), with their own old path under a new id or with an ex's path, fails with `23514`; `anon` cannot execute `has_hidden_row`; neither a new partner nor the owner can delete a hidden old-pair file; a partner can remove a sound file after deleting its row; and an upload with no row yet succeeds.

## Features Catalog
- **Extends**: #1 Accounts and pairing. Also touches the notes, sounds and calls entries' visibility rules.
- **Closes known gaps**: none quoted yet.

## Open Questions
- [ ] Blocked by [43] (`pg_net` and Vault setup). Build starts once it is answered. [42] is answered: see [Storage read policies](#storage-read-policies). [44] is answered: see [A4](#decision-log).

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| A signed URL minted before leaving works until it expires | Low | An ex could fetch a file they could already download while paired | Accepted ([42] D3): the app mints none, and the purge deletes the pair's files after 7 days |
| A new partner deletes old-pair sound files in your folder by guessing the UUID path | Low | Lost old files | A file with a row is hidden, so it cannot be deleted either (tested). Only a file with no row is exposed |
| A file with no row (removal failed after the row was deleted, or the row was never inserted) follows its owner into a new pair: the new partner can list and read it, and delete it if it is a sound file | Low | Old audio or a note seen by someone else; the purge never removes it | Open item 44, for Adam to accept or close |

---
*Status: READY — ticket [34]*
