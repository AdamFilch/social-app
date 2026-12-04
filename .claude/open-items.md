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
| 12 | Can a `ButtercupKitTests` target run with `xcodebuild test -scheme ButtercupKit` on the Simulator (iOS-only package, LiveKit dependency)? | TBD | onboarding-pairing Risks | [39] `InviteCodeTests` |
| 13 | No paid Apple Developer account yet. Needed to: turn on the Apple provider on hosted (client id `com.adamfilchoir.buttercup`, secret via `supabase secrets`/dashboard), turn off the Email provider on hosted, sign a device build with the `com.apple.developer.applesignin` entitlement, check a real Sign in with Apple, then merge `Buttercup-Release.entitlements` back into `Buttercup.entitlements` | Blocked (account) | [36] Backend Manual setup, Arch D2 | [36] Backend AC2, [36] Frontend AC7 |
