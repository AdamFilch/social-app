# [36]: Backend — Sign in with Apple

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 4), [design spec](../design/specs/onboarding-pairing.md) §3.2, §4.3, §4.4. **Frontend half:** [36-frontend-sign-in-with-apple.prd.md](36-frontend-sign-in-with-apple.prd.md). **Depends on:** [33]: Pairing lifecycle merged (it adds the seed users 2A, 2B, 3B).

Release builds sign in with Apple only. This half sets up the server side: the Apple provider on the Supabase config, the Email provider turned off on hosted so nothing else works in Release, and the docs that still describe email codes and Mailpit.

## Summary
`supabase/config.toml` enables `[auth.external.apple]` with the bundle id `com.adamfilchoir.buttercup`. The hosted project gets the same provider settings and has the Email provider (sign-ups and sign-ins) switched off. `claude.md` and `README.md` sign-in sections and seed tables are rewritten for one-tap Debug buttons. No migration.

## Users
- **Primary**: Adam, doing the hosted setup once; the developer agent signing in with seed users.
- **Not for**: end users.

## Scope
**MVP**
- `[auth.external.apple]` in `supabase/config.toml`
- Hosted Apple provider and Email provider off (manual, below)
- `claude.md` and `README.md` rewrites

**Out of scope**
- Seed users 2A, 2B, 3B: done in [33]
- Apple token revoke on account deletion: [32]

## Manual setup (Adam)
1. Needs the paid Apple Developer account (Arch D2, coming soon). Nothing here can be finished before it.
2. Supabase dashboard › Authentication › Providers › Apple: enable, client id = `com.adamfilchoir.buttercup`.
3. Same dashboard › Providers › Email: turn **off** sign-ups and sign-ins on the hosted project (`nxqcwchrigseounzkvvz`) so Release is Apple-only.
4. Local stack keeps email and password so the Debug seed buttons work.

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Contract for frontend](#contract-for-frontend)
3. [File Reference](#file-reference)
4. [Acceptance Criteria](#acceptance-criteria)
5. [Required Changes](#required-changes)
6. [Open Questions](#open-questions)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| Arch D2 | Apple account | Paid, coming soon | Needed for the capability and hosted provider | User |
| Arch D10 | Sign-in | Sign in with Apple only in Release (`signInWithIdToken`). Email-code UI removed | | User |
| Arch D11 | Test sign-in | Debug one-tap buttons for 1A, 1B, 2A, 2B, 3A, 3B with password `password` on the local stack | | User |
| Arch Open Q2 | Email on hosted | Turn the Email provider off on hosted | Release must be Apple-only | User (moved into this ticket) |
| A1 | Local Apple provider | `[auth.external.apple]` `enabled = true` with `client_id` set; secret read from an environment variable, never committed | CLAUDE.md: secrets stay in the shell environment | Claude — straightforward |

## Contract for frontend
| Frontend need | Provided by |
|---|---|
| `client.auth.signInWithIdToken(.apple, idToken, nonce)` works on hosted | Apple provider enabled with the bundle id |
| `client.auth.signIn(email:, password:)` works locally for six seed users | Seed from [33]; email provider stays on locally |
| Docs say how to sign in | `claude.md` and `README.md` rewrites |

## File Reference
| File | Role |
|---|---|
| `supabase/config.toml` | Apple provider |
| `claude.md`, `README.md` | Sign-in sections and seed tables: no Mailpit codes; one-tap buttons 1A 1B 2A 2B 3A 3B with their states; the "To test pairing" paragraph updated |

---

## Acceptance Criteria
- [x] AC1: `supabase start` still works with the Apple provider block, and `supabase status` is clean.
- [ ] AC2: On hosted, an email sign-up or sign-in attempt is rejected; a Sign in with Apple token from a real device is accepted (checked once the paid account exists, using [36] Frontend).
- [x] AC3: `claude.md` and `README.md` no longer mention Mailpit codes or email-code sign-in, list the six seed users with their states and UUID prefixes `1111`, `2222`, `3333`, `5555`, `6666`, `7777`, and explain two-simulator pairing without a pasted email code.
- [x] AC4: No secret is committed (`git diff` shows the provider secret as an `env(...)` reference only).
- [x] AC5: `supabase db reset && supabase test db && supabase db lint` still pass.

## Required Changes
- **Config**: [A1](#decision-log).
- **Docs**: the rewrites listed in [File Reference](#file-reference).
- **Hosted**: the manual steps above; the developer records that they are done, Adam does them.

## Features Catalog
- **Extends**: #1 Accounts and pairing.
- **Closes known gaps**: none quoted yet.

## Open Questions
- [ ] Tracked as open item 13 in [open-items](../open-items.md). The paid Apple Developer account doesn't exist yet (Arch D2). AC2 and the hosted steps wait for it; everything else can be built now.

---
*Status: PARTIAL — PR #34, waiting on the paid Apple Developer account (open item 13)*
