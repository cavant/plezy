#!/usr/bin/env python3
"""Unit tests for tools/check_toolchain_parity.py."""

from __future__ import annotations

import unittest

import check_toolchain_parity as parity

SAMPLE_CI = """
jobs:
  linux:
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
      - uses: actions/setup-java@de7274f081f381c8f8158605e0321c36c376e2e6
        with:
          java-version: |
            25
            27
      - uses: gradle/actions/setup-gradle@3f5f9adaf7d9fecd50b5935e54106014257a94e6
      - uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a
"""

SAMPLE_FORK_MATCHING = """
jobs:
  check-and-build:
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
      - uses: actions/setup-java@de7274f081f381c8f8158605e0321c36c376e2e6
        with:
          java-version: |
            25
            27
      - uses: gradle/actions/setup-gradle@3f5f9adaf7d9fecd50b5935e54106014257a94e6
      - uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a
"""


class ToolchainParityTests(unittest.TestCase):
    def test_matching_workflows_pass(self) -> None:
        self.assertEqual(parity.check_parity(SAMPLE_CI, SAMPLE_FORK_MATCHING), [])

    def test_detects_jdk_version_drift(self) -> None:
        drifted = SAMPLE_FORK_MATCHING.replace("27", "26")
        errors = parity.check_parity(SAMPLE_CI, drifted)
        self.assertTrue(any("JDK version drift" in e for e in errors))

    def test_detects_action_sha_drift(self) -> None:
        drifted = SAMPLE_FORK_MATCHING.replace(
            "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1",
            "actions/checkout@v4",
        )
        errors = parity.check_parity(SAMPLE_CI, drifted)
        self.assertTrue(any("Action pin drift for actions/checkout" in e for e in errors))


if __name__ == "__main__":
    unittest.main()
