# Onboarding and pairing: splash, Welcome, sign in, name, Pair screen, scanner, confirm, "You're paired!", Settings, leave and delete

Nov 17, 2026 · approved by Adam (mockup v3) · designer run 2
**Mockup**: https://claude.ai/artifact/Rt6ivJEMcgyQq9i1wZwUcp (v3, 24 phones, each labelled light or dark, all switchable through the page switch):
- Launch and sign in: 1 splash; 2 Welcome; 3 sign-in sheet (Release); 4 sign-in sheet (Debug, seed users 1A–3B); 5 name and colour.
- Pair screen: 6 loading your code; 7 your code; 8 wrong code; 9 too many tries; 10 code expired (offline); 11 "Sam ended your pair".
- Scanner: S-a camera live; S-b not a buttercup code; S-c camera denied; S-d Simulator, no camera; S-e just scanned.
- Confirming: 12 "Pair with Sam?"; 13 "You're paired!"; 14 Calling tab with your avatar; 15 link opened while paired.
- Settings: 16 Settings while paired; 17 Leave confirm; 18 Settings while unpaired; 19 Delete account confirm.

**Source**: [mockups/onboarding-pairing.html](../mockups/onboarding-pairing.html)
**Architecture**: [architecture/onboarding-pairing.md](../../architecture/onboarding-pairing.md) (this spec is its ticket 6; tickets 4, 5, 7, 8, 10 and 11 build these screens)
**Related**: [PRD 32 account deletion](../../prds/32-account-deletion.prd.md), [PRD 2 (current sign-in and pairing)](../../prds/completed/2-foundation-sign-in-pairing.prd.md), [features.md §1](../../context/features.md#1-accounts-and-pairing)
**Decisions**:
- D1–D17 and S-D1–S-D6 are the architecture's Decision Log (S-D1–S-D6 appear in the mockup as S1–S6).
- M1–M19 are the designer's, approved with the mockup.
- A1–A10 are Adam's answers to the v1 questions. They win where they differ from M.
- P1–P12 are new in this spec (calls the mockup left open).
- Q1 is Adam's answer to this spec's one open question (QR size, Nov 17). All are indexed in §13.

## 0. Revisions to existing docs

This spec changes the documents below. The designer only writes under `.claude/design/`, so they are not edited here. Where they differ, the developer follows this spec, and whoever next updates those documents copies these rows in.

| # | Document and current text | Replaced by | Decision |
| --- | --- | --- | --- |
| R1 | Architecture, Flows › scanner: the card's front is titled **"My code"**; flip-back label "Show my code" | Front header **"Your code"**; flip-back label **"Show your code"**. The app speaks to the person as "you" | M5, S2 |
| R2 | Architecture, permission table: caption "Point at the QR code on their screen" | **"Point at their QR"** (fits one line in the frosted pill at default size) | S-a |
| R3 | Architecture, Flip: "`rotation3DEffect` … with the default `.smooth` animation" | 0.4 s `.easeInOut`, around the y-axis, no spring. Reduce Motion: 0.2 s cross-fade | M17 |
| R4 | Architecture, `CameraBlockedView` scanner hint: "Turn it on in Settings to scan their code. You can also type it." | "Turn it on in Settings to scan their code." The field is visible right under the card | S-c |
| R5 | Architecture Rules and features.md §1 invite error copy ("That's your own invite.", "That invite has expired. Ask for a new one.", "That invite was already used.") | The copy table in §4.7 | M10 |
| R6 | PRD 32 D4 dialog body: "This deletes your account and everything you made for good. This can't be undone." | "This deletes your account, notes, sounds and calls for good. This can't be undone." (as approved in state 19) | A5, state 19 |
| R7 | Architecture, UI table: `SettingsView` "Leave pair in the Account section, above Sign out" and `ContentView` 5 tabs (`AppTab.settings`) | Settings opens as a sheet from your avatar on every tab and on the Pair screen. `AppTab.settings` is removed; four tabs | A3, A4, M16 |
| R8 | Architecture, `SessionStore.endedPartnerName: String?` | `endedPartner: Profile?` (name **and** tint, for the banner avatar) | P3 |
| R9 | Architecture, `NSCameraUsageDescription`: "…so your partner can see you on video calls…" | "buttercup uses the camera for video calls, for photos in notes, and to scan the other person's pairing code." design.md §11 never says "partner" in copy | P9 |
| R10 | design.md §6 Sheet: "Header row: Cancel … title … confirming action on the right" | Adds the **decision sheet** variant (§5, §12) | M12 |
| R11 | design.md §8 Motion: "Colour and opacity fades only" | Adds the one exception: the Pair card flip (§7, §12) | M17 |
| R12 | Approved mockup v3, Pair code card: a 164 pt QR in a 188 pt tile | A **200 pt QR in a 224 pt tile**; the card is 36 pt taller than mocked. Meets the architecture's ≥ 200 pt minimum for arm's-length scanning and still fits iPhone 11 | Q1 |

## 1. Problem and goal

Today the app signs in with an email code, asks the name in a bare `Form`, and pairs on a `Form` that makes a new 96-bit invite every time it appears (`Buttercup/Onboarding.swift`). There's no Welcome, no splash, no way to scan, no confirmation of who you're pairing with, no way to leave, and no way to delete an account, which App Store Guideline 5.1.1(v) requires (D1, PRD 32).

Goal:
- First launch to paired in under a minute when both people are on the sofa.
- A pairing that can't land on the wrong person: you always see their name and colour before you commit.
- Leaving and deleting are calm, say exactly what happens, and are hard to hit by mistake.
- Everything uses the buttercup look (design.md), not system `Form`s, except Settings, which stays a system `Form` (A8).

## 2. User and situation

- **Who:** two people, each on their own iPhone (iPhone 11 is the reference; smallest supported is iPhone SE 3rd gen, 375 × 667). One has just told the other "get this app".
- **Where and how:** usually side by side on the sofa, setting up once, together, both hands free. Sometimes apart, and the code goes over Messages. Rarely, and probably in a bad moment, one of them leaves.
- **Jobs:**
  1. Get in (sign in, say your name, pick your colour).
  2. Connect to exactly one person: scan, type, paste or tap a link.
  3. Know it worked, on both phones, without asking "did it work on yours?".
  4. Later: leave the pair, or delete the account.
- **What matters most:** the Pair screen. It is the one screen both people stare at together. It has to be obvious which half is "mine" and which is "theirs".
- **Constraints:**
  - design.md tokens, one sticker and one doodle per screen, fades only (with the one flip exception), haptics T3.
  - Architecture D1–D17 and S-D1–S-D6, including the data the RPCs return: `pair_invite` → `{code, expires_at}`, `invite_preview` → `{inviter_name, inviter_tint}`, `accept_invite` → `{pair_id, created_at, restored}`.
  - Apple's rules for the Sign in with Apple button (system style only).
  - Portrait only.
- **Out of scope:** Universal Links and a web page (architecture ticket 9), push "Sam ended your pair" (D15), photo avatars, onboarding tips after pairing.

## 3. Flow

### 3.1 Launch (D9)

```
launch
  ├─ no stored session ─► Welcome (2) ─"Get started"─► Sign-in sheet (3 / 4)
  ├─ stored session + cache ─► the cached screen at once (tabs / name / Pair)
  │      └─ refresh() in the background corrects it (e.g. tabs → Pair + banner 11)
  └─ stored session, no cache ─► Splash (1) ─► refresh()
         └─ network failure ─► "Couldn't connect" (existing ContentUnavailableView)
```

### 3.2 Sign in and name (D10, D11, A10)

```
Sign-in sheet ─ Apple button ─► Apple's own sheet ─► signInWithApple ─► refresh()
   │                     └─ Apple error (not cancel) ─► Danger line under the button
   ├─ Cancel / swipe down ─► Welcome
   └─ (Debug) seed button ─► signIn(email:password:) ─► refresh()
refresh() ─ new user ─► Name (5) ─ Continue ─► saveName + avatar_tint ─► Pair (7)
          ─ existing, unpaired ─► Pair (7)      ─ existing, paired ─► tabs (14)
```

The sheet closes itself once `refresh()` moves the state on. There is no back from Name: it is the first screen of a new account. Sign out is available from the Pair screen's avatar (18).

### 3.3 Pairing (D3–D8, S-D1–S-D6)

```
Pair (7) ── both phones show it; whoever acts first is the receiver
  ├─ type 6th char / Paste / scan (S-a → S-e) / tap link
  │     └─ InviteCode.parse ─ nil ─► error under field (8)
  │                         └─ code ─► invite_preview
  │                                ├─ {error} ─► error under field (8, 9)
  │                                └─ ok ─► "Pair with Sam?" sheet (12)
  │                                        ├─ Cancel ─► Pair, field keeps the code
  │                                        └─ Pair ─► accept_invite ─► "You're paired!" (13) ─3 s / tap─► Calling (14)
  └─ inviter: 2 s poll sees the pair ─► refresh() ─► "You're paired!" (13) ─► Calling (14)
link opened while paired ─► dialog (15) ─ "Open Settings" ─► Settings (16)
```

### 3.4 Settings, leave and delete (D13–D15, A3–A8, PRD 32)

```
any tab ─ your avatar ─► Settings sheet (16) ─ Done ─► same tab
   └─ Leave pair ─► dialog (17) ─ Leave pair ─► leave_pair ─► Pair (7), no banner
Partner's phone, next refresh ─► Pair with banner (11)
Pair screen ─ your avatar ─► short Settings (18)
   ├─ Sign out ─► Welcome (2)
   └─ Delete account ─► dialog (19) ─► Apple re-auth ─► delete-account ─► Welcome (2)
```

Every sheet and dialog is closed with Cancel, Done, a scrim tap or a swipe down, and returns to the screen beneath unchanged.

## 4. Screens

All measurements are at default Dynamic Type on iPhone 11 (414 × 896). Screen side margin 20 pt. "Title" means `.largeTitle` heavy (design.md §4).

### 4.1 Splash (state 1)

```
┌──────────────────────────┐
│                          │
│                          │
│          (flower)        │  doodle-flower 96 pt, centred
│                          │
│           ( o )          │  spinner, only after 1 s, 32 pt below
│                          │
└──────────────────────────┘   Background
```

- Shown for `.loading` (signed in, no cache). It must be pixel-identical to the launch screen: `UILaunchScreen` with `UIColorName = Background` and `UIImageName = doodle-flower` at 96 pt, centred (M1). No wordmark: the launch screen can't render Dynamic Type text.
- After 1 s of loading, a `ProgressView` tinted TextSecondary fades in (0.15 s) 32 pt under the flower. Before 1 s, nothing moves.
- Accessibility: the flower is hidden; the spinner has the label "Loading".

### 4.2 Welcome (state 2)

```
┌──────────────────────────┐
│                          │
│          (flower)        │  96 pt, upper-middle
│        buttercup         │  44 pt heavy, lowercase
│  Calls, notes and sounds,│  body, TextSecondary, centred
│  just for the two of you.│
│                          │
│                          │
│ ┌──────────────────────┐ │
│ │     Get started      │▒│  Primary 56, full width, sticker
│ └──────────────────────┘ │
│ You'll sign in with Apple,│ footnote, TextSecondary, centred
│ then pair with your person│
└──────────────────────────┘
```

- The flower is the logo and this screen's one doodle (M2). The wordmark is `Text("buttercup")` at `.largeTitle` scaled to 44 pt (`@ScaledMetric(relativeTo: .largeTitle)`), heavy. The VoiceOver label is "buttercup", with the header trait.
- Content block centred in the top ~60% of the screen; "Get started" and the footnote pinned to the bottom safe area, 16 pt above it.
- "Get started" opens the sign-in sheet. It's the sticker on this screen.

### 4.3 Sign-in sheet (states 3 and 4)

```
┌──────────────────────────┐
│ Sign in to buttercup  Cancel│  headline left, Text button right
│ ┌──────────────────────┐ │
│ │  Sign in with Apple │ │  SignInWithAppleButton, 56, pill
│ └──────────────────────┘ │
│ We only use your name.   │  footnote, TextSecondary
│ You can hide your email. │
│ ┌ ─ Debug build only ─ ─ ┐│  (Debug only) dashed Danger box
│ │ 127.0.0.1:54321        ││  mono footnote, TextSecondary
│ │ (1A Adam)  (1B Partner)││  2 × 3 grid, 52 pt pills
│ │ (2A …)     (2B …)      ││
│ │ (3A Stranger)(3B …)    ││
│ └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘│
└──────────────────────────┘
```

- System sheet, `.presentationBackground(Surface)`, radius 28, grabber shown. Release detent: `.height` fitted to content (about 260 pt). Debug: a taller fitted height (about 520 pt).
- This is the one sheet where the header isn't Cancel-left / action-right: the action is Apple's button, so the header has the title left and "Cancel" right (Text button). Swipe down also cancels.
- **Apple button:** `SignInWithAppleButton(.signIn)`, `.signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)`, 56 pt tall, `.clipShape(Capsule())`. No sticker: Apple's style rules forbid decorating it (M3).
- **Error:** if Apple returns an error that isn't `.canceled`, the privacy line is replaced by "Couldn't sign in with Apple. Try again" in Danger with `exclamationmark.circle`, plus the `.error` haptic. `.canceled` does nothing.
- **Busy:** after Apple returns, while `signInWithApple` and `refresh()` run, the button is disabled (40%) and a `ProgressView` sits in the privacy line's place. The sheet can't be swiped away while busy (`interactiveDismissDisabled`).
- **Debug box (`#if DEBUG` only, M4):** a 2.5 pt dashed Danger border, radius 22, padding 14. Header: `ladybug` + "Debug build only" (subheadline heavy, Danger) left, the `SUPABASE_URL` host and port (mono footnote, TextSecondary) right. Six 52 pt pill buttons, Background fill, 2 pt Outline, in order 1A 1B / 2A 2B / 3A 3B. Each: a 40 pt circle with the mono label, then the name (subheadline heavy) over the state (footnote, TextSecondary): "Paired with 1B", "Paired with 1A", "Paired with 2B", "Paired with 2A", "Unpaired", "Unpaired". The names follow the seed table (Adam, Partner, Test 2A, Test 2B, Stranger, Test 3B).

### 4.4 Your name and colour (state 5)

```
┌──────────────────────────┐
│ Your name                │  Title
│ ~~~~~~~~~~               │  doodle-squiggle 110 × 14
│ This is what they'll see │  body, TextSecondary
│ on calls and notes.      │
│ (A)  ( Adam            ) │  Avatar 56 + pill field 52
│ From your Apple ID.      │  hint, subheadline, TextSecondary
│ Change it if you like.   │
│ Your colour              │  headline
│ (●) ( ) ( ) ( ) ( )      │  ColourDots, 5 NotePaper tints
│ ┌──────────────────────┐ │
│ │       Continue       │▒│  Primary 56, sticker
│ └──────────────────────┘ │
│ [ keyboard ]             │
└──────────────────────────┘
```

- **Field:** pill, 52 tall, Surface fill, 2.5 pt Outline, headline-weight 17 pt text, padding 0 × 20. `.textContentType(.givenName)`, `.submitLabel(.continue)`. Focused on appear, so the keyboard is up. Max 30 characters: typing past 30 is ignored.
- **Prefill:** Apple's `fullName.givenName` when it was sent (first authorisation only). Then the hint "From your Apple ID. Change it if you like." shows. With no name from Apple, the field is empty, the placeholder is "Your name" and the hint is hidden.
- **Avatar preview:** 56 pt, left of the field, 12 pt gap. Shows the trimmed name's first letter on the selected tint, and updates as you type and pick. Empty name → the circle shows the tint with no letter.
- **Colour:** "Your colour" (headline), then `ColourDots` in `.row` layout with the five tints in `SessionStore.tints` order: Blue, Pink, Green, Lilac, Yellow. Blue is preselected (A10).
- **Continue:** Primary 56, full width, the sticker. Disabled while the trimmed name is empty. Return does the same. It saves `display_name`, `time_zone` and `avatar_tint` in one `profiles` update. While saving, the loading state (label → spinner). Error: "Couldn't save your name. Try again" in Danger under the button, `.error` haptic.
- **Keyboard:** the content scrolls so "Continue" stays above the keyboard (`.scrollDismissesKeyboard(.never)`, the button in the scroll content's last row).

### 4.5 Pair screen: shared frame (states 6–11, S-a–S-e)

```
┌──────────────────────────┐
│ Pair up             (A)  │  Title + avatar button (44 hit, 36 visible)
│ ~~~~~~~~~~               │  doodle-squiggle
│ Show them your code,     │  body, TextSecondary
│ or enter theirs.         │
│ [ banner, state 11 only ]│
│ ┌──────────────────────┐ │
│ │ Your code        (📷)│ │  PairCodeCard (fixed height, §4.6)
│ │      ┌────────┐      │ │
│ │      │  QR    │      │ │
│ │      └────────┘      │ │
│ │       K7M-Q2P        │ │
│ │ Expires in 52 min (↻ New code)│
│ │ ┌──────────────────┐ │ │
│ │ │ ⇪ Share link     │▒│ │  Primary 52, full card width, sticker
│ │ └──────────────────┘ │ │
│ └──────────────────────┘ │
│ ─────────── or ───────── │  Divider lines, subheadline TextSecondary
│ Enter their code         │  headline
│ ( ABC-234         )(Paste)│ field + system PasteButton
│ ⓘ error line             │  only when there's an error
└──────────────────────────┘
```

- One vertical `ScrollView` (M5). Order: title row, subtitle, optional banner, card, "or", field. 20 pt between blocks. The card is on top because, side by side, the first thing anyone does is show or scan the QR.
- **Title row:** "Pair up" + the avatar button, trailing, aligned to the title's first baseline. The squiggle sits 4 pt under the title text, leading-aligned. It is the screen's one doodle.
- **Avatar button (A4):** your Avatar, 36 pt visible, in your tint, 2 pt Outline, 44 × 44 hit area (§5). Label "Settings, Adam". Opens the short Settings sheet (§4.11, state 18).
- **"or" divider:** two 1.5 pt Divider lines with "or" between them (subheadline bold, TextSecondary). Hidden from VoiceOver.
- **Poll:** while the screen is visible and `scenePhase == .active`, `isPaired()` every 2 s (D8). It runs on either card face and while the confirm sheet is up.

### 4.6 Pair code card (states 6, 7, 10; S-a–S-e)

The card is the `PairCodeCard` component (§5). Card styling: Surface, 2.5 pt Outline, radius 22, padding 16, 14 pt between children.

**Height:** both faces have the same height, so nothing below the card moves when it flips (M18). The height is the front face's natural height at the current Dynamic Type size, and the back face fills that space. Don't hard-code 462 pt.

**Header (both faces):** 44 pt row. Left: "Your code" / "Scan their code" (headline). Right: `IconCircleButton(.plain)`, `camera` on the front, `qrcode` on the back (S2). Labels "Scan their code" / "Show your code". The button is never hidden, not even in the Simulator (S-D3).

**Front face, normal (state 7):**
- **QR tile:** centred, always `#FFFDF5` paper with `#1E2A1A` modules in **both** modes (M6). 2.5 pt Outline, radius 20, 10 pt padding. The QR is made with Core Image `CIQRCodeGenerator` (correction level M) from `invite.url`, drawn with nearest-neighbour scaling (`.interpolation(.none)`), with a quiet zone of 4 modules. **Size: a 200 pt QR in a 224 pt tile** (Q1, R12; larger than the mockup's 164 / 188). VoiceOver: hidden (the code below carries the same information).
- **Code:** `invite.display` ("K7M-Q2P"), 38 pt heavy monospaced (`.system(size:weight:design: .monospaced)` with `@ScaledMetric(relativeTo: .largeTitle)`), `.monospacedDigit()`, centred, TextPrimary (M7). Long-press → a context menu with "Copy code" (copies `K7MQ2P` without the dash). VoiceOver label: "Your code, K, 7, M, Q, 2, P" (each character separated so it's spelled), with the "Copy code" custom action.
- **Expiry row:** "Expires in 52 min" (subheadline medium, TextSecondary, monospaced digits) left; "New code" Small button with `arrow.clockwise` right. Minutes are whole, rounded up, and update once a minute. Below 5 min the poll replaces the code (architecture), so the user never sees it reach 0 (M9).
- **"New code":** calls `invite(new: true)` with no confirm. While it runs, the button shows a spinner and the QR and code keep the old values; then they cross-fade (0.15 s). Error: the expiry line reads "Couldn't get a new code. Try again" in Danger for 4 s, then returns.
- **"Share link":** Primary 52, full width of the card, `square.and.arrow.up` + "Share link", the sticker (M8). It's a `ShareLink(item: invite.url, message: "Pair with me on buttercup: K7M-Q2P")`, so the text reads "Pair with me on buttercup: K7M-Q2P buttercup://invite/K7MQ2P" (the code survives even if Messages doesn't make the link tappable).

**Front face, loading (state 6):** the card already has its final size. The QR tile shows a TextSecondary spinner, the code slot shows "···-···" in TextSecondary at 50%, the expiry line reads "Getting your code…", and "New code" and "Share link" are disabled (40%, no sticker). The field below works straight away: the receiver doesn't need their own invite.

**Front face, fetch failed:** the QR tile shows "Couldn't get a code" (subheadline bold, `#1E2A1A` on the paper) and a "Try again" Small button. The code slot stays "···-···". Share and New code stay disabled.

**Front face, expired offline (state 10):** online, an expired code is replaced on its own. Offline:
- The QR modules fade to 14% with "This code expired" and `arrow.clockwise` centred over them.
- The code is TextSecondary with a 3 pt strikethrough.
- The expiry line reads "You're offline. A new code comes when you're back."
- "Share link" is disabled; "New code" stays enabled as the manual retry (it fails with the line above if still offline).
- VoiceOver: "Your code expired. You're offline."

**Back face (S-a–S-d):** below the header, one area that fills the rest of the card's height, radius 16, 2 pt Outline. Its content is chosen in this order (architecture permission table):

| Case | Shows |
| --- | --- |
| Simulator (`!DataScannerViewController.isSupported`) — S-d | Surface, "Camera not available — enter the code below" (body, TextSecondary, centred). No icon, no button |
| First flip (`.notDetermined`) | Plain Surface while the iOS prompt is up |
| Authorised and available — S-a | Live viewfinder (always dark, M18): `QRScannerView` clipped to the radius; a 196 pt square of cream (`#FFF8E2`) corner marks, 4 pt strokes, 34 pt arms, 14 pt corner radius, centred slightly above middle; a frosted caption pill 16 pt from the bottom: "Point at their QR" (subheadline heavy, `#FFF8E2`, CallFrost over `.ultraThinMaterial`) |
| `.denied` — S-c | `CameraBlockedView(reason: .denied, hint: "Turn it on in Settings to scan their code.")`: `video.slash`, "Camera is off for buttercup", the hint, "Open Settings" |
| `.restricted`, or authorised but `!isAvailable` | `CameraBlockedView(reason: .unavailable, hint: "")`: "No camera available", no button |

- Use VisionKit's own item highlighting (`isHighlightingEnabled: true`). The corner marks are decoration (hidden from VoiceOver, no hit testing).
- **Not a buttercup code (S-b):** the caption swaps to "That's not a buttercup code" (same pill, same colours, no Danger) for 2 s, then back. The same payload doesn't re-trigger it until it has left the frame (once per payload). VoiceOver announces it once. No haptic.
- **Valid scan (S-e):** the scanner stops, the card flips back, the field fills with the code ("R8T-2KX"), VoiceOver announces "Code found", then `preview()` runs. The confirm sheet presents once both the flip has finished and the preview has returned. If the preview fails, no sheet: the error shows under the field (§4.7). To rescan, flip again.
- **Camera lifetime (M19):** the scanner mounts when the flip to the back finishes and unmounts when a flip to the front starts, when the Pair screen disappears, or when `scenePhase != .active`. The card stays on its back face in the background and the scanner remounts on return.
- While the back face shows, "Share link" isn't visible, so the screen has no sticker. That's fine.

### 4.7 "Enter their code" field (states 7–9)

- "Enter their code" (headline), then a row: the field (pill, 52 tall, Surface, 2.5 pt Outline, 22 pt heavy monospaced, letter-spaced 0.06 em) and the system `PasteButton` (44 pt, its own system style, label "Paste", `doc.on.clipboard`), 10 pt apart.
- **Placeholder:** "ABC-234" in TextSecondary at 70%. The mockup's "ABC-123" contains a 1, which codes never use (P1).
- **Typing:** `.textInputAutocapitalization(.characters)`, `.autocorrectionDisabled()`, `.keyboardType(.asciiCapable)`, `.textContentType(.oneTimeCode)` off (no SMS suggestions). Characters are upper-cased, the dash is inserted after the 3rd, and input stops at 6 characters. On the 6th character, `preview()` runs by itself (no button). Return also runs it.
- **Paste:** `PasteButton(payloadType: String.self)` runs `InviteCode.parse` on the pasted text. The text may be the whole share message: `parse` pulls out a `buttercup://invite/...` link or a `XXX-XXX` token from the surrounding words. Valid: fills the field and runs `preview()`. Invalid: the parse error below.
- **While previewing:** a small spinner replaces the field's trailing padding; the field stays editable.
- **Errors (M10):** shown under the field, 8 pt in, with `exclamationmark.circle` and the text in Danger (subheadline bold). The field's outline turns Danger. The field never clears itself. Any edit clears the error and the outline. The `.error` haptic plays once per error.

| Cause | Copy |
| --- | --- |
| `InviteCode.parse` → nil (no server call) | "That's not a buttercup code. Check it and try again" (P2) |
| `invite_not_found` | "No invite with that code. Check it and try again" |
| `invite_expired` | "That code has expired. Ask them for a new one" |
| `invite_used` | "That code's already been used. Ask them for a new one" |
| `cannot_pair_self` | "That's your own code. Enter the one on their phone" |
| `rate_limited` (state 9) | "Too many tries. Wait a few minutes." |
| `already_paired` | Run `refresh()`. If you're now paired (both accepted at once), go to "You're paired!". Otherwise: "They're already paired with someone else" (P4) |
| Network failure | "Couldn't check that code. Check your connection and try again" |

- **Rate limited (state 9):** the field and Paste stay enabled. The app doesn't know when the window ends, and a disabled field with no timer would feel broken. Your own code still works for the other person.

### 4.8 "Sam ended your pair" banner (state 11)

```
┌──────────────────────────┐
│ (S) Sam ended your pair (✕)│  Avatar 40 in Sam's tint; headline
│     Your notes, sounds and │  subheadline, TextSecondary
│     calls with Sam are     │
│     hidden. Pair with Sam  │
│     again within 7 days to │
│     get them back.         │
└──────────────────────────┘
```

- A Card (Surface, 2.5 pt Outline, radius 22, padding 14 / 10 / 14 / 14) between the subtitle and the code card. It pushes the card down; the screen scrolls.
- Name and tint come from `endedPartner`, kept from the cache before the reset (R8).
- ✕ is `IconCircleButton(.plain, "xmark", label: "Dismiss")`. Dismissing clears `endedPartner` (fade 0.15 s). It also clears when you pair.
- The leaver never sees it (they know).
- VoiceOver reads it as one element, "Sam ended your pair. Your notes, sounds and calls with Sam are hidden…", with a "Dismiss" custom action, then the ✕ button.

### 4.9 "Pair with Sam?" sheet (state 12; S-e shows it rising)

```
┌──────────────────────────┐
│            ━━            │  grabber
│           (S)            │  Avatar 72 in Sam's tint
│      Pair with Sam?      │  title2 heavy
│ You'll share calls, notes│  body, centred
│    and sounds with Sam.  │
│      Code R8T-2KX        │  subheadline, TextSecondary, mono code
│ ┌──────────────────────┐ │
│ │         Pair         │▒│  Primary 56, full width, sticker
│ └──────────────────────┘ │
│          Cancel          │  Text button
└──────────────────────────┘
```

- A **decision sheet** (M12, new variant, §5): system sheet with a fitted `.height` detent, Surface background, radius 28, grabber. No header row. Content centred, padding 24 sides.
- Opened by a successful preview: 6th character, Paste, scan, or a link (`pendingPreview`).
- Name and tint come from `invite_preview` (`inviter_name`, `inviter_tint`). A missing tint falls back to NotePaperYellow.
- The code line lets you compare against their screen.
- **Pair:** calls `accept_invite`. While it runs: the label becomes a spinner, Cancel is disabled, and the sheet can't be swiped away. Success: the sheet closes and "You're paired!" covers the screen. Error: the sheet closes and the error shows under the field (§4.7 copy).
- **Cancel**, swipe down: closes; the field keeps the code.
- While this sheet is up, the Pair screen behind still shows "Share link", but the sheet covers it, so "Pair" is the only visible sticker (M8).
- Long names wrap onto two lines; the sheet height fits.

### 4.10 "You're paired!" (state 13)

```
┌──────────────────────────┐
│                          │
│       (A)(S)             │  two 112 pt avatars, overlap 24 pt
│     You're paired!       │  largeTitle heavy
│      Adam and Sam        │  title3, TextSecondary
│        (flower)          │  doodle-flower 34
│                          │
│     Tap to continue      │  subheadline, TextSecondary, 52 pt from bottom
└──────────────────────────┘   Background
```

- Full screen, over everything (it replaces the root state view for 3 s). Shown on both phones (A9): the receiver after Pair succeeds; the inviter when the 2 s poll finds the pair and `refresh()` returns.
- Avatars: your own on the left, the other person overlapping on the right (drawn on top), each in their own tint, 2.5 pt Outline. The overlap is 24 pt.
- Subtitle: "Adam and Sam". Re-paired within 7 days: "Adam and Sam, back together. Your notes and calls are back." The receiver knows from `accept_invite.restored`. The inviter knows it if `pairedAt` (the pair's `created_at` from `refresh()`) is earlier than the moment this Pair screen appeared: a reactivated pair keeps its original `created_at` (P5).
- **Tints:** if both people picked the same tint, the newer account switches to the first free one (A10, existing `pickTintIfNeeded`). So that both phones show the same colours on this screen, both compute the shown tint with that same rule locally from the two profiles (`createdAt` decides) before the write lands (P6).
- **Motion:** fades in over 0.2 s. After 3 s it cross-fades (0.3 s) into the tabs on the Calling tab. A tap anywhere skips it. Nothing bounces, no haptic (M13).
- **VoiceOver:** reads "You're paired with Sam" (plus "Your notes and calls are back" when restored). The 3 s timer doesn't run while VoiceOver is on; a double-tap continues. "Tap to continue" becomes the hint "Double-tap to continue".

### 4.11 Avatar button and Settings (states 14, 16, 18)

**Avatar button (state 14, A3, M16):** on all four tabs, trailing in the title row, aligned to the large title. Avatar 36 pt visible in your tint, 2 pt Outline, 44 × 44 hit area. Label "Settings, Adam", button trait. On Notes it sits after the month toggle, 8 pt apart. Tapping it opens Settings as a sheet with the tab still underneath.

**Tab bar:** four tabs (Calling, Notes, Sounds, Hobbies), as in design.md §6. `AppTab.settings` and its `SettingsView()` case are removed.

**Settings sheet (state 16, paired):** the existing system `Form` in a `NavigationStack`, title "Settings" (inline), "Done" trailing. Only rows are added (A8). Sections:

| Section | Rows | Footer |
| --- | --- | --- |
| Appearance | existing segmented System / Light / Dark | — |
| Account | "Paired with Sam", trailing "Since 3 Nov" (secondary, from `pairedAt`, `.dateTime.day().month(.abbreviated)`, plus year if not this year). Plain text, not a button | Offline only: "Leaving needs a connection" |
| | "Leave pair" — `Button(role: .destructive)`. Disabled offline | |
| | "Sign out" (existing) | |
| (no header) | "Delete account" — `Button(role: .destructive)`, **disabled while paired** (A6) | "Leave your pair first to delete your account" |

**Short Settings (state 18, unpaired):** opened from the Pair screen's avatar. Same sheet without the "Paired with" and "Leave pair" rows. "Delete account" is enabled; its footer reads "Deletes your account and everything you made. This can't be undone." Offline it's disabled and the footer reads "Deleting needs a connection" (P7).

"Delete account" is always its own last section (M15).

### 4.12 Dialogs (states 15, 17, 19)

All three use `DialogCard` (M14): title (title3 heavy), body (body), then a row of two equal 52 pt buttons. Cancel side: Secondary. Action side: Secondary with Danger text and an icon when destructive. No sticker. Scrim tap = the left button. Inside a sheet, the dialog covers the sheet, not the tab underneath.

| State | Title | Body | Left | Right |
| --- | --- | --- | --- | --- |
| 15 link while paired | "You're paired with Sam" | "Leave the pair in Settings first." | "Not now" | "Open Settings" (Secondary, TextPrimary, no icon) |
| 17 leave | "Leave your pair with Sam?" | "You'll both lose access to your notes, sounds and calls. Pair with Sam again within 7 days to get them back." | "Cancel" | `heart.slash` "Leave pair" (Danger) |
| 19 delete | "Delete your account?" | "This deletes your account, notes, sounds and calls for good. This can't be undone." | "Cancel" | `trash` "Delete account" (Danger) |

- **15:** over whatever tab is open. "Open Settings" closes the dialog and opens the Settings sheet.
- **17 Leave pair:** the right button shows a spinner while it runs (both buttons disabled, scrim tap ignored). If a call is active, `CallStore.end()` runs first; the dialog doesn't mention it. Success: the dialog and sheet close and the app shows the Pair screen without a banner. Failure: the dialog stays and a Danger line appears under the body: "Couldn't leave. Check your connection and try again", with the `.error` haptic.
- **19 Delete account:** the right button opens Apple's sign-in sheet once more (fresh `authorizationCode`, PRD 32 D2). Cancelling Apple's sheet closes nothing and changes nothing; the dialog stays. Then a spinner on the button while `delete-account` runs. Success: everything closes and the app shows Welcome. Failure: the dialog stays with "Couldn't delete your account. Check your connection and try again" in Danger and the `.error` haptic (P8). Debug seed users skip the Apple step.

## 5. Components

### Reuse

| Component | Where | Use here |
| --- | --- | --- |
| `PillButtonStyle` | `DesignSystem/Buttons.swift` | Primary (Get started, Continue, Share link, Pair, with `sticker: true`), Secondary (dialog buttons, debug seeds via a custom label), Small (New code, Try again) |
| `IconCircleButton` | same | Card flip button (`camera` / `qrcode`), banner ✕ |
| `ColourDots` | `DesignSystem/ColourDots.swift` | Name screen tints, `.row` |
| `DialogCard` | `DesignSystem/DialogCard.swift` | States 15, 17, 19 |
| `Doodle` | `DesignSystem/Doodle.swift` | `doodle-flower` 96 (splash, Welcome) and 34 ("You're paired!"); `doodle-squiggle` (Name, Pair) |
| `Avatar` | `Calling/CallingView.swift` | Every avatar. Move it to `DesignSystem/Avatar.swift` now that several screens use it |
| `CameraBlockedView` | `Notes/CameraBlockedView.swift` | Scanner back face (denied, unavailable) |
| System | SwiftUI / AuthenticationServices / VisionKit | `SignInWithAppleButton`, `PasteButton`, `ShareLink`, `DataScannerViewController` |

### Changed

- **`Doodle`:** takes `width` and `height` (or `size: CGSize`), because `doodle-squiggle` is 110 × 14, not square. Keep `size: CGFloat` as the square shorthand.
- **`doodle-squiggle` asset:** doesn't exist in `Assets.xcassets` yet. Draw it to design.md §10 (110 × 14 pt, Outline stroke 2.4 pt at the 40 pt artboard scale, light and dark appearances). Until it exists, leave the space empty (no placeholder art).
- **`CameraBlockedView`:** `partnerName: String` → `hint: String` (shown only when not empty). `NoteCanvas` passes "Turn it on in Settings to take a photo for \(name)."
- **`Avatar`:** the initial uses the light TextPrimary `#1E2A1A` in both modes (design.md §6: "TextPrimary (light) on their NotePaper tint"), not OnAccent. Add a `tint: String?` + `name: String` initialiser for the cases with no `Profile` (preview, ended partner, invite preview). Sizes used here: 36, 40, 56, 72, 112 (border 2 below 40, 2.5 from 40 up).
- **`SettingsView`:** drop its own tab role; it's presented in a sheet with "Done". Adds the rows in §4.11. Takes `paired: Bool` from `session.state`.

### New

| Component | Props | Notes |
| --- | --- | --- |
| `SplashView` | — | Flower + delayed spinner (§4.1) |
| `WelcomeView` | `onStart: () -> Void` | §4.2 |
| `SignInSheet` | — | §4.3. Debug box under `#if DEBUG` |
| `PairCodeCard` | `invite: Invite?`, `state: .loading / .ready / .failed / .expiredOffline`, `onNewCode`, `onRetry`, `onCode: (String) -> Void` | §4.6. Holds `flipped` and camera status; reads `scenePhase` and Reduce Motion |
| `QRScannerView` | `onPayload: (String) -> Void` | `UIViewControllerRepresentable` around `DataScannerViewController` (architecture) |
| `InviteCodeField` | `text: Binding<String>`, `error: String?`, `busy: Bool`, `onComplete: (String) -> Void` | §4.7, includes `PasteButton` and the error line |
| `EndedPairBanner` | `partner: Profile`, `onDismiss` | §4.8 |
| `PairConfirmSheet` | `preview: InvitePreview`, `busy: Bool`, `onPair`, `onCancel` | §4.9. The decision-sheet variant |
| `PairedView` | `me: Profile`, `partner: Profile`, `restored: Bool`, `onDone` | §4.10 |
| `SettingsAvatarButton` | — (reads `session.me`) | 36 / 44 avatar button, presents the Settings sheet. Used by all four tabs and `PairView` |

## 6. Visual details

### 6.1 Colour

| Element | Token |
| --- | --- |
| Screen grounds (splash, Welcome, Name, Pair, Paired) | Background |
| Cards, sheets, fields, banner, dialogs | Surface, Outline borders |
| Primary buttons | Accent / OnAccent / Outline sticker |
| Errors, field error outline, Debug box | Danger |
| Subtitles, hints, metadata, "or" | TextSecondary |
| QR tile | Fixed `#FFFDF5` / `#1E2A1A` (light Surface / light TextPrimary) in both modes (M6) |
| Viewfinder chrome | Fixed: `#1B1814` behind video, `#FFF8E2` corner marks and caption text, CallFrost + `.ultraThinMaterial` caption pill (call-chrome rules, M18) |
| Avatars | NotePaper tints, initial `#1E2A1A` |
| Settings | System `Form` colours (A8) |

No Highlight (green) anywhere: nothing here is "new to you".

### 6.2 Type

| Text | Style |
| --- | --- |
| Screen titles ("Your name", "Pair up") | `.largeTitle` heavy |
| Wordmark | `.largeTitle` heavy scaled to 44 |
| "You're paired!" | `.largeTitle` heavy |
| "Pair with Sam?", dialog titles | `.title2` heavy / `.title3` heavy |
| Card headers, labels, buttons | `.headline` bold |
| Subtitles, body copy | `.body` |
| Hints, metadata, errors, banner body | `.subheadline` (medium; errors bold) |
| Code on the card | 38 pt heavy monospaced, scaled with `.largeTitle` |
| Code in the field | 22 pt heavy monospaced, scaled with `.title2` |
| Footnotes, debug states | `.footnote` |

### 6.3 Sizes (iPhone 11)

| Thing | Size |
| --- | --- |
| Primary full-width | 56 tall (52 inside the card) |
| Field | 52 tall, pill |
| Flip button, ✕, avatar button hit | 44 |
| QR tile / QR | 224 / 200 (Q1) |
| Scanner frame | 196 square |
| Avatars | 36 nav, 40 banner, 56 name preview, 72 confirm, 112 paired |
| Doodles | flower 96 / 34, squiggle 110 × 14 |
| Gaps | 20 between blocks, 14 inside cards, 12 field–avatar, 10 field–Paste |

## 7. Motion and haptics

| What | Motion |
| --- | --- |
| Card flip (M17) | `rotation3DEffect` around y, 0.4 s `.easeInOut`, no spring. The face switches at 90°. Reduce Motion: 0.2 s cross-fade. **The one rotation in the app** (§12) |
| Splash spinner | Fades in after 1 s, 0.15 s |
| Errors appearing / clearing, banner dismiss, New code swap | 0.15 s ease-out fades |
| "You're paired!" | Fade in 0.2 s, cross-fade out 0.3 s |
| Dialogs | `DialogCard` defaults |
| Sheets | System |

Haptics (T3):
- `.error` once on each field error, Apple sign-in error, Name save error, leave or delete failure.
- Nothing on a scan (S-D5), on "You're paired!" (the v2 proposal was dropped), on New code, Share or Copy.

## 8. States

| Area | State | Behaviour |
| --- | --- | --- |
| Launch | Signed in, cache | Cached screen at once, no splash |
| | Signed in, no cache | Splash; spinner after 1 s; "Couldn't connect" on failure |
| Sign in | Apple cancel / error / busy | Nothing / Danger line + haptic / disabled button + spinner |
| Name | Apple name / no name / empty / saving / error | Prefill + hint / empty, no hint / Continue disabled / spinner / Danger line |
| | 30-character name | Field stops at 30; the avatar shows the first letter |
| Pair card | Loading / ready / fetch failed / expired offline | §4.6 |
| Scanner | Simulator / prompt / live / foreign QR / denied / restricted / valid scan | §4.6 |
| Field | Empty / typing / previewing / each error | §4.7 |
| Banner | Partner left / dismissed / paired again | §4.8 |
| Confirm sheet | Ready / accepting / error | §4.9 |
| Paired | New pair / restored | §4.10 |
| Link | Signed out or no name yet | Code saved; on reaching Pair, the field fills and the confirm sheet opens |
| | Unpaired | Field fills, confirm sheet |
| | Paired | Dialog 15 |
| Settings | Paired / unpaired / offline | §4.11 |
| Leave / delete | Confirm / busy / failure / success | §4.12 |
| Long content | Long names (up to 30) | Wrap in the confirm title, banner, dialog titles and "Adam and Sam"; never truncate a name in a sentence |
| Small screen (SE) | Pair screen | Scrolls; with the keyboard up, the field scrolls into view above it |

There is no empty state in this flow beyond these.

## 9. Accessibility

- **Touch targets:** every button ≥ 44 pt. Primaries 56 / 52, field 52, colour dots 44, debug seeds 52, flip button 44, avatar button 44.
- **Contrast:** all pairs come from design.md §3. The QR tile and the viewfinder use fixed colours that pass in both modes (light TextPrimary on light Surface 14.72; cream on CallFrost per the call chrome row). Apple's button is Apple's.
- **Never colour alone:** errors have an icon and words plus the outline; the selected tint has a ring and the selected trait; expired has a strikethrough and words.
- **VoiceOver:**
  - Doodles hidden. The wordmark is a header.
  - Avatar button: "Settings, Adam".
  - Colour dots: "Blue", selected trait (existing `ColourDots`).
  - Code: "Your code, K, 7, M, Q, 2, P", custom action "Copy code". QR image hidden.
  - Expiry: "Expires in 52 minutes".
  - Flip button: "Scan their code" / "Show your code". Only the visible face is in the accessibility tree; after a flip, focus moves to the new face's header.
  - Scanner: the caption is read when the back face appears; "That's not a buttercup code" is announced once; a valid scan announces "Code found".
  - Field: label "Their code", value spelled out; errors are announced when they appear (`AccessibilityNotification.Announcement`).
  - Banner: one element with a Dismiss action.
  - Confirm sheet: focus starts on "Pair with Sam?".
  - "You're paired!": no timer under VoiceOver; double-tap continues.
  - Dialogs: `DialogCard` is modal with escape.
- **Dynamic Type:** everything scales. At accessibility sizes:
  - The card grows (its height follows the front face), and the expiry row stacks: "Expires in 52 min" above "New code".
  - The field row stacks: field full width, Paste under it.
  - The debug grid becomes one column.
  - The code on the card caps at `.accessibility2` so it stays on one line on iPhone 11.
- **Reduce Motion:** the flip becomes a cross-fade; nothing else moves anyway.
- **Reduce Transparency:** the scanner caption pill goes to CallFrost at 90% with no material (call chrome rule).

## 10. Acceptance criteria

Launch and sign in
- [ ] The launch screen and the splash look identical (Background + 96 pt flower); a spinner appears only after 1 s of loading.
- [ ] A signed-in, cached user lands on their cached screen with no splash.
- [ ] Signed out shows Welcome: flower, "buttercup", the line, "Get started" with the sticker, the footnote.
- [ ] "Get started" opens the sign-in sheet with the system Apple button (black in light, white in dark), the privacy line and Cancel.
- [ ] A non-cancel Apple error shows "Couldn't sign in with Apple. Try again" in Danger with the `.error` haptic; a cancel does nothing.
- [ ] Debug builds show the dashed "Debug build only" box with the host and six seed buttons in 1A 1B / 2A 2B / 3A 3B order, each with its state; Release builds contain none of it.

Name
- [ ] The field is prefilled from Apple's given name with the hint, or empty without it; the keyboard is up.
- [ ] The avatar preview follows the name and the selected colour; Blue is preselected.
- [ ] Continue is disabled for a blank name, accepts at most 30 characters and saves name, time zone and tint.

Pair screen
- [ ] "Pair up" with the squiggle, the subtitle, your avatar button, the code card, "or", and "Enter their code".
- [ ] The card shows "Your code", the camera button, the QR (light paper in both modes), "K7M-Q2P", "Expires in N min", "New code" and "Share link" (the sticker).
- [ ] Loading keeps the card's final size; nothing shifts when the code arrives. Fetch failure shows "Couldn't get a code" with Try again.
- [ ] Share sends "Pair with me on buttercup: K7M-Q2P buttercup://invite/K7MQ2P".
- [ ] Long-press on the code copies `K7MQ2P`.
- [ ] Offline with an expired code: faded QR, "This code expired", struck-through code, the offline line, Share disabled, New code enabled.
- [ ] The field upper-cases, inserts the dash, stops at 6 and previews on the 6th character; Paste works without the paste prompt.
- [ ] Each error in §4.7 shows its exact copy under the field with the Danger outline and one `.error` haptic; editing clears it; the field never clears itself.
- [ ] After the partner leaves, the banner shows their avatar in their tint and the 7-day copy; ✕ dismisses it; pairing clears it.

Scanner
- [ ] The camera button flips the card in 0.4 s (cross-fade with Reduce Motion); the QR button flips it back; the field below never moves.
- [ ] Simulator: the back reads "Camera not available — enter the code below".
- [ ] First flip shows the iOS prompt with the new usage text; denied shows `CameraBlockedView` with the scanner hint and Open Settings; restricted shows "No camera available".
- [ ] A foreign QR shows "That's not a buttercup code" for 2 s, once per payload, without Danger or haptics, and scanning continues.
- [ ] A valid scan stops the camera, flips back, fills the field, announces "Code found", then opens the confirm sheet only after the flip and the preview finish; a failed preview shows the error under the field instead.
- [ ] The camera is off on the front face, off the screen and in the background (checked on a device).

Confirm and paired
- [ ] "Pair with Sam?" shows Sam's avatar in Sam's tint, the body, the code, "Pair" (sticker) and "Cancel"; it can't be dismissed while accepting.
- [ ] Cancel keeps the code in the field. An accept error closes the sheet and shows under the field.
- [ ] Both phones show "You're paired!" with both avatars in their own tints (same colours on both phones even after a tint collision); 3 s or a tap moves to the Calling tab; under VoiceOver it waits for a double-tap.
- [ ] A re-pair within 7 days shows the "back together" subtitle on both phones.

Settings, leave, delete
- [ ] The tab bar has four tabs; the avatar button on each opens Settings as a sheet with Done, and the tab stays underneath.
- [ ] Paired Settings: Appearance; Account with "Paired with Sam · Since 3 Nov", "Leave pair", "Sign out"; "Delete account" disabled with its footer. Offline: Leave disabled with "Leaving needs a connection".
- [ ] Leave dialog copy matches §4.12; success lands on the Pair screen without a banner; failure keeps the dialog with the Danger line.
- [ ] A link opened while paired shows dialog 15; "Open Settings" opens Settings.
- [ ] Unpaired Settings from the Pair screen avatar: Appearance, Sign out, Delete account (enabled) with its footer.
- [ ] Delete dialog copy matches §4.12; Apple re-auth runs (skipped for seed users); cancelling Apple changes nothing; success lands on Welcome.

General
- [ ] At most one sticker and one doodle visible on every screen.
- [ ] Build check passes; each state above is stepped through on a simulator (seed users 1A, 3A, 3B, a new Apple account) and the scanner on a device.

## 11. Open questions

None. Q1 (QR size) was answered by Adam on Nov 17 (§13).

### Follow-ups for other tickets

- features.md §1 is rewritten by the developer once tickets 4–11 land.

## 12. Proposed design-system changes (for design.md's decision log)

1. **§8 Motion, exception:** "The Pair screen's code card flips (0.4 s ease-in-out `rotation3DEffect` on y; cross-fade with Reduce Motion). It's the only rotation in the app, by Adam's choice (S-D1)."
2. **§6 Sheet, decision variant:** "A sheet that asks one question (e.g. "Pair with Sam?") has no header row: a large avatar or symbol, the title (title2 heavy), one line, a full-width Primary with the sticker, and a Text "Cancel" under it."
3. **§6 Avatar:** sizes 36 (nav button), 72 (decision sheet), 112 (paired) join 56 / 40 / 28 / 24. The initial is always light TextPrimary. New **Avatar button:** 36 visible / 44 hit, trailing in the title row of every tab, opens Settings as a sheet. Label "Settings, {name}".
4. **§5 Sticker table:** Welcome "Get started"; Name "Continue"; Pair screen "Share link"; decision sheet "Pair".
5. **§10 Doodles:** `doodle-flower` at 96 pt is the logo (splash, launch screen, Welcome) and at 34 pt on "You're paired!". `doodle-squiggle` on Name and Pair (asset still to be drawn).
6. **§6 new pattern, field errors:** "Errors about a field sit under it: Danger icon + sentence, field outline Danger, never clear the field, clear on edit."
7. **§6 new pattern, printed code:** "A QR is always dark ink on light paper (`#1E2A1A` on `#FFFDF5`) in both modes."
8. **§7 Screens:** add "Onboarding and pairing", linking this spec.

## 13. Decision index

| # | Decision | Where |
| --- | --- | --- |
| D1–D17 | Architecture Decision Log | architecture/onboarding-pairing.md |
| S-D1–S-D6 | Scanner decisions (mockup S1–S6) | same |
| M1 | Flower 96 pt logo; splash = launch screen; no wordmark on the splash | §4.1 |
| M2 | Flower is Welcome's doodle; squiggle on Name and Pair | §4.2, §4.4, §4.5 |
| M3 | "Get started" opens a sheet with the system Apple button | §4.3 |
| M4 | Debug seeds in a dashed Danger box | §4.3 |
| M5 | Pair screen is one scroll: card, "or", field | §4.5 |
| M6 | QR tile always light paper | §4.6 |
| M7 | Code 38 pt mono heavy with the dash; VoiceOver spells it | §4.6 |
| M8 | "Share link" is the Pair screen's sticker | §4.6, §4.9 |
| M9 | Expiry in whole minutes; replaced below 5 min | §4.6 |
| M10 | Errors under the field, Danger outline, never cleared | §4.7 |
| M11 | Ended banner above the card with the 7-day promise | §4.8 |
| M12 | Decision-sheet variant for "Pair with Sam?" | §4.9, §12 |
| M13 | "You're paired!" is still; no haptic | §4.10 |
| M14 | Confirms are Dialog cards, destructive on the right in Danger | §4.12 |
| M15 | Delete account is its own last section | §4.11 |
| M16 | Avatar opens Settings as a sheet with Done | §4.11 |
| M17 | Flip 0.4 s ease-in-out; Reduce Motion cross-fade | §7 |
| M18 | Both faces the same height; dark viewfinder with cream marks | §4.6 |
| M19 | Camera runs only while the back face shows | §4.6 |
| A1–A10 | Adam's v1 answers | mockup |
| P1 | Field placeholder "ABC-234" (no 1) | §4.7 |
| P2 | Parse failure copy "That's not a buttercup code. Check it and try again" | §4.7 |
| P3 | `endedPartner: Profile?` so the banner has the tint | §4.8, R8 |
| P4 | `already_paired`: refresh, then "They're already paired with someone else" | §4.7 |
| P5 | Inviter's "restored" = `pairedAt` earlier than the Pair screen appeared | §4.10 |
| P6 | Both phones compute the shown tint with the collision rule locally | §4.10 |
| P7 | Delete account disabled offline, "Deleting needs a connection" | §4.11 |
| P8 | Delete failure copy | §4.12 |
| P9 | Camera usage text without "partner" | R9 |
| P10 | Card height follows the front face, not a constant | §4.6 |
| P11 | "New code" failure shows in the expiry line for 4 s | §4.6 |
| P12 | Accessibility-size stacking of the expiry row, field row and debug grid | §9 |
| Q1 | Pair-screen QR is 200 pt in a 224 pt tile (card +36 pt over the mockup). Meets the architecture's ≥ 200 pt minimum for arm's-length scanning; still fits iPhone 11. Decided by Adam, Nov 17 | §4.6, §6.3, R12 |
