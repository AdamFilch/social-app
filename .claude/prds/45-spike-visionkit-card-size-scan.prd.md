# [45]: Spike: VisionKit scanning at card size

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) Risks. **Blocks:** [40]'s AC9 and the choice of scanner. **Open item:** Row 11 in [open-items.md](../open-items.md).

A spike. It answers one question and changes no application code. It runs before the ticket it blocks so the answer is known before that ticket is built.

## Summary
Question: does `DataScannerViewController`, embedded at card size and clipped to rounded corners, read a Pair-screen QR (200 pt in a 224 pt tile) off another iPhone's screen reliably? If not, [40] switches to `AVCaptureMetadataOutput`.

## Users
- **Primary**: the developer agent building [40]'s AC9 and the choice of scanner, and Adam reading the answer.
- **Not for**: end users. Nothing ships from this ticket.

## Scope
**MVP**
- Answer the question below with evidence
- Record the answer in the architecture doc's Risks table, replacing the TBD
- Report the answer to the user so the open-items row can be deleted

**Out of scope**
- Building the blocked ticket, or any migration, function or screen that stays in the repo. Throwaway test files and scripts are fine and are deleted afterwards

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [How to answer](#how-to-answer)
3. [Output](#output)
4. [Acceptance Criteria](#acceptance-criteria)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| D1 | Spikes are separate tickets | Run before the tickets they block | The answer arrives before the build starts, so a finding can't change a plan mid-ticket | User |
| D2 | Where the answer lives | The architecture doc's Risks row, plus the blocked PRD if the answer changes it | CLAUDE.md: settled items leave open-items.md and are recorded where they belong | Claude — straightforward |

## How to answer
Needs two real iPhones on iOS 18 (the Simulator reports `isSupported` false). Use a throwaway SwiftUI view in a scratch build with a 200 pt Core Image QR (`CIQRCodeGenerator`, correction level M, 4-module quiet zone, `#1E2A1A` on `#FFFDF5`) on phone A, and a card-sized embedded `DataScannerViewController` on phone B. Try arm's length and 30 cm, screen brightness at 100% and 50%, a small angle, and a glare case; 10 scans each. Do not commit the scratch view.

## Output
A pass or fail with the hit rate per condition. Pass: the scanner reads it in every normal condition (arm's length, both brightnesses). If it fails: the decision to use `AVCaptureMetadataOutput` with a reusable `PreviewLayer` from `CameraView.swift`, which changes [40]'s scope. Recorded in the architecture Risks rows for VisionKit and card size, and in [40].

## Acceptance Criteria
- [ ] AC1: The hit rate per condition is written down, from two iPhones.
- [ ] AC2: A clear pass or fail, and if fail the scanner decision for [40].
- [ ] AC3: The architecture Risks rows are updated and no scratch code remains in the repo.

---
*Status: READY — ticket [45]*
