---
name: MunnaOS Resume
description: Use when starting a session on MunnaOS Desktop, when the user says "continue where you left off" or asks for current status, next task, open defects, or what is left to do.
---

# MunnaOS Desktop — Resume Work

This is the entry point for a fresh session. Read the live state, check it against
git, then continue from the next task.

## 1. Read the live state first

- Read `STATE.md` in this skill directory (`skills/munnaos-resume/STATE.md`).
  It holds the current milestone, what was delivered, next tasks, open defects
  and the rulings that must not be silently reversed.
- Read the approved design when the task touches product behaviour:
  `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md`.
- If the next task has a plan in `docs/superpowers/plans/`, read it before editing.

## 2. Check the tree is what STATE.md says

```sh
git status --short
git log --oneline -8
git tag -l 'm*' --sort=creatordate
git remote -v            # origin is git@github.com:arafsk/MunnaOS-Desktop.git
```

If `HEAD` moved since `STATE.md` was updated, trust git: read the new commits,
update `STATE.md` to match, and tell the user about the drift rather than
guessing.

## 3. Check the build is usable

The dev binary is `work/out/steamac-vm`; the app is `work/out/MunnaOS Desktop.app`.
If either is missing or older than the sources you will touch:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./host/launcher/build.sh
```

(`host/launcher/build.sh` also regenerates the localization catalog and syncs
`host/launcher/Localizable.xcstrings` — commit that file with the code.)

## 4. Pick and execute the next task

- Start from the "Next moves" list in `STATE.md` (currently **M4 — production**).
- Check with the user before starting anything large, irreversible, or that
  needs Apple credentials / a public release.
- Work natively in this checkout on `main` unless the user asks for a branch;
  previous milestones were delivered inline on `main` with tags `m0`…`m3`.
- Load the matching skill before touching code:
  - `munnaos-architecture` — repo map, install/boot/reset flow, formats
  - `munnaos-build` — host/guest/image builds, environment quirks
  - `munnaos-test` — gates, fast vs SLOW, known pre-existing failures
  - `munnaos-guest` — installer, systemd units, base image contents
  - `munnaos-host` — Swift launcher, settings, UI, selftests
  - `munnaos-release` — manifest pin, tags, CI, signing
  - `munnaos-troubleshoot` — symptom → cause → fix

## 5. Before claiming done

- Run the covering check (see `munnaos-test`). Fixes get a RED→GREEN check that
  fails without the change.
- Run `bash tests/branding.sh` and the fast suite after UI or string changes.
- Commit with a conventional message (`feat:`, `fix:`, `docs:`, `ci:`, `test:`).
- Push only when the user approves (the owner has previously approved pushing
  `main` and new `m*` tags).
- **Update `STATE.md`** — what changed, tests run, new rulings, what is next —
  and commit it with the work. This is what makes the next
  `@munnaos-resume Continue where you left off` work.

## Hard rules (do not silently reverse)

- No telemetry; ad-hoc signing is acceptable for preview builds.
- Stock Ubuntu 26.04 LTS defaults; the guest is a full Linux VM with a
  dynamically expanding disk.
- Keep inherited engine files where possible; isolate MunnaOS changes in the
  `Ubuntu*.swift` / installer files and the documented guest integration.
- Do not re-pin the base image from a local build: the manifest hashes the
  compressed asset built by CI (see `munnaos-release`).
- Never force-push `main`, never move a tag after its release assets exist.
- No Steam/SteamOS/Moonlight/DXMT in user-visible UI copy; `Steam Controller`
  (the hardware name) is the only allowed remnant (`tests/branding.sh`).
- Archive, do not delete, plan workspaces under `.superpowers/sdd/`.
