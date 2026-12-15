#!/usr/bin/env bash
set -euo pipefail

# Automated unit tests for tools/ci_release_version.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VER_SCRIPT="${SCRIPT_DIR}/ci_release_version.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="$3"
  if [ "$expected" != "$actual" ]; then
    echo "FAIL: $msg (expected='$expected', actual='$actual')" >&2
    exit 1
  fi
}

run_case() {
  local cfg="$1"
  local event="$2"
  local force="$3"
  local merged="$4"
  local existing="$5"
  local out="$TMP_ROOT/out.txt"
  : > "$out"

  VERSION_FILE="$cfg" \
  GITHUB_EVENT_NAME="$event" \
  FORCE_BUILD="$force" \
  MERGED_UPSTREAM="$merged" \
  EXISTING_TAGS_OVERRIDE="$existing" \
  GITHUB_OUTPUT="$out" \
  bash "$VER_SCRIPT" || return $?

  cat "$out"
}

get_field() {
  printf '%s\n' "$1" | grep "^$2=" | cut -d= -f2
}

BETA_CFG="$TMP_ROOT/beta.xcconfig"
cat > "$BETA_CFG" <<'CFG'
MARKETING_VERSION = 3.0.0
CURRENT_PROJECT_VERSION = 208
VERSION_PRERELEASE = beta.9
CFG

STABLE_CFG="$TMP_ROOT/stable.xcconfig"
cat > "$STABLE_CFG" <<'CFG'
MARKETING_VERSION = 3.0.0
CURRENT_PROJECT_VERSION = 210
VERSION_PRERELEASE =
CFG

NO_PRE_CFG="$TMP_ROOT/nopre.xcconfig"
cat > "$NO_PRE_CFG" <<'CFG'
MARKETING_VERSION = 3.1.0
CURRENT_PROJECT_VERSION = 220
CFG

echo "Test 1: First beta.9 release on push creates v3.0.0-beta.9 with build 208..."
OUT=$(run_case "$BETA_CFG" "push" "false" "false" "v3.0.0-beta.5")
assert_eq "true" "$(get_field "$OUT" should_build)" "should_build"
assert_eq "v3.0.0-beta.9" "$(get_field "$OUT" tag)" "tag"
assert_eq "3.0.0-beta.9" "$(get_field "$OUT" build_name)" "build_name"
assert_eq "208" "$(get_field "$OUT" build_number)" "build_number"
echo "PASS: Test 1"

echo "Test 2: Schedule skips build when up to date and release tag already exists..."
OUT=$(run_case "$BETA_CFG" "schedule" "false" "false" "v3.0.0-beta.9")
assert_eq "false" "$(get_field "$OUT" should_build)" "schedule skips existing tag"
echo "PASS: Test 2"

echo "Test 3: Fork patch pushes increment -shield.N while keeping build_number at BASE_BUILD (no versionCode downgrade vs next beta)..."
OUT=$(run_case "$BETA_CFG" "push" "false" "false" $'v3.0.0-beta.9\nv3.0.0-beta.9-shield.1\nv3.0.0-beta.9-shield.2')
assert_eq "true" "$(get_field "$OUT" should_build)" "should_build on fork patch"
assert_eq "v3.0.0-beta.9-shield.3" "$(get_field "$OUT" tag)" "next -shield.N tag"
assert_eq "3.0.0-beta.9-shield.3" "$(get_field "$OUT" build_name)" "next -shield.N build_name"
assert_eq "208" "$(get_field "$OUT" build_number)" "build_number stays at BASE_BUILD (208 < 209 next beta)"
echo "PASS: Test 3"

echo "Test 4: Stable release with empty VERSION_PRERELEASE omits prerelease suffix..."
OUT=$(run_case "$STABLE_CFG" "schedule" "false" "true" "v3.0.0-beta.9")
assert_eq "true" "$(get_field "$OUT" should_build)" "merged stable builds"
assert_eq "v3.0.0" "$(get_field "$OUT" tag)" "stable tag"
assert_eq "3.0.0" "$(get_field "$OUT" build_name)" "stable build_name"
assert_eq "210" "$(get_field "$OUT" build_number)" "stable build_number"
echo "PASS: Test 4"

echo "Test 5: Stable release with omitted VERSION_PRERELEASE key succeeds cleanly..."
OUT=$(run_case "$NO_PRE_CFG" "workflow_dispatch" "true" "false" "v3.1.0")
assert_eq "true" "$(get_field "$OUT" should_build)" "force_build builds"
assert_eq "v3.1.0-shield.1" "$(get_field "$OUT" tag)" "stable shield patch tag"
assert_eq "220" "$(get_field "$OUT" build_number)" "build_number stays 220"
echo "PASS: Test 5"

echo "Test 6: Out-of-range CURRENT_PROJECT_VERSION (>= 1000) fails loudly..."
BAD_CFG="$TMP_ROOT/bad.xcconfig"
cat > "$BAD_CFG" <<'CFG'
MARKETING_VERSION = 3.0.0
CURRENT_PROJECT_VERSION = 1000
CFG
set +e
run_case "$BAD_CFG" "push" "false" "false" "" >/dev/null 2>&1
RC=$?
set -e
assert_eq "1" "$RC" "rejects build >= 1000"
echo "PASS: Test 6"

echo "Test 7: Malformed MARKETING_VERSION fails loudly..."
MALFORMED_CFG="$TMP_ROOT/malformed.xcconfig"
cat > "$MALFORMED_CFG" <<'CFG'
MARKETING_VERSION = not-a-version
CURRENT_PROJECT_VERSION = 208
CFG
set +e
run_case "$MALFORMED_CFG" "push" "false" "false" "" >/dev/null 2>&1
RC=$?
set -e
assert_eq "1" "$RC" "rejects malformed MARKETING_VERSION"
echo "PASS: Test 7"

echo "All ci_release_version.sh tests passed!"
