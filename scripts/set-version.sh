#!/bin/sh

set -eu

usage() {
  echo "Usage: $0 <marketing-version> [build-number]" >&2
  echo "Example: $0 1.0.1 42" >&2
}

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  usage
  exit 64
fi

marketing_version=$1
build_number=${2:-}

case "$marketing_version" in
  ''|*[!0-9.]*|.*|*..*|*.)
    echo "Invalid marketing version: $marketing_version" >&2
    exit 64
    ;;
esac

component_count=$(printf '%s' "$marketing_version" | awk -F. '{ print NF }')
if [ "$component_count" -lt 2 ] || [ "$component_count" -gt 3 ]; then
  echo "Marketing version must contain two or three numeric components." >&2
  exit 64
fi

if [ -n "$build_number" ]; then
  case "$build_number" in
    ''|*[!0-9]*)
      echo "Build number must be a positive integer." >&2
      exit 64
      ;;
  esac

  if [ "$build_number" -lt 1 ]; then
    echo "Build number must be greater than zero." >&2
    exit 64
  fi
fi

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repository_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
cd "$repository_root"

xcrun agvtool new-marketing-version "$marketing_version"

if [ -n "$build_number" ]; then
  xcrun agvtool new-version -all "$build_number"
fi

echo "Version configured: $marketing_version${build_number:+ ($build_number)}"
