#!/usr/bin/env bash
# Boot the Ubuntu guest built by scripts/build-image.sh.
# Extra arguments go to steamac-vm (see `work/out/steamac-vm --help`).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
exec ./scripts/run-ubuntu.sh "$@"
