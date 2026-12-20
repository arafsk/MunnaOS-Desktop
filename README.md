# MunnaOS Desktop

A Mac app that runs a full Linux desktop in a window. The Linux system is downloaded from GitHub, and everything you change is saved in your own private disk file on your Mac, which grows as you use it.

This folder is a ready-made workspace for an AI coding agent (such as **opencode**). You do not need to write any code.

## How to use it (3 steps)
1. **Unzip** this folder anywhere on your Apple Silicon Mac (for example Documents).
2. **Open Terminal**, go into the folder, and start the agent:
   ```
   cd "$HOME/Documents/MunnaOS-Desktop"
   opencode
   ```
   (If opencode is not installed yet, see https://opencode.ai — install it, then connect an AI provider inside it with `/connect`.)
3. **Type one word and press Enter:**
   ```
   BUILD
   ```

The agent reads `AGENTS.md`, follows `docs/02-MASTER-PLAN.md`, and builds everything. If it needs something only you can do (a macOS popup, a GitHub sign-in), it stops and gives you a short numbered list. Do those steps, then type `BUILD` again; it continues where it stopped.

Type `/status` at any time for a plain-English progress summary.

## What is inside
| Item | Purpose |
|---|---|
| `AGENTS.md` | The agent's instructions, including the BUILD trigger |
| `STATUS.md`, `DECISIONS.md` | Progress and decisions (the agent keeps these updated) |
| `docs/` | Vision, architecture, step-by-step plan, overlay design, performance notes, references, risks, testing, user guide (`09-USER-GUIDE.md`), troubleshooting (`10-TROUBLESHOOTING.md`) |
| `Package.swift`, `Sources/`, `Tests/` | Swift code for the Mac app and core library (core library unit-tested on Linux; the Mac app must be built on a Mac) |
| `base-image/`, `.github/workflows/` | Scripts that build the Linux image on GitHub (manifest tool tested; full image build runs in GitHub Actions) |
| `scripts/`, `packaging/` | Check, build, sign and package the app |
| `.opencode/commands/` | Shortcuts: `/build`, `/status`, `/verify` |

## Good to know
- Apple Silicon Macs only (M1 or newer), macOS 13 or newer.
- The first real run downloads several GB. The agent will tell you before big downloads.
- The core library has been fixed and unit-tested; building and running the Mac app, the GitHub image build and the first real boot need a Mac and GitHub sign-in (see `STATUS.md` for exactly what is done and what the owner must do next).
- Plain-English instructions are in `docs/09-USER-GUIDE.md`, and fixes for common problems are in `docs/10-TROUBLESHOOTING.md`.

## Licence
Apache License 2.0 — see `LICENSE`.

## Publishing an app update
The in-app **Check for Updates…** menu item asks GitHub Releases for the newest release whose tag starts with `app-` (for example `app-v0.2.0`) and that is not a draft or pre-release. To publish one on the Mac after `scripts/make_dmg.sh`:

```
git tag app-v0.2.0
git push origin app-v0.2.0
gh release create app-v0.2.0 "dist/MunnaOS-Desktop.dmg" --title "MunnaOS Desktop 0.2.0"
```

Bump `CFBundleShortVersionString` in `packaging/Info.plist` to match the tag. The update check sends only the app version.
