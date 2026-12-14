# Contributing to MunnaOS Desktop

MunnaOS Desktop is a fork of [FX Steam Launcher](https://github.com/fxgl/steamac)
(Apache-2.0). The VM engine, GPU stack and build scripts come from upstream; the
Ubuntu guest, installer and product surfaces are ours.

## Before you start

- Read the design: `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md`.
- Read the active plan: `docs/superpowers/plans/`.
- Check open issues and milestones for what is being worked on.

## Development

Requirements are in `README.md`. Build the host stack once, then the launcher:

```sh
./build.sh host
cd host/launcher && swift build
```

The launcher links `work/out/host/lib/libkrun*.dylib`; `swift build` alone is not
enough on a clean checkout.

## Working with AI agents

Project skills live in `skills/` (registered for OpenCode via `opencode.json`,
so they can be invoked as `@munnaos-resume`, `@munnaos-build`, …). A fresh
session should start with:

```text
@munnaos-resume Continue where you left off
```

The live handoff state is `skills/munnaos-resume/STATE.md`; keep it updated
when you finish work. The other skills cover architecture, build, tests, guest
integration, host changes, releases and troubleshooting.

## Pull requests

- One logical change per PR; keep the diff reviewable.
- Run `bash tests/branding.sh` before pushing.
- Do not add Valve/Steam marks, telemetry or third-party binaries at runtime.
- Sign off every commit (DCO):

```sh
git commit -s -m "area: what changed"
```

## Licensing

By contributing you agree your work is licensed under Apache-2.0 and that you
have the right to submit it. Do not add code or assets whose licence is
incompatible with `LICENSE`/`NOTICE`.

## Reporting

Use GitHub issues. For security problems, follow `SECURITY.md` instead of
opening a public issue.
