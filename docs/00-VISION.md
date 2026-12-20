# 00 — Vision (plain English)

**MunnaOS Desktop** is a Mac app. You open it and a full Linux computer appears in a window.

## What the owner wants
1. A native macOS app (not a website, not a command-line tool).
2. A complete Linux desktop (Ubuntu first; Fedora and Arch later), used as the default system inside the app.
3. The Linux system comes from a GitHub repository (its Releases page). The app downloads it the first time it runs.
4. On first run the app also creates its own private disk file, stored only on that Mac. Everything the user changes (installed programs, settings, files) is saved there.
5. That private disk starts small and grows over time as it is used (a "sparse" file). The original downloaded system is never modified, so "Reset" is always possible.
6. Reuse existing open-source software where possible instead of starting from zero.

## Non-goals (for now)
- Intel Macs and x86 Linux (slow emulation). Apple Silicon + ARM64 Linux only.
- Heavy 3D gaming (see docs/05-PERFORMANCE.md for what a later experiment could do).
- Windows or macOS guests.
- Mac App Store release.

## Example user story
"I download MunnaOS Desktop.dmg, drag it to Applications, open it, click **Get Ubuntu**. After the download I see a Linux desktop. I install a program, restart the app, and the program is still there. I click **Reset system** and everything is clean again."
