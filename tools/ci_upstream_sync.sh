#!/usr/bin/env bash
set -euo pipefail

# Conflict-safe upstream release sync for cavant/plezy (Plezy 3.x).
#
# Safeguards:
# 1. Uses authenticated `gh api` with retries + JSON validation (never silently
#    swallows rate-limit/network failures into false up_to_date skips).
# 2. Fails loudly if a discovered upstream 3.x release tag cannot be fetched.
# 3. Preserves fork `.github/workflows/` during automated sync so `GITHUB_TOKEN`
#    is never rejected by GitHub's `workflows` push restriction and upstream
#    workflow edits never trigger false merge conflicts.
# 4. Detects JDK/Gradle/action toolchain drift inside skipped upstream workflows
#    and surfaces a warning + Job Summary alert.
# 5. Checks `has_issues` before calling `gh issue`, so forks with Issues disabled
#    never crash; always writes a clear `$GITHUB_STEP_SUMMARY` and annotations.
# 6. Fails cleanly on real source conflicts during scheduled syncs (so GitHub
#    notifies the owner), while allowing push/force_build runs to ship `main`.

UPSTREAM_REPO="${UPSTREAM_REPO:-edde746/plezy}"
UPSTREAM_REMOTE_URL="${UPSTREAM_REMOTE_URL:-https://github.com/${UPSTREAM_REPO}.git}"
UPSTREAM_NOTES_FILE="${UPSTREAM_NOTES_FILE:-/tmp/upstream_notes.md}"
ALLOW_WORKFLOW_SYNC="${ALLOW_WORKFLOW_SYNC:-false}"
FAIL_ON_CONFLICT="${FAIL_ON_CONFLICT:-auto}"
EVENT_NAME="${GITHUB_EVENT_NAME:-schedule}"
FORCE_BUILD="${FORCE_BUILD:-false}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"
GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
GH_API_MAX_ATTEMPTS="${GH_API_MAX_ATTEMPTS:-3}"
GH_API_RETRY_DELAY_SECS="${GH_API_RETRY_DELAY_SECS:-3}"

write_output() {
  echo "$1=$2" >> "$GITHUB_OUTPUT"
}

append_summary() {
  printf '%s\n' "$@" >> "$GITHUB_STEP_SUMMARY"
}

fetch_upstream_releases_json() {
  local attempt=1
  local response=""
  while [ "$attempt" -le "$GH_API_MAX_ATTEMPTS" ]; do
    if response=$(gh api "repos/${UPSTREAM_REPO}/releases?per_page=20" 2>/dev/null); then
      if printf '%s' "$response" | jq -e 'type == "array"' >/dev/null 2>&1; then
        printf '%s' "$response"
        return 0
      fi
    fi
    if [ "$attempt" -lt "$GH_API_MAX_ATTEMPTS" ]; then
      echo "Upstream release query attempt ${attempt}/${GH_API_MAX_ATTEMPTS} failed; retrying in ${GH_API_RETRY_DELAY_SECS}s..." >&2
      sleep "$GH_API_RETRY_DELAY_SECS"
    fi
    attempt=$((attempt + 1))
  done
  return 1
}

# 1. Resolve latest upstream 3.x release/beta (or use pre-supplied UPSTREAM_TAG in tests).
if [ -n "${UPSTREAM_TAG_OVERRIDE:-}" ]; then
  UPSTREAM_TAG="$UPSTREAM_TAG_OVERRIDE"
  UPSTREAM_BODY="${UPSTREAM_BODY_OVERRIDE:-}"
else
  if ! RELEASES_JSON=$(fetch_upstream_releases_json); then
    echo "::error title=Upstream release lookup failed::Failed to query GitHub Releases for ${UPSTREAM_REPO} via authenticated gh api after ${GH_API_MAX_ATTEMPTS} attempts."
    exit 1
  fi
  UPSTREAM_TAG=$(printf '%s' "$RELEASES_JSON" | jq -r '[.[] | select(.draft == false) | select(.tag_name | test("^v?3\\."))][0].tag_name // empty')
  UPSTREAM_BODY=$(printf '%s' "$RELEASES_JSON" | jq -r '[.[] | select(.draft == false) | select(.tag_name | test("^v?3\\."))][0].body // empty')
fi

write_output "tag" "$UPSTREAM_TAG"
printf '%s\n' "$UPSTREAM_BODY" > "$UPSTREAM_NOTES_FILE"
echo "Latest upstream 3.x release/beta tag: ${UPSTREAM_TAG:-<none>}"

# 2. Fetch upstream refs into isolated namespace (never pollutes local fork tags).
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
if git remote get-url upstream >/dev/null 2>&1; then
  git remote set-url upstream "$UPSTREAM_REMOTE_URL"
else
  git remote add upstream "$UPSTREAM_REMOTE_URL"
fi
git config remote.upstream.tagOpt --no-tags
git fetch upstream main --no-tags "+refs/tags/*:refs/upstream-tags/*" --prune

MERGED_UPSTREAM="false"
SYNC_STATUS="up_to_date"
CONFLICT_FILES=""
SKIPPED_WORKFLOW_FILES=""
TOOLCHAIN_DRIFT_LINES=""

if [ -n "$UPSTREAM_TAG" ]; then
  if ! git rev-parse --verify "refs/upstream-tags/${UPSTREAM_TAG}^{commit}" >/dev/null 2>&1; then
    echo "::error title=Upstream tag missing::Release tag ${UPSTREAM_TAG} was returned by GitHub Releases but refs/upstream-tags/${UPSTREAM_TAG} could not be fetched from ${UPSTREAM_REMOTE_URL}."
    exit 1
  fi

  UPSTREAM_SHA=$(git rev-parse "refs/upstream-tags/${UPSTREAM_TAG}^{commit}")
  if git merge-base --is-ancestor "$UPSTREAM_SHA" HEAD; then
    echo "Upstream tag $UPSTREAM_TAG is already an ancestor of HEAD."
  else
    echo "Attempting conflict-safe merge of upstream tag $UPSTREAM_TAG..."
    set +e
    git merge --no-commit --no-ff "refs/upstream-tags/${UPSTREAM_TAG}"
    MERGE_EXIT=$?
    set -e

    INITIAL_CONFLICTS=$(git diff --name-only --diff-filter=U || true)

    # Preserve fork `.github/workflows/` unless explicitly opted into PAT workflow sync.
    # GITHUB_TOKEN cannot push commits modifying `.github/workflows/*` (no workflows scope).
    if [ "$ALLOW_WORKFLOW_SYNC" != "true" ]; then
      WORKFLOW_DIFF=$(git status --porcelain -- .github/workflows | awk '{print $NF}' || true)
      if [ -n "$WORKFLOW_DIFF" ]; then
        SKIPPED_WORKFLOW_FILES="$WORKFLOW_DIFF"
        TOOLCHAIN_DRIFT_LINES=$(
          git diff -U0 HEAD "refs/upstream-tags/${UPSTREAM_TAG}" -- .github/workflows/ci.yml .github/workflows/build.yml 2>/dev/null \
            | grep -E '^[+-].*(java-version|setup-java@|setup-gradle@|actions/checkout@|upload-artifact@)' \
            | grep -vE '^(\+\+\+|---)' \
            | head -n 20 || true
        )
        echo "Preserving fork .github/workflows/ (skipping upstream workflow changes so GITHUB_TOKEN can push):"
        printf '%s\n' "$SKIPPED_WORKFLOW_FILES" | sed 's/^/  - /'
        git rm -rf --ignore-unmatch --quiet -- .github/workflows || true
        if git rev-parse --verify "HEAD:.github/workflows" >/dev/null 2>&1; then
          git checkout HEAD -- .github/workflows
        fi
        # Remove any untracked leftover files under .github/workflows/
        git clean -fd --quiet -- .github/workflows || true
      fi
    fi

    REMAINING_CONFLICTS=$(git diff --name-only --diff-filter=U || true)

    # Distinguish a workflow-only conflict (now cleanly resolved) from real conflicts or fatal git errors.
    if [ -n "$REMAINING_CONFLICTS" ] || { [ "$MERGE_EXIT" -ne 0 ] && [ -z "$INITIAL_CONFLICTS" ]; }; then
      CONFLICT_FILES="$REMAINING_CONFLICTS"
      CONFLICT_LIST=$(printf '%s\n' "$CONFLICT_FILES" | sed '/^$/d' | sed 's/^/- `/' | sed 's/$/`/')
      CONFLICT_INLINE=$(printf '%s' "$CONFLICT_FILES" | tr '\n' ' ' | sed 's/[[:space:]]*$//')
      git merge --abort || true
      SYNC_STATUS="conflict"
      echo "Merge conflict detected; aborted cleanly without modifying main."

      RUN_URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-local}/actions/runs/${GITHUB_RUN_ID:-0}"
      append_summary \
        "### Upstream Sync Conflict: \`${UPSTREAM_TAG}\`" \
        "" \
        "Automated merge from \`${UPSTREAM_REPO}\` tag \`${UPSTREAM_TAG}\` encountered conflicts and was safely aborted without modifying \`main\`." \
        "" \
        "#### Conflicting Files" \
        "${CONFLICT_LIST:-"- *(merge failed before conflict list was populated; inspect workflow logs)*"}" \
        "" \
        "#### Resolve Locally" \
        '```bash' \
        "git fetch upstream main --no-tags \"+refs/tags/*:refs/upstream-tags/*\"" \
        "git merge --no-ff refs/upstream-tags/${UPSTREAM_TAG}" \
        "# Resolve conflicts, update .upstream-base to ${UPSTREAM_TAG#v}, run bash tools/ci_guardrails.sh, verify Gradle tests, and push to main." \
        '```' \
        ""

      # Only attempt GitHub Issue reporting if the repository has Issues enabled.
      if [ -n "${GITHUB_REPOSITORY:-}" ] && command -v gh >/dev/null 2>&1; then
        HAS_ISSUES=$(gh api "repos/${GITHUB_REPOSITORY}" --jq '.has_issues' 2>/dev/null || echo "false")
        if [ "$HAS_ISSUES" = "true" ]; then
          gh label create "upstream-sync" --color "D93F0B" --description "Automated upstream sync alert or conflict" --force || true
          ISSUE_TITLE="Upstream sync conflict: $UPSTREAM_TAG"
          ISSUE_BODY=$(printf '%s\n' \
            "Automated merge from \`${UPSTREAM_REPO}\` tag \`$UPSTREAM_TAG\` encountered conflicts and was safely aborted without modifying \`main\`." \
            "" \
            "### Conflicting Files" \
            "${CONFLICT_LIST:-"- *(see workflow logs)*"}" \
            "" \
            "- Workflow run: ${RUN_URL}")
          EXISTING_ISSUE=$(gh issue list --label upstream-sync --state open --json number,title --jq ".[] | select(.title == \"$ISSUE_TITLE\") | .number" 2>/dev/null | head -n 1 || true)
          if [ -n "$EXISTING_ISSUE" ]; then
            gh issue edit "$EXISTING_ISSUE" --body "$ISSUE_BODY" || true
            gh issue comment "$EXISTING_ISSUE" --body "Conflict persisted on scheduled retry (${RUN_URL})." || true
          else
            gh issue create --label "upstream-sync" --title "$ISSUE_TITLE" --body "$ISSUE_BODY" || true
          fi
        else
          echo "Repository ${GITHUB_REPOSITORY} has Issues disabled; skipped issue creation and recorded details in Job Summary."
        fi
      fi
    else
      if [ "$ALLOW_WORKFLOW_SYNC" != "true" ]; then
        STAGED_WORKFLOWS=$(git diff --cached --name-only HEAD -- .github/workflows || true)
        if [ -n "$STAGED_WORKFLOWS" ]; then
          echo "::error title=Workflow push guard triggered::Refusing to commit .github/workflows changes (${STAGED_WORKFLOWS}) with GITHUB_TOKEN."
          git merge --abort || true
          exit 1
        fi
      fi

      printf '%s\n' "${UPSTREAM_TAG#v}" > .upstream-base
      git add .upstream-base
      git commit --no-edit -m "Auto-sync upstream release $UPSTREAM_TAG"
      MERGED_UPSTREAM="true"
      SYNC_STATUS="merged"
      echo "Clean merge committed locally; will push to main after Gradle tests and release APK build pass."

      if [ -n "$SKIPPED_WORKFLOW_FILES" ]; then
        SKIPPED_LIST=$(printf '%s\n' "$SKIPPED_WORKFLOW_FILES" | sed '/^$/d' | sed 's/^/- `/' | sed 's/$/`/')
        echo "::notice title=Skipped upstream workflow edits::Preserved fork .github/workflows/ so GITHUB_TOKEN can push. Review upstream changes if Java/Gradle setup changed."
        append_summary \
          "### Upstream Sync Merged: \`${UPSTREAM_TAG}\`" \
          "" \
          "> [!NOTE]" \
          "> Preserved fork \`.github/workflows/\` so \`GITHUB_TOKEN\` can push \`main\`. Review these upstream workflow files if build tooling changed:" \
          "${SKIPPED_LIST}" \
          ""
        if [ -n "$TOOLCHAIN_DRIFT_LINES" ]; then
          echo "::warning title=Upstream workflow toolchain drift detected::Upstream ${UPSTREAM_TAG} modified Java/Gradle/action pins in .github/workflows/; review and sync build-and-sign.yml locally."
          append_summary \
            "> [!WARNING]" \
            "> **Toolchain drift detected in skipped upstream workflows:** review and sync \`.github/workflows/build-and-sign.yml\` locally:" \
            '```diff' \
            "${TOOLCHAIN_DRIFT_LINES}" \
            '```' \
            ""
        fi
      fi
    fi
  fi
fi

write_output "merged" "$MERGED_UPSTREAM"
write_output "sync_status" "$SYNC_STATUS"

if [ "$SYNC_STATUS" = "conflict" ]; then
  SHOULD_FAIL="false"
  case "$FAIL_ON_CONFLICT" in
    true) SHOULD_FAIL="true" ;;
    false) SHOULD_FAIL="false" ;;
    auto)
      if [ "$EVENT_NAME" = "schedule" ] || { [ "$EVENT_NAME" = "workflow_dispatch" ] && [ "$FORCE_BUILD" != "true" ]; }; then
        SHOULD_FAIL="true"
      fi
      ;;
  esac

  if [ "$SHOULD_FAIL" = "true" ]; then
    echo "::error title=Upstream sync conflict (${UPSTREAM_TAG})::Aborted merge cleanly due to conflicts in: ${CONFLICT_INLINE:-unknown files}. See Job Summary for resolution commands."
    exit 1
  else
    echo "::warning title=Upstream sync conflict skipped for ${EVENT_NAME} build::Aborted merge of ${UPSTREAM_TAG} (${CONFLICT_INLINE:-unknown files}); continuing build of current main."
  fi
fi
