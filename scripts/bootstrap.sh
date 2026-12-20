#!/usr/bin/env bash
# Checks that this Mac can build and run MunnaOS Desktop. Safe to run many times.
set -u
ok=1
say() { printf '%s\n' "$*"; }

[ "$(uname -s)" = "Darwin" ] || { say "FAIL: this must run on a Mac."; exit 1; }

if [ "$(uname -m)" != "arm64" ]; then
  say "FAIL: Apple Silicon (M1 or newer) is required."; ok=0
else say "OK: Apple Silicon"; fi

ver="$(sw_vers -productVersion)"; major="${ver%%.*}"
if [ "$major" -lt 13 ]; then say "FAIL: macOS 13 or newer needed (found $ver)."; ok=0
else say "OK: macOS $ver"; fi

if ! xcode-select -p >/dev/null 2>&1; then
  say "NEEDS HUMAN: Xcode Command Line Tools are missing. Starting installer; click Install in the popup, then run BUILD again."
  xcode-select --install >/dev/null 2>&1 || true
  ok=0
else say "OK: developer tools at $(xcode-select -p)"; fi

if command -v swift >/dev/null 2>&1; then say "OK: $(swift --version 2>&1 | head -n1)"
else say "FAIL: swift not found."; ok=0; fi

command -v git >/dev/null 2>&1 && say "OK: git" || { say "FAIL: git not found."; ok=0; }
command -v gh  >/dev/null 2>&1 && say "OK: GitHub CLI (gh)" || say "NOTE: GitHub CLI missing (needed in Phase 2). Install with: brew install gh"

# macOS df has no -g flag; -Pk is portable (1K blocks).
free_gb=$(df -Pk "$HOME" | awk 'NR==2{printf "%.0f", $4/1048576}')
[ "${free_gb:-0}" -ge 40 ] && say "OK: ${free_gb} GB free" || { say "WARN: only ${free_gb:-?} GB free; 40+ GB recommended."; }

[ "$ok" = 1 ] && say "READY" || { say "NOT READY"; exit 1; }
