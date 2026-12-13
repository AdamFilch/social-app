# [51]: Remove Hobbies

**Depends on:** nothing. **Unblocks:** [34] no longer has to scope or purge hobby tables.

Adam won't use hobby tracking, so the feature comes out of the app, the schema, the seed, the tests and the docs. The app becomes three tabs: Calling, Notes, Sounds.

## Summary
The Hobbies tab is only a placeholder title in `Buttercup/ContentView.swift`, but the init migration ships the whole Hobbies backend: the `hobby_kind` enum, the `catalog_entries`, `items`, `logs` and `checkins` tables with RLS, four RPCs, and realtime on `items` and `checkins`. This ticket removes the tab, drops that backend in a new migration, removes the hobby seed rows and pgTAP cases, and updates the living docs. Nothing outside the init migration and `rls_rpc.test.sql` reads these tables.

## Users
- **Primary**: Adam, who gets a three-tab app with no dead feature.
- **Also**: the developer agent building [34], which no longer has to add `pair_id` to hobby tables or purge them.

## Scope
**MVP**
1. **App:** in `Buttercup/ContentView.swift`, remove `case hobbies` from `AppTab` along with its title, icon and `switch` branch. Check that the custom tab bar lays out well with three tabs.
2. **Migration** (`supabase migration new remove_hobbies`), in this order:
   - `alter publication supabase_realtime drop table public.items, public.checkins`
   - drop the functions `set_progress(uuid, uuid, int, int, int, smallint, numeric)`, `log_increment(uuid, uuid)`, `check_in(public.hobby_kind, date)` and `finish_item(uuid)`
   - drop the tables `logs`, `checkins`, `items` and `catalog_entries` (policies and indexes go with them)
   - `widget_push_tokens`: delete rows where `widget_kind = 'hobby'`, then replace the check constraint with `widget_kind in ('notes')`
   - drop the type `public.hobby_kind`
3. **Seed** (`supabase/seed.sql`): remove the `catalog_entries`, `items`, `logs` and `checkins` inserts.
4. **pgTAP** (`supabase/tests/database/rls_rpc.test.sql`): remove the items, catalog, logs and checkins cases, change the realtime publication assertion to `notes, calls, sounds`, and fix `plan(n)`. Add `hasnt_table` cases for the four dropped tables.
5. **Docs:**
   - README: remove hobby tracking from the intro and the status line.
   - `.claude/context/product.md`: remove feature 3 and the "Sharing hobbies" reason; "three features" becomes two.
   - `.claude/context/features.md`: the four-tab shell becomes three.
   - `.claude/context/technical-spec.md`: remove the enum, the four tables, the RPCs, `HobbyStore`, the hobby widget and the Hobbies tab from the tab bar.
   - `tech-stack.md`, `design.md`, `decisions.md`, `feature-ideas.md`: remove or update hobby mentions.
   - Delete `.claude/context/hobby-tracker-spec.md`.
   - In `.claude/prds/34-pair-scoping-and-purge.prd.md`, remove the lines saying the Hobbies backend must repeat the `pair_id` pattern.
6. **`.claude/open-items.md`:** delete any hobby rows.

**Out of scope**
- Pushing the migration to hosted. Adam runs `supabase db push` himself after merge.
- Design mockups and specs under `.claude/design/`, and completed or partial PRDs. These are historical records, so they stay as written.

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| H1 | Scope | Tab, backend and docs | The feature won't be used, and dead schema still costs tests, RLS and purge work in [34] | User |
| H2 | How to drop | A new migration; the init migration is untouched | Pushed migrations are immutable (`scripts/checks/migrations-immutable.sh`) | Claude — straightforward |
| H3 | Hosted data | Drop without exporting | No real hobby data exists; Adam confirms in review | Claude — Adam confirms |
| H4 | Design mockups, specs and old PRDs | Leave them as written | They record past design, not the current app | Claude — straightforward |

## File Reference
| File | Change |
|---|---|
| `Buttercup/ContentView.swift` | Remove `AppTab.hobbies` |
| `supabase/migrations/<ts>_remove_hobbies.sql` | **new**: drops |
| `supabase/seed.sql` | Remove hobby rows |
| `supabase/tests/database/rls_rpc.test.sql` | Remove hobby cases, add `hasnt_table` |
| `README.md`, `.claude/context/*.md` | Doc updates; delete `hobby-tracker-spec.md` |
| `.claude/prds/34-pair-scoping-and-purge.prd.md` | Remove the Hobbies lines |

---

## Acceptance Criteria
- [x] AC1: The app shows three tabs (Calling, Notes, Sounds), and nothing on screen says "Hobbies". Checked on a simulator as seed user 1A.
- [x] AC2: After `supabase db reset`, the tables `catalog_entries`, `items`, `logs` and `checkins`, the four RPCs and `hobby_kind` don't exist, and the realtime publication holds `notes`, `calls` and `sounds`.
- [x] AC3: `supabase test db` and `supabase db lint` pass, and `supabase db advisors --local --type security` reports no new warnings.
- [x] AC4: The build check passes with warnings as errors, and SwiftLint and SwiftFormat are clean.
- [x] AC5: `grep -ri hobb` outside `.claude/design/`, `.claude/prds/completed/`, `.claude/prds/partial/`, this PRD and the new migration finds only the removal notes in `decisions.md` and `design.md` (the old decision rows stay as history).
- [x] AC6: The init migration is unchanged, and `scripts/checks/migrations-immutable.sh origin/main` passes.

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| `supabase db push` drops the hosted tables for good | Certain once pushed | Hobby data is gone | There's no real data; Adam pushes by hand after merge |
| A missed reference to a dropped table or RPC | Low | A query or a test fails | AC5's grep, `supabase test db` and the build check |
| The tab bar spacing looks off with three tabs | Low | Cosmetic | AC1 simulator check |

---
*Status: DONE — ticket [51]*
