# MunnaOS Desktop — Agent Instructions

## Who you work for
The owner is NOT technical and wants you to handle ALL technical work.
- Explain progress in short, plain English. No jargon without a one-line explanation.
- Make technical decisions yourself and record them in `DECISIONS.md`.
- Only stop to ask when a step truly needs a human (see "Needs human" below).

## The trigger word: BUILD
If the user's message is `BUILD` (any capitalisation) or `/build`, run this protocol:
1. Read `STATUS.md` and `DECISIONS.md` first (resume exactly where the last session stopped).
2. Read `docs/00-VISION.md`, `docs/01-ARCHITECTURE.md`, `docs/02-MASTER-PLAN.md`. Read the other docs when a phase points to them.
3. Work through the phases in order. For every task: do it -> verify it (build / test / run) -> tick it in `STATUS.md` -> give the user a one-line plain-English update.
4. Never tick a task without evidence (real command output). If something cannot be verified in this environment, mark it `UNVERIFIED` and say why.
5. Keep going until the Definition of Done is met or you hit a "Needs human" item. Then stop, give a short numbered list of exactly what the user must do, and tell them to type `BUILD` again afterwards.

## The project in one paragraph
MunnaOS Desktop is a native macOS app (Swift + SwiftUI) that runs a full Linux desktop (Ubuntu first; Fedora and Arch later) in a virtual machine. The read-only base system is downloaded from a GitHub repository's Releases on first run. At the same time the app creates a separate, sparse disk file on the Mac that stores every change the user makes (an overlay layer on top of the base) and grows over time. Details: `docs/`.

## Hard rules
- The folder name contains a space ("MunnaOS Desktop"). ALWAYS quote paths in shell commands and scripts.
- Target: Apple Silicon Mac, macOS 13 or newer. Guests are ARM64 Linux. Swift 5.9+, SwiftUI, Swift Package Manager. Do not hand-write an .xcodeproj.
- Prefer existing open-source work over writing from scratch (see `docs/06-REFERENCES.md`). Check each licence before copying code and record it in `DECISIONS.md`.
- Do NOT invent API names, flags, or config syntax. Check Apple documentation, man pages and upstream docs, and note what you checked in `DECISIONS.md`.
- All code and scripts that came with this zip were written in advance and have NEVER been compiled or run. Treat them as drafts: build them, fix them, test them.
- Never commit secrets or tokens. Never run destructive commands outside this folder and the app data folder `~/Library/Application Support/MunnaOS Desktop`.
- Tell the user before downloading anything larger than 1 GB.
- Keep every user-facing string simple and friendly.

## Needs human (stop and ask)
- Installing Xcode Command Line Tools (a macOS popup) or anything that asks for the admin password.
- `gh auth login` / GitHub sign-in, and choosing the GitHub owner/repo name if it is not yet in `DECISIONS.md`.
- Apple Developer ID / notarization (optional; the app works with ad-hoc signing for personal use).
- Visual checks only a person can do (e.g. "does the desktop look right?"): ask for a screenshot or a yes/no.

## Definition of Done
1. `scripts/verify.sh` passes (build, unit tests, app bundle signs, scripts lint).
2. `scripts/build_app.sh` produces `dist/MunnaOS Desktop.app`; `scripts/make_dmg.sh` produces a DMG.
3. First run on a clean Mac profile: downloads the base image from GitHub Releases, verifies its checksum, creates the sparse overlay disk, boots a Linux desktop in the window.
4. Changes survive a reboot; the overlay file grows as data is written; "Reset" restores a clean system.
5. `docs/` and `README.md` updated; `STATUS.md` fully ticked or honestly marked UNVERIFIED with reasons.

## Handy commands
- `scripts/bootstrap.sh` check/prepare the Mac
- `scripts/verify.sh` full check
- `scripts/build_app.sh` build the .app
- `scripts/make_dmg.sh` build the installer DMG
