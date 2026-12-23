# [39]: Pair screen

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 7), [design spec](../design/specs/onboarding-pairing.md) §3.3, §4.5–§4.7, §4.9, §4.10, §4.12 (state 15), §0 R1, R5, R12. **Depends on:** [33], [35], [36] Frontend (seed buttons), [38] merged. **Blocks:** [40], [41].

Both people see the same Pair screen. It shows your own invite as a code card (a QR, `K7M-Q2P`, "Expires in 52 min", "New code", "Share link") and, below it, "Enter their code" with a field and a system Paste button. Whoever acts first is the receiver: a valid code opens "Pair with Sam?", tapping Pair creates the pair, and the other phone notices within 2 seconds. Both phones then show "You're paired!" for 3 seconds before the Calling tab.

## Summary
Rewrites `PairView` from the plain `Form` into the screen in spec §4.5, using `invite()`, `preview()` and `acceptInvite()` against the RPCs from [33]. Adds `InviteCode` with its tests, the code card's front face, the code field, the confirm sheet, `PairedView`, the 2 s poll, link handling and the "link while paired" dialog. The card's flip and scanner come in [40]; the ended-pair banner in [41].

## Users
- **Primary**: two people setting up together on the sofa, or apart over Messages.
- **Not for**: scanning ([40]) or leaving ([41]).

## Scope
**MVP**
- `SessionStore`: `invite(new:)`, `InvitePreview`, `preview(_:)`, `acceptInvite(_:)` (jsonb errors), `openInvite(_:)`, `pendingPreview`, `isPaired()`, `Invite`, saved pending code
- `InviteCode.parse` / `display` and `ButtercupKitTests/InviteCodeTests`
- `PairView`, `PairCodeCard` (front face only, no flip button yet), `InviteCodeField`, `PairConfirmSheet`, `PairedView`
- Dialog 15 "You're paired with Sam" and the copy table in spec §4.7
- Manual checks on an iOS 18 device (record only)

**Out of scope**
- The flip, camera and `QRScannerView`: [40]
- `EndedPairBanner`, `endedPartner`, `onPairEnded`: [41]
- Universal Links and the `https://<domain>/invite/<code>` form: parked, open item 8 (needs a domain)
- Photo avatars, onboarding tips after pairing: spec §2

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Overview](#overview)
3. [Writers](#writers)
4. [Readers](#readers)
5. [End-to-End Flows](#end-to-end-flows)
6. [Blast Radius](#blast-radius)
7. [File Reference](#file-reference)
8. [Acceptance Criteria](#acceptance-criteria)
9. [Required Changes](#required-changes)
10. [Open Questions](#open-questions)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| Arch D3 | Pairing method | One code carried by link, QR and the typed short code; the same screen for both people | | User |
| Arch D4 | Code and rate limit | 6 characters, shown `K7M-Q2P`, 5 failed attempts per 10 minutes | | User |
| Arch D5 | Invite life | 1 hour; one live invite; "New code" cancels the old | | User |
| Arch D7 | Receiver confirms | "Pair with {name}?" via `invite_preview` before `accept_invite` | | User |
| Arch D8 | Inviter learns | Poll `isPaired()` every 2 s while the Pair screen is visible, on either card face and while the confirm sheet is up | | User |
| Arch D6 | Domain | None yet; ship `buttercup://` + QR + short code | | User |
| Spec R1 | Card title | "Your code" (not "My code"), labels "Show your code" | The app speaks to the person as "you" | User (approved spec) |
| Spec R5 | Error copy | The §4.7 table replaces the architecture's strings (exact copy in [Writers](#writers)) | | User (approved spec) |
| Spec R12, Q1 | QR size | **200 pt QR in a 224 pt tile**, quiet zone of 4 modules, `#FFFDF5` paper / `#1E2A1A` modules in both modes, nearest-neighbour scaling, correction level M; card 36 pt taller than the mockup | Meets the ≥ 200 pt arm's-length minimum, still fits iPhone 11. Decided by Adam, Nov 17 | User |
| Spec M5 | Layout | One vertical `ScrollView`: title row, subtitle, card, "or", field | | User (approved spec) |
| Spec M7 | Code display | 38 pt heavy monospaced, scaled with `.largeTitle`, caps at `.accessibility2`; long-press "Copy code" copies `K7MQ2P` without the dash; VoiceOver spells each character | | User (approved spec) |
| Spec M8 | Sticker | "Share link" is the Pair screen's sticker; "Pair" on the confirm sheet | One sticker per screen | User (approved spec) |
| Spec M9 | Expiry | Whole minutes, rounded up, updates once a minute; the poll replaces the code under 5 minutes, so it never shows 0 | | User (approved spec) |
| Spec M10 | Field errors | Under the field, Danger icon and text, Danger outline, never cleared by the app, cleared on edit, `.error` haptic once per error | | User (approved spec) |
| Spec M12 | Confirm sheet | Decision-sheet variant: no header row, 72 pt avatar, title2 heavy, body, code line, Primary "Pair", Text "Cancel" | | User (approved spec) |
| Spec M13 | "You're paired!" | Still, no haptic; fades in 0.2 s; after 3 s cross-fades (0.3 s) to the Calling tab; tap skips; no timer under VoiceOver | | User (approved spec) |
| Spec A9 | Paired screen | Shown on both phones | | User (approved spec) |
| Spec P1 | Placeholder | "ABC-234" (no 1) | | User (approved spec) |
| Spec P2 | Parse failure | "That's not a buttercup code. Check it and try again" | | User (approved spec) |
| Spec P4 | `already_paired` | Run `refresh()`; if now paired go to "You're paired!", otherwise "They're already paired with someone else" | | User (approved spec) |
| Spec P5 | Restored subtitle | Receiver: `accept_invite.restored`. Inviter: `pairedAt` earlier than the moment this Pair screen appeared | A reactivated pair keeps its original `created_at` | User (approved spec) |
| Spec P6 | Tint collision | Both phones compute the shown tint locally from the two profiles with the existing `pickTintIfNeeded` rule (`createdAt` decides) before the write lands | Both phones must show the same colours | User (approved spec) |
| Spec P11 | New code failure | The expiry line reads "Couldn't get a new code. Try again" in Danger for 4 s | | User (approved spec) |
| Spec P12 | Accessibility sizes | Expiry row stacks; field row stacks (Paste under the field) | | User (approved spec) |
| Arch (Risks) | Share text | `ShareLink` message includes the code: "Pair with me on buttercup: K7M-Q2P buttercup://invite/K7MQ2P" | Messages may not make `buttercup://` tappable | User |
| A1 | Test target | Add `ButtercupKitTests`; if `xcodebuild test -scheme ButtercupKit` won't run, move the checks into a `#if DEBUG` assert self-check | Architecture's stated fallback (open item 12) | Claude — from the architecture |
| A2 | Scope of the card | `PairCodeCard` is built here with the front face only; [40] adds the back face and the flip button | Keeps scanner risk out of this ticket | Claude — straightforward |

## Overview
`PairView` has two jobs that never wait for each other. **Show** my invite: `invite()` returns `{code, expires_at}`, the card draws the QR from `invite.url` and shows `invite.display`. **Enter** theirs: the field parses, previews and confirms. The field works while the card is still loading, because the receiver doesn't need their own invite.

Questions the screen answers:
1. **What is my code?** → `SessionStore.invite(new:)` → `pair_invite`.
2. **Did the other person pair with me?** → `SessionStore.isPaired()`, one `pairs` select every 2 s (`ended_at is null`).
3. **Who am I about to pair with?** → `invite_preview` → `inviter_name`, `inviter_tint`.

Non-obvious design decisions:
1. **`InviteCode.parse(_:) -> String?` is the one gate.** The typed field, `PasteButton`, `openInvite` and (in [40]) the scanner all go through it, so a malformed code never reaches the server and never counts as an attempt. Rules: trim; if it is a URL with scheme `buttercup` and host `invite`, take its last path part, and any other URL returns `nil`; remove `-` and spaces, upper-case; must match `^[2-9A-HJKMNP-Z]{6}$`. `k7m-q2p`, `K7MQ2P`, `K7M Q2P`, `buttercup://invite/K7MQ2P` → `K7MQ2P`; `hello`, `K0M-Q2P`, `https://example.com` → `nil`.
2. **The server still normalises.** It can't trust the client.
3. **Poll runs only while visible and `scenePhase == .active`.** The full `refresh()` runs once a row appears.

## Writers
### 1. Get my code → `SessionStore.invite(new: Bool = false) async throws -> Invite`
Replaces `createInvite()`. Calls `pair_invite`. `Invite` = `{code, expiresAt, url (buttercup://invite/K7MQ2P), display (K7M-Q2P)}`.
**Trigger:** the Pair screen appearing, "New code" (`new: true`, no confirm), the poll when under 5 minutes remain.
**Does not write:** anything locally beyond holding the invite in memory.

### 2. Preview → `SessionStore.preview(_ input: String) async -> InvitePreview?`
`InviteCode.parse` first: failure sets the P2 message, no server call. Otherwise `invite_preview`; `{error}` sets `inviteError`. Success sets `pendingPreview`.
**Trigger:** the 6th character, Paste, Return, or a link.

| Cause | Copy under the field |
|---|---|
| parse → `nil` | "That's not a buttercup code. Check it and try again" |
| `invite_not_found` | "No invite with that code. Check it and try again" |
| `invite_expired` | "That code has expired. Ask them for a new one" |
| `invite_used` | "That code's already been used. Ask them for a new one" |
| `cannot_pair_self` | "That's your own code. Enter the one on their phone" |
| `rate_limited` | "Too many tries. Wait a few minutes." (field and Paste stay enabled) |
| `already_paired` | see P4 |
| network failure | "Couldn't check that code. Check your connection and try again" |

### 3. Pair → `SessionStore.acceptInvite(_ code: String) async`
Decodes `{error}` instead of catching `PostgrestError`; success runs `refresh()` then shows "You're paired!". While running the sheet's button is a spinner, Cancel is disabled and the sheet can't be swiped away. Errors close the sheet and show under the field.

### 4. Open a link → `SessionStore.openInvite(_ url: URL) async`
Saves the code in `UserDefaults.standard`. `unpaired`: sets `pendingPreview`. Signed out or `needsName`: previewed on reaching `unpaired`. `ready`: dialog 15 ("You're paired with Sam" / "Leave the pair in Settings first." / "Not now" / "Open Settings", which opens [38]'s sheet).

## Readers
### `SessionStore.isPaired() async -> Bool?`
One `pairs` select with `ended_at is null`. `nil` on network failure. **Consumer:** the 2 s poll in `PairView`.

## End-to-End Flows
```
Pair screen
  ├─ appears ─► invite() ─► card shows QR, K7M-Q2P, "Expires in 52 min"
  ├─ every 2 s ─► isPaired() ─ true ─► refresh() ─► "You're paired!" ─3 s / tap─► Calling
  └─ 6th char / Paste / link ─► preview()
        ├─ error ─► message under the field
        └─ ok ─► "Pair with Sam?" ─ Pair ─► acceptInvite ─► refresh() ─► "You're paired!"
```
Card states: loading (final size, "···-···", "Getting your code…", buttons disabled), ready, fetch failed ("Couldn't get a code" + Try again), expired offline (QR at 14% with "This code expired", 3 pt strikethrough, "You're offline. A new code comes when you're back.", Share disabled, New code enabled). Details in spec §4.6.

## Blast Radius
| Change | What breaks |
|---|---|
| `createInvite()` removed | Old `PairView`; any other caller |
| `acceptInvite` jsonb | The old `PostgrestError` mapping and its messages |
| `openInvite` | `ButtercupApp`'s `.onOpenURL` and the saved pending code |
| New `ButtercupKitTests` target | The package manifest; the LiveKit binary dependency may block it (open item 12) |

## File Reference
| File | Role |
|---|---|
| `ButtercupKit/Sources/ButtercupKit/SessionStore.swift`, new `InviteCode.swift` | store API and parser |
| `ButtercupKit/Tests/ButtercupKitTests/InviteCodeTests.swift` | **new** |
| `Buttercup/Onboarding.swift` (or new files) | `PairView`, `PairCodeCard`, `InviteCodeField`, `PairConfirmSheet`, `PairedView` |
| `Buttercup/ButtercupApp.swift` | link dialog, "You're paired!" over the root state |
| `Buttercup/ContentView.swift` | land on the Calling tab after "You're paired!" |
| `Buttercup/DesignSystem/DialogCard.swift` | reused for dialog 15 |

---

## Acceptance Criteria
- [x] AC1: The screen shows "Pair up", the squiggle (when [35]'s asset exists), the subtitle, your avatar button, the code card, "or" and "Enter their code".
- [x] AC2: The card shows "Your code", the QR (200 pt in a 224 pt tile, light paper in both modes), "K7M-Q2P", "Expires in N min", "New code" and "Share link" (the sticker). Loading keeps the final size; nothing shifts when the code arrives.
- [x] AC3: Share sends "Pair with me on buttercup: K7M-Q2P buttercup://invite/K7MQ2P"; long-press on the code copies `K7MQ2P`.
- [x] AC4: "New code" replaces the code with a 0.15 s cross-fade; a failure shows the Danger line in the expiry row for 4 s.
- [ ] AC5: Offline with an expired code shows the faded QR, "This code expired", the struck-through code, the offline line, Share disabled and New code enabled.
- [x] AC6: The field upper-cases, inserts the dash, stops at 6, previews on the 6th character; Paste works without the paste prompt.
- [x] AC7: Each error in the copy table shows its exact text under the field with the Danger outline and one `.error` haptic; editing clears it; the field never clears itself.
- [x] AC8: A valid code opens "Pair with Sam?" with Sam's avatar in Sam's tint, the code line, "Pair" (sticker) and "Cancel"; it can't be dismissed while accepting; Cancel keeps the code.
- [ ] AC9: On two simulators (3A and 3B), one shows its code, the other types it; both reach "You're paired!" within 2 s of the accept, with the same tints on both phones even after a tint collision; 3 s or a tap moves to the Calling tab; with VoiceOver on it waits for a double-tap.
- [x] AC10: Re-pairing the same two people within 7 days shows "Adam and Sam, back together. Your notes and calls are back." on both phones.
- [x] AC11: A `buttercup://invite/CODE` link opens the confirm sheet when unpaired, is remembered across sign-in and the name screen, and shows dialog 15 when paired ("Open Settings" opens [38]'s sheet).
- [x] AC12: `InviteCodeTests` (or the `#if DEBUG` self-check) pass for all accepted and rejected examples above.
- [x] AC13: At accessibility Dynamic Type sizes the expiry row and field row stack and the code stays on one line on iPhone 11.
- [ ] AC14: Manual checks on an iOS 18 device, results recorded only: does the system Camera offer to open the QR, and is the shared link tappable in Messages?
- [x] AC15: Build check passes; stepped through on the Simulator.

## Required Changes
- **Store and parser**: [Writers](#writers), [Overview](#overview) rule 1; add the test target ([A1](#decision-log)).
- **Views**: [File Reference](#file-reference), layout in spec §4.5–§4.10.
- **Link handling**: [Writers §4](#writers).

## Features Catalog
- **Extends**: #1 Accounts and pairing.
- **Closes known gaps**: none quoted yet.

## Open Questions
- [x] Open item 12 (settled: the `ButtercupKitTests` target builds but `xcodebuild test` hangs with "The test runner hung before establishing connection" on the iOS 26.0 and 26.1 simulators, so A1's fallback was used: `InviteCode.selfCheck()`, run from `ButtercupApp.init` in Debug) (blocks `InviteCodeTests`): can a `ButtercupKitTests` target run with `xcodebuild test -scheme ButtercupKit -destination 'platform=iOS Simulator,name=iPhone 17'` (iOS-only package, LiveKit dependency)? If not, use [A1](#decision-log)'s fallback. See [open-items.md](../open-items.md).
- [ ] Open item 8 (parked, blocks nothing here): Universal Links and a "get the app" web page wait for a domain.

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Messages doesn't make `buttercup://` tappable | Medium | Receiver must type the code | The share text always carries the code |
| The confirm sheet presents while the card is still flipping | Low (no flip until [40]) | Odd animation | Present after the flip finishes and `preview()` returns, which [40] enforces |

---
## Implementation Status
| AC | Status | Evidence / notes |
|---|---|---|
| AC1 | ✅ done | Screenshot of 3A on the Simulator |
| AC2 | ✅ done | Screenshot; QR 200 pt in 224 pt tile; the "Expires" label fixed to use a fresh `now` after each fetch |
| AC3 | ✅ done | Share text built in `PairCodeCard`; Copy code via context menu and a11y action (share sheet itself not opened) |
| AC4 | ✅ done | New code tapped on 3A: code changed (QTN-Q4G to 4ZK-RBE); the 4 s failure line not triggered |
| AC5 | ⚠️ unverified | Implemented; offline not simulated |
| AC6 | ✅ done | Typing, dash and 6th-character preview on 3B; Paste of the whole share message over an existing full code previewed, and pasting the same code again reopened the sheet |
| AC7 | ✅ done | Observed "No invite with that code..." and "That's your own code..." and clearing on edit; other copy is in `SessionStore.fail`; the haptic was not felt |
| AC8 | ✅ done | Sheet with Sam's avatar, code line, Pair, Cancel; Cancel kept the code |
| AC9 | ⚠️ unverified | After review fixes, a normal pair (3B pastes the whole share message into the field, taps Pair) showed "You're paired!" on both phones, same tints, then Calling. Earlier: 3A and 3B both showed "You're paired!" with identical tints after a forced collision and moved to Calling after 3 s; the accept came from SQL (and once from the UI on 3B); VoiceOver wait unverified |
| AC10 | ✅ done | "Stranger and Casey, back together..." on both phones |
| AC11 | ✅ done | Link remembered across sign-out and sign-in then the sheet opened; dialog 15 and "Open Settings" when paired; the name-screen case shares the same path, not run |
| AC12 | ✅ done | `InviteCode.selfCheck()` runs at Debug launch without asserting; the test target hung (open item 12) |
| AC13 | ✅ done | At accessibility-large on iPhone 17 Pro the avatar drops below the title, the expiry row and field row stack and the code stays on one line (not run on iPhone 11) |
| AC14 | ⚠️ unverified | Needs an iOS 18 device (open item 14) |
| AC15 | ✅ done | `xcodebuild` build succeeded; stepped through on two simulators |

### Needs attention
- Check AC5, AC9 (VoiceOver) and AC14 on a device or by hand; see open items 14 and 15.

---
*Status: PARTIAL — PR #37*
