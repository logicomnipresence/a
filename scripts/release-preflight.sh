#!/bin/sh

set -eu

run_tests=0
run_archive=0
allow_dirty=${ALLOW_DIRTY:-0}

usage() {
  echo "Usage: $0 [--test] [--archive] [--allow-dirty]" >&2
}

for argument in "$@"; do
  case "$argument" in
    --test)
      run_tests=1
      ;;
    --archive)
      run_archive=1
      ;;
    --allow-dirty)
      allow_dirty=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage
      exit 64
      ;;
  esac
done

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repository_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
cd "$repository_root"

project=a.xcodeproj
scheme=a
shared_scheme="$project/xcshareddata/xcschemes/$scheme.xcscheme"
package_resolution="$project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
expected_bundle_id=a.logicomnipresence.com

if [ ! -f "$shared_scheme" ]; then
  echo "Missing shared scheme: $shared_scheme" >&2
  exit 1
fi

if [ ! -f "$package_resolution" ]; then
  echo "Missing Swift package resolution: $package_resolution" >&2
  exit 1
fi

if ! git ls-files --error-unmatch "$package_resolution" >/dev/null 2>&1; then
  echo "Package.resolved must be committed for reproducible releases." >&2
  exit 1
fi

if [ "$allow_dirty" != "1" ]; then
  if ! git diff --quiet || ! git diff --cached --quiet \
    || [ -n "$(git ls-files --others --exclude-standard)" ]; then
    echo "Release preflight requires a clean Git worktree." >&2
    exit 1
  fi
fi

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  export DEVELOPER_DIR
fi

settings_file=$(mktemp /tmp/a-release-settings.XXXXXX)
trap 'rm -f "$settings_file"' EXIT HUP INT TERM

xcodebuild \
  -project "$project" \
  -scheme "$scheme" \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -showBuildSettings >"$settings_file"

setting() {
  sed -n "s/^[[:space:]]*$1 = //p" "$settings_file" | head -1
}

marketing_version=$(setting MARKETING_VERSION)
build_number=$(setting CURRENT_PROJECT_VERSION)
bundle_id=$(setting PRODUCT_BUNDLE_IDENTIFIER)
versioning_system=$(setting VERSIONING_SYSTEM)

case "$marketing_version" in
  ''|*[!0-9.]*|.*|*..*|*.)
    echo "Invalid MARKETING_VERSION: $marketing_version" >&2
    exit 1
    ;;
esac

case "$build_number" in
  ''|*[!0-9]*)
    echo "CURRENT_PROJECT_VERSION must be an integer." >&2
    exit 1
    ;;
esac

if [ "$bundle_id" != "$expected_bundle_id" ]; then
  echo "Unexpected bundle identifier: $bundle_id" >&2
  exit 1
fi

if [ "$versioning_system" != "apple-generic" ]; then
  echo "VERSIONING_SYSTEM must be apple-generic." >&2
  exit 1
fi

if [ -n "${RELEASE_VERSION:-}" ] && [ "$marketing_version" != "$RELEASE_VERSION" ]; then
  echo "MARKETING_VERSION $marketing_version does not match RELEASE_VERSION $RELEASE_VERSION." >&2
  exit 1
fi

echo "Release metadata OK: $bundle_id $marketing_version ($build_number)"

if [ "$run_tests" = "1" ]; then
  if [ -n "${TEST_DESTINATION:-}" ]; then
    test_destination=$TEST_DESTINATION
  else
    simulator_id=$(xcrun simctl list devices booted \
      | awk -F '[()]' '/Booted/ { print $2; exit }')

    if [ -z "$simulator_id" ]; then
      simulator_id=$(xcrun simctl list devices available \
        | awk -F '[()]' '/iPhone/ { print $2; exit }')
    fi

    if [ -z "$simulator_id" ]; then
      echo "No available iPhone simulator found. Set TEST_DESTINATION explicitly." >&2
      exit 1
    fi

    test_destination="platform=iOS Simulator,id=$simulator_id"
  fi

  xcodebuild \
    -project "$project" \
    -scheme "$scheme" \
    -configuration Debug \
    -destination "$test_destination" \
    test
fi

if [ "$run_archive" = "1" ]; then
  archive_path=${ARCHIVE_PATH:-$repository_root/build/release-preflight/a.xcarchive}
  xcodebuild \
    -project "$project" \
    -scheme "$scheme" \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$archive_path" \
    archive \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO
  echo "Unsigned compile-validation archive: $archive_path"
fi

echo "Release preflight passed."
