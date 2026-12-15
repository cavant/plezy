#!/usr/bin/env bash
set -euo pipefail

# Automated regression test suite for tools/ci_upstream_sync.sh.
# Creates isolated local git repositories to verify:
#   1. Clean upstream merge commits and updates .upstream-base.
#   2. Upstream modification & addition under .github/workflows/ is stripped so
#      GITHUB_TOKEN can push without `workflows` permission errors.
#   3. Already-merged upstream tags return up_to_date with no commit.
#   4. Workflow-only merge conflicts under .github/workflows/ auto-resolve to HEAD.
#   5. Real source conflicts on schedule abort cleanly, write summary, exit 1.
#   6. Real source conflicts on push emit warning and exit 0 so fork build proceeds.
#   7. Missing upstream tag ref fails loudly instead of silently reporting up_to_date.
#   8. Upstream workflow JDK/Gradle change emits toolchain drift alert in summary.
#   9. Disabled repository Issues (`has_issues: false`) never calls `gh issue` and
#      records conflict cleanly in summary.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYNC_SCRIPT="${SCRIPT_DIR}/ci_upstream_sync.sh"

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

setup_repos() {
  local case_dir="$1"
  mkdir -p "$case_dir/upstream" "$case_dir/fork"

  git -C "$case_dir/upstream" init -b main -q
  git -C "$case_dir/upstream" config user.name "Upstream"
  git -C "$case_dir/upstream" config user.email "upstream@example.com"
  mkdir -p "$case_dir/upstream/.github/workflows" "$case_dir/upstream/src"
  cat > "$case_dir/upstream/.github/workflows/ci.yml" <<'YAML'
name: CI
jobs:
  linux:
    steps:
      - uses: actions/setup-java@de7274f081f381c8f8158605e0321c36c376e2e6
        with:
          java-version: "27"
YAML
  echo "name: Upstream Build" > "$case_dir/upstream/.github/workflows/build.yml"
  echo "base-code" > "$case_dir/upstream/src/app.kt"
  git -C "$case_dir/upstream" add .
  git -C "$case_dir/upstream" commit -q -m "base 3.0.0-beta.5"
  git -C "$case_dir/upstream" tag "3.0.0-beta.5"

  git clone -q "$case_dir/upstream" "$case_dir/fork"
  git -C "$case_dir/fork" config user.name "Fork"
  git -C "$case_dir/fork" config user.email "fork@example.com"
  echo "name: Fork Build" > "$case_dir/fork/.github/workflows/build-and-sign.yml"
  echo "3.0.0-beta.5" > "$case_dir/fork/.upstream-base"
  git -C "$case_dir/fork" add .
  git -C "$case_dir/fork" commit -q -m "fork customization"
}

run_sync() {
  local fork_dir="$1"
  local upstream_dir="$2"
  local tag="$3"
  local event_name="${4:-schedule}"
  local force_build="${5:-false}"
  local repo_name="${6:-}"
  local extra_path="${7:-}"
  local out_file="$fork_dir/.test_output"
  local sum_file="$fork_dir/.test_summary"
  : > "$out_file"
  : > "$sum_file"

  (
    cd "$fork_dir"
    if [ -n "$extra_path" ]; then
      export PATH="${extra_path}:${PATH}"
    fi
    UPSTREAM_REMOTE_URL="$upstream_dir" \
    UPSTREAM_TAG_OVERRIDE="$tag" \
    UPSTREAM_NOTES_FILE="$fork_dir/.test_notes.md" \
    GITHUB_EVENT_NAME="$event_name" \
    FORCE_BUILD="$force_build" \
    GITHUB_OUTPUT="$out_file" \
    GITHUB_STEP_SUMMARY="$sum_file" \
    GITHUB_REPOSITORY="$repo_name" \
    bash "$SYNC_SCRIPT"
  )
}

echo "Test 1 & 2: Upstream release modifying & adding .github/workflows/ merges cleanly with ZERO workflow diff..."
C1="$TMP_ROOT/case1"
setup_repos "$C1"
echo "name: Upstream Build v2" > "$C1/upstream/.github/workflows/build.yml"
echo "name: Upstream New Workflow" > "$C1/upstream/.github/workflows/new.yml"
echo "base-code-v2" > "$C1/upstream/src/app.kt"
git -C "$C1/upstream" add .
git -C "$C1/upstream" commit -q -m "release 3.0.0-beta.6"
git -C "$C1/upstream" tag "3.0.0-beta.6"

run_sync "$C1/fork" "$C1/upstream" "3.0.0-beta.6"
assert_eq "true" "$(grep '^merged=' "$C1/fork/.test_output" | cut -d= -f2)" "merged output"
assert_eq "merged" "$(grep '^sync_status=' "$C1/fork/.test_output" | cut -d= -f2)" "sync_status output"
assert_eq "3.0.0-beta.6" "$(cat "$C1/fork/.upstream-base")" ".upstream-base updated"
assert_eq "base-code-v2" "$(cat "$C1/fork/src/app.kt")" "upstream src merged"
assert_eq "" "$(git -C "$C1/fork" diff --name-only HEAD~1 HEAD -- .github/workflows)" "zero .github/workflows diff in merge commit"
assert_eq "name: Upstream Build" "$(cat "$C1/fork/.github/workflows/build.yml")" "fork workflow preserved"
if [ -e "$C1/fork/.github/workflows/new.yml" ]; then
  echo "FAIL: upstream-added workflow file should not exist in fork" >&2
  exit 1
fi
echo "PASS: Test 1 & 2"

echo "Test 3: Already-synced upstream tag returns up_to_date..."
HEAD_BEFORE="$(git -C "$C1/fork" rev-parse HEAD)"
run_sync "$C1/fork" "$C1/upstream" "3.0.0-beta.6"
assert_eq "false" "$(grep '^merged=' "$C1/fork/.test_output" | cut -d= -f2)" "merged=false on up_to_date"
assert_eq "up_to_date" "$(grep '^sync_status=' "$C1/fork/.test_output" | cut -d= -f2)" "sync_status=up_to_date"
assert_eq "$HEAD_BEFORE" "$(git -C "$C1/fork" rev-parse HEAD)" "HEAD unchanged"
echo "PASS: Test 3"

echo "Test 4: Workflow-only merge conflict auto-resolves to HEAD..."
C2="$TMP_ROOT/case2"
setup_repos "$C2"
echo "name: Fork Edited Build" > "$C2/fork/.github/workflows/build.yml"
git -C "$C2/fork" add .github/workflows/build.yml
git -C "$C2/fork" commit -q -m "fork edits build.yml"
echo "name: Upstream Conflicting Build" > "$C2/upstream/.github/workflows/build.yml"
echo "new-upstream-feature" > "$C2/upstream/src/feature.kt"
git -C "$C2/upstream" add .
git -C "$C2/upstream" commit -q -m "release 3.0.0-beta.7"
git -C "$C2/upstream" tag "3.0.0-beta.7"

run_sync "$C2/fork" "$C2/upstream" "3.0.0-beta.7"
assert_eq "true" "$(grep '^merged=' "$C2/fork/.test_output" | cut -d= -f2)" "workflow-only conflict merged"
assert_eq "merged" "$(grep '^sync_status=' "$C2/fork/.test_output" | cut -d= -f2)" "sync_status=merged"
assert_eq "name: Fork Edited Build" "$(cat "$C2/fork/.github/workflows/build.yml")" "fork build.yml preserved"
assert_eq "new-upstream-feature" "$(cat "$C2/fork/src/feature.kt")" "upstream feature merged"
assert_eq "" "$(git -C "$C2/fork" diff --name-only HEAD~1 HEAD -- .github/workflows)" "zero workflow diff on auto-resolved conflict"
echo "PASS: Test 4"

echo "Test 5: Real source conflict on schedule aborts cleanly, writes summary, exits 1..."
C3="$TMP_ROOT/case3"
setup_repos "$C3"
echo "fork-line" > "$C3/fork/src/app.kt"
git -C "$C3/fork" add src/app.kt
git -C "$C3/fork" commit -q -m "fork edits app.kt"
echo "upstream-line" > "$C3/upstream/src/app.kt"
git -C "$C3/upstream" add src/app.kt
git -C "$C3/upstream" commit -q -m "release 3.0.0-beta.8"
git -C "$C3/upstream" tag "3.0.0-beta.8"

set +e
run_sync "$C3/fork" "$C3/upstream" "3.0.0-beta.8" "schedule" "false"
RC=$?
set -e
assert_eq "1" "$RC" "schedule exits 1 on real conflict"
assert_eq "false" "$(grep '^merged=' "$C3/fork/.test_output" | cut -d= -f2)" "merged=false on conflict"
assert_eq "conflict" "$(grep '^sync_status=' "$C3/fork/.test_output" | cut -d= -f2)" "sync_status=conflict"
assert_eq "" "$(git -C "$C3/fork" status --porcelain --untracked-files=no)" "working tree clean after abort"
grep -q "src/app.kt" "$C3/fork/.test_summary" || { echo "FAIL: summary missing conflict file" >&2; exit 1; }
echo "PASS: Test 5"

echo "Test 6: Real source conflict on push emits warning and exits 0 so fork build proceeds..."
run_sync "$C3/fork" "$C3/upstream" "3.0.0-beta.8" "push" "false"
assert_eq "false" "$(grep '^merged=' "$C3/fork/.test_output" | cut -d= -f2)" "merged=false on push conflict"
assert_eq "conflict" "$(grep '^sync_status=' "$C3/fork/.test_output" | cut -d= -f2)" "sync_status=conflict on push"
echo "PASS: Test 6"

echo "Test 7: Missing upstream tag ref fails loudly instead of silently reporting up_to_date..."
set +e
run_sync "$C1/fork" "$C1/upstream" "3.0.0-beta.99" "schedule" "false"
RC=$?
set -e
assert_eq "1" "$RC" "missing upstream tag exits 1"
echo "PASS: Test 7"

echo "Test 8: Upstream workflow JDK/Gradle change emits toolchain drift alert in summary..."
C4="$TMP_ROOT/case4"
setup_repos "$C4"
cat > "$C4/upstream/.github/workflows/ci.yml" <<'YAML'
name: CI
jobs:
  linux:
    steps:
      - uses: actions/setup-java@de7274f081f381c8f8158605e0321c36c376e2e6
        with:
          java-version: "28"
YAML
echo "feature-beta9" > "$C4/upstream/src/app.kt"
git -C "$C4/upstream" add .
git -C "$C4/upstream" commit -q -m "release 3.0.0-beta.9 with jdk 28"
git -C "$C4/upstream" tag "3.0.0-beta.9"

run_sync "$C4/fork" "$C4/upstream" "3.0.0-beta.9"
assert_eq "true" "$(grep '^merged=' "$C4/fork/.test_output" | cut -d= -f2)" "merged with toolchain drift"
assert_eq "" "$(git -C "$C4/fork" diff --name-only HEAD~1 HEAD -- .github/workflows)" "still zero workflow diff"
grep -q "Toolchain drift detected" "$C4/fork/.test_summary" || { echo "FAIL: missing toolchain drift warning in summary" >&2; exit 1; }
grep -q 'java-version: "28"' "$C4/fork/.test_summary" || { echo "FAIL: summary missing jdk 28 diff line" >&2; exit 1; }
echo "PASS: Test 8"

echo "Test 9: Conflict with repository Issues disabled skips gh issue cleanly without crashing..."
MOCK_BIN="$TMP_ROOT/mock-bin"
mkdir -p "$MOCK_BIN"
cat > "$MOCK_BIN/gh" <<'SH'
#!/usr/bin/env bash
if [ "$1" = "api" ]; then
  echo "false"
  exit 0
fi
if [ "$1" = "issue" ] || [ "$1" = "label" ]; then
  echo "UNEXPECTED gh $1 CALL WHEN ISSUES DISABLED" >&2
  exit 99
fi
exit 0
SH
chmod +x "$MOCK_BIN/gh"

run_sync "$C3/fork" "$C3/upstream" "3.0.0-beta.8" "push" "false" "cavant/plezy" "$MOCK_BIN"
assert_eq "conflict" "$(grep '^sync_status=' "$C3/fork/.test_output" | cut -d= -f2)" "conflict reported with disabled issues"
grep -q "src/app.kt" "$C3/fork/.test_summary" || { echo "FAIL: summary missing conflict file with disabled issues" >&2; exit 1; }
echo "PASS: Test 9"

echo "All ci_upstream_sync.sh tests passed!"
