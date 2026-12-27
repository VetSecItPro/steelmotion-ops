# Changelog

All notable changes to this skill collection. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## 2026-12-27

### Added
- `/mdmp`: five more lenses (runtime, data, AI behavior, people on the receiving end, build order and reuse), twelve in all, and a review mode that finds the gaps in a plan already decided.
- `/gh-ship`: a self-review and a second-model review (`cross-review.sh`, using Codex and Antigravity when installed) before a pull request opens; `--match-head-commit` on every merge; `history-fold.py --check` validates each run's record.
- Standard `BROWSER_AUTOMATION`: house rules and the command map for playwright-cli.
- `CLEANUP_PROTOCOL`: how sessions, tests and scripts clean up their temp folders on macOS.

### Changed
- `/browse`, `/qatest` and `/design` drive the browser with playwright-cli instead of Playwright MCP.
- `ci-local.sh` removes the folders of runs that died; the skill router leaves out skills git does not track.
- `install.sh` also installs `cross-review.sh` and its tests.
- The leak check skips `.reports/` when git ignores it and tracks nothing in it.

## 2026-11-17

### Added
- `scripts/sync_from_live.py`: rebuilds `.claude/` from the maintainer's live setup, cleaned for the public, so this copy no longer drifts by hand.
- `scripts/leak_check.py` and `tests/`: a leak check that every planted case must trip, run in CI on every pull request.
- `/architecture-survey`; `/brainstorm` as a skill folder (it was a command).
- Standards `DOMAIN_LANGUAGE` and `BACKLOG_STANDARD`; helper scripts `ci-local.sh`, `generate-skill-router.py`, `check-skill-router.sh`; a backlog template; the `readonly-verifier` and `scoped-implementer` agents.
- README section on what is not included.

### Changed
- Every skill, command and standard synced to the version in daily use.
- `install.sh` copies anything it replaces to `~/.claude/.steelmotion-ops-backup-<timestamp>/` first, and installs the helper scripts and agents.
- `/gh-ship` runs gitleaks itself when no global pre-commit hook does.

### Fixed
- Links to `steelmotion.dev`, a domain the company does not own, now point to steelmotionllc.com.

## 2026-10-29

### Changed
- Skills moved to folders under `.claude/skills/`; the content, marketing and lead-generation skills and the chain wrappers were retired.
