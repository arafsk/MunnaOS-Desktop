# 08 — Testing

Automated (`swift test`): sparse-file creation and size checks, SHA-256, manifest decoding/validation, profile folder creation and reset (uses a temporary folder via `MunnaPaths.rootOverride`), downloader (progress, resume via HTTP Range, retry after a dropped connection, bad checksum, HTTP errors), gunzip errors, and the full installer pipeline with a mocked network. Runs on Linux (MunnaCore only) and macOS.

Python unit tests: `python3 base-image/test_make_manifest.py` (parts, manifest schema, checksums, SHA256SUMS, stale-part cleanup).

Scripted (`scripts/verify.sh`): shell syntax on every script, JSON/plist validity, Python manifest tests, `swift test`; on macOS also `plutil -lint`, `swift build`, and app bundle assembly with `codesign --verify` and entitlement check.

Manual (ask the owner for a screenshot or yes/no):
1. Fresh first run downloads and boots.
2. Install a package, restart: persists.
3. Reset: clean again.
4. Resize window: desktop resizes.
5. Copy/paste text both ways.
6. Shared folder visible in Linux.
7. Sound plays.
