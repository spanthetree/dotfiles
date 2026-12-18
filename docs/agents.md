# Shared coding-agent setup

Run `~/dotfiles/install.cmd` in Linux or WSL, then `~/dotfiles/install.cmd --check`.
Use Python 3.11 or newer with PyYAML as the system Python. Windows setup uses its WSL distribution.
Close clients during migration so they don't rewrite their settings at the same time.
A normal package install gets the CLIs and [12 pinned skills](../skills.yaml).
[mcp.yaml](../mcp.yaml) lists no MCP servers by default. `--no-packages` only uses skills and tools already present.

Start fresh sessions. Review the user SessionStart hook with `/hooks` in Codex.
The installer never grants hook trust, signs in, purchases credits or pairs a device.
Use the intended account in each CLI. An empty OpenCode config starts with its direct Anthropic
provider disabled. Existing provider choices and API credentials are preserved, so check
billing and model selection before using a migrated profile.

## Changing the catalogs

- Edit [skills.yaml](../skills.yaml) to add a skill. Each entry has a unique name, a GitHub
  repository, a full commit hash and the path to a skill directory or Markdown file.
  Existing local skills take precedence over downloaded defaults.
- Edit [mcp.yaml](../mcp.yaml) to add a server. Each Linux package recipe includes its
  server name, command and arguments. Commands are relative to `~/.local/share/dotfiles/`.
  An optional fallback resolves a command on PATH. Arguments starting with `./` resolve
  under the same local directory. Keep credentials and private paths out of both catalogs.
- Edit [plugins.yaml](../plugins.yaml) to add a plugin, under its client (`claude:` for now). A Claude
  Code entry is `<plugin>@<marketplace>` and the marketplace's GitHub repository.
- For one machine only, put your own `skills.yaml`, `mcp.yaml` or `plugins.yaml` in `~/.config/dotfiles/`.
  It replaces the repo's file there, so it lists everything that machine gets. An empty file
  means no skills, or no MCP servers. See [packages](packages.md).
- Rerun the installer and check the result. The catalogs use the same package tracking
  and removal process as the main list. The private registry retains existing commands.

## What goes where

| Location | Purpose |
| --- | --- |
| `~/.agents/AGENTS.md` | Shared [house rules](../linux/agents/house.md), with the caveman, i-have-adhd and ponytail rules inlined from their skills. Fresh client instruction files link here. Existing local text stays with a managed block appended. |
| `~/.agents/rules/` | Wiki guidance and the shared policy, plus artifact guidance on WSL. |
| `~/.agents/skills/` | Local skills take priority. Dotfiles fetches public defaults at pinned Git revisions. Claude gets links. Codex and OpenCode discover the shared directory. |
| `~/.agents/mcp.json` | Machine-local stdio definitions for the servers in `mcp.yaml`. Clients call `~/.local/bin/agent-mcp NAME`. Only use commands and arguments without secrets here. |
| `~/.agents/memory/` | Optional read-only notes for this account. Only create `MEMORY.md` here for notes intended for every agent in this home. |
| `~/.config/dotfiles/skills.yaml`, `mcp.yaml`, `plugins.yaml` | Optional per-machine catalogs that replace the repo's. Empty means none. |
| `~/.config/dotfiles/wikis` | [Local wiki routing](faq.md#what-are-project-wikis-workon-with-a-ticket). Use the project wiki for durable handoffs. |
| `~/.claude/settings.json` | Declares and enables the Claude Code plugins in [plugins.yaml](../plugins.yaml), by default OpenAI's [Codex plugin](https://github.com/openai/codex-plugin-cc): Claude Code hands reviews and tasks to the local Codex CLI with its ChatGPT login, against Codex's plan limits. Claude Code installs them on its next start. A plugin set to `false` there stays off. |
| `~/.config/systemd/user/happier-daemon.default.service.d/` | PATH for the optional default service. Install and pair Happier separately. Named instances need their own settings. |

Use a separate OS account or machine for work. A model instruction cannot isolate files.
Never copy a home, agent journal or sign-in from another machine. This installer leaves native
memory, auth files, synced Claude skills and unrelated MCP entries in place. Other agent plugins,
approval UIs and automatic memory remain client-specific.

## Migration and rollback

The installer checks for conflicts before replacing config links. It migrates local skill folders
from Claude, Codex and OpenCode, backing up originals. If two folders disagree, compare them
and keep the intended version in the shared directory before rerunning. External links,
malformed settings, incompatible server definitions or custom config symlinks can require
manual reconciliation. Only local absolute stdio commands with plain arguments can be
imported from Claude. Other server names stay native. Local settings win over defaults.

Keep `~/.local/state/dotfiles/agents.json` (under `XDG_STATE_HOME` if configured) private.
It holds before/after copies of changed files, potentially including secrets. Original
skill folders live beside it under `agent-originals/`. The installer keeps link backups in
`~/.dotfiles-backup/`. JSONC comments and formatting may change during configuration.
Unchanged files regain their original contents on uninstall. If you edit settings afterwards,
uninstall reverses managed settings and keeps unrelated edits. Resolve conflicting edits
before removing managed tools. Edited shared skills are kept. `install.cmd --uninstall`
removes the entire dotfiles setup, including the agent configuration.

## Another harness

Load `~/.agents/AGENTS.md`, discover the shared skills and use the two stdio commands above.
On entering a repo run `agent-wiki start "$PWD"` and keep its digest. Use an item ID for a
specific task. Follow the start instructions and write the handoff when done. Run
`agent-wiki check ITEM STARTING_DIGEST` and review the resulting file. A changed hash
cannot identify its writer. Codex has a SessionStart adapter and OpenCode a session plugin.
When hooks are unavailable or the session changes repos, use the command directly.
Claude's existing background fallback is specific to Claude.

## Verification

`tests/run.sh agents` runs offline fixtures after container setup. `tests/run.sh agents-live`
downloads the configured skills and MCP packages, initializes each server without calling
tools, checks a rerun and uninstalls. Neither test needs credentials. CI runs both scenarios
on Ubuntu 24.04 and 26.04. The live test remains opt-in locally because of the downloads. These tests exercise configuration and startup. They cannot guarantee
identical model responses or verify mobile pairing.
