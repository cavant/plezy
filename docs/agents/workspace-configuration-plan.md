# Plezy-Shield Workspace Configuration Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` or `superpowers:subagent-driven-development` only after explicit user approval.

**Goal:** Bring the standalone `Plezy-Shield` workspace (`C:\Plezy-Shield`) from "extracted" to fully verified and work-ready by fixing the broken `.agents/plugins.json` schema, repairing `Hindsight` / `claude-mem` dual-memory wiring, updating the stale `tools/verify_shield_tv.py` helper, and refreshing `AGENTS.md` with the repo's real CI verification commands.

**Repo Purpose:** `cavant/plezy` is a custom Android TV / NVIDIA Shield TV (3 GB RAM) fork of upstream `edde746/plezy` (Flutter 3.47+ / Dart 3.12+ / Kotlin / libmpv). All Shield-specific optimizations (4K Dolby Vision / 10-bit HDR10 hardware decode queue bounds, 0.5x subtitle plane, 48 MiB Skia cache cap, shader bypass, background RAM trimmer), state-deduplicated Home Assistant playback webhooks, custom themes, and Morphe-signed in-app OTA updates live in isolated toggleable modules so daily upstream releases auto-sync cleanly via GitHub Actions.

**Global Constraints:**
- No rule file (`AGENTS.md`, `.agents/rules/*.md`) may exceed **24,000 bytes (24 KB)**.
- No files deleted without explicit user approval (archive, move, or `.gitignore` only).
- All imported external plugins/skills must follow `~/.gemini/config/rules/external-plugin-compat.md` and pass `agy plugin validate`.
- Never write raw secrets, tokens (`local_config.json` `PLEX_TOKEN`), or keystore credentials into repo files, memory, or plans.

---

## Discovery & Candidate Evaluation

| Candidate | Source | Score (/25) | Decision | Rationale |
| :--- | :--- | :---: | :--- | :--- |
| `flutter` (Official Dart & Flutter) | Installed global plugin (`~/.gemini/config/plugins/flutter`) | **25/25** | **Include** | Official Dart/Flutter skills, rules, and Dart MCP server. Scoped via `.agents/plugins.json`. |
| `android-cli-plugin` (Official Android CLI) | Installed global plugin (`~/.gemini/config/plugins/android-cli-plugin`) | **24/25** | **Include** | Android SDK, Gradle, ADB (`192.168.1.179:5555`), APK signing, and Android TV debugging. Scoped via `.agents/plugins.json`. |
| `jvm-languages` (Kotlin / Gradle) | Installed global plugin (`~/.gemini/config/plugins/jvm-languages`) | **21/25** | **Include** | Supports Kotlin (`PlezyActivity.kt`, `ShieldMemoryOptimizer.kt`) and Gradle KTS files. Scoped via `.agents/plugins.json`. |
| `git-pr-workflows` | Installed global plugin (`~/.gemini/config/plugins/git-pr-workflows`) | **20/25** | **Include** | Accelerates upstream `edde746/plezy` release merges and conflict-free PR/release hygiene. Scoped via `.agents/plugins.json`. |
| `home-assistant-mcp` | Installed global plugin | **16/25** | **Skip** | HAOS automations live in `C:\HA-OPN`; keep HA MCP scoped there to save context budget. |
| `google-developer-knowledge` | Antigravity Marketplace | **15/25** | **Skip** | `google-developer-knowledge` MCP server is already active globally. |
| `frontend-mobile-development` | Installed global plugin | **14/25** | **Skip** | Overlaps with `flutter` + `android-cli-plugin`. |

---

## Section A: Workspace & Agent File Hygiene
- [x] Fix `tools/verify_shield_tv.py` (`PACKAGE_NAME = "com.edde746.plezy"`, ADB path auto-resolution with `C:\Android\Sdk\platform-tools\adb.exe` fallback, target `192.168.1.179:5555`, outputs to `.local_artifacts/`).
- [x] Confirm `AGENTS.md` and `.agents/rules/shield-isolation.md` stay strictly under 24,000 bytes with valid frontmatter.
- [x] Confirm `.local_artifacts/` and `local_config.json` stay gitignored.

## Section B: Memory & Code-Graph Wiring
- [x] Fix Ollama desktop app `models` path (`db.sqlite`: `C:\Users\Connor\.ollama\models` junction -> `D:\AI_Models\Ollama\models`) so `memory-cpu:latest` is served again and restart `claude-mem` worker.
- [x] Repair `Hindsight` Docker container (`http://127.0.0.1:8888`) and seed `coding-agent::Plezy-Shield` (moved corrupt 8-byte `pg_logical/replorigin_checkpoint` to `/home/hindsight/.pg0/replorigin_checkpoint.corrupt.bak`, restarted container, verified `status: healthy`, ingested architecture doc).
- [x] Verify `codebase-memory-mcp` index (`C-Plezy-Shield`, 94,557 nodes, 277,968 edges).

## Section C: Scoped Plugins & Skills
- [x] Fix `C:\Plezy-Shield\.agents\plugins.json` to use valid `entries` schema targeting `~/.gemini/config/plugins` (`flutter`, `android-cli-plugin`, `jvm-languages`, `git-pr-workflows`).
- [x] Validate all 4 plugins via `agy plugin validate`.

## Section D: MCP Servers & Credentials
- [x] Verify active MCP servers (`github-mcp-server`, `context7_context7`, `codebase-memory-mcp`, `claude-mem`, `hindsight`).
- [x] Document local toolchain state (`C:\Android\Sdk\platform-tools\adb.exe`, Flutter CI builds via `.github/workflows/build-and-sign.yml`).

## Section E: Documentation & Agent Guide Refresh
- [x] Update `C:\Plezy-Shield\AGENTS.md` with upstream CI sanity commands from `.github/workflows/ci.yml` and updated `## Workspace Configuration`.

## Section F: Verification
- [x] Verify `git status`, `git remote -v`, rule file byte sizes (`AGENTS.md` 6,002 B, `shield-isolation.md` 1,329 B), ADB connectivity to `192.168.1.179:5555` (`com.edde746.plezy` `v2.26.0`), and latest release on `cavant/plezy` (`v2.26.0`, 3 assets).
- [x] Verify memory recall & writes in both `claude-mem` (`#934`, `#936`) and `Hindsight` (`ok: true`, `doc_id: plezy-shield-standalone-workspace-architecture-configuration`).

## Section G: Memory & Docs Writeback
- [x] Persist final workspace configuration decisions into `claude-mem` (`#936`) and `Hindsight`.
