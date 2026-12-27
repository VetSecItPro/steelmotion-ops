# Browser Automation: playwright-cli

Decided 2026-11-19. Every skill that drives a browser uses **playwright-cli**
(`@playwright/cli` 0.1.25, installed globally and pinned). Playwright MCP was removed on 2026-11-20: no MCP server, no permissions, no `.playwright-mcp/` directories.

**Why:** same Playwright engine, a fraction of the context. On the same steelmotionllc.com job it read
6.8 KB of page text against 78.4 KB through Playwright MCP, and still caught all 3 Cal.com iframe console
warnings and the correct accessible names. agent-browser read 19.1 KB but missed the iframe warnings and
altered a heading's text, so it was dropped. Record: `tooling-repo/docs/research/agent-browser-trial-2026-11-19.md`.

Full command reference: the `playwright-cli` skill (`~/.claude/skills/playwright-cli/SKILL.md`, installed
by `playwright-cli install --skills --global`; reinstall after an upgrade so it matches the CLI, then re-add
its `when_to_use:` line, which the skill router needs and the upstream file lacks).

## House rules

1. **One named session per run:** `playwright-cli -s=<skill>-<slug> open <url>`, every later command with
   the same `-s=`. Close it at the end: `playwright-cli -s=<name> close`. Parallel agents use different names.
2. **Find, do not read.** Each action writes the full snapshot to `.playwright-cli/*.yml`. Get refs with
   `playwright-cli find "<visible text>"` (or `find --regex`), which returns only the matching nodes.
   Read a whole snapshot file only when the job is to audit the whole page (a11y, every interactive element).
3. **Refs go stale** after navigation or a DOM change; `find` again before the next click.
4. **Console and network after every navigation:** `console warning` (errors and warnings, iframes
   included) and `requests` (failed requests). A clean page says so with the count, not by silence.
5. **Snapshots and logs are working files.** Run from the session scratchpad or a gitignored
   `.reports/<skill>/` directory so `.playwright-cli/` never lands in a commit.
6. **Logged-in flows:** `state-save auth.json` once, then `state-load auth.json`; keep the file gitignored.
   For the operator's own signed-in browser use Claude in Chrome instead.

## Playwright MCP to playwright-cli

| Playwright MCP tool | playwright-cli |
|---|---|
| `browser_navigate` | `open <url>` (first) or `goto <url>` |
| `browser_snapshot` | `find "<text>"`; `snapshot` for the whole tree |
| `browser_click` / `browser_hover` | `click <ref>` / `hover <ref>` |
| `browser_type` / `browser_fill_form` | `fill <ref> "<text>"` (`--submit` presses Enter) / `type "<text>"` |
| `browser_select_option` | `select <ref> "<value>"` |
| `browser_press_key` | `press <key>` |
| `browser_resize` | `resize <w> <h>` |
| `browser_evaluate` | `eval "<js>"` or `eval "el => ..." <ref>` |
| `browser_wait_for` | actions wait for the page; for a late element, `find` again or `run-code "async page => { await page.waitFor...(...) }"` |
| `browser_take_screenshot` | `screenshot [--filename=x.png]` or `screenshot <ref>` |
| `browser_console_messages` | `console [error\|warning\|info]` |
| `browser_network_requests` | `requests`, then `request <n>` |
| `browser_tabs` | `tab-list`, `tab-new`, `tab-select <n>`, `tab-close` |
| `browser_navigate_back` | `go-back` |
| `browser_handle_dialog` | `dialog-accept` / `dialog-dismiss` |
| `browser_file_upload` | `upload <files>` |
| `browser_close` | `close` |
| (none) | `set-color-scheme dark`, `set-reduced-motion reduce`, `set-forced-colors active`, `set-contrast more` |
