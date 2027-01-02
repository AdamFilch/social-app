# [41]: Leave pair and local reset

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 8, "Leaving", D13–D15), [design spec](../design/specs/onboarding-pairing.md) §3.4, §4.8, §4.11, §4.12 (state 17), §0 R8. **Depends on:** [33], [34], [38], [39] merged. **Related:** [32]: Account deletion reuses this reset.

Leaving is calm and hard to hit by mistake. In Settings, "Leave pair" opens a confirm dialog; confirming ends any active call, calls `leave_pair`, wipes the local copy of the pair's data and lands on the Pair screen. The other person finds out on their next refresh: their app clears its data and shows the Pair screen with "Sam ended your pair". If the same two people pair again within 7 days, everything comes back.

## Summary
Adds `SessionStore.leavePair()`, the "Leave pair" row and dialog, `onPairEnded` with the store resets (also run on sign out), `not_paired` handling in the outbox, and the `EndedPairBanner`. `refresh()` now resets only when the server confirms there is no active pair; network failures keep the cache.

## Users
- **Primary**: the person leaving; the person left, who sees the banner.
- **Not for**: deleting an account ([32]).

## Scope
**MVP**
- "Leave pair" row in [38]'s Settings (disabled offline, with the footer "Leaving needs a connection") and dialog 17
- `leavePair()`; ending an active call first via `CallStore.end()`
- `onPairEnded` and `Outbox.reset()`, `SoundsStore.reset()`, `NotesStore.reset()`, `CallStore.reset()`; sign out calls the same reset
- Outbox: an insert failing with Postgres message `not_paired` deletes the action, removes the uploaded file from the caller's own folder and calls `onNotPaired`, wired to `session.refresh()`
- `endedPartner: Profile?`, `EndedPairBanner`

**Out of scope**
- Push "{name} ended your pair": arch D15, no push
- Widgets reloading on the reset: widgets aren't built; when they are, they must reload here
- Account deletion: [32]
- Offline notes cache: arch D16 (open item 7)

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
| Arch D13 | Leave | Settings › Leave pair, online only, soft end | | User |
| Arch D14 | Data on leave | Hidden from both at once; restored by a same-person re-pair within 7 days; purged after | | User |
| Arch D15 | Partner notice | Banner on the next refresh. No push | | User |
| Arch Open Q4 | Dialog copy | Title "Leave your pair with {name}?", body "You'll both lose access to your notes, sounds and calls. Pair with {name} again within 7 days to get them back.", buttons "Leave pair" (destructive, `heart.slash`) / "Cancel" | Mentions the 7-day restore | User (moved into this ticket) |
| Spec R8 | Banner data | `endedPartner: Profile?` (name **and** tint), replacing `endedPartnerName: String?` | The banner avatar needs the tint | User (approved spec) |
| Spec M11 | Banner | Card above the code card: avatar 40 in Sam's tint, "Sam ended your pair", "Your notes, sounds and calls with Sam are hidden. Pair with Sam again within 7 days to get them back." and a ✕ (`IconCircleButton(.plain, "xmark", label: "Dismiss")`). Clears on dismiss (0.15 s fade) or when you pair. The leaver never sees it | | User (approved spec) |
| Spec M14 | Dialogs | `DialogCard`: Cancel Secondary on the left, destructive Secondary with Danger text and icon on the right, no sticker, scrim tap = left button | | User (approved spec) |
| Spec §4.12 | Leave dialog behaviour | Right button spinner while running (both buttons disabled, scrim tap ignored). If a call is active `CallStore.end()` runs first; the dialog doesn't mention it. Success: dialog and sheet close, Pair screen with no banner. Failure: the dialog stays and a Danger line under the body reads "Couldn't leave. Check your connection and try again", with the `.error` haptic | | User (approved spec) |
| Arch (Leaving) | Reset only when server-confirmed | `refresh()` calls `onPairEnded` only when the server answers "no active pair". Network failures keep the cache (they still go through `restore()`) | Offline must not wipe data | User |
| Arch (Leaving) | What the reset clears | Every `OutboxAction`; `Note` rows and App Group `notes/` files; `SoundsStore` (`list.json`, `Sounds/`, `pending`, queued edits); the `NotesStore` `NSCache`; `CallStore.history`; the saved session JSON | | User |
| Arch (Leaving) | How the partner finds out | The next write failing with `not_paired` (outbox insert, `start-call` 403) triggers `refresh()`; or return to the front; or `NWPathMonitor` online runs `refresh()`; or the next launch | | User |
| Arch (Risks) | Queued items at leave | A note or sound queued just before the pair ended is dropped; the outbox removes its file | Accepted | User |
| A1 | Leave while an active call | `CallStore.end()` first, then `leave_pair`, which also ends any ringing or answered call server-side | | Claude — from the architecture |
| U1 | Merge order with [34] | PR #38 is held and must not merge before [34] (pair scoping and purge) is merged. The "Leave pair" row stays in the code and this ticket makes no backend change | Until then a new partner can read old notes, sounds and calls | User (2027-01-02) |
| U2 | Sign out while your own call is still being placed | A separate ticket, not part of PR #38 (open item 48) | The row stays `ringing` with no `end-call` | User (2027-01-02) |

## Behaviour
```
Settings ─► "Leave pair" ─► dialog 17
  └─ Leave pair ─► CallStore.end() if active ─► leave_pair() ─► refresh() ─► unpaired
        └─► onPairEnded ─► local reset ─► Pair screen (no banner for the leaver)
Partner, next refresh ─► unpaired confirmed ─► endedPartner = cached partner ─► onPairEnded ─► Pair screen + banner
```
- The leaver's `endedPartner` stays nil. The partner's is copied from the cached `partner` before the reset.
- Offline: "Leave pair" is disabled and the Account section footer reads "Leaving needs a connection".
- If the leaver re-pairs with the same person, both see their old data again.

## Blast Radius
| Change | What breaks |
|---|---|
| `onPairEnded` reset | Every store's local data: `Outbox`, `NotesStore`, `SoundsStore`, `CallStore` and the App Group files. Check each is cleared and nothing crashes with empty stores |
| Sign out now runs the same reset | Sign-out behaviour: the Sounds cache used to survive it |
| `Outbox` `not_paired` path | Queued note and sound inserts; the remove-uploaded-file step |
| `refresh()` | Must not reset on network failure |
| `endedPartnerName` → `endedPartner` | Any use of the architecture's old name |

## File Reference
| File | Role |
|---|---|
| `ButtercupKit/Sources/ButtercupKit/SessionStore.swift` | `leavePair()`, `onPairEnded`, `endedPartner` |
| `ButtercupKit/Sources/ButtercupKit/Outbox.swift`, `SoundsStore.swift`, `NotesStore.swift`, `CallStore.swift` | `reset()` and the `not_paired` path |
| `Buttercup/SettingsView.swift` | row, dialog 17, offline footer |
| `Buttercup/Onboarding.swift` (or new) | `EndedPairBanner` in `PairView` |
| `Buttercup/ButtercupApp.swift` | wires `onPairEnded` and `onNotPaired` |

---

## Acceptance Criteria
- [x] AC1: "Leave pair" shows in paired Settings below the "Paired with" row and above Sign out; offline it is disabled with "Leaving needs a connection".
- [x] AC2: The dialog copy matches the Decision Log exactly with Sam's name; confirming shows a spinner, ignores scrim taps and, on success, lands on the Pair screen with no banner.
- [x] AC3: A failure keeps the dialog open with the Danger line and one `.error` haptic.
- [x] AC4: `leave_pair` ends the call's server row (ringing or answered); the app also ends its own active call first via `CallStore.end()`.
- [x] AC5: After leaving, the local outbox, notes, sounds, call history and caches are empty on the leaver's phone; the partner's phone does the same on its next refresh and shows the banner with the leaver's avatar tint and the 7-day copy; ✕ and pairing clear it.
- [x] AC6: A partner who is offline keeps the cached tabs; when the connection returns, `refresh()` resets and shows the banner. A network failure alone never resets.
- [x] AC7: A queued note or sound insert that fails with `not_paired` is dropped, its uploaded file removed, and `refresh()` runs.
- [x] AC8: Sign out clears the same local data.
- [ ] AC9: Re-pairing the same two within 7 days restores their data on both phones (checked with 2A↔2B).
- [x] AC10: Build check passes; stepped through on two simulators with 2A and 2B.

## Required Changes
- **Store and resets**: [File Reference](#file-reference), "What the reset clears" row.
- **Settings**: row, dialog, footer ([Behaviour](#behaviour)).
- **Banner**: spec §4.8.
- **Outbox**: `not_paired` path.

## Features Catalog
- **Extends**: #1 Accounts and pairing.
- **Closes known gaps**: none quoted yet.

---
*Status: PARTIAL — PR #38*

## Implementation Status
| AC | Status | Evidence / notes |
|---|---|---|
| AC1 | ✅ done | Settings shows Leave pair between "Paired with" and Sign out. Offline footer and disabled state follow `Outbox.isOnline` (observable) in code |
| AC2 | ✅ done | Dialog copy matches with "Alex"; on 2B success landed on the Pair screen with no banner |
| AC3 | ✅ done | With the API gateway stopped the dialog stayed with the Danger line; the `.error` haptic is wired but can't be felt in the simulator |
| AC4 | ✅ done | pgTAP `pairing.test.sql` ("AC9: ringing call is ended", "AC9: answered call is ended") covers the server row; the client runs `CallStore.end()` first as a safety net. A live LiveKit call wasn't run (open item 19) |
| AC5 | ✅ done | Leaver's `notes/` and `Sounds/` folders and saved partner were gone; the partner's phone showed the banner with the pink tint and the 7-day copy; ✕ dismissed it |
| AC6 | ✅ done | Partner cold-launched with the API stopped kept the tabs and files; after the API returned `refresh()` reset and showed the banner |
| AC7 | ✅ done | Kit test over every `OutboxAction.Kind` with a stubbed `not_paired` reply: action dropped, upload removed, `onNotPaired` run. The real server can't raise it until [34] is merged (open item 17) |
| AC8 | ✅ done | Sign out left no `notes/` or `Sounds/` and an empty saved session |
| AC9 | ⚠️ unverified | 2A re-paired with 2B and the same pair row reopened, but the seed has no notes or sounds for 2A/2B, so restored data wasn't seen |
| AC10 | ✅ done | Build check passes; stepped through on two simulators with 2A and 2B |

### Review fix-ups
- Outbox flush now stops when `reset()` runs; `leavePair()` clears the partner and resets locally before refetching; `start-call` `not_paired` triggers `refresh()`; the banner and its shown tint are saved with the session so it survives a relaunch; a forced sign-out also resets; late sound and history loads are dropped after a reset.
- After merging [23]: the reset also clears queued sound uploads and their files, pending tiles, the cached sound list and an open recording; a running flush inserts no row after a reset; late refresh, pairing and call replies are dropped; a server error during a token refresh keeps the session.
- Deletion and sending now need an authenticated reply: anonymous data requests are refused on the phone, the outbox flushes only after a refresh confirms the pair, the leave intent survives a relaunch, and Supabase traffic bypasses the HTTP cache.
- The Realtime socket is no longer refused (calls and live updates had stopped working), an invite link rechecks a cached pair first, and a session that ends by itself clears the invite state.

### Needs attention
- Do not merge before [34] (Decision Log U1).
- Open items 17 to 19 track the live-call check, the [34] side of AC7 and AC9.
- Verify AC9 with notes or sounds created between 2A and 2B before leaving.
