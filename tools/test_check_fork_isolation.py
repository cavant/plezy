#!/usr/bin/env python3
"""Unit tests for tools/check_fork_isolation.py."""

from __future__ import annotations

import subprocess
import tempfile
import unittest
from pathlib import Path

import check_fork_isolation as guard


def _git(cwd: Path, *args: str) -> None:
    subprocess.run(["git", "-C", str(cwd), *args], check=True, capture_output=True, text=True)


def _seed_minimal_repo(root: Path) -> None:
    _git(root, "init", "-b", "main")
    _git(root, "config", "user.name", "Test")
    _git(root, "config", "user.email", "test@example.com")

    (root / "android/app/src/main/kotlin/com/edde746/plezy/shield").mkdir(parents=True)
    (root / "android/app/src/main/kotlin/com/edde746/plezy/output").mkdir(parents=True)
    (root / "ui-compose/src/commonMain/kotlin/com/edde746/plezy/ui/app").mkdir(parents=True)
    (root / ".agents/rules").mkdir(parents=True)

    (root / guard.PLEZY_PLATFORM_INTERFACE_PATH).write_text(
        "package com.edde746.plezy.ui.app\n"
        "interface PlezyPlatform {\n"
        "  @Composable\n  fun VideoSurface(engine: Any, modifier: Any)\n"
        "  @Composable\n  fun AppIconPreview(id: String, modifier: Any) {}\n"
        "  @Composable\n  fun CustomSettingsSection(onMessage: (String, Boolean) -> Unit) {}\n"
        "}\n",
        encoding="utf-8",
    )

    (root / guard.ANDROID_PLATFORM_PATH).write_text(
        "package com.edde746.plezy\ninternal class AndroidPlatform(c: Any)\n",
        encoding="utf-8",
    )
    (root / guard.PLEZY_APPLICATION_PATH).write_text(
        "package com.edde746.plezy\nval platform = AndroidPlatform(this)\n",
        encoding="utf-8",
    )
    (root / guard.PRODUCT_APP_PATH).write_text(
        "package com.edde746.plezy\nclass ProductApp(platform: AndroidPlatform)\n",
        encoding="utf-8",
    )
    (root / guard.PLEZY_ACTIVITY_PATH).write_text(
        "package com.edde746.plezy\nfun render() = PlezyRoot(plezy.platform)\n",
        encoding="utf-8",
    )
    (root / "android/app/src/main/kotlin/com/edde746/plezy/PlezyMpvEngine.kt").write_text(
        "class PlezyMpvEngine\n",
        encoding="utf-8",
    )
    _git(root, "add", ".")
    _git(root, "commit", "-m", "upstream base")
    _git(root, "update-ref", "refs/upstream-tags/3.0.0-beta.9", "HEAD")

    # Apply clean delegation-based fork customizations (AndroidPlatform.kt untouched!)
    (root / ".upstream-base").write_text("3.0.0-beta.9\n", encoding="utf-8")
    (root / "AGENTS.md").write_text("# Plezy-Shield\n", encoding="utf-8")
    (root / ".agents/rules/shield-isolation.md").write_text("---\ntrigger: always_on\n---\n", encoding="utf-8")
    (root / guard.PLEZY_APPLICATION_PATH).write_text(
        "package com.edde746.plezy\n"
        "import com.edde746.plezy.shield.ShieldAndroidPlatform\n"
        "val platform = AndroidPlatform(this)\n"
        "val plezyPlatform = ShieldAndroidPlatform(this, platform)\n",
        encoding="utf-8",
    )
    (root / guard.PRODUCT_APP_PATH).write_text(
        "package com.edde746.plezy\nclass ProductApp(platform: AndroidPlatform, plezyPlatform: PlezyPlatform = platform)\n",
        encoding="utf-8",
    )
    (root / guard.PLEZY_ACTIVITY_PATH).write_text(
        "package com.edde746.plezy\nfun render() = PlezyRoot(plezy.plezyPlatform)\n",
        encoding="utf-8",
    )
    (root / guard.SHIELD_PLATFORM_PATH).write_text(
        "package com.edde746.plezy.shield\n"
        "class ShieldAndroidPlatform(c: Any, private val delegate: AndroidPlatform) : PlezyPlatform by delegate {\n"
        "  override val installation: Installation? get() = updates?.installation\n"
        "  override fun VideoSurface(engine: PlayerEngine, modifier: Modifier) = delegate.VideoSurface(engine, modifier)\n"
        "  override fun AppIconPreview(id: String, modifier: Modifier) = delegate.AppIconPreview(id, modifier)\n"
        "  override fun CustomSettingsSection(onMessage: (String, Boolean) -> Unit) {}\n"
        "}\n",
        encoding="utf-8",
    )
    (root / guard.HA_SYNC_PATH).write_text(
        "object AndroidHomeAssistantSync { private var lastReportedState: String? = null; "
        "private var lastReportedMediaKey: String? = null; fun shouldDispatchEvent() = true }\n",
        encoding="utf-8",
    )
    _git(root, "add", ".")
    _git(root, "commit", "-m", "fork customizations")


class ForkIsolationGuardTests(unittest.TestCase):
    def test_clean_isolated_repo_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _seed_minimal_repo(root)
            self.assertEqual(guard.check_static_invariants(root), [])
            self.assertEqual(guard.check_upstream_diff_surface(root, "refs/upstream-tags/3.0.0-beta.9"), [])

    def test_rejects_any_edit_to_android_platform(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _seed_minimal_repo(root)
            (root / guard.ANDROID_PLATFORM_PATH).write_text(
                "package com.edde746.plezy\ninternal open class AndroidPlatform(c: Any)\n",
                encoding="utf-8",
            )
            static_errors = guard.check_static_invariants(root)
            self.assertTrue(any("forbidden fork modification" in e for e in static_errors))
            diff_errors = guard.check_upstream_diff_surface(root, "refs/upstream-tags/3.0.0-beta.9")
            self.assertTrue(any("Forbidden direct edit" in e for e in diff_errors))

    def test_rejects_missing_installation_or_composable_forwarding(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _seed_minimal_repo(root)
            (root / guard.SHIELD_PLATFORM_PATH).write_text(
                "package com.edde746.plezy.shield\n"
                "class ShieldAndroidPlatform(c: Any, private val delegate: AndroidPlatform) : PlezyPlatform by delegate\n",
                encoding="utf-8",
            )
            static_errors = guard.check_static_invariants(root)
            self.assertTrue(any("installation" in e for e in static_errors))
            self.assertTrue(any("VideoSurface" in e for e in static_errors))

    def test_detects_new_upstream_composable_method_missing_forwarding(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _seed_minimal_repo(root)
            iface = root / guard.PLEZY_PLATFORM_INTERFACE_PATH
            iface.write_text(
                iface.read_text(encoding="utf-8").replace(
                    "}\n",
                    "  @Composable\n  fun FutureOverlayWidget() {}\n}\n",
                ),
                encoding="utf-8",
            )
            static_errors = guard.check_static_invariants(root)
            self.assertTrue(any("FutureOverlayWidget" in e for e in static_errors))

    def test_rejects_forbidden_core_player_file_edit(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _seed_minimal_repo(root)
            (root / "android/app/src/main/kotlin/com/edde746/plezy/PlezyMpvEngine.kt").write_text(
                "class PlezyMpvEngine { /* direct hack */ }\n",
                encoding="utf-8",
            )
            errors = guard.check_upstream_diff_surface(root, "refs/upstream-tags/3.0.0-beta.9")
            self.assertTrue(any("Forbidden direct edit" in e for e in errors))

    def test_rejects_tracked_keystore_and_oversized_rule(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _seed_minimal_repo(root)
            (root / "Morphe.keystore").write_bytes(b"fake-secret")
            _git(root, "add", "Morphe.keystore")
            (root / "AGENTS.md").write_text("x" * 24_001, encoding="utf-8")
            errors = guard.check_static_invariants(root)
            self.assertTrue(any("Morphe.keystore" in e for e in errors))
            self.assertTrue(any("exceeds Antigravity" in e for e in errors))

    def test_allows_workflow_diff_preserved_during_ci_sync(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _seed_minimal_repo(root)
            (root / ".github/workflows").mkdir(parents=True)
            (root / ".github/workflows/build.yml").write_text("name: Preserved\n", encoding="utf-8")
            errors = guard.check_upstream_diff_surface(root, "refs/upstream-tags/3.0.0-beta.9")
            self.assertEqual(errors, [])


if __name__ == "__main__":
    unittest.main()
