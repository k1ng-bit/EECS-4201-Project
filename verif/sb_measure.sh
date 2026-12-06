#!/usr/bin/env bash
# Backward-compatible entry point. See sb_measure.py --help for image and configuration options.
set -euo pipefail
exec python3 "$(dirname "$0")/sb_measure.py" "$@"
