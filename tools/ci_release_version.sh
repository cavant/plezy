#!/usr/bin/env bash
set -euo pipefail

# Computes release decision, GitHub tag, Android versionName, and safe Android
# build number (versionCode base) for cavant/plezy from version.xcconfig.
#
# Invariants:
# 1. Strictly validates MARKETING_VERSION and numeric CURRENT_PROJECT_VERSION
#    (< 1000 so per-ABI versionCodes `abi * 1000 + build` never collide across
#    armeabi-v7a=1000s, arm64-v8a=2000s, x86_64=4000s).
# 2. Handles both pre-release (`VERSION_PRERELEASE = beta.9`) and stable
#    (`VERSION_PRERELEASE =` or omitted) configurations cleanly.
# 3. For `-shield.N` fork patch releases on an existing upstream base tag, keeps
#    `build_number = BASE_BUILD` (never `BASE_BUILD + N`), preventing
#    `INSTALL_FAILED_VERSION_DOWNGRADE` when the next upstream beta/release ships
#    with `CURRENT_PROJECT_VERSION = BASE_BUILD + 1`. Android's PackageInstaller
#    accepts `newVersionCode >= installedVersionCode` with matching Morphe key,
#    while `AndroidForkInstallerUpdater` tracks `versionName` (`-shield.N`).

VERSION_FILE="${VERSION_FILE:-version.xcconfig}"
EVENT_NAME="${GITHUB_EVENT_NAME:-schedule}"
FORCE_BUILD="${FORCE_BUILD:-false}"
MERGED_UPSTREAM="${MERGED_UPSTREAM:-false}"
TARGET_REPO="${TARGET_REPO:-${GITHUB_REPOSITORY:-}}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"

write_output() {
  echo "$1=$2" >> "$GITHUB_OUTPUT"
}

if [ ! -f "$VERSION_FILE" ]; then
  echo "::error title=Missing version file::${VERSION_FILE} not found."
  exit 1
fi

read_xcconfig_key() {
  local key="$1"
  local line=""
  line=$(grep -E "^${key}[[:space:]]*=" "$VERSION_FILE" | tail -n 1 || true)
  printf '%s' "$line" | awk -F'=' '{print $2}' | tr -d '[:space:]'
}

MKT_VER="$(read_xcconfig_key MARKETING_VERSION)"
PRE_VER="$(read_xcconfig_key VERSION_PRERELEASE)"
BASE_BUILD="$(read_xcconfig_key CURRENT_PROJECT_VERSION)"

if [ -z "$MKT_VER" ] || ! [[ "$MKT_VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "::error title=Invalid MARKETING_VERSION::Expected semantic major.minor.patch in ${VERSION_FILE}, got '${MKT_VER}'."
  exit 1
fi

if [ -z "$BASE_BUILD" ] || ! [[ "$BASE_BUILD" =~ ^[0-9]+$ ]]; then
  echo "::error title=Invalid CURRENT_PROJECT_VERSION::Expected positive integer in ${VERSION_FILE}, got '${BASE_BUILD}'."
  exit 1
fi

if [ "$BASE_BUILD" -le 0 ] || [ "$BASE_BUILD" -ge 1000 ]; then
  echo "::error title=Out-of-range CURRENT_PROJECT_VERSION::Expected 1..999 so ABI split versionCodes (abi*1000+build) never collide, got '${BASE_BUILD}'."
  exit 1
fi

if [ -n "$PRE_VER" ]; then
  BASE_VER="${MKT_VER}-${PRE_VER}"
else
  BASE_VER="$MKT_VER"
fi

release_exists() {
  local tag="$1"
  if [ -n "${EXISTING_TAGS_OVERRIDE+x}" ]; then
    printf '%s\n' "$EXISTING_TAGS_OVERRIDE" | grep -Fxq "$tag"
    return $?
  fi
  gh release view "$tag" --repo "$TARGET_REPO" &>/dev/null
}

list_existing_tags() {
  if [ -n "${EXISTING_TAGS_OVERRIDE+x}" ]; then
    printf '%s\n' "$EXISTING_TAGS_OVERRIDE"
    return 0
  fi
  gh release list --repo "$TARGET_REPO" --limit 50 --json tagName --jq '.[].tagName'
}

BASE_TAG_EXISTS="false"
if release_exists "v${BASE_VER}"; then
  BASE_TAG_EXISTS="true"
fi

SHOULD_BUILD="false"
if [ "$EVENT_NAME" = "workflow_dispatch" ] && [ "$FORCE_BUILD" = "true" ]; then
  SHOULD_BUILD="true"
elif [ "$EVENT_NAME" = "push" ]; then
  SHOULD_BUILD="true"
elif [ "$MERGED_UPSTREAM" = "true" ]; then
  SHOULD_BUILD="true"
elif [ "$BASE_TAG_EXISTS" = "false" ]; then
  SHOULD_BUILD="true"
fi

RELEASE_TAG="v${BASE_VER}"
BUILD_NAME="$BASE_VER"
BUILD_NUMBER="$BASE_BUILD"

if [ "$SHOULD_BUILD" = "true" ] && [ "$MERGED_UPSTREAM" != "true" ] && [ "$BASE_TAG_EXISTS" = "true" ]; then
  EXISTING_TAGS="$(list_existing_tags)"
  ESCAPED_BASE_VER="${BASE_VER//./\\.}"
  MAX_N=0
  while IFS= read -r t; do
    t="$(printf '%s' "$t" | tr -d '\r')"
    [ -z "$t" ] && continue
    if [[ "$t" =~ ^v${ESCAPED_BASE_VER}-shield\.([0-9]+)$ ]]; then
      n="${BASH_REMATCH[1]}"
      if [ "$n" -gt "$MAX_N" ]; then
        MAX_N="$n"
      fi
    fi
  done <<< "$EXISTING_TAGS"
  NEXT_N=$((MAX_N + 1))
  RELEASE_TAG="v${BASE_VER}-shield.${NEXT_N}"
  BUILD_NAME="${BASE_VER}-shield.${NEXT_N}"
  # Keep BUILD_NUMBER at BASE_BUILD so multiple -shield.N patches never outrun
  # the next upstream release's CURRENT_PROJECT_VERSION (BASE_BUILD + 1).
  BUILD_NUMBER="$BASE_BUILD"
fi

write_output "should_build" "$SHOULD_BUILD"
write_output "tag" "$RELEASE_TAG"
write_output "build_name" "$BUILD_NAME"
write_output "build_number" "$BUILD_NUMBER"
echo "Build decision: should_build=$SHOULD_BUILD, tag=$RELEASE_TAG, build_name=$BUILD_NAME, build_number=$BUILD_NUMBER"
