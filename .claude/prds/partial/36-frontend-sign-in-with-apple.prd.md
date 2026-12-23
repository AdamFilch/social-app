# [36]: Frontend — Sign in with Apple

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 4), [design spec](../design/specs/onboarding-pairing.md) §3.2, §4.3, §4.4, §9. **Backend half:** [36-backend-sign-in-with-apple.prd.md](36-backend-sign-in-with-apple.prd.md). **Depends on:** [36]: Backend — Sign in with Apple merged (for Release; Debug only needs [33]), [35] merged.

Signing in becomes one Apple button in Release, and six one-tap seed-user buttons in Debug. The email-code screens go away. A new user then lands on a restyled name screen with a colour picker, prefilled with the given name Apple sends on first authorisation.

## Summary
Adds `SessionStore.signInWithApple` and a Debug-only `signIn(email:password:)`, removes `sendCode` and `verify`, replaces `SignInView` with a `SignInSheet`, restyles `NameView`, and adds the Sign in with Apple entitlement. Until [37] adds the Welcome screen, the signed-out state shows a Background with the sheet presented and a plain "Sign in" button to reopen it after Cancel. [37] removes that button.

## Users
- **Primary**: a new person installing from the App Store; the developer agent in Debug.
- **Not for**: people who already have an email account on hosted (Arch D12: start fresh).

## Scope
**MVP**
- `SignInSheet` (Apple button, privacy line, Cancel, Danger error line, busy state, Debug seed box)
- `SessionStore.signInWithApple(idToken:nonce:givenName:)`, `#if DEBUG` `signIn(email:password:)`; `sendCode` and `verify` removed
- `NameView` restyle: field, avatar preview, `ColourDots`, Continue, error line; saves `display_name`, `time_zone`, `avatar_tint`
- `com.apple.developer.applesignin` entitlement

**Out of scope**
- Welcome and splash: [37]
- Account deletion and token revoke: [32]
- Sign out placement: [38]

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Behaviour](#behaviour)
3. [Blast Radius](#blast-radius)
4. [File Reference](#file-reference)
5. [Acceptance Criteria](#acceptance-criteria)
6. [Required Changes](#required-changes)
7. [Open Questions](#open-questions)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| Arch D10 | Sign-in | Apple only in Release; email-code UI removed | | User |
| Arch D11 | Debug sign-in | Six one-tap buttons 1A 1B 2A 2B 3A 3B, password `password` | | User |
| Spec M3 | Sign-in sheet | "Get started" opens a sheet with the system Apple button, no sticker, black in light and white in dark, 56 pt, capsule | Apple's style rules forbid decorating the button | User (approved spec) |
| Spec M4 | Debug seeds | In a dashed Danger box, `#if DEBUG` only. Release contains none of it | | User (approved spec) |
| Spec A10 | Name screen | Blue preselected; five tints in `SessionStore.tints` order; existing `pickTintIfNeeded` collision rule stays | | User (approved spec) |
| Spec §4.3 | Errors | A non-cancel Apple error replaces the privacy line with "Couldn't sign in with Apple. Try again" in Danger, plus `.error` haptic. `.canceled` does nothing | | User (approved spec) |
| Spec §4.4 | Name field | Pill, 52 pt, max 30 characters (extra typing ignored), focused on appear, `.textContentType(.givenName)`, prefill from Apple's `fullName.givenName` with the hint "From your Apple ID. Change it if you like."; no hint and placeholder "Your name" when Apple sent none | Apple sends the name only on first authorisation | User (approved spec) |
| Spec §4.4 | Save error | "Couldn't save your name. Try again" in Danger under Continue, `.error` haptic | | User (approved spec) |
| Spec §3.2 | No back from Name | It is the first screen of a new account. Sign out is on the Pair screen's avatar ([38]) | | User (approved spec) |
| A2 | Entitlement placement | `com.apple.developer.applesignin` in a Release-only `Buttercup-Release.entitlements`; Debug keeps `Buttercup.entitlements` | A free Apple ID can't sign the capability, so Debug must still run on a device. Merge back once the paid account exists (open item 13) | Claude — review accepted |
| R1 | Apple given name storage | Saved to the auth user's metadata (`given_name`) after sign-in succeeds; the name screen prefills from it; the sheet keeps it across a failed retry | Apple sends it once; it must survive a failed sign-in and an app kill | User (review round) |
| R3 | Profile load fails right after sign-in | Root shows "Couldn't connect / Try again" instead of staying on the sheet | No silent dead end | User (review round) |
| A1 | Interim signed-out screen | Background + auto-presented sheet + a plain "Sign in" button, removed by [37] | The sheet needs somewhere to dismiss to before Welcome exists | Claude — straightforward |

## Behaviour
```
Sign-in sheet ─ Apple button ─► Apple's sheet ─► signInWithApple ─► refresh()
   │                     └─ Apple error (not cancel) ─► Danger line + .error haptic
   ├─ Cancel / swipe down ─► (interim) plain "Sign in" button
   └─ (Debug) seed button ─► signIn(email:, password: "password") ─► refresh()
refresh() ─ new user ─► NameView ─ Continue ─► saveName + avatar_tint ─► Pair
          ─ existing, unpaired ─► Pair      ─ existing, paired ─► tabs
```
- Sheet: `.presentationBackground(Surface)`, radius 28, grabber. Release detent fitted to content (about 260 pt); Debug taller (about 520 pt). Header: "Sign in to buttercup" left, Cancel right.
- Request the Apple button with a nonce, SHA-256 hashed in the request; `client.auth.signInWithIdToken(.apple, idToken, nonce)`.
- Busy: button disabled at 40%, `ProgressView` in the privacy line's place, `interactiveDismissDisabled`. The sheet closes itself when `refresh()` moves the state on.
- Debug box: details in spec §4.3 (header with `ladybug`, `SUPABASE_URL` host, 2 × 3 grid of 52 pt pills with a 40 pt mono label circle, names Adam, Partner, Test 2A, Test 2B, Stranger, Test 3B and states "Paired with 1B" and so on). One column at accessibility Dynamic Type sizes.
- Name screen: layout in spec §4.4. Avatar preview uses [35]'s `Avatar(name:tint:size: 56)`; the squiggle sits under the title if the asset exists. Continue is the sticker, disabled for a blank trimmed name, shows a spinner while saving, one `profiles` update.

## Blast Radius
| Change | What breaks |
|---|---|
| `sendCode` / `verify` removed | `SignInView` (replaced here) and any caller in `Buttercup/Onboarding.swift` |
| `SignInView` replaced | `ButtercupApp.swift` `.signedOut` case |
| Entitlement | Release only, so Release needs the paid account to sign; Debug runs on a device with a free Apple ID but its Apple button always fails |
| `NameView` restyle | `saveName` callers; pending invite handling is unchanged |

## File Reference
| File | Role |
|---|---|
| `ButtercupKit/Sources/ButtercupKit/SessionStore.swift` | `signInWithApple`, `signIn`, remove OTP, save `givenName` to user metadata for the prefill |
| `Buttercup/Onboarding.swift` | Remove `SignInView`; restyle `NameView` (a `SignInSheet.swift` file is fine) |
| `Buttercup/ButtercupApp.swift` | `.signedOut` shows the interim screen |
| `Buttercup/Buttercup-Release.entitlements` | `com.apple.developer.applesignin`, Release only so Debug still signs with a free Apple ID |

---

## Acceptance Criteria
- [x] AC1: Release builds show the Apple button (black in light, white in dark), the privacy line and Cancel, and contain no Debug box (`#if DEBUG`).
- [x] AC2: Debug builds show the dashed "Debug build only" box with the host and the six buttons in the stated order, each with its state; tapping one signs in and lands on the right screen (1A tabs, 3A Pair, a new user would see Name).
- [x] AC3: A non-cancel Apple error shows the Danger line and one `.error` haptic; cancel does nothing; the sheet can't be swiped away while busy.
- [x] AC4: The name screen prefills Apple's given name with the hint, or is empty with placeholder and no hint; the keyboard is up; Blue is preselected; the avatar preview follows name and colour; names stop at 30 characters.
- [x] AC5: Continue is disabled for a blank name and saves `display_name`, `time_zone` and `avatar_tint`; a failure shows the Danger line.
- [x] AC6: `sendCode` and `verify` no longer exist; no screen asks for an email code.
- [ ] AC7: A real Sign in with Apple sign-in works on a device against hosted (after the paid account exists).
- [x] AC8: Build check passes; the screens are stepped through on the Simulator with 1A, 3A, 3B, and 3A with its name cleared.

## Required Changes
- **Store**: [File Reference](#file-reference), nonce hashing.
- **Sheet and Name screen**: [Behaviour](#behaviour); Debug box under `#if DEBUG`.
- **App root**: the interim signed-out screen ([A1](#decision-log)).
- **Entitlement**: add the capability.

## Features Catalog
- **Extends**: #1 Accounts and pairing.
- **Closes known gaps**: none quoted yet.

## Open Questions
- [ ] Tracked as open item 13 in [open-items](../open-items.md). The paid Apple account (Arch D2) is needed for AC7 and for the Release path on a device. Everything else is checkable in the Simulator.

---
*Status: PARTIAL — PR #34, waiting on the paid Apple Developer account (open item 13)*
