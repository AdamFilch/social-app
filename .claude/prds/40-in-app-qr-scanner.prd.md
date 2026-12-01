# [40]: In-app QR scanner

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) (suggested ticket 11, "Flows › In-app QR scanner", S-D1–S-D6), [design spec](../design/specs/onboarding-pairing.md) §4.6 (back face), §0 R2, R3, R4, R9. **Depends on:** [39] merged. AC9 and the scanner choice depend on the answer from [45]: Spike: VisionKit scanning at card size.

There is no domain yet, so the system Camera can't be relied on to open the app from a QR. buttercup reads the QR itself. A camera button in the top-right corner of the "Your code" card flips the card in place (a 3D flip) to a live viewfinder; the first buttercup QR it sees stops the camera, flips the card back, fills the "Enter their code" field and opens "Pair with Sam?". A QR button on the viewfinder flips back.

## Summary
Adds the flip to `PairCodeCard`, a `QRScannerView` around VisionKit's `DataScannerViewController` embedded in the card's back face, the back-face states (Simulator text, iOS prompt, denied, restricted, camera busy), and the camera-permission plumbing. The reuse work is `Camera.requestAccess()` extracted from `Camera.start(front:)`, `CameraBlockedView`'s `partnerName` parameter replaced by `hint`, and the `NSCameraUsageDescription` text. There is no fallback scanner: if the device check shows VisionKit can't read a QR at card size, switch to `AVCaptureMetadataOutput` (the question in [45]).

## Users
- **Primary**: the person on the sofa holding up their phone to the other's Pair screen.
- **Not for**: reading QR codes from other apps; anything that isn't a `buttercup://invite/` QR.

## Scope
**MVP**
- Flip: camera icon (front) and `qrcode` icon (back), top-right, never hidden, not even in the Simulator
- `QRScannerView(onPayload:)` mounted only while the back is fully showing and the app is active
- Back-face cases: Simulator, first-flip prompt, live, denied, restricted / unavailable
- Foreign QR hint, valid-scan sequence, accessibility announcements
- `Camera.requestAccess()`, `CameraBlockedView(hint:)`, `NSCameraUsageDescription`
- Device check on two iPhones

**Out of scope**
- A haptic on scan (S-D5): none
- A separate Scan button or sheet (S-D1)
- `AVCaptureMetadataOutput` fallback: only if the device check fails

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Behaviour](#behaviour)
3. [Blast Radius](#blast-radius)
4. [File Reference](#file-reference)
5. [Acceptance Criteria](#acceptance-criteria)
6. [Required Changes](#required-changes)
7. [Open Questions](#open-questions)
8. [Risks](#risks)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| S-D1 | Where the scanner lives | No separate button or sheet. The card flips in place to a viewfinder in the same space. `DataScannerViewController` is embedded in the back face | | User |
| S-D2 | Flip control | Icon button top-right: `camera` on the front, `qrcode` on the back | | User |
| S-D3 | Simulator | The flip still works. The back reads "Camera not available — enter the code below". The icon isn't hidden | | User |
| S-D4 | Permission | iOS prompt on the first flip. Denied: `CameraBlockedView` with Open Settings. Restricted or unavailable: "No camera available" | | User |
| S-D5 | Haptic | None on a scan. T3 unchanged | | User |
| S-D6 | After a valid scan | The camera stops, the card flips back, the code fills the field, then `invite_preview` and the confirm sheet. A server error shows under the field; flip again to rescan. The camera also stops on the front face and when the screen or app goes to the background | | User |
| Arch | Scanner choice | VisionKit `DataScannerViewController`: `recognizedDataTypes: [.barcode(symbologies: [.qr])]`, `recognizesMultipleItems: false`, `isHighlightingEnabled: true`, `startScanning()` when mounted, `stopScanning()` in `dismantleUIViewController`, delegate `didAdd` → `payloadStringValue` | Every iPhone that runs iOS 18 is A12 or newer, so `isSupported` is false only in the Simulator | User |
| Spec R2 | Caption | "Point at their QR" (not "Point at the QR code on their screen") | Fits one line in the frosted pill | User (approved spec) |
| Spec R3 | Flip motion | 0.4 s `.easeInOut`, `rotation3DEffect` around y, no spring; the face switches at 90°. Reduce Motion: 0.2 s cross-fade | | User (approved spec) |
| Spec R4 | Blocked hint | "Turn it on in Settings to scan their code." (the field is visible right under the card) | | User (approved spec) |
| Spec R9 | Camera usage text | "buttercup uses the camera for video calls, for photos in notes, and to scan the other person's pairing code." | design.md never says "partner" in copy | User (approved spec) |
| Spec M18 | Viewfinder | Always dark: `#1B1814` behind video, 196 pt cream (`#FFF8E2`) corner marks (4 pt strokes, 34 pt arms, 14 pt radius) centred slightly above middle, frosted caption pill (CallFrost over `.ultraThinMaterial`, 16 pt from the bottom). Both faces the same height | | User (approved spec) |
| Spec M19 | Camera lifetime | Mounted when the flip to the back finishes; unmounted when a flip to the front starts, when the Pair screen disappears, or when `scenePhase != .active`. The card stays on its back in the background and remounts on return | The live preview is never rotated in 3D | User (approved spec) |
| Spec §4.6 | Foreign QR | The caption swaps to "That's not a buttercup code" for 2 s, once per payload until it has left the frame; no Danger colour, no haptic; VoiceOver announces it once | | User (approved spec) |
| Spec §4.6 | Valid scan | VoiceOver announces "Code found"; the confirm sheet presents once both the flip has finished and `preview()` has returned | | User (approved spec) |
| Spec R11 | Motion exception | The flip is the app's one rotation | | User (approved spec) |
| A1 | Reduce Transparency | The caption pill uses CallFrost at 90% with no material | Spec §9, call-chrome rule | Claude — from the spec |

## Behaviour
```
PairCodeCard front ── camera icon ──► flip to back
  back face, chosen in this order:
  ├─ !DataScannerViewController.isSupported (Simulator) ─► "Camera not available — enter the code below"
  ├─ first flip: Camera.requestAccess() ─► iOS prompt (plain Surface meanwhile)
  ├─ .denied ─► CameraBlockedView(.denied, hint) with Open Settings
  ├─ .restricted, or authorised but !isAvailable ─► CameraBlockedView(.unavailable, hint: "")
  └─ authorised + available ─► QRScannerView + corner marks + "Point at their QR"
        └─ QR seen ─► InviteCode.parse(payload)
              ├─ nil ─► "That's not a buttercup code" caption for 2 s, keep scanning
              └─ code ─► camera stops ─► flip to front ─► field = "R8T-2KX" ─► preview() ─► sheet
back face ── qrcode icon ──► flip to front (camera stops)
```
- Header on both faces: 44 pt row, "Your code" / "Scan their code" (headline), the icon button with labels "Scan their code" / "Show your code".
- Only the visible face is in the accessibility tree; after a flip, focus moves to the new face's header.
- Server errors from `preview()` show under the field, not on the card.
- `Camera.requestAccess() async -> AVAuthorizationStatus` is the authorisation block moved out of `Camera.start(front:)` in `Buttercup/Notes/CameraView.swift`; `start(front:)` calls it too.
- `CameraBlockedView(reason:hint:)`: `hint` is shown only when not empty. `NoteCanvas` passes "Turn it on in Settings to take a photo for \(name)."

## Blast Radius
| Change | What breaks |
|---|---|
| `Camera.start(front:)` refactor | Note photo capture and the in-call self camera: recheck both permission paths |
| `CameraBlockedView` signature | `NoteCanvas` (two call sites at `Buttercup/Notes/NoteCanvas.swift` lines ~103–104) |
| `NSCameraUsageDescription` | The iOS prompt text for every camera feature |
| `PairCodeCard` | [39]'s front face; keep its API, add the back |

## File Reference
| File | Role |
|---|---|
| `Buttercup/Onboarding.swift` (or the file holding `PairCodeCard`) | flip, back face |
| `Buttercup/Pairing/QRScannerView.swift` | **new** (`import VisionKit`) |
| `Buttercup/Notes/CameraView.swift` | `Camera.requestAccess()` |
| `Buttercup/Notes/CameraBlockedView.swift` | `hint` |
| `Buttercup/Notes/NoteCanvas.swift` | pass the hint |
| `Buttercup/Info.plist` | `NSCameraUsageDescription` |

---

## Acceptance Criteria
- [ ] AC1: The camera button flips the card in 0.4 s (cross-fade with Reduce Motion); the QR button flips it back; the field below never moves; both faces are the same height.
- [ ] AC2: The flip button shows in every state, including the Simulator, where the back reads "Camera not available — enter the code below".
- [ ] AC3: The first flip on a device shows the iOS prompt with the new usage text; denied shows `CameraBlockedView` with the scanner hint and Open Settings; restricted or camera-busy shows "No camera available".
- [ ] AC4: The live viewfinder shows the cream corner marks, VisionKit highlighting and "Point at their QR".
- [ ] AC5: A foreign QR (a website, a Wi-Fi code) shows "That's not a buttercup code" for 2 s, once per payload, without Danger colour or haptic, and scanning continues.
- [ ] AC6: A valid scan stops the camera, flips back, fills the field with the dashed code, announces "Code found", then opens the confirm sheet only after the flip and the preview finish. A failed preview shows the error under the field instead, and flipping again rescans.
- [ ] AC7: The camera is off on the front face, when the Pair screen disappears and when the app is in the background; it remounts on return with the card still on its back (checked on a device).
- [ ] AC8: Photo capture in notes and the in-call camera still ask for and use permission correctly.
- [ ] AC9: With the real scanner, scanning a Pair-screen QR off a second iPhone at card size works at arm's length, consistent with [45]'s answer (record the result).
- [ ] AC10: Build check passes; the Simulator path (flip, text, flip back) is stepped through.

## Required Changes
- **Flip and states**: [Behaviour](#behaviour).
- **Scanner view**: [Decision Log](#decision-log) "Scanner choice" row.
- **Reuse edits**: `Camera.requestAccess()`, `CameraBlockedView(hint:)`, `NoteCanvas`, `Info.plist` ([Behaviour](#behaviour)).

## Features Catalog
- **Extends**: #1 Accounts and pairing.
- **Closes known gaps**: none quoted yet.

## Open Questions
- [ ] [45] (blocks AC9 and decides whether the fallback is needed): does VisionKit, embedded at card size, read a Pair-screen QR off another iPhone's screen reliably? Answered by the spike [45]. If not, the fallback is `AVCaptureMetadataOutput` plus a reusable `PreviewLayer` from `CameraView.swift`.

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| VisionKit reads a screen QR poorly (glare, brightness, small QR) | Medium | Scanning unusable; typing still works | QR is 200 pt with a quiet zone; [45]; fallback scanner (S effort) |
| `DataScannerViewController` inside a view that rotates in 3D | Medium | Visual glitch | Mount only after the flip to the back finishes; unmount before a flip to the front starts |

---
*Status: READY — ticket [40]*
