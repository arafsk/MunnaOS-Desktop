---
name: MunnaOS Host
description: Use when changing the Swift launcher: windows, settings tabs, user-visible strings, progress parsing, supervisor/VM launch, options defaults, installer/reset UI, disk code, or adding a selftest.
---

# MunnaOS Desktop — Host (Swift launcher)

Sources: `host/launcher/Sources/steamac-vm/` (one executable, app + VM host).
Build: `host/launcher/build.sh` → `work/out/steamac-vm` + app bundle.

## Where things live

| Concern | File(s) |
|---|---|
| CLI parsing, defaults | `Options.swift` (`--help` text lives here too) |
| Persisted settings + presets | `Settings.swift` (UserDefaults domain `com.arafsk.munnaos`) |
| Settings UI (tabs) | `SettingsWindow.swift` — General, Display, Mouse, Controller, Sound, Advanced |
| App lifecycle / first run / boot overlay | `main.swift`, `Supervisor.swift` |
| Progress protocol & stages | `Progress.swift` |
| Installer UI/model | `InstallWindow.swift` (`InstallerModel`, `InstallerWindowController`) |
| Reset prompt | `ResetWindow.swift` |
| Bundle paths, disk detection | `AppBundle.swift` |
| Image download/verify/write | `UbuntuImage.swift` |
| Disk create / root reset | `UbuntuDisk.swift`, `GPT.swift`, `DiskLock.swift` |
| Config disk | `UbuntuConfigDisk.swift` |
| CLI install/reset | `UbuntuInstall.swift`, `UbuntuReset.swift` |
| Selftests | `SettingsSelfTest.swift` wiring `*SelfCheck` helpers (e.g. `UbuntuFirstBootCheck.swift`) |

## Conventions

- User-visible SwiftUI strings use `Text("…")` or `String(localized: "…")`.
  New/changed keys must be synced by rebuilding with `host/launcher/build.sh`
  (`l10n.py` updates `Localizable.xcstrings`); commit that catalog with the code.
  Translations exist for ru and zh-Hans under `manual/`; UI catalogs are
  compiled by `l10n.py`.
- Branding: never put Steam/SteamOS/Moonlight/DXMT in visible UI copy;
  `Steam Controller` (hardware name) is the only exception. `tests/branding.sh`
  scans the UI Swift files for `String(localized: "…Steam…")` / `Text("…Steam…")`.
  Non-UI engine files may keep internal names; don't surface them.
- Options/settings flow: `Options` parses flags and settings defaults;
  `SettingsWindow` binds SwiftUI to `Settings`; `Supervisor` passes resolved
  options to the child VM process via env/args. When you change a default,
  check `Options.swift`, `Settings.swift`, `SettingsWindow.swift` and `--help`.
- First-run invariant: the supervisor starts `gvproxy` whenever networking is on
  (`Supervisor.networkProxyEnabled(network:needsDisk:) == network`) because the
  installer's child VM needs network on the very first launch, even though
  `needsDisk` is true until the installer finishes. Do not reintroduce
  `&& !needsDisk`.
- Reset between boots: `Supervisor` applies `reset.disk` in its run dir while
  the VM is stopped (`UbuntuReset.reset`), attaches the fresh config disk, then
  spawns the next boot.
- Shared folder mount validation: `Options.isValidShareMount` accepts
  subdirectories of `/home/` or `/mnt/` (never the root itself, no `.`/`..`,
  only `[A-Za-z0-9/_.-]`); default `/mnt/macshare`. (Stale `--help` text still
  says `/home/steamos/MacShare` — known defect.)
- Console progress parsing lives in `BootProgress.consoleLine` and
  `InstallerModel.consoleLine`. Both must handle
  `munnaos-install: <pct> <text>`, `done`, and `failed <reason>`; a failed
  install sets `stageId = "boot-failed"` / `.failed(...)`, triggers
  `onBootFailure`, and must suppress `onReady` even if `Multi-User System` or
  `munnaos login:` appears later.

## Adding or changing a feature

1. Read the relevant section of
   `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md`.
2. Keep MunnaOS additions in the `Ubuntu*.swift` / installer files where
   possible; avoid touching inherited engine files.
3. Write or extend a check first. Fast host checks are functions returning
   `[String]` failures appended in `SettingsSelfTest.swift` (see
   `UbuntuFirstBootCheck.swift`), exercised by
   `./work/out/steamac-vm --selftest-settings --selftest-out "$(mktemp -d)"`.
   Run it once before the fix (it should fail) and after (it should pass,
   except the 5 known `disk shrink` failures).
4. Build with `host/launcher/build.sh`.
5. Run `bash tests/branding.sh`; if UI changed also
   `bash scripts/test/ubuntu-installer-ui.sh`; for settings/installer text,
   check screenshots in the selftest output dir.
6. For options/disk paths, add/extend shell gates in `tests/` or
   `scripts/test/ubuntu-*.sh`.
7. Commit code + `Localizable.xcstrings` together; update `STATE.md`.

## Common pitfalls

- `Options` defaults used by tests: `--selftest-*` must only write inside
  `--selftest-out DIR` or `NSTemporaryDirectory()`, never the repo.
- Don't hardcode a username: installer defaults user/hostname from
  `InstallerModel.accountName(NSUserName())`; reset should pre-fill or preserve
  the keymap (reset prompt has a Keyboard layout field, default `us`).
- `UbuntuReset.queue` writes the pending config with `UbuntuConfigDisk.write`
  (padded, 0600) — keep one serializer.
- `AppBundle.isDiskImage` relies on the primary GPT header being written last;
  preserve write ordering in `UbuntuImage.write`.
- The installer's staged files use `.installing` names with a `defer` cleanup;
  keep failures side-effect free.
- Settings self-test screenshots must not be blank (the gate samples 20+ colours).
