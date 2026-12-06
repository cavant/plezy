# Plezy-Shield Workspace Configuration Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` or `superpowers:subagent-driven-development` only after explicit user approval.

**Goal:** Extract the custom NVIDIA Shield TV fork of Plezy (`C:\HA-OPN\plezy_source` -> `C:\Plezy-Shield`) into its own standalone, work-ready Antigravity workspace with full git history preserved, consolidated `claude-mem` + `Hindsight` memory migrated/seeded, `codebase-memory-mcp` graph indexing, a Shield-focused `AGENTS.md` (<=24 KB), and stack-scoped Flutter/Android/Kotlin plugins.

**Repo Purpose:** `cavant/plezy` is a custom Android TV / NVIDIA Shield TV fork of upstream `edde746/plezy` (Flutter + Kotlin/Android + libmpv/Media3) that keeps all custom Shield TV optimizations (4K Dolby Vision / 10-bit HDR10 hardware decode queue bounds, 0.5x OSD subtitle plane, 48 MiB Skia cache cap, shader bypass, background RAM trimmer), Home Assistant playback webhook sync, custom themes, and Morphe-signed in-app OTA updates isolated behind toggleable modules so daily upstream releases auto-sync cleanly via GitHub Actions.

**Global Constraints:**
- No rule file (`AGENTS.md`, `.agents/rules/*.md`) may exceed **24,000 bytes (24 KB)**.
- No files deleted without explicit user approval (move, archive, or `.gitignore` only).
- All imported external plugins/skills must follow `~/.gemini/config/rules/external-plugin-compat.md` and pass `agy plugin validate`.
- Never write raw secrets, keystores, passwords, or tokens into repo files, memory, or plans (`Morphe.keystore` stays outside the git repo).

**Review Focus:**
- Clean workspace extraction (`C:\HA-OPN\plezy_source` -> `C:\Plezy-Shield`) with zero lost git history (`origin` + `upstream` remotes intact).
- Rule file byte sizes (<=24 KB each) and valid Antigravity trigger frontmatter.
- Fresh-session memory recall works in both `claude-mem` (project `Plezy-Shield`) and `Hindsight` (bank `coding-agent::Plezy-Shield`), carrying forward all prior Plezy/Shield decisions from `HA-OPN`.
- Workspace-scoped `.agents/plugins.json` enables already-installed `flutter`, `android-cli-plugin`, and `jvm-languages` without overflowing global context budget.
- `C:\HA-OPN\AGENTS.md` updated to cross-reference `C:\Plezy-Shield` instead of mixing Plezy engineering into HAOS operations.

---

## Discovery & Candidate Evaluation

| Candidate | Source | Score (/25) | Decision | Rationale |
| :--- | :--- | :---: | :--- | :--- |
| `flutter` (Official Dart & Flutter) | Installed global plugin (`~/.gemini/config/plugins/flutter`, currently disabled) | **25/25** | **Include** | Directly accelerates Dart/Flutter development, analyzer/test workflows, and Dart MCP server. Already installed; enable via `.agents/plugins.json`. |
| `android-cli-plugin` (Official Android CLI) | Installed global plugin (`~/.gemini/config/plugins/android-cli-plugin`, currently disabled) | **24/25** | **Include** | Essential for Android SDK, Gradle, ADB (`192.168.1.179:5555`), APK signing, and Android TV debugging. Already installed; enable via `.agents/plugins.json`. |
| `jvm-languages` (Kotlin / Gradle) | Installed global plugin (`~/.gemini/config/plugins/jvm-languages`, currently disabled) | **21/25** | **Include** | Covers Kotlin (`PlezyActivity.kt`, `ShieldMemoryOptimizer.kt`) and Gradle KTS (`build.gradle.kts`) edits. Already installed; enable via `.agents/plugins.json`. |
| `git-pr-workflows` | Installed global plugin (`~/.gemini/config/plugins/git-pr-workflows`) | **20/25** | **Include** | Helps manage upstream `edde746/plezy` syncs, conflict-free merges, and release verification. |
| `google-developer-knowledge` | Official Antigravity Marketplace (`antigravity-plugins-official/plugin/google-developer-knowledge`) | **16/25** | **Skip** | Already have `google-developer-knowledge` MCP server configured globally; no need to duplicate. |
| `frontend-mobile-development` | Installed global plugin | **15/25** | **Skip** | Overlaps heavily with the official `flutter` + `android-cli-plugin` plugins and adds unnecessary React Native/iOS context weight. |

---

## Section A: Workspace Extraction & Hygiene
- [ ] **Move git repository cleanly:** Move `C:\HA-OPN\plezy_source` to `C:\Plezy-Shield` (preserving `.git`, `origin` -> `https://github.com/cavant/plezy.git`, `upstream` -> `https://github.com/edde746/plezy.git`, and full commit history).
- [ ] **Move Shield/Plezy helper files & artifacts (no deletions):**
  - Move `C:\HA-OPN\verify_shield_tv.py` -> `C:\Plezy-Shield\tools\verify_shield_tv.py` (update any hardcoded `C:\HA-OPN` paths inside it).
  - Move Shield/Plezy diagnostic artifacts (`plezy-arm64-v8a-v2.26.0.apk`, `plezy-v2.23.2-arm64-v8a.apk`, `plezy-arm64-v8a-morphe.apk`, `plezy_build/`, `shield_logcat*.txt`, `shield_meminfo.txt`) into `C:\Plezy-Shield\.local_artifacts\` and add `.local_artifacts/` + `tools/` (or keep `tools/` tracked if desired) to `.gitignore` so the repo stays clean.
  - Keep HAOS-specific files (`add_plezy_sync_automation.py`, `update_live_plezy_cards.py`) in `C:\HA-OPN` since they deploy to Home Assistant (`192.168.1.114`).
- [ ] **Ensure no rule file exceeds 24 KB:** Keep `C:\Plezy-Shield\AGENTS.md` concise (~4–6 KB) and modular.

## Section B: Memory & Code-Graph Wiring
- [ ] **Migrate/seed `claude-mem` history into `Plezy-Shield`:**
  - Read key existing Plezy/Shield observations from `claude-mem` (`#647`, `#648`, `#650`, `#304`) and save a clean, consolidated architectural & operational summary into `claude-mem` tagged for `Plezy-Shield` (covering: isolated `ShieldOptimizationService` toggle architecture, 4K DoVi/HDR10 MPV queue limits, `HomeAssistantSyncService` state-change deduplication, Morphe keystore OTA signing flow, and ADB Shield TV deployment at `192.168.1.179:5555`).
- [ ] **Verify & seed `Hindsight` bank (`coding-agent::Plezy-Shield`):**
  - Check why Hindsight returned `ECONNRESET` (restart/verify local Hindsight service if needed).
  - Ingest the consolidated Plezy Shield Architecture & History document into `coding-agent::Plezy-Shield` via `hindsight_ingest_document` so fresh sessions in `C:\Plezy-Shield` immediately recall all prior design decisions and bug fixes.
- [ ] **Index repository in `codebase-memory-mcp`:**
  - Run `index_repository` on `C:\Plezy-Shield` so symbol/graph navigation works across Dart and Kotlin sources.

## Section C: Scoped Plugins & Skills
- [ ] **Create `C:\Plezy-Shield\.agents\plugins.json`:**
  - Scope stack-specific already-installed plugins to this workspace:
    - `flutter`
    - `android-cli-plugin`
    - `jvm-languages`
    - `git-pr-workflows`
- [ ] **No duplicate external installs needed:** All 4 recommended plugins are already installed in `~/.gemini/config/plugins/` and validated.

## Section D: MCP Servers & Credentials
- [ ] **Verify active MCP servers for `C:\Plezy-Shield`:**
  - `github-mcp-server` (for `cavant/plezy` releases, workflow runs, and upstream `edde746/plezy` diff inspection)
  - `context7_context7` (for Flutter/Dart/Android/libmpv docs)
  - `codebase-memory-mcp` (for Dart/Kotlin symbol graph)
  - `claude-mem` & `hindsight` (dual memory)
- [ ] **Verify local toolchains & credentials (no secrets in repo):**
  - Confirm ADB (`C:\Android\Sdk\platform-tools\adb.exe`) connectivity to Shield TV (`192.168.1.179:5555`).
  - Confirm GitHub Actions secrets (`KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`) remain intact on `cavant/plezy`.

## Section E: Documentation & Agent Guide Refresh
- [ ] **Create `C:\Plezy-Shield\AGENTS.md` (<=24 KB):**
  - Dedicated guide for the NVIDIA Shield TV Plezy fork:
    - Repository remotes (`origin`: `cavant/plezy`, `upstream`: `edde746/plezy`) and **Upstream Isolation Rule** (never edit core player/surface files directly; keep all Shield/HA/OTA logic in `ShieldOptimizationService`, `ShieldCustomSettingsSection`, `ShieldMemoryOptimizer`, `HomeAssistantSyncService`, and `ForkOtaUpdateService`).
    - Target device & ADB deployment commands (`192.168.1.179:5555`).
    - GitHub Actions CI/CD & auto-sync workflow (`.github/workflows/build-and-sign.yml`, Morphe signing, daily `06:00 UTC` upstream sync).
    - Build, analyze, and test commands (`flutter pub get`, `flutter analyze`, `flutter test`, `flutter build apk --release --split-per-abi`).
    - Cross-reference to `C:\HA-OPN` for the Home Assistant webhook receiver automation (`http://192.168.1.114/api/webhook/plezy_playback`).
- [ ] **Create `C:\Plezy-Shield\.agents\rules\shield-isolation.md` (`trigger: always_on`):**
  - Concise guardrail reminding agents to preserve upstream compatibility and avoid modifying core MPV/surface files.
- [ ] **Update `C:\HA-OPN\AGENTS.md`:**
  - Add a brief note pointing Plezy Shield TV app development to `C:\Plezy-Shield` so `C:\HA-OPN` stays focused on HAOS + OPNsense.

## Section F: Verification
- [ ] Verify `git status`, `git remote -v`, and `git log -n 5` in `C:\Plezy-Shield` (clean working tree, full history intact).
- [ ] Verify ADB connection & installed `com.edde746.plezy` (`v2.26.0`) on `192.168.1.179:5555`.
- [ ] Verify `AGENTS.md` and `.agents/rules/*.md` byte sizes are strictly under 24,000 bytes.
- [ ] Verify `codebase-memory-mcp` index status, `claude-mem` search recall, and `Hindsight` page recall for `Plezy-Shield`.

## Section G: Memory & Docs Writeback
- [ ] Persist the final `Plezy-Shield` workspace configuration & extraction decisions to `claude-mem` and `Hindsight`.
- [ ] Append a concise `## Workspace Configuration` section to `C:\Plezy-Shield\AGENTS.md` summarizing active plugins, memory banks, and verification commands.
- [ ] Save a copy of this approved plan to `C:\Plezy-Shield\docs\agents\workspace-configuration-plan.md`.
