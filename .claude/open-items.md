# Open items

Everything still open across the project: unanswered questions, spikes, TBDs and parked work. Each row links to where the full context lives. When an item is settled, delete its row and record the answer where it belongs (a PRD, `context/decisions.md` or an architecture doc).

| # | Item | Kind | Source | Blocks |
|---|---|---|---|---|
| 2 | Expected users in 1 year, and the hosted Supabase plan | Question | [onboarding-pairing](architecture/onboarding-pairing.md) Open questions 3 | [33] Open Questions (scaling baseline) |
| 4 | Do the storage read rules hide files from an ex-partner? | Spike (pgTAP) | onboarding-pairing Risks | [42] spike → [34] |
| 5 | `pg_net` URL and Vault secret setup, locally and on hosted | TBD | onboarding-pairing Risks | [43] spike → [34] |
| 6 | How many paths `storage.remove` accepts per call | TBD | onboarding-pairing Risks | [44] spike → [34], [32] |
| 7 | Notes are cached in memory only, so they can't be viewed offline | Parked feature | onboarding-pairing D16 | — |
| 8 | Universal Links + "get the app" web page | Parked until a domain exists | onboarding-pairing ticket 9 | Parked; noted in [39] |
| 11 | Does VisionKit, embedded at card size, read a Pair-screen QR off another iPhone's screen reliably? | TBD (device check) | onboarding-pairing Risks | [45] spike → [40] (fallback `AVCaptureMetadataOutput`) |
| 13 | No paid Apple Developer account yet. Needed to: turn on the Apple provider on hosted (client id `com.adamfilchoir.buttercup`, secret via `supabase secrets`/dashboard), turn off the Email provider on hosted, sign a device build with the `com.apple.developer.applesignin` entitlement, check a real Sign in with Apple, create the APNs `.p8` key and a LiveKit Cloud project, run `supabase secrets set` for `LIVEKIT_*` and `APNS_*`, deploy `start-call answer-call end-call`, check a real VoIP push, then merge `Buttercup-Release.entitlements` back into `Buttercup.entitlements` | Blocked (account) | [36] Backend Manual setup, Arch D2 | [36] Backend AC2, [36] Frontend AC7, [8] Backend AC6 |
| 14 | iOS 18 device check, record only: does the system Camera offer to open the Pair screen's QR, and is the shared `buttercup://` link tappable in Messages? | TBD (device check) | [39] AC14 | — |
| 15 | [39] unverified on the Simulator: the expired-offline card (AC5), VoiceOver wait on "You're paired!" (AC9) | TBD | [39] Implementation Status | [39] moving to completed |
| 16 | [39] review leftovers: the tabs show through the 0.2 s "You're paired!" fade-in; "back together" is wrong for the accept-race loser and when the device clock is ahead; the expired code's strikethrough isn't the spec's 3 pt line; dialog 15 hides behind an open Settings sheet; the 6th character plus Return runs two previews and stale preview results aren't dropped; an uppercase `BUTTERCUP://` scheme or host is rejected | Polish | [39] code review | — |
| 17 | [41] AC7: an outbox note insert failing with `not_paired` is dropped, its file removed and `refresh()` run. Built but can't fire until the server raises `not_paired` on `notes` inserts | TBD (verify) | [41] Implementation Status | [41] moving to completed; waits on [34] |
| 18 | [41] AC9: re-pairing the same two within 7 days brings their data back. 2A/2B have no seed notes or sounds, so it wasn't seen on screen | TBD (verify with data) | [41] Implementation Status | [41] moving to completed |
| 19 | [41] AC4: leaving during a live call (the client `CallStore.end()` before `leave_pair`, and the LiveKit room closing on both phones) wasn't run; two simulators can't call each other | TBD (device check) | [41] Implementation Status | — |
| 21 | A `GITHUB_TOKEN` merge doesn't trigger `ci.yml` on main. Use a PAT secret, or accept the PR's own `gate` run? | Question (Adam) | [50] Open Questions | [50] |
| 22 | Any PR can rewrite the `gate` job or `.gitleaks.toml` under `pull_request`, because the PR's own copy of the workflow and config is what runs | Known gap | [46] review | Closed by [49] / [50] |
| 23 | CodeQL uploads its results but `gate` does not fail on new alerts | Parked | [46] review | — |
| 22 | CodeQL for Swift: tracing the `xcodebuild` build hangs 25+ min on `macos-26` (untraced build 1.5 min), even with resolved packages, a prebuild and no sandbox/macro validation. Retry when CodeQL supports Xcode 26 builds; add a `codeql-swift` job to `gate` | Parked feature | [47] PR #44 CI runs | — |
| 24 | [31] unverified: VoiceOver over Cancel / Decline / Answer (AC7) and the iOS 18 runtime (AC8) | TBD (device check) | [31] Implementation Status | [31] moving to completed |
| 25 | [8] Open question: video-calls-spec says the caller gets a missed-call notification; [8] notifies the callee (like the Phone app). Confirm | Question (Adam) | [8] Backend Open Questions | [8] Frontend |
| 26 | Proposed guardrail: `scripts/checks/test-env-overrides.sh` in the `conventions` job. It fails when an added line under `supabase/functions/` reads a test-only env override (`*_RELAY_URL`, `*_OVERRIDE`, or a name in `.env.example` that isn't a hosted secret) without a local-stack check (`protocol === "http:"`). `LIVEKIT_API_URL` in `livekit.ts` is exempt. Bug class: a test-only override that redirects hosted traffic if it's ever set there (`APNS_RELAY_URL`, caught by review) | Proposed guardrail (Adam to approve) | [8] Backend review, PR #68 | — |
