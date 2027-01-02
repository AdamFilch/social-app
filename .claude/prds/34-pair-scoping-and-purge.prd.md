# [34]: Pair scoping and purge

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 3). **Depends on:** [33]: Pairing lifecycle merged, and the spikes [42], [43] and [44] answered. **Blocks:** [41] and [32].

Today a new partner would see the old partner's notes, sounds and calls, because they are visible by sender and caller, not by pair. This ticket scopes notes, sounds and calls to the pair they were made in. When a pair ends, its content disappears for both people at once. If the same two pair again within 7 days it comes back. After 7 days a daily job deletes the rows and the storage files.

## Summary
Adds `pair_id` to `notes`, `sounds` and `calls` (set by a shared trigger on `notes` and `sounds`, and by `start-call` on `calls`), and moves the select policies, storage read policies and two sound functions onto it. Adds the `purge-ended-pairs` Edge Function and its `pg_net` cron. The spikes [42], [43] and [44] answered the three questions it depended on.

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
| [43] | Cron authentication | A secret key on `apikey`, `verify_jwt = false`, and the function checks the key itself against every key in `SUPABASE_SECRET_KEYS`, with a plain comparison rather than a constant-time one: the key is long and random and the call goes over a network. See [Scheduled job](#scheduled-job-new) | The legacy `service_role` key is [being retired](https://supabase.com/docs/guides/getting-started/api-keys), and `verify_jwt` also lets the `anon` key through. Accepting every secret key, not only `default`, lets a replacement key have any name; each of those keys already has full `service_role` access | Claude — from the [43] spike |
| [42] D3 | Signed URL minted while paired | Accepted: it keeps working after the pair ends. No extra work here | The app creates no signed links, an ex could already have saved the files, and the 7-day purge removes them | User |
| D1 | Files with no row | A partner can read one only if it was created after their pair's `created_at`. Accepted: a pair restored within 7 days keeps its `created_at`, so they can still read older ones | Stops a new partner from seeing what was made for the old one. Decided 2026-12-25 | User |
| A5 | Reading a pair's file paths | In pages, ordered by `id`, until a page comes back empty | `max_rows = 1000` in `supabase/config.toml` caps every Data API reply, without an error. Reading once would delete the rows of a large pair and leave its other files behind for good | Claude — from the config |

## Overview
`current_pair_id()` ([33]) is the one lookup every policy uses, written as `(select public.current_pair_id())` so Postgres runs it once per statement. A row is visible when its `pair_id` equals the caller's current pair. When the pair ends, `current_pair_id()` is null for both people, so nothing matches. A reactivation brings the same `pair_id` back.

Questions the data answers:
1. **Can I see this note, sound or call?** → `pair_id = (select current_pair_id())`.
2. **Which files belong to a pair?** → `notes.image_path` and `sounds.audio_path` where `pair_id = $1`.

Non-obvious design decisions:
1. **Storage reads follow the table rows.** The read policy stays folder-based (own or current partner) and also hides any file whose row belongs to another pair. A `check` on `notes.image_path` ties each file to one row in its sender's folder, as `sounds` already does. A file with no row (before the insert, or after the delete) is readable by the folder's owner, and by their current partner if it was created after their pair was ([D1](#decision-log)). [42] tested all but that last condition, which was tested later the same way.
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
Text that passed the [42] spike, with the `created_at` condition for [D1](#decision-log) added and tested afterwards on the local stack, to copy into the migration after the scope columns:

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
        and created_at >= (select p.created_at from public.pairs p where p.id = public.current_pair_id())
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
        and created_at >= (select p.created_at from public.pairs p where p.id = public.current_pair_id())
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
| The owner's current partner, a file with no row created after their pair | Yes |
| The owner's current partner, a file with no row created before their pair | No. After a re-pair within 7 days this covers only files from before the original pairing |

Why each part is there:
- Without the `has_hidden_row` condition, the ex reads and lists everything they uploaded.
- Without the `check` on `image_path`, someone in a new pair can insert a note that points at an old pair's file, their own or their ex's, and purging the new pair would delete that file.
- Without the `created_at` condition, a new partner reads files with no row that were made for the old one.
- A policy that needs a visible row hides a partner's file once its row is deleted, so `storage.remove` returns an empty list and leaves the file behind. Sounds delete the row first ([A3](#decision-log)). `has_hidden_row` is false for a deleted row, so removal still works.

`has_hidden_row` repeats the `pair_id` rule of the table policies. If `notes` or `sounds` select ever hides rows for another reason, change it too. It is also callable as an RPC, where for `notes` and `sounds` it only says whether a path the caller already knows has a row outside their current pair.

A file has no row if its row was deleted and the removal failed, or if it was uploaded and its row was never inserted. Either way it stays readable by the folder's owner, but not by a partner from a later pair, and the purge never finds it (open item 44).

### Scheduled job (**new**)
`purge-ended-pairs`, daily: `pg_cron` calls the Edge Function with `net.http_post` (`pg_net`), reading the project URL and a secret key (`sb_secret_...`) from Vault. The [43] spike ran the text below on the local stack (CLI 2.121.0, `pg_net` 0.20.4, Docker Desktop on macOS). Nothing was run on hosted or on Linux.

#### Migration
On the local stack `pg_net` is not installed today; `pg_cron` and Vault already are. The migration holds no URL and no key.

```sql
create extension if not exists pg_net with schema extensions;

select cron.schedule('purge-ended-pairs', '47 3 * * *', $$
  select net.http_post(
    url := s.url || '/functions/v1/purge-ended-pairs',
    headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', s.key),
    timeout_milliseconds := 150000
  )
  from (
    select
      max(decrypted_secret) filter (where name = 'project_url') as url,
      max(decrypted_secret) filter (where name = 'secret_key') as key
    from vault.decrypted_secrets
  ) s
  where s.url <> '' and s.key <> ''
$$);
```

#### Function config and caller check
Add to `supabase/config.toml`, then restart `supabase functions serve`:

```toml
[functions.purge-ended-pairs]
verify_jwt = false
```

The function's own check is then the only thing that protects it, so it comes before any work. `serve()` in `_shared/supabase.ts` cannot be used, because it requires a signed-in user.

```ts
const secretKeys = Object.values(JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS")!));

Deno.serve((req) => {
  const key = req.headers.get("apikey");
  if (!key || !secretKeys.includes(key)) {
    return Response.json({ error: "unauthorized" }, { status: 401 });
  }
  return Response.json({ purged: 0 });
});
```

The last line stands in for the purge. With this code, no key, the `anon` key, the publishable key, the legacy `service_role` key, a wrong secret key and the right secret key sent as `Authorization: Bearer` all get 401. Only a secret key from `SUPABASE_SECRET_KEYS` on `apikey` gets 200. The function accepts every key there, whatever its name, so any secret key of the project can start a purge.

`verify_jwt` cannot do this job. Measured with a function that only reported its headers:

| Request | `verify_jwt` on (local) | `verify_jwt` off (local) |
|---|---|---|
| No key | 401 | reaches the function |
| Legacy `anon` or `service_role` key, on `Authorization: Bearer` or `apikey` | reaches the function | reaches the function |
| Publishable or secret key on `apikey` | reaches the function | reaches the function |
| Publishable or secret key on `Authorization: Bearer` | 401 | reaches the function |
| Wrong or garbage value in either header | 401 | reaches the function |

With the check on, the `anon` key, which ships in the app, still passes. Hosted differs in one row: the [docs](https://supabase.com/docs/guides/functions/auth-headers) say it accepts `sb_` keys on either header. The same page says to send them on `apikey`, and the [docs for service calls](https://supabase.com/docs/guides/functions/auth#service-to-service-calls) say to turn `verify_jwt` off.

#### URL
`project_url` differs between the two stacks, which is why it lives in Vault.

| Stack | `project_url` | Notes |
|---|---|---|
| Local, and CI (not run there) | `http://api.supabase.internal:8000` | A fixed network alias of the Kong container in the CLI source, so it does not depend on `project_id`, Docker Desktop or the `[api]` port. `http://kong:8000` is the other fixed alias and also worked |
| Hosted | `https://nxqcwchrigseounzkvvz.supabase.co` | The project URL, the same as the Release `SUPABASE_URL` |

Also reached the function locally: `http://host.docker.internal:54321` (Docker Desktop resolves the name; the CLI source adds it on Linux, not run; depends on the port) and `http://supabase_kong_buttercup:8000` (depends on `project_id`). `http://127.0.0.1:54321` does not work from the database container.

#### Vault, local
Run from the repo root after every `supabase db reset`, which removes the secrets. Elsewhere `supabase status` finds no key, and the block says so instead of storing an empty one:

```bash
eval "$(supabase status -o env 2>/dev/null | grep '^SECRET_KEY=')"
if [ -z "$SECRET_KEY" ]; then echo 'No key: run from the repo root with the stack up'; else
docker exec -i supabase_db_buttercup psql -U postgres -v ON_ERROR_STOP=1 -v key="$SECRET_KEY" <<'SQL'
with wanted(name, secret) as (values
  ('project_url', 'http://api.supabase.internal:8000'),
  ('secret_key', :'key')
)
select case when s.id is null then vault.create_secret(w.secret, w.name)::text
            else vault.update_secret(s.id, w.secret)::text end
from wanted w left join vault.secrets s using (name);
SQL
fi
```

The statement creates a missing secret and updates an existing one, so it is safe to run again, and running it again is how a value is changed.

#### Vault and deploy, hosted
Nothing here was run on hosted. The statement in step 2 was run on the local stack with a dummy key; the rest comes from the docs.

1. In **Settings > API Keys**, create a secret key used only by this job (for example `purge_ended_pairs`).
2. In the SQL Editor, run `show log_statement;`. The platform default is `ddl`. With `all`, even a successful run of the statement below writes the key to the database log: run `alter role postgres set log_statement = 'ddl';` as its own query, then `show log_statement;` again, and go on only when it shows `ddl` (a role setting applies to new sessions only). Then paste the key over the placeholder, run the statement, and delete the query's snippet afterwards, because the SQL Editor [saves queries automatically](https://github.com/supabase/supabase/blob/master/apps/studio/state/sql-editor/sql-editor-save-coordinator.tsx) unless manual save is on:

   ```sql
   with wanted(name, secret) as (values
     ('project_url', 'https://nxqcwchrigseounzkvvz.supabase.co'),
     ('secret_key', '<the secret key>')
   )
   select case when s.id is null then vault.create_secret(w.secret, w.name)::text
               else vault.update_secret(s.id, w.secret)::text end
   from wanted w left join vault.secrets s using (name);
   ```
3. `supabase functions deploy purge-ended-pairs`, then `supabase db push`, then `supabase functions deploy start-call` straight away. The push makes `calls.pair_id` `not null` and only the new `start-call` sets it, so new calls fail between the last two commands.
4. [Run the job by hand](#running-it-and-seeing-failures). `net._http_response` must show a new row with 200. The commands above can succeed and still leave the job broken, for example if the placeholder was not replaced.

Hosted functions get `SUPABASE_SECRET_KEYS` [by default](https://supabase.com/docs/guides/functions/secrets), so no `supabase secrets set` is needed.

#### Keeping the key out of the database log
Postgres logs the statement behind an error, key and all (`log_min_error_statement` is `error` on the local stack, and Supabase's [log config page](https://supabase.com/docs/guides/database/postgres/postgres-log-config) lists `error` as the platform default).

- Do not call `vault.create_secret` on its own for a name that exists. It fails on the unique name and the key is logged. The statement above avoids this.
- The statement above can still log the key if it errors: a misspelt keyword, function, table or column, a missing quote, bracket or comma, or anything else that makes it fail. Run it as written and change only the placeholder.
- If any statement that contains the key ever errors, find what made it fail, then [replace the key](#replacing-the-key).

#### Replacing the key
This is Supabase's [rotation procedure](https://supabase.com/docs/guides/security/rotate-leaked-api-keys) plus a check that the job still works. Only this job uses the key, so deleting it can stop nothing but the purge, and the next successful run catches up. The function accepts every secret key of the project, so the new key can have any unused name. The dashboard and deploy commands were not run.

**Do step 4 first** if someone is using the old key, or if the job does not exist yet (a statement failed during the hosted setup). If the job does not exist yet, then do steps 1 and 2 and continue with step 3 of the hosted setup.

1. In **Settings > API Keys**, create a new secret key.
2. Run the Vault statement (step 2 of the hosted setup above) with the new key, and delete the snippet afterwards.
3. [Run the job by hand](#running-it-and-seeing-failures) and check that `net._http_response` shows a new row (a higher `id` than before) with 200. On anything else, check the key that was pasted, run `supabase functions deploy purge-ended-pairs --use-api`, and run the job again. Without `--use-api`, CLI 2.121.0 can report success and upload nothing when the source has not changed. If there is still no 200:
   - The old key still exists and has not leaked: put it back with the Vault statement and stop.
   - Otherwise: continue. The purge stays stopped until the job returns 200.
4. Delete the old key and check that it is gone from the list. This cannot be undone.
5. Run `supabase functions deploy purge-ended-pairs --use-api`, run the job by hand once more and check for a new row with 200.

Whether a deployed function stops accepting a deleted key at once, or only after step 5's deploy, is checked once in [open item 5](../open-items.md). Until then, the most a deleted key can do is start a purge, which removes only pairs already past their 7 days.

#### When a secret is missing
With either secret missing or empty (for example right after `supabase db reset`), the job queues nothing. `cron.job_run_details` shows `succeeded` with `return_message` `0 rows`; a run that queued a request shows `1 row`.

Keep the `where` clause. Without it, a missing `project_url` makes `net.http_post` fail on a not-null constraint, and Postgres writes the failing row, **secret key included**, into `cron.job_run_details.return_message` and the database log. The spike reproduced this.

#### Running it and seeing failures
To run the job's command once, without waiting for the schedule:

```sql
do $$ begin execute (select command from cron.job where jobname = 'purge-ended-pairs'); end $$;
```

A few seconds later, read the result. A run started this way writes no `cron.job_run_details` row, so the second query lists only scheduled runs:

```sql
select id, status_code, timed_out, error_msg, content from net._http_response order by id desc limit 5;
select status, return_message, start_time from cron.job_run_details
where jobid = (select jobid from cron.job where jobname = 'purge-ended-pairs')
order by start_time desc limit 5;
```

- `net.http_post` is asynchronous. It queues a row and returns an id, and the request is sent only after the transaction commits.
- `succeeded` with `1 row` in `cron.job_run_details` means the request was queued, not that the purge worked. A 401, a 404, an unknown host and a timeout show up in `net._http_response`, not in the cron history.
- Responses are kept for [6 hours](https://supabase.com/docs/guides/database/extensions/pg_net) and the table is unlogged.
- The default timeout is 5000 ms in 0.20.4 (the docs page says 2000). After a timeout the row has `timed_out = true` and no status, while the local function carried on and finished. The job sets 150000, the hosted [request idle timeout](https://supabase.com/docs/guides/functions/limits).
- A request queued while a slow one was in flight was sent only after the slow one finished. Nothing else in the repo uses `pg_net` today.
- The key sits in `net.http_request_queue` until it is sent, and Supabase [says](https://supabase.com/kb/troubleshooting/database-roles-can-read-request-headers-queued-by-pg_net-ad6357) to treat it as readable by every role that can connect to the database. Locally `anon` and `authenticated` hold `select` on the table but not on `vault.decrypted_secrets`, and the Data API does not expose the `net` schema (406). Keep it that way.

Hosted plan: the docs pages for `pg_cron`, `pg_net` and Vault name no plan requirement, but this was not checked against the project (open item 2). Free projects are [paused after a week of inactivity](https://supabase.com/pricing); a paused project should be expected to run no jobs.

## Writers
### 1. Purge ended pairs → `purge-ended-pairs` Edge Function
> Source: `supabase/functions/purge-ended-pairs/index.ts` (**new**)

**Trigger:** the daily cron.

**What it does:**
1. Rejects any caller that doesn't send one of the project's secret keys on `apikey` ([Function config and caller check](#function-config-and-caller-check)).
2. Picks up to 20 pairs with `ended_at < now() - interval '7 days'`.
3. For each: collects every `notes.image_path` and `sounds.audio_path` by `pair_id`, in pages ([A5](#decision-log)), removes them with `storage.from(bucket).remove(paths)` in chunks, then runs `delete from pairs where id = $1 and ended_at < now() - interval '7 days'`.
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
| Storage select by row | A file with a row is unreadable by anyone outside that pair, and by everyone once it ends. A file whose row is deleted stays readable by the folder's owner and by the partner they had when it was created. The owner can remove it, and for sounds so can the partner, so the existing delete-row-then-file order keeps working |
| `check` on `notes.image_path` | The `'old'` path in `rls_rpc.test.sql` line 78 must become `<sender_id>/<id>.heic`; that is the only existing test the constraint breaks. The app and the seed already write this form |
| `sounds.test.sql`, `rls_rpc.test.sql`, `calls_rules.test.sql`, function tests | Update expectations; add the ex-partner cases |

## File Reference
| File | Role |
|---|---|
| `supabase/migrations/<timestamp>_pair_scoping.sql` | **new** |
| `supabase/functions/purge-ended-pairs/index.ts` | **new** |
| `supabase/functions/start-call/index.ts` | writes `pair_id` |
| `supabase/functions/_shared/` | storage-remove helper, shared with [32] |
| `supabase/config.toml` | `verify_jwt = false` for `purge-ended-pairs` |
| `supabase/seed.sql`, `supabase/tests/database/*.sql`, `supabase/functions/tests/` | backfill and cases |

---

## Acceptance Criteria
- [ ] AC1: A note, sound and call made by 1A show for 1A and 1B and not for 3A (stranger) or any user outside the pair.
- [ ] AC2: After 2A leaves the 2A↔2B pair, neither can read that pair's notes, sounds, calls or favourites, and neither can read the files in `storage.objects` (as 2B, as 3A, and as 2A the ex).
- [ ] AC3: Re-pairing 2A↔2B within 7 days brings all of it back with the same `pair_id`.
- [ ] AC4: A client-supplied `pair_id` is overwritten by the trigger; an unpaired sender gets `not_paired`.
- [ ] AC5: `set_sound_position` and `reorder_sounds` only see the caller's current pair; a new partner's sounds don't shift the old partner's order.
- [ ] AC6: `purge-ended-pairs` rejects a non-service caller, purges only pairs ended over 7 days ago (rows cascade, files gone from both buckets), leaves younger ended pairs and active pairs alone, and is safe to run twice. A pair with more than 1,000 notes leaves no file behind.
- [ ] AC7: The cron runs the function locally through `pg_net` (shown by a manual `select cron.schedule` trigger or direct `net.http_post`).
- [ ] AC8: `start-call` stores `calls.pair_id` of the active pair.
- [ ] AC9: `supabase db reset && supabase test db && supabase db lint` and the function tests pass.

## Required Changes
- **Spike answers**: build with the answers recorded by [42] (storage read policy text), [43] ([scheduled job](#scheduled-job-new): migration, config, caller check, Vault steps) and [44] (chunk size).
- **Migration**: [Data Model](#data-model).
- **Edge Functions**: [Writers](#writers).
- **Tests**: pgTAP and Deno for paired, partner, stranger and ex. For storage also cover: the ex cannot read their own uploads; a note insert by a caller who is in a new pair (an unpaired one gets `not_paired` first), with their own old path under a new id or with an ex's path, fails with `23514`; `anon` cannot execute `has_hidden_row`; neither a new partner nor the owner can delete a hidden old-pair file; a partner can remove a sound file after deleting its row; and an upload with no row yet succeeds. For a file with no row ([D1](#decision-log)), in both buckets: a new partner cannot read one created before their pair and can read one created after it, and a partner restored within 7 days can read one from the original pair. For the purge ([A5](#decision-log)): a pair with more than 1,000 notes.

## Features Catalog
- **Extends**: #1 Accounts and pairing. Also touches the notes, sounds and calls entries' visibility rules.
- **Closes known gaps**: none quoted yet.

## Open Questions
- [x] The spikes [42], [43] and [44] are all answered: see [Storage read policies](#storage-read-policies), [Scheduled job](#scheduled-job-new) and [A4](#decision-log).

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| A signed URL minted before leaving works until it expires | Low | An ex could fetch a file they could already download while paired | Accepted ([42] D3): the app mints none, and the purge deletes the pair's files after 7 days |
| A new partner deletes old-pair sound files in your folder by guessing the UUID path | Low | Lost old files | A file with a row is hidden, so it cannot be deleted either (tested). Only a file with no row is exposed |
| A file with no row (removal failed after the row was deleted, or the row was never inserted) is never found by the purge | Low | It stays in storage, readable by its owner only once the pair is over | A new partner cannot read it ([D1](#decision-log)). Removing it is open item 44 |

---
*Status: READY — ticket [34]*
