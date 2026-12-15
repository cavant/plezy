#!/usr/bin/env python3
"""Ensure fork CI workflows stay aligned with upstream ci.yml JDK and action pins.

Prevents silent toolchain drift (such as mismatched Java versions or outdated
setup-java / setup-gradle / checkout action pins) between upstream
`.github/workflows/ci.yml` and fork workflows (`.github/workflows/build-and-sign.yml`,
`.github/workflows/fork-guardrails.yml`).
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github" / "workflows"

TRACKED_ACTIONS = (
    "actions/checkout",
    "actions/setup-java",
    "gradle/actions/setup-gradle",
    "actions/upload-artifact",
)

USES_RE = re.compile(r"^\s*(?:-\s*)?uses:\s*['\"]?([^'\"\s#]+)['\"]?")


def extract_action_pins(text: str) -> dict[str, set[str]]:
    pins: dict[str, set[str]] = {}
    for raw_line in text.splitlines():
        if raw_line.lstrip().startswith("#"):
            continue
        match = USES_RE.match(raw_line)
        if not match:
            continue
        ref = match.group(1)
        if "@" not in ref:
            continue
        action, sha = ref.rsplit("@", 1)
        if action in TRACKED_ACTIONS:
            pins.setdefault(action, set()).add(sha)
    return pins


def extract_linux_java_versions(text: str, job_name: str) -> list[str]:
    """Extract java-version list from the first setup-java step inside `job_name`."""
    lines = text.splitlines()
    in_job = False
    job_indent = 0
    for idx, line in enumerate(lines):
        if line.lstrip().startswith("#") or not line.strip():
            continue
        indent = len(line) - len(line.lstrip())
        if not in_job:
            if re.match(rf"^\s+{re.escape(job_name)}:\s*$", line):
                in_job = True
                job_indent = indent
            continue
        if indent <= job_indent:
            break
        if re.match(r"^\s*java-version:\s*\|\s*$", line):
            versions: list[str] = []
            block_indent = indent
            for sub in lines[idx + 1 :]:
                if not sub.strip():
                    continue
                sub_indent = len(sub) - len(sub.lstrip())
                if sub_indent <= block_indent:
                    break
                val = sub.strip().strip("'\"")
                if val and not val.startswith("#"):
                    versions.append(val)
            return versions
        inline = re.match(r"^\s*java-version:\s*['\"]?([0-9]+)['\"]?\s*(?:#.*)?$", line)
        if inline:
            return [inline.group(1)]
    return []


def check_parity(
    ci_text: str,
    fork_build_text: str,
    guardrails_text: str | None = None,
) -> list[str]:
    errors: list[str] = []

    upstream_java = extract_linux_java_versions(ci_text, "linux")
    fork_java = extract_linux_java_versions(fork_build_text, "check-and-build")
    if not upstream_java:
        errors.append("Could not parse linux job java-version from .github/workflows/ci.yml")
    elif fork_java != upstream_java:
        errors.append(
            f"JDK version drift: build-and-sign.yml has {fork_java}, upstream ci.yml linux job has {upstream_java}"
        )

    upstream_pins = extract_action_pins(ci_text)
    fork_pins = extract_action_pins(fork_build_text)
    for action in TRACKED_ACTIONS:
        expected = upstream_pins.get(action, set())
        actual = fork_pins.get(action, set())
        if not expected or not actual:
            continue
        if actual != expected:
            errors.append(
                f"Action pin drift for {action} in build-and-sign.yml: "
                f"expected {sorted(expected)}, got {sorted(actual)}"
            )

    if guardrails_text is not None:
        g_pins = extract_action_pins(guardrails_text)
        expected_checkout = upstream_pins.get("actions/checkout", set())
        actual_checkout = g_pins.get("actions/checkout", set())
        if expected_checkout and actual_checkout and actual_checkout != expected_checkout:
            errors.append(
                f"Action pin drift for actions/checkout in fork-guardrails.yml: "
                f"expected {sorted(expected_checkout)}, got {sorted(actual_checkout)}"
            )

    return errors


def main() -> int:
    ci_path = WORKFLOWS / "ci.yml"
    fork_build_path = WORKFLOWS / "build-and-sign.yml"
    guardrails_path = WORKFLOWS / "fork-guardrails.yml"

    if not ci_path.is_file() or not fork_build_path.is_file():
        print("Missing ci.yml or build-and-sign.yml", file=sys.stderr)
        return 1

    guardrails_text = guardrails_path.read_text(encoding="utf-8") if guardrails_path.is_file() else None
    errors = check_parity(
        ci_path.read_text(encoding="utf-8"),
        fork_build_path.read_text(encoding="utf-8"),
        guardrails_text,
    )
    if errors:
        print("Toolchain parity check failed:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print("Toolchain parity verified (Java versions and action SHA pins match upstream ci.yml).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
