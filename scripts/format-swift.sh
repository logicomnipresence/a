#!/bin/bash
set -euo pipefail

if (( $# > 1 )); then
  echo "Usage: $0 [folder]" >&2
  exit 2
fi

# Default to the repository root; explicit paths are relative to the caller.
cd -- "${1:-$(dirname -- "$0")/..}"
exec xcrun swift-format format --in-place --recursive .
