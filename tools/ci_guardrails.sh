#!/usr/bin/env bash
set -euo pipefail

# Unified fast guard-rail suite for Plezy-Shield (run locally before push AND in CI).
# Verifies:
#   1. Upstream workflow action SHA-pin and trust-boundary security invariants.
#   2. Upstream Python test suites (scripts/checks & tools).
#   3. Plezy-Shield fork isolation rules, diff-surface allowlist, and secret/rule hygiene.
#   4. JDK & GitHub Actions SHA parity between upstream ci.yml and fork workflows.
#   5. Bash syntax checks for all CI scripts.
#   6. Full shell regression suites for ci_upstream_sync.sh and ci_release_version.sh.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

PYTHON_BIN="${PYTHON_BIN:-}"
if [ -z "$PYTHON_BIN" ]; then
  if command -v python3 >/dev/null 2>&1; then
    PYTHON_BIN="python3"
  else
    PYTHON_BIN="python"
  fi
fi

echo "== [1/6] Workflow action pins & security invariants =="
"$PYTHON_BIN" scripts/checks/check_workflow_action_pins.py
"$PYTHON_BIN" scripts/checks/check_workflow_security.py

echo "== [2/6] Fork isolation & upstream touchpoint contract =="
ISOLATION_ARGS=()
if [ "${REQUIRE_UPSTREAM_BASE_REF:-false}" = "true" ]; then
  ISOLATION_ARGS+=(--require-base-ref)
fi
"$PYTHON_BIN" tools/check_fork_isolation.py "${ISOLATION_ARGS[@]}"

echo "== [3/6] Upstream JDK & action toolchain parity =="
"$PYTHON_BIN" tools/check_toolchain_parity.py

echo "== [4/6] Python unit tests (scripts/checks + tools) =="
"$PYTHON_BIN" -m unittest discover -s scripts/checks -t scripts/checks -p 'test_*.py'
"$PYTHON_BIN" -m unittest discover -s tools -t tools -p 'test_*.py'

echo "== [5/6] Shell syntax validation =="
bash -n tools/ci_upstream_sync.sh tools/test_ci_upstream_sync.sh \
  tools/ci_release_version.sh tools/test_ci_release_version.sh \
  tools/ci_guardrails.sh

echo "== [6/6] CI shell regression suites =="
bash tools/test_ci_upstream_sync.sh
bash tools/test_ci_release_version.sh

echo "All Plezy-Shield CI guard rails passed!"
