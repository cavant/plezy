#!/usr/bin/env python3
"""Enforce Plezy-Shield upstream isolation rules and repository hygiene invariants.

Checks two layers:
1. Static invariants (always run, no upstream remote needed):
   - AndroidPlatform.kt stays completely upstream (no `open class`, zero Shield references).
   - PlezyApplication.kt wires ShieldAndroidPlatform.
   - ShieldAndroidPlatform.kt exists, delegates via `PlezyPlatform by delegate`,
     explicitly overrides `installation`, and forwards `@Composable` methods.
   - AndroidHomeAssistantSync.kt maintains (state, mediaKey) deduplication.
   - No keystores, signing properties, local secrets, or APK binaries are tracked.
   - AGENTS.md and .agents/rules/*.md stay under the 24,000-byte Antigravity cap.
   - .upstream-base contains a valid semantic version string.
2. Upstream diff-surface invariants (run when refs/upstream-tags/<base> or
   --base-ref is available; use --require-base-ref to fail if unavailable):
   - Core upstream player/surface/platform files (including AndroidPlatform.kt)
     have ZERO diff vs upstream base.
   - Minimal delegation wiring files (PlezyApplication.kt, ProductApp.kt,
     PlezyActivity.kt) stay within strict line-diff caps.
   - Modified upstream files stay within the documented minimal hook allowlist.
"""

from __future__ import annotations

import argparse
import fnmatch
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

ANDROID_PLATFORM_PATH = "android/app/src/main/kotlin/com/edde746/plezy/AndroidPlatform.kt"
PLEZY_APPLICATION_PATH = "android/app/src/main/kotlin/com/edde746/plezy/PlezyApplication.kt"
PRODUCT_APP_PATH = "android/app/src/main/kotlin/com/edde746/plezy/ProductApp.kt"
PLEZY_ACTIVITY_PATH = "android/app/src/main/kotlin/com/edde746/plezy/PlezyActivity.kt"
PLEZY_PLATFORM_INTERFACE_PATH = "ui-compose/src/commonMain/kotlin/com/edde746/plezy/ui/app/PlezyPlatform.kt"
SHIELD_PLATFORM_PATH = "android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldAndroidPlatform.kt"
HA_SYNC_PATH = "android/app/src/main/kotlin/com/edde746/plezy/shield/AndroidHomeAssistantSync.kt"

MAX_RULE_BYTES = 24_000
MAX_PLEZY_APPLICATION_CHANGED_LINES = 6
MAX_PRODUCT_APP_CHANGED_LINES = 6
MAX_PLEZY_ACTIVITY_CHANGED_LINES = 4

FORBIDDEN_UPSTREAM_CORE_GLOBS = (
    ANDROID_PLATFORM_PATH,
    "android/app/src/main/kotlin/com/edde746/plezy/PlezyMpvEngine.kt",
    "android/app/src/main/kotlin/com/edde746/plezy/output/AndroidPlaybackOutput.kt",
    "**/MpvPlayerEngine.kt",
    "**/DemuxerBudget.kt",
    "**/OsdPlanePolicy.kt",
    "**/MpvVideoView.kt",
    "**/DecoderHoldGate.kt",
    "**/DisplayHdr.kt",
)

FORBIDDEN_TRACKED_GLOBS = (
    "*.keystore",
    "*.p12",
    "*.jks",
    "*.apk",
    "android/app/key.properties",
    "local_config.json",
    ".local_artifacts/*",
    "hs_err_pid*.log",
    "replay_pid*.log",
)

FORK_OWNED_GLOBS = (
    ".agents/*",
    ".agents/**",
    ".github/workflows/*",
    ".upstream-base",
    "AGENTS.md",
    "docs/agents/*",
    "docs/agents/**",
    "android/app/src/main/kotlin/com/edde746/plezy/shield/*",
    "android/app/src/main/kotlin/com/edde746/plezy/shield/**",
    "android/app/src/test/kotlin/com/edde746/plezy/shield/*",
    "android/app/src/test/kotlin/com/edde746/plezy/shield/**",
    "shared/src/commonMain/kotlin/com/edde746/plezy/playback/report/HomeAssistantSyncBridge.kt",
    "tools/ci_*.sh",
    "tools/test_ci_*.sh",
    "tools/check_fork_isolation.py",
    "tools/test_check_fork_isolation.py",
    "tools/check_toolchain_parity.py",
    "tools/test_check_toolchain_parity.py",
    "tools/verify_shield_tv.py",
)

ALLOWED_UPSTREAM_HOOK_FILES = frozenset(
    {
        ".gitignore",
        "settings.gradle.kts",
        "android/app/src/main/AndroidManifest.xml",
        PLEZY_APPLICATION_PATH,
        PRODUCT_APP_PATH,
        PLEZY_ACTIVITY_PATH,
        "apple/Plezy/Shared/Settings/ThemeScreens.swift",
        "shared/src/commonMain/kotlin/com/edde746/plezy/playback/report/PlaybackProgressTracker.kt",
        "shared/src/commonMain/kotlin/com/edde746/plezy/presentation/settings/SettingsText.kt",
        "shared/src/commonMain/kotlin/com/edde746/plezy/presentation/settings/ThemePickerPage.kt",
        "shared/src/commonMain/kotlin/com/edde746/plezy/presentation/theme/AppTheme.kt",
        "shared/src/commonMain/kotlin/com/edde746/plezy/presentation/theme/Palette.kt",
        "shared/src/commonMain/kotlin/com/edde746/plezy/settings/SettingEnums.kt",
        "shared/src/commonMain/kotlin/com/edde746/plezy/updates/Updater.kt",
        "ui-compose/src/commonMain/kotlin/com/edde746/plezy/ui/app/PlezyPlatform.kt",
        "ui-compose/src/commonMain/kotlin/com/edde746/plezy/ui/settings/SettingsScreen.kt",
        "ui-compose/src/commonMain/kotlin/com/edde746/plezy/ui/updates/UpdatePrompt.kt",
    }
)

FORBIDDEN_ANDROID_PLATFORM_TOKENS = (
    "internal open class AndroidPlatform",
    "com.edde746.plezy.shield",
    "ShieldCustomPrefs",
    "ShieldMemoryOptimizer",
    "ShieldCustomSettingsSection",
    "AndroidHomeAssistantSync",
    "AndroidForkInstallerUpdater",
    "HomeAssistantSyncBridge",
)


def _matches_any(path: str, globs: tuple[str, ...]) -> bool:
    normalized = path.replace("\\", "/")
    basename = normalized.rsplit("/", 1)[-1]
    for pattern in globs:
        if fnmatch.fnmatch(normalized, pattern):
            return True
        if pattern.startswith("**/") and fnmatch.fnmatch(normalized, pattern[3:]):
            return True
        if "/" not in pattern and fnmatch.fnmatch(basename, pattern):
            return True
    return False


def _git(root: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(root), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )


def check_static_invariants(root: Path = ROOT) -> list[str]:
    errors: list[str] = []

    upstream_base_file = root / ".upstream-base"
    if not upstream_base_file.is_file():
        errors.append(".upstream-base is missing")
    else:
        base_ver = upstream_base_file.read_text(encoding="utf-8").strip()
        if not re.fullmatch(r"\d+\.\d+\.\d+(?:-[A-Za-z0-9.]+)?", base_ver):
            errors.append(f".upstream-base has invalid version format: {base_ver!r}")

    android_platform = root / ANDROID_PLATFORM_PATH
    if not android_platform.is_file():
        errors.append(f"Missing {ANDROID_PLATFORM_PATH}")
    else:
        text = android_platform.read_text(encoding="utf-8")
        for token in FORBIDDEN_ANDROID_PLATFORM_TOKENS:
            if token in text:
                errors.append(
                    f"{ANDROID_PLATFORM_PATH}: forbidden fork modification {token!r} "
                    "(keep AndroidPlatform.kt 100% unmodified and decorate via ShieldAndroidPlatform.kt)"
                )

    plezy_app = root / PLEZY_APPLICATION_PATH
    if not plezy_app.is_file():
        errors.append(f"Missing {PLEZY_APPLICATION_PATH}")
    else:
        app_text = plezy_app.read_text(encoding="utf-8")
        if "ShieldAndroidPlatform(" not in app_text:
            errors.append(f"{PLEZY_APPLICATION_PATH}: must instantiate ShieldAndroidPlatform")

    shield_platform = root / SHIELD_PLATFORM_PATH
    if not shield_platform.is_file():
        errors.append(f"Missing {SHIELD_PLATFORM_PATH}")
    else:
        shield_text = shield_platform.read_text(encoding="utf-8")
        if ": PlezyPlatform by delegate" not in shield_text:
            errors.append(f"{SHIELD_PLATFORM_PATH}: must decorate AndroidPlatform via ': PlezyPlatform by delegate'")
        if "override val installation: Installation?" not in shield_text:
            errors.append(
                f"{SHIELD_PLATFORM_PATH}: must explicitly override 'installation' so delegated updates use AndroidOta"
            )
        required_composables = ["VideoSurface", "AppIconPreview", "CustomSettingsSection"]
        plezy_iface = root / PLEZY_PLATFORM_INTERFACE_PATH
        if plezy_iface.is_file():
            iface_text = plezy_iface.read_text(encoding="utf-8")
            discovered = re.findall(r"@Composable\s+(?:override\s+)?fun\s+([A-Za-z0-9_]+)\s*\(", iface_text)
            for name in discovered:
                if name not in required_composables:
                    required_composables.append(name)
        for name in required_composables:
            if f"override fun {name}(" not in shield_text:
                errors.append(
                    f"{SHIELD_PLATFORM_PATH}: must explicitly override/forward @Composable method 'override fun {name}(' "
                    "(Compose compiler requires explicit forwarding on `by delegate` classes)"
                )

    ha_sync = root / HA_SYNC_PATH
    if not ha_sync.is_file():
        errors.append(f"Missing {HA_SYNC_PATH}")
    else:
        ha_text = ha_sync.read_text(encoding="utf-8")
        for required in ("shouldDispatchEvent", "lastReportedState", "lastReportedMediaKey"):
            if required not in ha_text:
                errors.append(f"{HA_SYNC_PATH}: missing required HA deduplication symbol {required!r}")

    rule_files: list[Path] = []
    agents_md = root / "AGENTS.md"
    if agents_md.is_file():
        rule_files.append(agents_md)
    rules_dir = root / ".agents" / "rules"
    if rules_dir.is_dir():
        rule_files.extend(sorted(rules_dir.glob("*.md")))
    for rf in rule_files:
        size = rf.stat().st_size
        if size >= MAX_RULE_BYTES:
            rel = rf.relative_to(root).as_posix()
            errors.append(f"{rel}: size {size} bytes exceeds Antigravity {MAX_RULE_BYTES}-byte limit")

    tracked = _git(root, "ls-files")
    if tracked.returncode == 0:
        for line in tracked.stdout.splitlines():
            path = line.strip()
            if not path:
                continue
            if _matches_any(path, FORBIDDEN_TRACKED_GLOBS):
                errors.append(f"Tracked forbidden artifact/secret file: {path}")

    return errors


def resolve_upstream_base_ref(root: Path = ROOT, explicit_ref: str | None = None) -> str | None:
    candidates: list[str] = []
    if explicit_ref:
        candidates.append(explicit_ref)
    else:
        base_file = root / ".upstream-base"
        if base_file.is_file():
            base_ver = base_file.read_text(encoding="utf-8").strip()
            if base_ver:
                candidates.extend(
                    [
                        f"refs/upstream-tags/{base_ver}",
                        f"refs/upstream-tags/v{base_ver}",
                        f"refs/tags/{base_ver}",
                    ]
                )
    for ref in candidates:
        res = _git(root, "rev-parse", "--verify", f"{ref}^{{commit}}")
        if res.returncode == 0:
            return ref
    return None


def _count_changed_lines(diff_text: str) -> int:
    changed = 0
    for line in diff_text.splitlines():
        if line.startswith(("+++", "---", "@@")):
            continue
        if line.startswith(("+", "-")):
            changed += 1
    return changed


def check_upstream_diff_surface(root: Path, base_ref: str) -> list[str]:
    errors: list[str] = []
    changed_res = _git(root, "diff", "--name-only", base_ref)
    if changed_res.returncode != 0:
        return [f"git diff --name-only {base_ref} failed: {changed_res.stderr.strip()}"]

    changed_files = [line.strip() for line in changed_res.stdout.splitlines() if line.strip()]
    for path in changed_files:
        if _matches_any(path, FORBIDDEN_UPSTREAM_CORE_GLOBS):
            errors.append(f"Forbidden direct edit to core upstream player/surface/platform file: {path}")
            continue
        if _matches_any(path, FORK_OWNED_GLOBS) or path in ALLOWED_UPSTREAM_HOOK_FILES:
            continue
        errors.append(
            f"Unexpected modified upstream file outside isolation allowlist: {path} "
            "(isolate in android/.../shield/ or explicitly add & justify in tools/check_fork_isolation.py)"
        )

    for guarded_path, max_lines in (
        (PLEZY_APPLICATION_PATH, MAX_PLEZY_APPLICATION_CHANGED_LINES),
        (PRODUCT_APP_PATH, MAX_PRODUCT_APP_CHANGED_LINES),
        (PLEZY_ACTIVITY_PATH, MAX_PLEZY_ACTIVITY_CHANGED_LINES),
    ):
        if guarded_path in changed_files:
            diff_res = _git(root, "diff", "-U0", base_ref, "--", guarded_path)
            count = _count_changed_lines(diff_res.stdout)
            if count > max_lines:
                errors.append(
                    f"{guarded_path}: {count} changed lines vs {base_ref} exceeds strict isolation cap of {max_lines}"
                )

    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify Plezy-Shield upstream isolation invariants.")
    parser.add_argument("--root", type=Path, default=ROOT, help="Repository root path")
    parser.add_argument("--base-ref", default=None, help="Explicit upstream git ref to diff against")
    parser.add_argument(
        "--require-base-ref",
        action="store_true",
        help="Fail if no upstream base ref is available locally for diff-surface verification",
    )
    args = parser.parse_args(argv)
    root = args.root.resolve()

    errors = check_static_invariants(root)
    base_ref = resolve_upstream_base_ref(root, args.base_ref)
    if base_ref is not None:
        errors.extend(check_upstream_diff_surface(root, base_ref))
    elif args.require_base_ref:
        errors.append("Required upstream base ref not found locally (fetch upstream tags first)")

    if errors:
        print("Fork isolation guard failures:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    scope = f"static + diff-surface vs {base_ref}" if base_ref else "static invariants (no local upstream ref)"
    print(f"Fork isolation guard passed ({scope}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
