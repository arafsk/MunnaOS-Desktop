# MunnaOS Desktop

A macOS app that runs a full Ubuntu LTS desktop in a lightweight virtual machine
on Apple silicon.

> **Status: M0 — SteamOS engine preview.** The VM engine, window, input, audio,
> clipboard and disk management come from the upstream fork. **This preview still
> installs and boots SteamOS, not Ubuntu.** Ubuntu image installation and the
> GNOME boot path arrive in M1, when the SteamOS installer and product surfaces
> are removed. Do not treat the M0 build as a usable Ubuntu desktop.

## What it will be

- Ubuntu 26.04 LTS (GNOME, Wayland) in a Metal-backed window.
- GPU-accelerated desktop through virglrenderer/Venus on Metal.
- A sparse, dynamically growing disk with grow and compact.
- Native integration: Retina resize, keyboard/mouse, controllers, audio,
  bidirectional clipboard, shared Mac folder, suspend.
- "Reset system, keep files" — rebuild the OS, preserve `/home`.
- Ad-hoc signed preview builds; notarization deferred.

## Requirements

- Apple silicon Mac, macOS 15 or newer.
- Xcode 26+ (full installation; `actool` is required for the app bundle).
- `e2fsprogs` (for `debugfs`/`mke2fs` checks), Homebrew, rustup, Docker/OrbStack with arm64 and privileged containers for the
  guest image and kernel builds.
- ~150 GB free for a full guest build; the boot disk is sparse.

## Build

```sh
./build.sh          # host stack, kernel, guest artifacts, disk
./run.sh            # the VM in a window
```

Build parts separately with `./build.sh host` and `./build.sh guest`.

If `xcode-select` still points at the Command Line Tools:

```sh
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

Without Xcode, the launcher build stops with a clear error instead of producing
a broken bundle.

## CI

Hosted CI runs the branding gate. The full launcher build needs the libkrun
prefix (`work/out/host`) and Xcode, so it runs only on a self-hosted
Apple-silicon runner configured in the repository variable `MACOS_RUNNER`.

## Design and plan

- Design: [docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md](docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md)
- M0 plan: [docs/superpowers/plans/2026-12-12-m0-fork-prune-rebrand.md](docs/superpowers/plans/2026-12-12-m0-fork-prune-rebrand.md)

## Preview builds and Gatekeeper

Preview builds are ad-hoc signed. On first launch macOS may block the app:
right-click the app → **Open**, or use **System Settings → Privacy & Security →
Open Anyway**. This is expected until a Developer ID is available and builds are
notarized.

Crash reporting and report uploads are disabled in preview builds (empty DSN);
the optional game-statistics upload is off unless a user opts in, and its
endpoint is blank in M0. No automatic telemetry is sent.

## Based on

[FX Steam Launcher](https://github.com/fxgl/steamac) by FX GAMES FZ LLC,
Apache-2.0. See `LICENSE` and `NOTICE` for the full licence and third-party
attribution.

## Licence

Apache-2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
