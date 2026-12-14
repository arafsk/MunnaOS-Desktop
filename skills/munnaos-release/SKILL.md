---
name: MunnaOS Release
description: Use when cutting a milestone release or tag, updating or verifying the pinned base-image manifest, dealing with the base-image GitHub Actions workflow, signing/notarizing or building a DMG, or when the in-app installer reports a SHA256 or download failure.
---

# MunnaOS Desktop — Release and Manifest

## The pin

`host/launcher/Resources/UbuntuImage.json`:

```json
{"release":"26.04.1","url":"https://github.com/arafsk/MunnaOS-Desktop/releases/download/<tag>/munnaos-base-26.04.img.zst","sha256":"<sha256 of the .zst>","bytes":4294967296}
```

- `sha256` hashes the **compressed `.zst` release asset**; `bytes` is the
  logical (uncompressed) image size.
- The app bundle ships this file (`bundle.sh`); the dev binary falls back to the
  manifest next to `work/out/steamac-vm`.
- Base builds are **not byte-reproducible** (different container/zstd runs give
  different compressed bytes). Therefore the committed pin must be the manifest
  uploaded by the CI run that built the release asset — **never re-pin from a
  local rebuild** and push that.

## Which manifest a binary reads

`UbuntuImage.pinnedManifest()` first looks for `UbuntuImage.json` in the app
bundle's resources, then falls back to the file next to the executable.

| Binary | Manifest it uses |
|---|---|
| `work/out/MunnaOS Desktop.app` (in-app install/reset) | `Contents/Resources/UbuntuImage.json`, copied from the committed `host/launcher/Resources/UbuntuImage.json` by `host/launcher/build.sh` |
| `work/out/steamac-vm` (dev binary, in-app install/reset, supervisor reset) | `work/out/UbuntuImage.json` beside the binary — written by `./scripts/release-image.sh` |
| `--install-ubuntu` / `--reset-ubuntu` CLI | `--image-manifest FILE` (required) |

So after a local base rebuild, `./scripts/release-image.sh` updates the dev
binary's manifest automatically and `--install-ubuntu … --image-manifest
work/out/UbuntuImage.json` works; the `.app` keeps the committed CI pin until
you rebuild it (and you must not commit a local pin).

## Local manifest (for dev/testing only)

```sh
./scripts/release-image.sh            # zstd -19 base -> work/out/*.zst + .sha256 + work/out/UbuntuImage.json
MUNNAOS_PIN=1 ./scripts/release-image.sh   # also overwrites host/launcher/Resources/UbuntuImage.json (CI does this)
```

Use `work/out/UbuntuImage.json` with `--install-ubuntu <disk> --image-manifest
work/out/UbuntuImage.json` to test a locally built base without changing the
committed pin. `MUNNAOS_RELEASE_TAG` (default `m3`) and `MUNNAOS_IMAGE_URL`
override the URL the manifest points at.

## CI workflow

`.github/workflows/base-image.yml` triggers on:

- pushes that touch `scripts/**`, `guest/integration/**`, or the workflow file
  (release tag defaults to `m3` in that case), and
- pushes of tags matching `m*` (release tag = the tag name).

Steps: fetch patched Mesa → build base image → `tests/ubuntu-image.sh` →
`release-image.sh` with `MUNNAOS_PIN=1` → `ubuntu-manifest.sh` → upload artifact
`munnaos-base` → attach `munnaos-base-26.04.img.zst`, `.sha256`,
`UbuntuImage.json` to a GitHub release for the tag.

`gh` defaults to the upstream repo here — always pass the repo:

```sh
gh run list -R arafsk/MunnaOS-Desktop --workflow=base-image.yml --limit 3
gh run watch <run-id> -R arafsk/MunnaOS-Desktop --exit-status
gh release view m3 -R arafsk/MunnaOS-Desktop
gh release download m3 -R arafsk/MunnaOS-Desktop -p UbuntuImage.json -D /tmp/munnaos-m3
```

Note: `MUNNAOS_RELEASE_TAG` in the workflow env defaults to `m3` for non-tag
pushes; when cutting `m4`+ update that default (or rely on tag pushes).

## Cutting a milestone (`mN`)

1. All fast gates + covering `SLOW=1` gates green on `main`; tree clean;
   `STATE.md` updated.
2. Create the tag at the asset-building commit and push `main` + tag:
   `git tag mN && git push origin main && git push origin mN`.
   (If a workflow-trigger bug breaks the run, fix, move the *tag* only while no
   release/assets exist, and re-push.)
3. Watch the workflow. CI builds the base and publishes the release asset.
4. Download the CI-uploaded `UbuntuImage.json`, verify its URL points at the tag
   and its SHA matches the published `.zst`:
   ```sh
   curl -fsSL -o /tmp/asset.zst <url> && shasum -a 256 /tmp/asset.zst   # must equal manifest sha256
   ```
5. Commit that manifest to `main` as a follow-up commit (the tag's own tree
   predates the uploaded pin — that is expected; **do not move a published tag**
   because that would rebuild/overwrite the asset with a different hash).
6. Rebuild the app bundle (`host/launcher/build.sh`) so the dev copy matches,
   then verify:
   ```sh
   bash scripts/test/ubuntu-manifest.sh --release
   ```
   Release mode downloads the asset named by the pinned URL and checks its
   SHA256 against the manifest, that the repo/URL prefix is right, and that the
   app bundle ships the same file (bytes/asset-name checks run only in local
   mode). Rebuild the bundle first if it reports the bundle copy differs.
7. End-to-end smoke: `--install-ubuntu` with the pinned manifest downloads from
   GitHub, verifies, writes the disk, and the guest installer starts.

## Packaging / signing status (M3)

- Preview builds are **ad-hoc signed**; notarization deferred until an Apple
  Developer ID is available. On first launch macOS may block the app: right-click
  → Open, or System Settings → Privacy & Security → Open Anyway.
- `host/launcher/dist.sh` signs with a Developer ID, notarizes and staples a DMG
  under `work/out/dist/`; `--no-notarize` signs only. Env: `STEAMAC_SIGN_IDENTITY`,
  `NOTARY_PROFILE`, `SPARKLE_FEED_URL`, `SPARKLE_PUBLIC_KEY`. `appcast.sh`
  publishes to the update feed.
- M4 production work: signing/notarization, Sparkle feed + keys, DMG, CI for the
  app, licence audit, security review, upgrade paths. Check with the owner
  before anything requires Apple credentials or a public release.

## Hard rules

- Never force-push `main` or a release tag.
- Never delete/replace a published release asset; if the base changes, cut a new
  tag.
- Verify the asset hash before adopting a manifest.
- Tests that need the published asset: only `scripts/test/ubuntu-manifest.sh
  --release`; the default mode checks a local release run and legitimately fails
  with the CI pin until `release-image.sh` is re-run locally.
- `UbuntuImageManifest.validate` requires a valid URL, a 64-hex-char sha256 and
  positive bytes; `UbuntuImage.download` deletes a mismatching `.part` before
  touching the disk.
