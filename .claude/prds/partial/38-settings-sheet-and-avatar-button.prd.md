# [38]: Settings sheet and avatar button

**Source:** [design spec](../design/specs/onboarding-pairing.md) §4.11, §0 R7, M16. **Depends on:** [35] merged. **Blocks:** [39], [41]. **Related:** [32]: Account deletion adds the "Delete account" row and dialog.

Settings stops being a tab. Every tab, and the Pair screen, gets your avatar at the trailing end of the title row; tapping it opens Settings as a sheet with a Done button, and the tab stays underneath. The tab bar goes from five tabs to four.

## Summary
Removes `AppTab.settings` and its `SettingsView()` case from `Buttercup/ContentView.swift` (developer to-do from the spec). Adds `SettingsAvatarButton`, presents `SettingsView` in a sheet with Done, and adds the "Paired with {name}, since …" row. Leave pair and Delete account are not added here: they belong to [41] and [32].

## Users
- **Primary**: either person, on any tab.
- **Not for**: leaving and deleting, which are separate tickets.

## Scope
**MVP**
- `AppTab.settings` and `SettingsView()` case removed; four tabs
- `SettingsAvatarButton`: 36 pt visible, 44 × 44 hit, label "Settings, {name}", on Calling, Notes, Sounds, Hobbies and (via [39]) Pair
- `SettingsView` as a sheet in a `NavigationStack`, inline "Settings", Done trailing; Appearance and Account sections; "Paired with Sam · Since 3 Nov" row; Sign out
- `SettingsView` takes `paired: Bool` from `session.state`

**Out of scope**
- "Leave pair" row and dialog: [41]
- "Delete account" row, dialog and footers: [32]
- Placing the button on the Pair screen: [39] (it reuses this component)
- Dialog 15 "You're paired with Sam": [39]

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
| Spec R7 | Settings location | A sheet from your avatar on every tab and on the Pair screen. `AppTab.settings` removed; four tabs. Replaces the architecture's "Leave pair in the Account section above Sign out" tab layout | | User (approved spec) |
| Spec A3, A4 | Avatar opens Settings | On all four tabs and on the Pair screen | | User (approved spec) |
| Spec A8 | Settings style | Stays a system `Form`; only rows are added | | User (approved spec) |
| Spec M16 | Avatar button | 36 pt visible, 2 pt Outline, 44 × 44 hit, in your tint. On Notes it sits after the month toggle, 8 pt apart. Aligned to the large title | | User (approved spec) |
| Spec §4.11 | Account row | "Paired with Sam", trailing "Since 3 Nov" (secondary, from `pairedAt`, `.dateTime.day().month(.abbreviated)`, plus the year if not this year). Plain text, not a button | | User (approved spec) |
| Spec §4.11 | Unpaired Settings | Same sheet without the "Paired with" row. Sign out stays | | User (approved spec) |
| A1 | `pairedAt` source | The pair's `created_at` from `refresh()`, exposed on `SessionStore` | Spec P5 already names `pairedAt` | Claude — straightforward |
| A2 | Delete account row | Not added here; [32] owns the row, its footers and the R6 dialog text | Don't duplicate [32]'s scope | Claude — straightforward |

## Behaviour
```
any tab ─ avatar ─► Settings sheet ─ Done ─► same tab
Pair screen ─ avatar ─► Settings sheet (unpaired variant) ─ Sign out ─► Welcome
```
Sections for this ticket: Appearance (existing segmented System / Light / Dark); Account: "Paired with {name} · Since …" when paired, then "Sign out" (existing, destructive). Every sheet closes with Done, a scrim tap or a swipe down and returns to the screen unchanged.

## Blast Radius
| Change | What breaks |
|---|---|
| `AppTab.settings` removed | `AppTab.allCases` loops in `ContentView` and `TabBar`; `title` and `systemImage` switches |
| Avatar in title rows | `CallingView`, `NotesTab`, `SoundsTab` and the Hobbies placeholder headers; the Notes month toggle spacing |
| `SettingsView` no longer a tab | Its `NavigationStack` and title move into the sheet |

## File Reference
| File | Role |
|---|---|
| `Buttercup/ContentView.swift` | remove `AppTab.settings`, four tabs |
| `Buttercup/SettingsView.swift` | sheet presentation, Done, Account rows |
| `Buttercup/DesignSystem/SettingsAvatarButton.swift` | **new** |
| `Buttercup/Calling/CallingView.swift`, `Buttercup/Notes/`, `Buttercup/Sounds/` | add the button to each title row |
| `ButtercupKit/Sources/ButtercupKit/SessionStore.swift` | expose `pairedAt` |

---

## Acceptance Criteria
- [x] AC1: The tab bar has four tabs (Calling, Notes, Sounds, Hobbies); `AppTab.settings` no longer exists.
- [x] AC2: Each tab shows the avatar button (36 visible, 44 hit, your tint) trailing in its title row; on Notes it follows the month toggle with an 8 pt gap.
- [ ] AC3: Tapping it opens Settings as a sheet with Done; the tab stays underneath and is unchanged after Done, swipe down or a scrim tap.
- [x] AC4: Its VoiceOver label is "Settings, Adam" (the signed-in user's name).
- [x] AC5: Paired Settings shows Appearance, "Paired with Sam · Since {date}" (year only if not this year) and Sign out. Appearance still works.
- [x] AC6: Sign out from the sheet returns to the signed-out screen and resets as before.
- [x] AC7: The build check passes; stepped through on the Simulator as 1A.

## Required Changes
- **Tabs**: remove `AppTab.settings` ([Behaviour](#behaviour)).
- **Component and sheet**: [File Reference](#file-reference).
- **Title rows**: add the button to each tab.

## Features Catalog
- **Extends**: #1 Accounts and pairing.
- **Closes known gaps**: none quoted yet.

---
*Status: PARTIAL — PR #PRNUM*

## Implementation Status
| AC | Status | Evidence / notes |
|---|---|---|
| AC1 | ✅ done | `AppTab` is `calling, notes, sounds, hobbies`; Simulator tab bar shows Calling, Notes, Sounds, Hobbies |
| AC2 | ✅ done | `SettingsAvatarButton` (Avatar 36, 2 pt Outline, 44 × 44 frame, `me.avatarTint`) seen trailing on all four title rows; Notes uses `HStackLayout(spacing: 8)` after the month toggle |
| AC3 | ⚠️ unverified | Done and swipe down close the sheet and the tab is unchanged (Calling, Notes). A tap on the dimmed strip above the full-height sheet does nothing: a large-detent system sheet has no tap-to-dismiss scrim |
| AC4 | ✅ done | Accessibility tree shows the button as "Settings, Adam" for 1A |
| AC5 | ✅ done | Sheet shows Appearance, "Paired with Partner" + "Since 21 Oct"; with the pair backdated it read "Since 3 Nov 2025". Dark switched the app and sheet to dark |
| AC6 | ✅ done | Sign out from the sheet returned to Welcome; signing in again as 1A landed on Calling |
| AC7 | ✅ done | `verify.sh` passed (pgTAP 162, lint clean, app build); stepped through on iPhone 17 Pro as 1A |

### Needs attention
- Decide how a scrim tap should close Settings: give the sheet a medium detent (`.presentationDetents([.medium, .large])`) so the dimmed area above it is tappable, or drop "scrim tap" from AC3 for this full-height sheet.
