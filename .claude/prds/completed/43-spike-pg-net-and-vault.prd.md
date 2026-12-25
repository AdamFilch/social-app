# [43]: Spike: pg_net and Vault for the purge cron

**Source:** [architecture/onboarding-pairing.md](../../architecture/onboarding-pairing.md) Risks. **Blocks:** [34]. **Open item:** Row 5 in [open-items.md](../../open-items.md).

A spike. It answers one question and changes no application code. It runs before the ticket it blocks so the answer is known before that ticket is built.

## Summary
Question: how does the daily `purge-ended-pairs` cron call the Edge Function through `pg_net` with a service key from Vault, locally and on hosted? Candidate local URLs are `http://host.docker.internal:54321/functions/v1/purge-ended-pairs` or the internal Kong host.

## Users
- **Primary**: the developer agent building [34], and Adam reading the answer.
- **Not for**: end users. Nothing ships from this ticket.

## Scope
**MVP**
- Answer the question below with evidence
- Record the answer in the architecture doc's Risks table, replacing the TBD
- Report the answer to the user so the open-items row can be deleted

**Out of scope**
- Building the blocked ticket, or any migration, function or screen that stays in the repo. Throwaway test files and scripts are fine and are deleted afterwards

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [How to answer](#how-to-answer)
3. [Output](#output)
4. [Acceptance Criteria](#acceptance-criteria)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| D1 | Spikes are separate tickets | Run before the tickets they block | The answer arrives before the build starts, so a finding can't change a plan mid-ticket | User |
| D2 | Where the answer lives | The architecture doc's Risks row, plus the blocked PRD if the answer changes it | CLAUDE.md: settled items leave open-items.md and are recorded where they belong | Claude — straightforward |

## How to answer
Locally: with `supabase start` and `supabase functions serve` running, create a Vault secret and a throwaway function that calls `net.http_post` with it, and find the URL the DB container can reach (try both candidates; check `net._http_response`). Check the call is rejected without the key. Hosted: read the Supabase docs and dashboard for the project URL, Vault availability and `pg_net` on the plan; do not push anything to hosted.

## Output
The working local URL and the exact steps to create the Vault secret locally and on hosted, including how the function URL differs between them and whether the migration can hold it or must read it from Vault. Recorded in the architecture Risks row 'pg_net reaching…' and in [34]'s Data Model scheduled-job section.

## Acceptance Criteria
- [x] AC1: A local `net.http_post` reaches a served function with the Vault key and gets a 2xx; without the key it is rejected.
- [x] AC2: The answer lists the local URL, the hosted URL source and the Vault steps for both.
- [x] AC3: The architecture Risks row is updated and no throwaway files remain.
- [x] AC4: `supabase db reset && supabase test db` passes with the repo unchanged.

---
*Status: COMPLETED — PR #78*
