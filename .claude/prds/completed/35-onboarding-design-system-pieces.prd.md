# [35]: Onboarding design-system pieces

**Source:** [design/specs/onboarding-pairing.md](../design/specs/onboarding-pairing.md) §5 (Changed). **Blocks:** [36], [37], [38], [39], [40], [41].

Four screens in this feature share three pieces that don't exist in the shape they need: an `Avatar` that works without a `Profile`, a `Doodle` that isn't forced square, and the `doodle-squiggle` image. This ticket makes those, and nothing else, so each screen ticket can use them without editing shared files. No visible screen changes except that avatar initials get darker.

## Summary
Moves `Avatar` out of `Buttercup/Calling/CallingView.swift` into `Buttercup/DesignSystem/Avatar.swift`, adds a name-and-tint initialiser and the new sizes, makes the initial the light TextPrimary in both modes, widens `Doodle` to take a width and a height, and draws the `doodle-squiggle` asset.

## Users
- **Primary**: the developer agent building [36]–[41].
- **Not for**: end users directly.

## Scope
**MVP**
- `Avatar` move, `init(name:tint:size:)`, border rule, initial colour
- `Doodle` `width` / `height` (or `size: CGSize`), keeping `size: CGFloat` as the square shorthand
- `doodle-squiggle` asset (developer to-do)

**Out of scope**
- `CameraBlockedView` `hint`: [40]
- `SettingsAvatarButton`: [38]
- design.md decision-log edits (spec §12): whoever next updates design.md copies them in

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
| Spec §5 | `Avatar` home | Move to `DesignSystem/Avatar.swift` | Several screens use it now | User (approved spec) |
| Spec §5 | Initial colour | Light TextPrimary `#1E2A1A` in both modes, not `OnAccent` | design.md §6: TextPrimary (light) on their NotePaper tint | User (approved spec) |
| Spec §5 | Sizes and border | 36, 40, 56, 72, 112 added to the existing sizes; border 2 pt below 40, 2.5 pt from 40 up | Spec §6.3 | User (approved spec) |
| Spec §5 | `Doodle` | Takes `width` and `height`; `size: CGFloat` stays as the square shorthand | `doodle-squiggle` is 110 × 14 | User (approved spec) |
| Spec §5 | `doodle-squiggle` | Draw to design.md §10: 110 × 14 pt, Outline stroke 2.4 pt at the 40 pt artboard scale, light and dark appearances. Until it exists, leave the space empty, no placeholder art | Asset doesn't exist in `Assets.xcassets` | User (approved spec) |
| A1 | Fixed ink colour | A named colour constant in `Avatar.swift`, not a new asset-catalog colour | Used by `Avatar` and the QR tile only; keeps the catalog unchanged | Claude — straightforward |

## Behaviour
`Avatar(profile:size:outline:)` today shows the first letter of `profile.displayName` on `Color(profile.avatarTint)`. After this ticket it also accepts `Avatar(name: String, tint: String?, size:)` for the ended-partner banner, the invite preview and the name-screen preview. A nil tint falls back to `NotePaperYellow`. An empty name shows the tint with no letter. The outline width comes from `size`, so call sites stop passing it.

`Doodle(name:size:)` keeps working for squares. A second form takes a width and a height.

## Blast Radius
| Change | What breaks |
|---|---|
| `Avatar` moves | The six existing `Avatar(` call sites (under `Buttercup/Calling/` and elsewhere): grep and update imports or the outline argument |
| Initial colour | The initial on every existing avatar changes from `OnAccent` to `#1E2A1A` |
| `Doodle` signature | The two existing `Doodle(` call sites must still compile |

## File Reference
| File | Role |
|---|---|
| `Buttercup/DesignSystem/Avatar.swift` | **new** (moved from `Buttercup/Calling/CallingView.swift`) |
| `Buttercup/DesignSystem/Doodle.swift` | width / height |
| `Buttercup/Assets.xcassets/doodle-squiggle.imageset` | **new**, to be drawn |

---

## Acceptance Criteria
- [x] AC1: `Avatar` lives in `DesignSystem/Avatar.swift`; `CallingView.swift` no longer defines it.
- [x] AC2: `Avatar(name:tint:size:)` shows the trimmed first letter on the tint, falls back to `NotePaperYellow` for a nil tint, and shows no letter for an empty name.
- [x] AC3: The initial is `#1E2A1A` in light and dark mode; border is 2 pt below 40 and 2.5 pt from 40 up.
- [x] AC4: `Doodle` renders `doodle-squiggle` at 110 × 14 without distortion, and existing flower doodles are unchanged.
- [x] AC5: `doodle-squiggle` exists with light and dark appearances. A SwiftUI preview shows it.
- [x] AC6: The build check passes and the Calling tab still shows its avatars.

## Required Changes
- **Avatar**: [Behaviour](#behaviour), update the six call sites.
- **Doodle**: [Behaviour](#behaviour).
- **Asset**: draw `doodle-squiggle` (developer to-do from the spec).

## Features Catalog
- **Extends**: none (design system only).
- **Closes known gaps**: none.

---
*Status: READY — ticket [35]*
