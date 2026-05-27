# handsoff-licensed

> Licensed edition of the [handsoff](https://github.com/adjalbas-rodrigues/handsoff) autonomous feature implementation framework.

## License

This repository contains license-gated skill stubs. A valid license key is required to access the full skill content.

## Getting Started

```sh
# Install the CLI
# (add bin/ to your PATH or run directly)

# Activate your license
handsoff login <your-license-key>

# Verify license status
handsoff status

# Remove license
handsoff logout
```

## CLI Reference

| Command | Description |
|---|---|
| `handsoff login <key>` | Save license key to `~/.handsoff/license` (mode 600) |
| `handsoff logout` | Remove saved license key |
| `handsoff status` | Check license validity against the license server |

## Skills Included (18)

All 18 skills are included as stubs. Activate with a license key to unlock full content.

- `brainstorming`
- `debugging-output-and-previewing-html-using-ray`
- `dispatching-parallel-agents`
- `executing-plans`
- `finishing-a-development-branch`
- `frontend-behavioral-tdd`
- `handsoff`
- `receiving-code-review`
- `requesting-code-review`
- `subagent-driven-development`
- `systematic-debugging`
- `test-driven-development`
- `ui-ux-pro-max`
- `using-git-worktrees`
- `using-handsoff`
- `verification-before-completion`
- `writing-plans`
- `writing-skills`

## Hooks

Hooks are registered in `hooks/hooks.json` (Claude Code) and `hooks/hooks-cursor.json` (Cursor).

Three hook points are wired:

- **SessionStart** — runs synchronously on startup/clear/compact
- **UserPromptSubmit** — runs asynchronously on each prompt
- **PostToolUse** — runs asynchronously after each tool call

## Platform Support

| Platform | Config |
|---|---|
| Claude Code | `.claude-plugin/plugin.json` |
| Cursor | `.cursor-plugin/plugin.json` |
| Codex | `.codex-plugin/plugin.json` |
| OpenCode | `.opencode/plugins/handsoff.js` |

## License

Licensed under MIT. Skill content requires a valid handsoff license key.
