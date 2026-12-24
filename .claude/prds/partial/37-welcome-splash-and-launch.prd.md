# [37]: Welcome, splash and launch

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 5, Flows › Launch), [design spec](../design/specs/onboarding-pairing.md) §3.1, §4.1, §4.2. **Depends on:** [35], [36] Frontend merged.

A signed-out person now sees a Welcome screen with the flower, "buttercup", one line and a "Get started" button that opens the sign-in sheet. A signed-in person with saved state sees their screen at once, with no spinner, and the app checks the server in the background. A signed-in person with no saved state sees a splash that looks exactly like the launch screen.

## Summary
Adds `WelcomeView` and `SplashView`, a matching launch screen (`UILaunchScreen` with the Background colour and the flower), and changes `SessionStore.refresh()` to restore from the cache first and then refresh. The pending invite code is saved in `UserDefaults.standard` so it survives iOS killing the app during sign-in. [36]'s interim "Sign in" button is removed.

## Users
- **Primary**: anyone opening the app: new, returning, or offline.
- **Not for**: the pairing logic ([39]) or sign-in internals ([36]).

## Scope
**MVP**
- `WelcomeView(onStart:)`, `SplashView`
- Launch screen in `Info.plist` identical to the splash
- Restore-first `refresh()`; background correction when the server disagrees
- `pendingInviteCode` saved in `UserDefaults.standard`

**Out of scope**
- Showing a saved invite on reaching the Pair screen: [39]
- `onPairEnded` and its banner: [41]. This ticket only restores first; it does not add the reset path

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Behaviour](#behaviour)
3. [Blast Radius](#blast-radius)
4. [File Reference](#file-reference)
5. [Acceptance Criteria](#acceptance-criteria)
6. [Required Changes](#required-changes)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| Arch D9 | Splash | Welcome with "Get started" when signed out; logo loading view otherwise; cached state shown first | | User |
| Spec M1 | Logo | `doodle-flower` 96 pt. Splash = launch screen, pixel-identical: `UILaunchScreen` with `UIColorName = Background` and `UIImageName = doodle-flower`, centred. No wordmark on the splash (launch screens can't render Dynamic Type text) | | User (approved spec) |
| Spec M2 | Doodles | The flower is Welcome's one doodle | One doodle per screen | User (approved spec) |
| Spec §4.1 | Spinner | A TextSecondary `ProgressView` fades in (0.15 s) 32 pt under the flower, only after 1 s of loading; label "Loading"; flower hidden from VoiceOver | | User (approved spec) |
| Spec §4.2 | Welcome copy | Wordmark "buttercup" at `.largeTitle` scaled to 44 pt heavy lowercase (header trait); "Calls, notes and sounds, just for the two of you."; "Get started" Primary 56 with the sticker; footnote "You'll sign in with Apple, then pair with your person." | | User (approved spec) |
| Spec §3.1 | Network failure with no cache | The existing "Couldn't connect" `ContentUnavailableView` | | User (approved spec) |
| Arch (Current state) | Pending invite storage | `UserDefaults.standard` | In-memory is lost when iOS kills the app during sign-in | User |
| A1 | Restore-first scope | Only the order of restore and refresh changes here. Resetting local stores when the server says "no active pair" is [41] | Keeps this ticket free of the leave work | Claude — straightforward |

## Behaviour
```
launch
  ├─ no stored session ─► Welcome ─"Get started"─► sign-in sheet ([36])
  ├─ stored session + cache ─► cached screen now ─► refresh() in the background corrects it
  └─ stored session, no cache ─► Splash ─► refresh() ─ network failure ─► "Couldn't connect"
```
- Welcome: flower 96 pt upper-middle, wordmark, line; "Get started" and footnote pinned to the bottom safe area, 16 pt above it. Cancelling the sheet returns to Welcome.
- `.loading` renders `SplashView`. It has no logic.
- `refresh()` today restores from the cache only after a network failure (2–3 requests behind a spinner on every launch). It now restores first, then refreshes, and a server answer overrides the cache.

## Blast Radius
| Change | What breaks |
|---|---|
| `refresh()` order | Every launch path: `signedOut`, `needsName`, `unpaired`, `ready`, `offline`. Step through all of them |
| `UILaunchScreen` | The current launch screen; check light and dark |
| Interim "Sign in" button | Removed from [36]'s signed-out screen |

## File Reference
| File | Role |
|---|---|
| `Buttercup/Onboarding.swift` or new `Buttercup/WelcomeView.swift`, `SplashView.swift` | **new** views |
| `Buttercup/ButtercupApp.swift` | `.loading` → `SplashView`; `.signedOut` → `WelcomeView` |
| `Buttercup/Info.plist` | `UILaunchScreen` |
| `ButtercupKit/Sources/ButtercupKit/SessionStore.swift` | `refresh()`, `restore()`, pending code storage |

---

## Acceptance Criteria
- [x] AC1: The launch screen and the splash look identical (Background + 96 pt flower) in light and dark; a spinner appears only after 1 s of loading.
- [x] AC2: A signed-in user with a cache lands on their cached screen with no splash.
- [x] AC3: A signed-in user with no cache sees the splash; a network failure shows "Couldn't connect".
- [x] AC4: Signed out shows the flower, "buttercup", the line, "Get started" with the sticker and the footnote; "Get started" opens the sign-in sheet; Cancel returns to Welcome.
- [x] AC5: With the server disagreeing with the cache (e.g. user unpaired elsewhere), the screen corrects itself after the refresh.
- [x] AC6: A pending invite code survives a kill and relaunch during sign-in.
- [ ] AC7: The wordmark has the header VoiceOver trait and the flower is hidden from VoiceOver.
- [x] AC8: Build check passes; stepped through on the Simulator.

## Required Changes
- **Views and launch screen**: [Behaviour](#behaviour).
- **Store**: restore-first `refresh()` ([A1](#decision-log)), pending code in `UserDefaults.standard`.
- **Cleanup**: remove [36]'s interim "Sign in" button.

## Features Catalog
- **Extends**: #1 Accounts and pairing.
- **Closes known gaps**: none quoted yet.

---
## Implementation Status
| AC | Status | Evidence / notes |
|---|---|---|
| AC1 | ✅ done | Launch screen and splash show the 96 pt flower in the same place, light and dark; spinner appears after 1 s (screenshots in the PR) |
| AC2 | ✅ done | Relaunch as 1A showed the cached Calling tab at 0.4 s, no splash |
| AC3 | ✅ done | Splash with a stored session and no saved copy; with Kong stopped it ends on "Couldn't connect" |
| AC4 | ✅ done | Welcome screenshot; Get started opens the sheet; Cancel returns |
| AC5 | ✅ done | Cleared 1A's name in the DB; relaunch showed tabs, then the name screen after refresh |
| AC6 | ✅ done | `buttercup://invite/…` opened signed out is in `UserDefaults.standard` after kill and relaunch; cleared after reaching tabs |
| AC7 | ⚠️ unverified | `.isHeader` set on the wordmark; the flower and hidden spinner are not exposed in `snapshot_ui`, but the snapshot tool does not list the wordmark or its traits, so the header trait was not seen |
| AC8 | ✅ done | `verify.sh` passed, stepped through on iPhone 17 Pro |

### Needs attention
- Check AC7 (the wordmark's header trait) with VoiceOver or the Accessibility Inspector.
- Sign-out clearing of the pending code is by code review only; it can't be reached from the UI while a code is pending and the user is not already paired.

*Status: PARTIAL — PR #35*
