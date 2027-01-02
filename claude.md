# buttercup

Private iOS 18+ app (Swift/SwiftUI) with a Supabase backend. Start with [.claude/context/product.md](.claude/context/product.md); the build details are in [.claude/context/technical-spec.md](.claude/context/technical-spec.md).

## Layout

| Path | What |
| --- | --- |
| `Buttercup/` | iOS app target |
| `ButtercupKit/` | Local Swift package: Supabase client, models, `SessionStore` |
| `supabase/migrations/` | Postgres schema, RLS, RPCs, storage and realtime setup |
| `supabase/seed.sql` | Local test data: two paired users, one unpaired user |
| `supabase/tests/database/` | pgTAP tests |
| `supabase/functions/tests/` | Deno tests for the Edge Functions |
| `.claude/prds/` | Numbered tickets for the developer agent |
| `.claude/open-items.md` | Every open question, spike, TBD and parked item. Add a row whenever you leave something unresolved; delete it once settled |

## Backend

Prereqs: `brew install supabase/tap/supabase livekit livekit-cli deno`, Docker Desktop running.

| Task | Command |
| --- | --- |
| Liveness check (run first) | `supabase status` |
| Start local stack | `supabase start` |
| Rebuild DB from migrations + seed | `supabase db reset` |
| Upload seed note images (after every reset) | `supabase/seed-notes.sh` |
| Upload seed sound files (after every reset) | `supabase/seed-sounds.sh` |
| Tests | `supabase test db` |
| Lint | `supabase db lint` |
| New migration | `supabase migration new <name>` |
| LiveKit dev server (keys `devkey` / `secret`) | `livekit-server --dev --bind 0.0.0.0` |
| Serve Edge Functions | `cp -n supabase/functions/.env.example supabase/functions/.env && supabase functions serve --env-file supabase/functions/.env` |
| Function tests (needs the two above running) | `supabase status -o env > supabase/functions/tests/.env && deno test --allow-net --allow-env --allow-read --env-file=supabase/functions/tests/.env supabase/functions/tests/` |
| Deploy to hosted | `supabase db push` (project `nxqcwchrigseounzkvvz`) |

Schema changes always go in a new migration; never edit one that has been pushed (enforced by `scripts/checks/migrations-immutable.sh`). The database password and service-role key live only in the shell environment (`SUPABASE_DB_PASSWORD`) and are never committed.

Edge Functions live in `supabase/functions/` (shared helpers in `_shared/`). Local LiveKit values sit in the gitignored `supabase/functions/.env`; hosted values are set with `supabase secrets set`. `supabase db reset` restarts the containers; `supabase functions serve` reconnects on its own, but its first requests can return 502 for a few seconds.

Backend tickets are verified with `supabase db reset && supabase test db && supabase db lint`, plus the function tests when functions change; there is no UI to check.

## Running the app

Needs Xcode 26 and an iOS 26 Simulator, plus an iOS 18 runtime to check the minimum version. Start the backend first (`supabase status`, then `supabase start` if it's down).

The **Debug** configuration points at the local stack (`SUPABASE_URL = http://127.0.0.1:54321` from `Config/Debug.xcconfig`, and the local demo anon key as a build setting in `Buttercup.xcodeproj`; both are read through `Buttercup/Info.plist`). **Release** points at the hosted project. Don't swap these values in a commit (enforced by `scripts/checks/config-environments.sh`).

| Task | Command |
| --- | --- |
| Build check | `xcodebuild -project Buttercup.xcodeproj -scheme Buttercup -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17' build` |
| Run | Open `Buttercup.xcodeproj`, pick the `Buttercup` scheme and an iPhone simulator, press Run |

Release builds sign in with Apple only. Debug builds add six one-tap seed-user buttons to the sign-in sheet, which sign in with email and password `password` against the local stack. No email code is used anywhere.

| Button | Name | UUID prefix | State after sign-in |
| --- | --- | --- | --- |
| 1A | Adam (`adam@example.com`) | `1111` | Named and paired with 1B, lands on the tabs |
| 1B | Partner (`partner@example.com`) | `2222` | Named and paired with 1A, lands on the tabs |
| 2A | Test 2A (`2a@example.com`) | `5555` | Named and paired with 2B, lands on the tabs |
| 2B | Test 2B (`2b@example.com`) | `6666` | Named and paired with 2A, lands on the tabs |
| 3A | Stranger (`stranger@example.com`) | `3333` | Unpaired, lands on the pair screen |
| 3B | Test 3B (`3b@example.com`) | `7777` | Unpaired, lands on the pair screen |

To see the name screen, clear a seed user's name (`docker exec supabase_db_buttercup psql -U postgres -c "update profiles set display_name = '' where id = '33333333-3333-3333-3333-333333333333'"`) and sign in as that user. `supabase db reset` puts it back.

To test pairing, run two simulators and sign in as 3A on one and 3B on the other. One shows its invite code on the pair screen, the other pastes it into "Or paste their code". The pair screen polls every 5 seconds, so the first one moves on by itself.

`127.0.0.1` only reaches the Mac from the Simulator. On a physical iPhone, copy `Config/Local.xcconfig.example` to the gitignored `Config/Local.xcconfig` with the Mac's local name (`scutil --get LocalHostName` plus `.local`), and set `LIVEKIT_URL` in `supabase/functions/.env` to the same name (see the README). The name follows the Mac across networks, so neither file goes stale.

### Troubleshooting

Check these first when the local app misbehaves:

| Symptom | Usual cause | Fix |
| --- | --- | --- |
| A seed button does nothing, or the app hangs on the loading spinner on a phone | `Config/Local.xcconfig` or `supabase/functions/.env` still holds an IP, or the `.local` name is wrong | Use the Mac's name, not its IP: `scutil --get LocalHostName`, plus `.local`, in both files. Restart `supabase functions serve` |
| `http://<name>.local:54321` won't load | Supabase is down, or the name is wrong | `supabase status`, then `supabase start`, then recheck `scutil --get LocalHostName` |
| Call fails with "Couldn't reach …" | LiveKit not running, a stale `LIVEKIT_URL`, or `functions serve` started before the `.env` changed | Simulator only: `livekit-server --dev --node-ip 127.0.0.1`, no `--bind 0.0.0.0` (it stalls the second joiner about 37 s). Phone: use the `.local` name in `.env` and restart `functions serve`. After the Mac changes networks, restart `livekit-server` |
| Two simulators on one Mac sometimes can't call each other ("Couldn't reach …") | Unreliable: the same setup connects in one run and fails in the next | Retry the call once. If it fails again, use one simulator plus a phone, or a browser at https://meet.livekit.io (Chrome, Custom tab) |

## Testing well

Run the loop in this order and stop at the first failure:

1. `supabase status`: confirm the stack is up.
2. `supabase db reset && supabase/seed-notes.sh && supabase/seed-sounds.sh`: rebuild from migrations and seed, so tests never run against leftover state, then upload the seed notes' images and seed sounds' files (a reset empties the buckets).
3. `supabase test db`: pgTAP tests.
4. `supabase db lint`: must report no errors.
5. When `supabase/functions/` changed: start `livekit-server --dev --bind 0.0.0.0` and `supabase functions serve` (see Backend), wait out the 502 and 503 responses, then run the function tests.
6. When the app changed: run the build check above, then the `ButtercupKit` tests, then sign in on a simulator with the seed user that reaches the screen you touched and step through it.

What to add with a change:

- A new table, policy or RPC gets pgTAP cases next to the existing ones in `supabase/tests/database/`. Cover the paired user, the partner and `stranger@example.com` (who must be denied). Enforced by `scripts/checks/policy-needs-stranger-test.sh`.
- A new or changed Edge Function gets cases in `supabase/functions/tests/`. Use the `signIn`, `call` and `reset` helpers in `calls.test.ts`. Enforced by `scripts/checks/function-needs-test.sh`.
- New fixture data goes in `supabase/seed.sql` with fixed UUIDs, so tests can refer to it.

`ButtercupKit` has a Swift Testing target, `ButtercupKit/Tests/ButtercupKitTests`. Run it with `cd ButtercupKit && BUTTERCUP_WERROR=1 xcodebuild test -scheme ButtercupKit -destination 'platform=iOS Simulator,name=iPhone 17'` (the package is iOS-only, so `swift test` won't work). A change under `ButtercupKit/Sources/` needs a change under `ButtercupKit/Tests/`; `scripts/checks/logic-needs-tests.sh` enforces it in CI. SwiftUI views under `Buttercup/` need no tests, and must not `import Supabase` or `import LiveKit` (SwiftLint rule `kit_only_network_imports`: go through a `ButtercupKit` store); check them by building and a manual simulator run.

Warnings are errors: `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES` in the app, and `BUTTERCUP_WERROR=1` turns on `treatAllWarnings(as: .error)` for `ButtercupKit` (see `Package.swift`). The env var exists because Xcode builds package dependencies with `-suppress-warnings`, which conflicts with an always-on setting, so the Kit's own warnings only show in the Kit build above. Fix a new warning; don't suppress it.

## Lint and convention checks

SwiftLint (`--strict`, config `.swiftlint.yml`) and SwiftFormat (`.swiftformat`) run on every PR. Existing lint violations are frozen in `.swiftlint-baseline.json`, which may only shrink: new code must be clean, and a new rule's existing violations go into the baseline in the same PR. Never add `swiftlint:disable`, `swiftformat:disable`, `gitleaks:allow`, `deno-lint-ignore` or `@ts-ignore`; `scripts/checks/no-new-suppressions.sh` fails the PR.

Local setup: `brew install swiftlint swiftformat` (CI pins SwiftLint 0.65.1 and SwiftFormat 0.64.8, see `ci.yml`).

| Task | Command |
| --- | --- |
| Lint | `swiftlint lint --strict --baseline .swiftlint-baseline.json` |
| Format | `swiftformat .` (CI runs `swiftformat --lint .`) |
| Shrink the baseline after fixing violations | `swiftlint lint --write-baseline .swiftlint-baseline.json` |
| Convention checks | `scripts/checks/<name>.sh origin/main` for `migrations-immutable`, `policy-needs-stranger-test`, `config-environments`, `function-needs-test`, `no-new-suppressions` |

`.github/CODEOWNERS` lists the guardrail files (CI, lint configs, `.gitleaks.toml`, `scripts/checks/`, `.claude/hooks/`) for visibility.

## Guardrails

`.claude/settings.json` (committed, itself a guardrail file) makes Claude Code enforce these rules while it works. CI stays the final gate; the hooks only find problems sooner. Each hook resolves the repo from the edited file's own directory (or the hook input's `cwd`), so agent worktrees are covered.

| Hook | What it does |
| --- | --- |
| `post-edit-lint.sh` (PostToolUse) | Marks the session as edited, then formats and lints the edited `*.swift` (SwiftFormat, SwiftLint against the baseline) and lints `supabase/functions/**/*.ts` (`deno lint`); violations come back to Claude |
| `stop-gate.sh` (Stop and SubagentStop) | Runs only when the working tree is dirty or a file was edited this turn. Then runs SwiftLint and SwiftFormat on changed Swift files, `scripts/checks/*.sh origin/main` (not the `*-selftest.sh` ones) against a snapshot of the working tree (uncommitted and untracked files included), `supabase test db` when `supabase/` changed and the stack is up, and `deno check` and `deno lint` when functions changed. Red blocks the stop, 3 times in a row per session, then it is allowed with a message to report the failures; a green stop resets the count |
| `guard-guardrails.sh` (PreToolUse on edits) | Asks Adam before Claude edits a guardrail file (the `.github/CODEOWNERS` list plus `.claude/settings.local.json`) |
| `guard-migrations.sh` (PreToolUse on edits) | Blocks editing a migration already on `origin/main` |

`permissions.deny` blocks `gh pr merge`, merges through `gh api`, pushes to `main` (including `HEAD:main` and `+` refspecs) and force pushes (`--force`, `-f`, anywhere in the command). Adam merges in GitHub, except low-risk PRs that merge themselves (see Auto-merge).

`scripts/checks/hooks-selftest.sh` pipes fixtures into every hook and matches sample commands against `permissions.deny`; it runs in the `conventions` job. The guards fail closed when `jq` is missing; the lint and stop hooks print an install hint and skip.

Tools: `brew install swiftlint swiftformat deno jq`.

## CI

`.github/workflows/ci.yml` runs on every PR into `main` and every push to `main`, on Linux runners:

| Job | Runs | What |
| --- | --- | --- |
| `changes` | always | Sets the `supabase` output when `supabase/**` or `ci.yml` changed |
| `backend` | always | `supabase start`, reset, both seed scripts, pgTAP, `db lint --fail-on error`, `db advisors --local --type security --fail-on warn` |
| `functions` | when `supabase` is set | LiveKit in Docker, `functions serve`, then the Deno tests |
| `secrets` | always | gitleaks over the full history of the PR, with `.gitleaks.toml` |
| `codeql` | always | CodeQL `javascript-typescript`; results in the repo's Security tab. It does not fail on alerts |
| `swift` | when Swift, Xcode project, xcconfig, Info.plist, `ButtercupKit/**` or `ci.yml` changed | macOS: app build with warnings as errors, then the `ButtercupKit` tests |
| `conventions` | always | The five convention scripts and the suppression check in `scripts/checks/` |
| `swift-lint` | always | SwiftLint (Docker image) against the baseline, then `swiftformat --lint` |
| `logic-tests` | always | Fails if `ButtercupKit/Sources/**` changed without a change under `ButtercupKit/Tests/**` |
| `gate` | always | Fails if any job above failed or was cancelled; a skipped job counts as a pass. Also fails if the commit's `verifier` status is a failure; `pending` passes |

`main` is protected: `gate` is the only required check, the branch must be up to date, and `enforce_admins` is on, so nothing is pushed to `main` directly, not even by Adam or an agent using his credentials. Every change, PRD bookkeeping included, goes through a PR with a green `gate`. Renaming the `gate` job blocks every merge until branch protection is updated to match.

The `verifier` status only exists on PRs where the verifier agent was run, so docs PRs never need it. When the verifier finds ❌ it posts `failure`. When it finds only ⚠️ (checks that need a person), it posts `pending`, and the PR's "Merge status" comment gains an "Approve the verifier warnings" checkbox. When Adam ticks it, `.github/workflows/verifier-signoff.yml` sets `verifier` to `success` on the commit the box was made for. The sign-off is optional for a hand merge: `pending` doesn't turn `gate` red, so Adam can merge without ticking the box. Auto-merge still needs `success`. To hold a PR back, label it `hold` and don't merge it. If the sign-off run fails partway, re-run it from the Actions tab. Only the repo owner's tick counts. Agents use Adam's `gh` login, so nothing technical stops them from ticking it, but they must never do so.

The Supabase CLI, Deno, LiveKit and gitleaks versions are pinned in the workflow; bump them there when you upgrade locally. Actions are pinned to commit SHAs with the tag in a trailing comment, and `.github/dependabot.yml` proposes updates weekly for them and for the Swift packages in `ButtercupKit/Package.swift`.

The `codeql-action` group keeps its `init` and `analyze` steps in one PR, because the `codeql` job fails when their versions differ.

Nobody runs the agents on Dependabot PRs by default, so they wait for Adam to merge them by hand once `gate` is green. A Swift bump that only touches `ButtercupKit/` is not high risk, so it auto-merges if the verifier and code-reviewer both pass on it. Before merging one or running the agents on it, sync the app's own lockfile on the PR branch; otherwise the Kit tests run the new version while the app builds the old one. Resolving alone keeps the old version, so copy the file first:

```
cp ButtercupKit/Package.resolved Buttercup.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
xcodebuild -resolvePackageDependencies -project Buttercup.xcodeproj -scheme Buttercup
```

The synced PR touches `Buttercup.xcodeproj/`, which is high risk, so Adam merges it by hand.

`.gitleaks.toml` allowlists only reviewed false positives (today the two public `anon` keys in `Buttercup.xcodeproj`), each with its reason. A real secret is never allowlisted: rotate it first and tell Adam. gitleaks ignores AWS keys ending in `EXAMPLE`, so use another fake value when testing the scan.

## Auto-merge

`.github/workflows/automerge.yml` runs when a commit status is posted, when CI finishes, when `main` moves, when a PR is opened, pushed to, marked ready or draft, or relabelled, and by hand (`gh workflow run automerge.yml`). Every run covers all open PRs, one at a time:

1. `.github/classify-pr.sh <pr>` checks every condition below and prints JSON: the labels, what is missing and who acts. It changes nothing, and an API error fails it, so nothing merges.
2. `.github/automerge.sh` syncs the labels, keeps one "Merge status" comment up to date on the PR, and merges when nothing is missing. After a merge it classifies the rest again.

It merges a PR with a merge commit (`GITHUB_TOKEN`) only when all of these hold on its head SHA:

1. The PR is open, not a draft, not from a fork, and not labelled `hold`.
2. The latest `gate` check run is `success`.
3. The `verifier` and `code-review` statuses are both `success`.
4. A comment by the owner or a collaborator contains `<!-- verifier-report sha=<head sha> -->`, and its grid has no ❌ or ⚠️ row.
5. No changed file, renamed-from paths included, matches a glob in `.github/high-risk-paths.txt` (`*` crosses folders).
6. The branch isn't behind `main` and has no conflicts.

A PR whose changed files, renamed-from paths included, are all under `.claude/` or the top-level `assets/` doesn't need the agents: a missing status passes condition 3 and condition 4 is skipped. A `failure` or `pending` status still blocks it, and so do the high-risk paths (`.claude/hooks/`, `.claude/settings.json`). Such a PR merges as soon as `gate` is green, so open it as a draft or label it `hold` if someone should read it first.

Otherwise it also writes `not merging #N: <reasons>` to the run summary. Statuses are tied to the SHA, so any new push, "Update branch" included, needs fresh verifier and code-review runs. A PR whose ⚠️ rows Adam approved with the checkbox still has them in its comment, so it waits for a hand merge. Label a PR `hold` to keep it open. Branch protection still requires only `gate`, so Adam can always merge by hand. Dry-run the decision with `DRY_RUN=1 .github/automerge.sh <pr>`.

The classifier owns these labels; don't set them by hand. Several can show at once, and each goes away when its cause does:

| Label | Means |
| --- | --- |
| `needs verifier` | No verifier result or report on the head commit: run the `verifier` agent |
| `needs code-reviewer` | No code-review result on the head commit: run the `code-reviewer` agent |
| `needs developer` | CI failed, the verifier found ❌, the review says "needs fixes", or the branch is behind or in conflict |
| `needs human` | Adam must act: verifier ⚠️ rows (also after he approves them, because the merge is by hand), a "blocked" review, a high-risk path, a draft or `hold` |
| `high risk` | Touches a path in `high-risk-paths.txt` (matched by `.github/high-risk-files.sh`). Adam merges these by hand |

`scripts/checks/classify-pr-selftest.sh` runs both scripts against a stub `gh`, one case per condition, in the `conventions` job. Add a case when you add a condition.

Every trigger runs the scripts from `main`, so a change to them only takes effect once merged. A `GITHUB_TOKEN` merge doesn't start `ci.yml` on `main`; the up-to-date rule means the PR's own `gate` already ran against `main`'s head.
