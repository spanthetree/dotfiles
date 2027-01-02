# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions: [SemVer](https://semver.org/), tagged `vX.Y.Z`.

## [Unreleased]

### Added

- Byobu and Herdr Projects share session discovery. Both list idle ghq repositories, label Happier sessions with `H ·`, and can focus, attach or resume on the original machine. New project launches default to Happier. Use `N` or `C` in Byobu or the Native row in Herdr for direct launches.
- On Linux and WSL, `--check` compares managed checkouts with their tracking branches without fetching. It reports local edits and unreachable upstreams too.
- [Herdr](https://github.com/herdrdev/herdr) beside byobu: installed and set up with byobu's keys, tab names, `Alt-D` list, and coloured status and clickable hint rows. byobu stays the default; Herdr starts by itself only where `~/.config/herdr/autolaunch` exists. See [Herdr](docs/herdr.md).
- The [Herdr app](docs/herdr.md#the-app), on Windows (from WSL) and on a Linux desktop, with byobu-like keys and a layout named "dotfiles": SynthWave '84 colours, gaps between panes, and Spaces, Projects and Agents as cards of their own. Projects lists every running `claude-rc@` service with its Claude sessions, and other sessions with Remote Control on, here and on the machines connected in the app, with buttons to fold a project, a machine or all of them.
- A sidebar for byobu: every project with its Claude and Codex sessions (working, needs you, idle, closed) and their subagents, and byobu's sessions and tabs. `Alt-S` shows or hides it; go to, resume, start, rename and close from the keyboard or mouse. On in every new terminal; `touch ~/.config/byobu/no-sidebar` turns it off on one machine. See [hotkeys](docs/hotkeys.md#byobu-linuxbyobuprofiletmux).
- byobu's sidebar also lists the Claude and Codex sessions of the machines in `~/.config/byobu/sidebar-hosts`, over ssh. `Enter` shows a session's byobu tab from there, opens a Remote Control session on claude.ai, or resumes a closed one on its machine. See [hotkeys](docs/hotkeys.md#byobu-linuxbyobuprofiletmux).
- Terminator, where it is already installed: a SynthWave '84 config (`linux/terminator/config`) that starts byobu and leaves it `Alt-arrows`, `Ctrl-PgUp/PgDn` and `Ctrl-Shift-PgUp/PgDn`. Your own config is backed up, and `--uninstall` puts it back.
- kitty: `Ctrl-Shift-W` closes kitty's own tab, `Ctrl-Tab` / `Ctrl-Shift-Tab` go to the next / previous one. `Ctrl-Shift-PgUp/PgDn` still go to byobu.
- The [Happier CLI](https://happier.dev) on Linux and WSL. Pair each machine with `happier setup` and update with `happier self update`. Uninstall keeps sign-in and settings in `~/.happier`.
- One list of private patterns for the commit hook on every machine: with `--env`, `~/.config/dotfiles/private-patterns` links to the wiki's `dotfiles/private-patterns`. A different list of your own stays. See [install](docs/install.md#one-wiki-per-machine---env).
- The privacy check before commits also runs in the project-wiki and agents-dotfiles checkouts, unless they have hooks of their own. `--uninstall` turns it off.

### Changed

- Happier Desktop is no longer installed or updated on Linux or Windows. Previously managed copies follow normal package removal rules. Independent installs stay in place.

- The installer reloads a running byobu, so new keys work at once, without `F5`.
- byobu: `Alt-arrows` move between panes (and into the sidebar), instead of switching tabs and sessions: `Ctrl-PgUp/PgDn` and `Alt-D` do that.
- kitty: Terminess Nerd Font instead of Departure Mono, still at 16.5 pt.

### Fixed

- Happier on Windows can now be uninstalled from a fresh user profile with no startup registry key.
- byobu's sidebar no longer hangs or changes its width when the terminal is resized.
- byobu on a Linux desktop: selected text reaches the clipboard in terminals that ignore OSC 52, such as Terminator and GNOME Terminal.
- A GitHub binary that is running no longer makes its update fail ("text file busy").
- `tldr`'s pages: a failed refresh (no network, flaky DNS) no longer shows as a failed setup step when pages are already there, and the first download is tried three times.
- RustScan updates and installs again: since 3.0.0 its release files have another name (404).

## [9.2.0] - 2026-12-30

### Added

- `install.cmd --env <owner/repo>` sets up this machine's private wiki, one per machine: it signs in to GitHub with `gh` if that's needed, clones the wiki to its ghq path, and points project-wiki and agents-dotfiles (the wiki's `agents/` folder) at it. Later runs remember it and fast-forward the clone; `--no-env` forgets it and keeps the clone. When another wiki is on the machine, it offers to delete that checkout, only if nothing in it would be lost. `--check` and `--uninstall` cover it. See [install](docs/install.md#one-wiki-per-machine---env).

## [9.1.1] - 2026-12-24

### Fixed

- `install.cmd` and `--uninstall` ask for the sudo password before printing their header, so the prompt no longer appears under it.

## [9.1.0] - 2026-12-23

### Added

- This repo is a ghq project, so `workon dotfiles` opens it. New machines clone it to `~/Software/github.com/spanthetree/dotfiles`, with `~/dotfiles` a link to it. On existing machines the clone stays where it is and the next run links the other path to it; a different clone already at either path is left alone, with a warning. `--check` reports it, `--uninstall` removes the links.
- project-wiki and agents-dotfiles checkouts made in `~/.local/share` before ghq was installed are linked into ghq's tree on the next run, so `workon` finds them too.

### Fixed

- `install.cmd` run through another path to the repo (a symlinked `~/dotfiles`) no longer reports every link as wrong in `--check`, nor backs up and remakes them.

## [9.0.0] - 2026-12-19

Major: the project wikis, the artifacts server and the agent setup moved to repos of their own. Existing machines move
over on their next `install.cmd`, with nothing to do by hand.

### Changed

- [project-wiki](https://github.com/spanthetree/project-wiki) (`wiki`, `agent-wiki`, the Claude Code hooks, `artifacts`)
  and [agents-dotfiles](https://github.com/spanthetree/agents-dotfiles) (shared rules, skills, MCP servers and plugins
  for Claude Code, Codex and OpenCode) are now two `packages.yaml` entries. Each is a git checkout, in ghq's layout
  (`~/Software/github.com/spanthetree/<repo>`) when ghq is installed, else `~/.local/share/<repo>/repo`, installed by
  its own `install.sh`; both also install without dotfiles. New `linux/repo-setup` clones them, and on later runs
  fast-forwards a checkout only when it's on its branch, clean and behind; otherwise it says why and leaves it.
  `--uninstall` keeps a ghq checkout. Forks: change `owner/repo` in those entries, or remove them.
- On an 8.x machine the next run removes the old links into this repo, and those repos' installers move
  `~/.config/dotfiles/{wikis,artifacts,artifacts-url}` to `~/.config/project-wiki/`, the per-machine skill, MCP and
  plugin lists, the agent rollback history and the fetched skills to agents-dotfiles' folders (so `--uninstall` still
  undoes 8.x's changes), and point each wiki's `CLAUDE.md` at the schema's new place (left uncommitted in the wiki).
  The `mermaid-js`, `dotfiles-agent-skills` and `python3-markdown` entries leave quietly: no uninstall question.
- The artifacts server now runs on plain Linux too (project-wiki), listening on loopback unless `firewall=open`.

### Removed

- `linux/wiki`, `linux/artifacts`, `linux/agents`, `windows/artifacts-firewall.ps1`, `skills.yaml`, `mcp.yaml`,
  `plugins.yaml`, `docs/agents.md`, and their test scenarios (now in those repos). The `agents-live` CI job moved to
  agents-dotfiles.

### Added

- `tests/scenarios/split.sh`: an 8.x machine moving over, both checkout places, pulls that never touch local work,
  `--check` and `--uninstall`.

## [8.7.1] - 2026-12-19

### Security

- artifacts: files served from `~/Software`, and the pages rendered from them, run sandboxed (`Content-Security-Policy: sandbox`). Before, an HTML file or a README with raw HTML in any cloned repo could run scripts on the server's own origin and read every other served file and the API. The front page is unchanged.
- artifacts: the server listens on `127.0.0.1` only, unless `~/.config/dotfiles/artifacts` has `firewall=open`. Before, it listened on every interface and relied on the Hyper-V firewall alone.

## [8.7.0] - 2026-12-19

### Added

- artifacts: the front page's Projects and Wikis lists fold into their headings, folded at first. A folded heading shows the project or wiki picked from it.

## [8.6.0] - 2026-12-19

### Added

- `plugins.yaml`: agent plugins by client, with the same per-machine override as the other catalogs (`~/.config/dotfiles/plugins.yaml`; empty means none). Its `claude:` list is declared and enabled in `~/.claude/settings.json`, and Claude Code installs each one on its next start. A plugin set to `false` there stays off, and uninstall takes the entries out again. The default list has OpenAI's Codex plugin (`codex@openai-codex` from `openai/codex-plugin-cc`): Claude Code hands reviews and tasks to the local Codex CLI with its ChatGPT login.

## [8.5.0] - 2026-12-18

### Added

- artifacts: rendered Markdown is easier to read. The frontmatter's status is a coloured chip, `- [ ]` / `- [x]` items are checkboxes with an "n of m done" bar under the title, `> [!NOTE]` (or TIP, IMPORTANT, WARNING, CAUTION) and `> **Warning:**` quotes are callouts, pages with three or more headings get a Contents list (beside the page on wide screens), and wide tables scroll on their own.
- artifacts: a project wiki's items show as a tree, projects with their items under them (foldable, with how many are done), filtered by status, type and last update and sorted by update, status or name. Open and in-progress items show at first. The wiki's other pages are in a second tab, filtered by kind. The wikis API gives each item's `status`, `updated` and `parent`, and each page's `mtime`.
- artifacts: the view and its filters are kept in the address (`#wiki=…&status=open&type=task`, `#project=…&section=docs`), so a filtered view can be bookmarked.

### Changed

- artifacts: the front page lists files as rows grouped by day instead of cards, with a preview of the one under the pointer on wide screens. The wiki's generated `board.md` and `items.tsv` are hidden unless you ask (Hide generated).

## [8.4.0] - 2026-12-18

### Changed

- The default catalogs are now a smaller baseline. `skills.yaml` drops accessibility, agent-reach, craft-anything, lavish and no-mistakes (12 skills remain). `mcp.yaml` lists no MCP servers: the REA and Craft Anything packages are gone, along with REA's npm lockfile in `linux/agents/rea/`. To keep any of them on a machine, list them in a per-machine `~/.config/dotfiles/skills.yaml` or `mcp.yaml`. Each one's recipe is in git history (v8.3.2).

## [8.3.2] - 2026-12-17

### Fixed

- codex: installs the release's whole package (`codex-package-*.tar.gz`) into `~/.local/share/codex`, linked from `~/.local/bin/codex`. Since 0.178 the bare binary installed before stopped with "this CLI has no complete local package". Machines with the bare binary get the package on the next install, and codex then updates itself.
- The caveman, i-have-adhd and ponytail rules are now inlined in the shared house rules (`~/.agents/AGENTS.md`, linked from Claude Code, Codex and OpenCode) instead of asking each agent to load the skills. Agents skipped the load, and Claude Code can't invoke i-have-adhd at all, since its `disable-model-invocation` hides it from the model. caveman and i-have-adhd apply from the first reply, ponytail once a coding task begins. A missing skill shows as a line asking the agent to report it.

## [8.3.1] - 2026-12-17

### Fixed

- A `packages.yaml`, `skills.yaml` or `mcp.yaml` that isn't valid YAML (for example a per-machine copy in `~/.config/dotfiles/` with a line lost while trimming it) now stops the installer with one line naming the file, line and column, instead of a parser traceback that didn't say which file.
- The 8.3.0 notes used the old name `Skills.yaml`.

## [8.3.0] - 2026-12-16

### Added

- Shared coding-agent setup for Claude Code, Codex and OpenCode ([docs/agents.md](docs/agents.md)): one set of house rules in `~/.agents/AGENTS.md`, shared skills in `~/.agents/skills/`, a client-neutral MCP registry (`~/.agents/mcp.json`, launched through `agent-mcp`), and `agent-wiki start|check` for the wiki workflow in any harness (a Codex SessionStart hook and an OpenCode plugin call it). Existing client settings, skills and MCP servers are migrated with backups, and `--uninstall` restores them while keeping later edits.
- `skills.yaml` (pinned public skills) and `mcp.yaml` (MCP server packages and launch defaults): add an entry and re-run the installer.
- Per-machine catalogs: a `packages.yaml`, `skills.yaml` or `mcp.yaml` in `~/.config/dotfiles/` replaces the repo's file on that machine (Linux/WSL), for example a smaller skill list at work. An empty file installs none of its entries. Windows apps still come from the repo's `packages.yaml`.
- CI runs `tests/run.sh agents-live` on both Ubuntu images: real skill downloads, MCP startup, a rerun and uninstall.

## [8.2.0] - 2026-12-16

### Added

- artifacts: a project wiki on the front page lists its other pages under its items: concepts, sources, decisions, entities, repos, docs, and the HTML filed in its `raw/` (artifacts, by their `<title>`), grouped. A source page, and the raw copy it links, get an "open on claude.ai" chip for the artifact's live page (the source page's first claude.ai link; several artifacts on one page pair with their raw copies in order).
- Wiki schema: an **Artifacts** rule. Every claude.ai artifact a wiki holds, received or made (snapshots made on request too), is filed in the change that publishes or cites it: its HTML in `raw/<project-id>/assets/<date>-<name>/`, a source page with its link, version and sharing, an index line, and the link beside each mention. A republished artifact is filed again. `query` files every snapshot; `lint` looks for artifact links with no raw copy, source page or index line. Filing is checked by typing the artifact's name in the front page's filter.

### Changed

- artifacts: the front page's filter matches every word typed, and `-`, `_`, `/` and `.` count as spaces, so `network lab` finds `aws-network-lab`. Before, it matched the text as one substring, and a wiki's filter only searched its items.

## [8.1.1] - 2026-12-15

### Fixed

- artifacts: bare `http(s)://` URLs in Markdown are clickable, as on GitHub (python-markdown only links `<…>`-wrapped ones). Not inside existing links, code or code blocks; trailing punctuation stays outside the link.
- artifacts: links to other sites in a rendered page (its text and its frontmatter line) open in a new tab. A normal click loaded them inside the front page's viewer pane, and sites such as claude.ai and GitHub refuse to load in another site's frame ("refused to connect"); only Ctrl+click worked.

## [8.1.0] - 2026-12-15

### Added

- Project wikis share one schema: `linux/wiki/schema.md`, linked to `~/.config/dotfiles/wiki-schema.md`. It holds what every wiki has in common: the three layers, page kinds, frontmatter (with an optional `phase`), the `ingest`, `query`, `lint`, `sync`, `start` and `handoff` operations, and the rules (generated files, the `items.tsv` contract, diagrams, the log format, item branches and `other_repos`, no secrets, commits only when asked). A wiki's own `CLAUDE.md` now only says what's particular to it, and wins where the two differ.
- Every artifact in a wiki keeps its claude.ai link to the original, on its source page and wherever it's cited; `lint` checks for it.
- The Claude rule the installer links (`~/.claude/rules/dotfiles-wikis.md`) points every session at both schema files, and keeps the few rules that matter in any session that touches a wiki.

## [8.0.0] - 2026-12-11

### Changed

- artifacts: the installer no longer opens its port to other machines everywhere. It opens the Hyper-V firewall (private networks only) only on a machine whose `~/.config/dotfiles/artifacts` has a line `firewall=open`, and takes out a rule left from before on the others, so by default only this PC reaches the server. The server still listens on every interface. `artifacts url` prints `127.0.0.1` while the port is closed, the LAN address once it's open (a proxy's address from `artifacts-url` still comes first).

### Upgrading

- On a machine other devices should still reach: `mkdir -p ~/.config/dotfiles && echo firewall=open >> ~/.config/dotfiles/artifacts` before re-running `install.cmd`, or the re-run removes the firewall rule.

## [7.10.0] - 2026-12-11

### Added

- `artifacts url` prints the address of a reverse proxy in front of the server (HTTPS on your own domain) when `~/.config/dotfiles/artifacts-url` holds its base address, such as `https://artifacts.home.example`. Per machine; the repo names no domain.

## [7.9.0] - 2026-12-11

### Added

- Linked repos: a symlink in a repo's place under `~/Software` (`git/<name>`, `host/owner/<name>`) to a git repo kept elsewhere, such as a game addon in the game's folder, is served by `artifacts` (its files, recent list and projects) and tracked by `wiki`, including Claude Code sessions started in its real folder. Other symlinks out of `~/Software` are still never served.

## [7.8.2] - 2026-12-11

### Fixed

- Go tools from `packages.yaml` (gopls) install into `~/go/bin` again. Newer mise sets `GOBIN` to its own Go's folder, so they landed there: `install.cmd --check` kept reporting them missing, every run reinstalled them, and a Go upgrade dropped them. A re-run of `install.cmd` puts them back in place.

## [7.8.1] - 2026-12-11

### Fixed

- artifacts: private files (others can't read them, as a `chmod 600` kubeconfig) and anything in a folder others can't enter are no longer served, listed or linked. Until now only hidden paths were kept back, so credentials kept in a repo under `~/Software` were open to the network.
- `wiki`: a Claude Code session in a worktree (Remote Control puts each session in one, under `.claude/worktrees/`) wasn't matched to its repo, so it got no wiki steps.

## [7.8.0] - 2026-12-11

### Added

- `wiki`: keeps project wikis in step with the repos under `~/Software`, from per-machine routes in `~/.config/dotfiles/wikis` (a personal and a work wiki can sit side by side). `mkproject`, `getproject` and `addproject` add a project stub to the repo's wiki; `rmproject` marks it removed (pages kept, out of `workon`); `workon` adds any that got there some other way.
- Claude Code hooks for project wikis (installed when you have a wiki): a session in a tracked repo, or one that names it, is told to do the wiki's `start`, keep its pages current and write the `handoff`; a session that ends without one gets it from a headless run over its transcript. A rule covers repos no hook caught. `install.cmd --uninstall` takes them out.

## [7.7.1] - 2026-12-11

### Fixed

- `install.cmd --uninstall` stopped partway on machines other than WSL: removing the artifacts server failed there.
- The artifacts test no longer expects the WSL-only links on other machines (CI).

## [7.7.0] - 2026-12-11

### Added
- `artifacts` (WSL): a user service that serves `~/Software` over HTTP on port 8765, so files Claude sessions make there (HTML, Markdown, images, scripts) open in a browser on other machines and phones. Markdown is rendered with highlighted code (`?raw` for the source), and scripts and other text show as plain text. Its front page shows the newest files by project as cards with live previews, and the project wikis; tapping one opens a full-screen viewer (rendered or source, copy link). `/?ls` lists `~/Software` instead. It and the rendered pages share one look: SynthWave '84 with Departure Mono (bundled, OFL). Hidden paths (`.env`, `.git`) and symlinks out of `~/Software` are never served. It has no login: see the FAQ for who can reach it. `artifacts url <file>` prints a file's address. A Claude Code rule (`~/.claude/rules/dotfiles-artifacts.md`) has sessions print that address with each viewable file. `windows/artifacts-firewall.ps1` allows the port through the Hyper-V firewall on private networks only, from a UAC prompt. Project wikis under `~/Software` get their items listed in the wiki's folder (each linked to its pages and its repo, or marked not cloned), pages show their frontmatter as a header line, draw mermaid diagrams, and list the pages that link to them. `python3-markdown` and `mermaid-js` (a local `mermaid.min.js`, so pages load no CDN) added to `packages.yaml`. New scenario: `tests/run.sh artifacts`.
- `.wslconfig` also gets `hostAddressLoopback=true` (under `[experimental]`): with mirrored networking, Windows itself couldn't reach a server in WSL by the PC's LAN address or name (only `localhost`), while other machines could. Apply with `wsl --shutdown`.

## [7.6.0] - 2026-12-10

### Added
- Project wikis: `PROJECT_WIKIS` (colon-separated, set per machine in `~/.zshrc.local`) names markdown wiki repos whose `items.tsv` lists work items (tickets or slugs) and the repo each one's work is in. `workon <id>` lands in the item's repo, offering `getproject` when it isn't cloned, or in its wiki folder when it has no repo; `workon -w <id>` always goes to the wiki folder. An item exports `WORK_ITEM`, `WORK_WIKI` and `WORK_ITEM_DIR`; a plain repo clears them. `workon` alone picks from every repo and item. See the [faq](docs/faq.md).
- `workon` takes part of a name: a substring of repo paths (and of items' ids, titles and repos) that matches once jumps, several ask with fzf. An exact name still wins.
- `cs`: Claude Code with the current item's wiki attached (`--add-dir $WORK_WIKI`).
- glow: markdown in the terminal (`glow -t` browses a wiki).

## [7.5.1] - 2026-12-09

### Fixed
- byobu's AWS identity is much shorter: SSO roles show their permission set (`AWSReservedSSO_ReadOnlyAccess_884c…` becomes `ReadOnlyAccess`), a session named by email keeps only the part before `@`, and an account alias that matches the profile name isn't repeated. For example ` sandbox · ReadOnlyAccess/bob` instead of ` sandbox · AWSReservedSSO_ReadOnlyAccess_884c3ca2dcb13c4b/bob@example.com`.

## [7.5.0] - 2026-12-09

### Added
- krew plugin `oidc-login` ([kubelogin](https://github.com/int128/kubelogin)): kubeconfigs that sign in through OIDC (`exec: kubectl oidc-login get-token`) work without installing it by hand.

## [7.4.0] - 2026-12-08

### Added
- `ssh-askpass-op`: ssh password prompts answered from 1Password: `ssh-askpass-op --add <user> 'op://vault/item/password'`. Through `op.exe` on WSL (Windows Hello) or `op` on Linux. Only listed users, and only once per connection, so a stale password can't lock the account; every other prompt stays in the terminal. The list is per-machine (`~/.config/dotfiles/ssh-askpass`), never in the repo. New scenario: `tests/run.sh askpass`.
- `install.cmd --sshconfig <file> --user <name>`: the login for SecureCRT sessions that name no user (a session's own username wins). Kept in the generated file for later runs, never in the repo; `--user=` drops it.

## [7.3.0] - 2026-12-07

### Added
- zsh loads completion functions from `~/.zsh/completions` (files named `_<command>`), ahead of the others: a place for your own, per machine.

## [7.2.0] - 2026-12-07

### Added
- `getproject <owner/repo>` clones a repo into `~/Software` in ghq's layout (`github.com/owner/repo`) and cds into it. GitHub repos go through `gh repo clone` (your gh sign-in: private repos work, a fork gets an `upstream` remote); `host/owner/repo` and any clone URL work too (cloned with git). `getproject <owner/repo> <project>` fills a project made earlier with `mkproject` while it has no commits: `origin` becomes the upstream and its default branch is checked out. A project with commits is refused, with the commands to add the upstream as a second remote. `tests/run.sh projects` covers it.

### Changed
- Byobu: `Ctrl-Shift-PgUp` / `Ctrl-Shift-PgDn` move the current tab (was `Ctrl-Alt-PgUp` / `Ctrl-Alt-PgDn`). Windows Terminal's own page scroll on those keys is unbound, so they reach byobu; re-run `install.cmd` to apply it. Ctrl-Shift-Up/Down still scroll.
- gitleaks (pre-commit hook and CI) reads `.gitleaks.toml`: its default rules, except that Windows Terminal key names (`"keys": "ctrl+shift+pgup"`) are no longer taken for API keys.

## [7.1.0] - 2026-12-05

### Added
- The installer asks for your GitHub name for `ghq.user` (where `mkproject` puts new projects) when it isn't set, suggesting `gh`'s login when gh is signed in, and shows it on later runs. Enter with nothing skips it, remembered until you delete `~/.local/state/dotfiles/ghq-user-skipped`. `--uninstall` unsets the name only while it's still the one the installer set. `tests/run.sh projects` covers it.

## [7.0.0] - 2026-12-05

virtualenvwrapper is gone. Its commands work as before, without it, and existing venvs keep working; see Changed for the one manual step.

### Added
- Project commands over [ghq](https://github.com/x-motemen/ghq) repos in `~/Software` (`linux/zsh/projects.zsh`, linked as `~/.zsh_projects`): `mkproject [-t python|rust|go] <name>` creates `~/Software/github.com/<ghq.user>/<name>` (`git init`) and cds into it; `-t python` makes a uv project with its own `.venv` and a `mise.toml` that turns it on in the folder, `-t rust` runs `cargo init`, `-t go` runs `go mod init`. `workon` (`wo`) cds into a project, with an fzf picker when no name is given. `addproject [dir]` moves an existing folder in (ghq's layout when it has a git remote, `~/Software/git/<name>` otherwise). `rmproject [-f] <name>` deletes a project's folder after asking, and refuses with uncommitted changes or commits on no remote unless `-f`. `lsproject`, `cdproject`. virtualenvwrapper's names are aliases: `lsvirtualenv`, `rmvirtualenv`, `setvirtualenvproject`. Projects already in `~/Software/git/<name>` are listed as they are. ghq comes from its GitHub release. Set `git config --global ghq.user <your GitHub name>` once per machine (otherwise `$USER`). New scenario: `tests/run.sh projects`.
- `migrate-venv`: run in a project, it builds the project's own `.venv` from its old virtualenvwrapper venv's packages (with that venv's Python version; `uv sync` when there's a `pyproject.toml`), adds `mise.toml`, and offers to delete the old venv.

### Changed
- uv, Go and Ruby tools (`tools:` in `packages.yaml`) are upgraded on every run, as GitHub binaries are; before, they stayed at the version first installed. uv: `uv tool upgrade`, within the version given. Go: `go install <module>@latest` again (or the version given). Ruby: `gem update`, or `gem install` with the version given, since `gem update` ignores it. Only tools the installer installed; kubectl plugins (krew) still don't upgrade.
- virtualenvwrapper is removed from `packages.yaml`: the next run offers to uninstall it. Its venvs in `~/Software/.virtualenvs` stay, and `workon` still turns a project's old venv on until the project has its own env (`.venv`, `mise.toml` or `.envrc`). Move them with `migrate-venv` at your own pace, but before a distro upgrade: they use the system Python. Open shells keep virtualenvwrapper's functions until `exec zsh`.
- zsh no longer sets `UV_PROJECT_ENVIRONMENT` from `VIRTUAL_ENV`, so uv uses each project's own `.venv`. `PROJECT_HOME` and `VIRTUALENVWRAPPER_PYTHON` are no longer set.

### Fixed
- A `tools:` entry under uv failed with "Executables already exist" when its commands were already in `~/.local/bin` but not from uv (for example left by `pip install --user`). uv now replaces them (`uv tool install --force`).
- The GeoIP update failed with "permission denied" on `/var/lib/GeoIP/.geoipupdate.lock` when `~/.config/GeoIP.conf` had no `DatabaseDirectory` line (one written before the installer managed it): geoipupdate then used its system-wide default. The installer now always passes `-d ~/.local/share/GeoIP`, where trip reads the database.

## [6.4.0] - 2026-12-05

### Added
- byobu's context row shows who the AWS CLI acts as in the active pane: profile, account alias (when the account has one), identity and region, for example ` default · root (ap-northeast-1)`. It asks the CLI itself (`aws sts get-caller-identity`, at most once a minute per profile, in the background), so every credential type works: `aws login`, SSO, keys, `credential_process`, granted. The profile is the pane's `AWS_PROFILE`, or the default one; exported keys with no profile show `env credentials`, and a chosen profile without credentials shows `no credentials`. Names matching `prod`, and root, turn red. New script: `bin/aws-status`.
- The context row also shows the active docker context when it isn't the default.

### Changed
- The context row shows the terraform workspace instead of terraform's version.

### Fixed
- The python entry in the context row never showed the active virtualenv: the status bar can't see a shell's environment. zsh now publishes `VIRTUAL_ENV` (and the AWS profile) as pane options when they change, and the row shows the venv's name and its python's version. Shells started before the update need `exec zsh`, and a running byobu `tmux source-file ~/.config/byobu/profile.tmux`.

## [6.3.0] - 2026-12-04

### Added
- SecureCRT session inventories as SSH config (#1): `install.cmd --sshconfig <file>`, with SecureCRT's Sessions folder or its XML settings export. It writes `~/.ssh/config.d/securecrt.conf` (mode 600, and only under `~/.ssh`: the inventory stays out of the repo), and telnet/serial sessions to `securecrt.other`, then includes the file at the top of `~/.ssh/config` so its settings win. It does only that, and a plain `install.cmd` doesn't: it ends by saying how, until you have. Re-run it after changing sessions in SecureCRT. Hosts are named `folder/name`, plus the bare name where it's unique. Hostname, port, username, key file and jump hosts are converted, and old devices' algorithms are added for those hosts only. `--domain <dns domain>` completes short hostnames, for sessions that relied on a search domain, and later runs keep it. Passwords are never read. A converted file that ssh would reject is not written: one bad line stops ssh connecting anywhere. `--uninstall` removes the include and the generated files. `ssh-open` is an fzf picker for every host (telnet ones too), grouped by folder, with an `ssh -G` preview. It opens each pick in a new byobu window (`Tab` for several). New scenario: `tests/run.sh securecrt`.

## [6.2.1] - 2026-12-01

### Changed
- `install.cmd` on Windows no longer asks which distro to install on every run: it uses the one that already has `~/dotfiles`, or the only Debian/Ubuntu one installed. With several and none set up yet, it asks among those. `-Distro <name>` still picks one.

### Fixed
- 6.2.0's TLS-inspection check said "Windows doesn't trust github.com's certificate either" behind a proxy that sends only its own certificate for the site (some do): it rebuilt the chain from that certificate alone, without the proxy's intermediate. It now takes the chain Windows checked during the connection, completes it from Windows' certificate stores where needed, and accepts it when it ends at a root Windows trusts. WSL gets the intermediates as well as the root, one file each (`dotfiles-windows-N.crt`), since it can't fill in a missing intermediate itself. When it still fails, the error names where the chain stopped. Tools with their own built-in certificate list kept failing even then: uv ("consider enabling the use of system TLS certificates with `--system-certs`"), Node, the AWS CLI, pip and Python builds. Once the certificates are added, `linux/tls-env.sh` points them at the system's (`SSL_CERT_FILE`, `UV_SYSTEM_CERTS`, `NODE_EXTRA_CA_CERTS`, ...), for the rest of the installer's run and in every zsh; elsewhere it sets nothing. tealdeer (`tldr --update`) needs its own setting, since its release binary only reads the list built into it: `linux/tealdeer/config.toml` now sets `tls_backend = "rustls-with-native-roots"` (the system's certificates; tealdeer before 1.8 ignores the key). Its first `tldr --update` during the install reads that config straight from the repo, since `~/.config/tealdeer` isn't linked yet at that point. A new scenario (`tests/run.sh tls`) runs the WSL side against a local server that does the same, uv included.
- Windows Terminal opened PowerShell, not WSL: the installer never set its default profile. Under WSL it now makes the distro it runs in the default, unless the default is a WSL profile already (your own choice stays). If Windows Terminal doesn't list the distro yet (it does once it has started after the distro was installed), it says so instead of guessing.
- `Alt-Space` (PowerToys Run, the launcher since 6.0.0) did nothing after a fresh install: winget installs PowerToys but doesn't start it, and PowerToys only sets itself to start at sign-in once it has run. Both installers now start it when it isn't running; from Windows as the user, not as the admin installer.
- GitHub release downloads (and apt repo keys) failed on a dropped connection (`[Errno 104] Connection reset by peer`), as a TLS-inspecting proxy did to usql's 62 MB release. They're now retried up to 4 times, resuming where the last try stopped; a 404 still fails at once. New scenario: `tests/run.sh download`.

## [6.2.0] - 2026-12-01

### Added
- Networks that re-sign HTTPS (TLS inspection, common on work laptops): Windows trusts the company's root certificate, but a new WSL distro doesn't, so cloning there failed with "certificate verification failed". When WSL can't verify github.com, the installer shows the root certificate Windows trusts for it and offers to add it to WSL's trusted certificates: from Windows before cloning in the distro, and from WSL at the start of a run. `--uninstall` removes it. The certificate comes from the machine at run time; nothing about it is stored in the repo.

## [6.1.0] - 2026-12-01

### Added
- zsh also sources a plain `~/.zsh_secrets` (untracked, unencrypted; keep it `chmod 600`), before `~/.zsh_secrets.gpg`, for machines without a gpg key set up.

## [6.0.0] - 2026-12-01

### Removed
- YASB, the Windows status bar, and its config (`windows/yasb/`). Its `Alt-Space` app launcher came with the bar; PowerToys Run, already installed, has the same key and finds apps, files and more. **Existing machines: run `install.cmd` once after pulling**, from WSL or Windows. It turns off YASB's autostart, stops it, puts back the YASB config from before the first install (or removes ours) and clears `YASB_CONFIG_HOME`, then offers to uninstall YASB. Until then YASB keeps running with the old config. `--uninstall` does the same cleanup.

### Fixed
- Native Windows installs on a machine without WSL stopped at the distro menu with wsl.exe's "not installed, run `wsl.exe --install`" message, before the step that installs WSL. Windows PowerShell 5.1 turns any stderr from a native command into a fatal error when the script stops on errors, even when that stderr is thrown away. Those calls (`wsl`, `winget list`) now let it through.

## [5.1.1] - 2026-11-26

### Fixed
- After the switch to mise removed pyenv, every prompt printed `zsh: command not found: pyenv`, and new byobu tabs still got pyenv's and rbenv's variables and `PATH` entries. byobu's server kept the environment it started with, and mise reused its saved copy of `PATH`. Once `~/.pyenv`, `~/.rbenv` or `/usr/local/go` is gone, `zshenv` now drops their leftovers from every new shell, and the installer drops them from byobu's server. Shells already open still need `exec zsh -l`.

## [5.1.0] - 2026-11-25

### Added
- `tun`: SSH tunnels that rebuild themselves (autossh): `tun bastion -D 1080`, `tun db-jump -L 5432:db.internal:5432`, `tun lab -R 8080:localhost:3000`. No shell; reconnects after a dropped link; stops if the first connection fails (no retry loop on a wrong password), or at once if the port is taken. Completes host names like ssh.
- Shared SSH defaults, included at the end of `~/.ssh/config` so your own settings win: keepalives for every host (a dead connection ends within ~90s instead of freezing), and connection reuse for hosts you tag with `Tag mux` (OpenSSH 9.4+). Reuse is opt-in because network gear often allows one session per connection and a kept-open connection holds a vty line. The files are copied to `~/.ssh` with mode 600, since ssh refuses group-writable config files. `--uninstall` removes them; `--check` checks them.

## [5.0.1] - 2026-11-25

### Fixed
- Native Windows installs (`install.cmd` on Windows) failed reading `packages.yaml` since 4.3.0: powershell-yaml misreads an inline `{...}` entry whose quoted value has braces in it (`${XDG_STATE_HOME:-...}`). Those entries are now written one key per line (same values), and `tests/lint.sh` rejects inline entries. Installs from WSL were not affected (they read the file with Python).
- CI's PowerShell syntax check passed its files to `pwsh -Command`, which read them as code.

## [5.0.0] - 2026-11-25

Upgrading from 4.x: `git -C ~/dotfiles pull && ~/dotfiles/install.cmd`, then open a new shell. Python, Ruby and Go now come from mise: zsh no longer loads pyenv or rbenv, and once mise's versions are in, the installer asks whether to remove `~/.pyenv`, `~/.rbenv` and `/usr/local/go`. Move what you built on them by hand first: virtualenvs, gems in rbenv's Ruby, older Pythons (`mise use -g python@<version>`). The pre-commit privacy check turns on with that run; add your own patterns to `~/.config/dotfiles/private-patterns`.

### Added
- CI on every push and pull request (`.github/workflows/checks.yml`): lint (syntax, shellcheck, `packages.yaml`, PowerShell parsing), gitleaks over the whole history, the installer scenarios in fresh Ubuntu 24.04 and 26.04 containers, and the Windows installer's tests on a Windows runner. The same runs locally: `tests/lint.sh` and `tests/run.sh` (scenarios in `tests/scenarios`).
- A privacy check before each commit (`.githooks/pre-commit`, turned on by the installer for this clone): stops a commit that adds a secret (gitleaks), an email address, or a line matching your own patterns in `~/.config/dotfiles/private-patterns`, which stays on your machine.
- `install.cmd --check`: changes nothing, lists what differs from the repo (links, packages a run would install or uninstall, COSMIC settings, the commit hook), exits 1 if anything does.
- kind (local Kubernetes clusters in Docker), autossh (self-reconnecting SSH tunnels), gitleaks.
- Beeper, on a Linux desktop and on Windows (not in WSL). Before installing it, the installer checks the machine for software that could read your chats: Beeper keeps them decrypted in a local database and shows them on screen. It looks for endpoint security (CrowdStrike, SentinelOne, Defender for Endpoint and others), data loss prevention, file-query agents (osquery, Tanium, Velociraptor) and screen monitoring (Teramind, ActivTrak, Hubstaff...). If any are found, it names them and asks first (default no), and remembers the answer until the findings change. It's a generic `private:` key in `packages.yaml`, checked by `linux/monitoring-check` and `windows/monitoring-check.ps1`. On Linux the AppImage is unpacked into `~/.local/opt/beeper` and updated by the installer, keeping Chromium's sandbox on (an AppArmor profile allows the user namespaces it needs on Ubuntu 24.04+; Beeper's own launcher turns the sandbox off).
- rustup with the stable Rust toolchain (rustc, cargo, clippy, rustfmt, rust-analyzer), updated on each run. It was on the owner's machine but set up by hand, so new machines didn't get it.

### Changed
- `packages.yaml` is grouped by what each tool is for (base, shell, files, data, languages, dev, containers, cloud, network, notes and AI, desktop, Hyprland, COSMIC; Windows likewise), under banner comments, and every entry has a comment saying what it's for. The entries themselves are unchanged.
- Python and Ruby versions come from mise instead of pyenv and rbenv: Python 3.11, 3.12 (global) and 3.14, Ruby 3.2, 3.4 (global) and 4.0, prebuilt, so they install in seconds instead of compiling. The newest patch release of each is added on every run, and a global version you set yourself (`mise use -g`) is kept. `.python-version` and `.ruby-version` files still pick the version per project (`MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS` in `zshenv`). The byobu status row finds versions through mise's shims. The uv tools (ptpython, bpython, httpstat) now sit under the `uv` entry; ruby `tools:` go into mise's global Ruby.
- Go comes from mise too: the latest release, under `~/.local/share/mise`, with no sudo. `GOPATH` stays `~/go`, so `go install` tools (gopls) stay where they were. On an existing machine the next run offers to uninstall the old `/usr/local/go`. `zshenv` no longer sets `GOROOT`, and puts mise's shims last on `PATH` so scripts and editors find mise's Go, Python and Ruby.
- carapace completes only commands zsh has no completion for. zsh's own (git, ssh, systemctl, apt, docker...) are richer, so they're kept. For commands neither knows, carapace falls back to zsh's, fish's or bash's (`CARAPACE_BRIDGES`).
- zsh-autosuggestions suggests from history first, then from completion (it was completion only).

### Fixed
- `--no-fx` didn't reach the package step, which kept its spinners.

### Removed
- pyenv and rbenv. On an existing machine, once mise's Python and Ruby are installed, a run asks (separately from other removals) whether to uninstall them, and the old `/usr/local/go`: that deletes their Pythons, Rubies, virtualenvs and gems, so reinstall any you still need with mise (`mise use -g python@3.12`, `gem install`). No keeps them for good, no longer managed by the installer; zsh no longer loads them either way. uv tools built on a pyenv Python that's gone are reinstalled.

## [4.4.0] - 2026-11-25

### Added
- trippy (`trip`), a traceroute + ping TUI, from its GitHub release with `cap_net_raw` so it runs without sudo. Config in `linux/trippy/trippy.toml` (AS names, IP and hostname per hop, SynthWave '84 colours). Its world map and hop locations use MaxMind's free GeoLite2 City database: the installer asks once for a MaxMind account ID and license key (Enter skips) and keeps the database current with geoipupdate on each run.
- SuzieQ (`suzieq-cli`, `suzieq-gui`, `sq-poller`): polls network devices over SSH into a store you can query. Installed with uv on Python 3.10-3.11, with uvloop (SuzieQ needs it but doesn't declare it). The installer writes `~/.suzieq/suzieq-cfg.yml` from `linux/suzieq/suzieq-cfg.yml` with your home directory and timezone filled in; a config you wrote yourself is left alone. Devices to poll go in `~/.suzieq/inventory.yml`, per machine. The `sq-poller` function in `zshrc` makes the poller's workers use SuzieQ's own Python instead of pyenv's.
- rustnet, a network monitor TUI showing connections per process, from its PPA (domcyrus/rustnet).
- sshs, a TUI for picking a host from `~/.ssh/config`, from its GitHub release. The `sshs` alias sets SynthWave '84 pink (sshs takes only Tailwind palette names).
- termscp, a TUI file transfer client (SFTP, SCP, FTP, S3, SMB, WebDAV), from its GitHub release, with a SynthWave '84 theme in `linux/termscp/theme.toml`.
- tldr pages set up by the installer: tealdeer now comes from its GitHub release (Ubuntu 24.04's apt build can't download pages any more), the installer fetches and refreshes the pages each run, and `linux/tealdeer/config.toml` turns on weekly self-updates and SynthWave '84 colours.
- Shell: carapace completions, navi cheatsheets on `Ctrl-G` (with denisidoro/cheats), mise (activated after pyenv/rbenv/nvm), fzf from its GitHub release with `fzf --zsh` key bindings, tmux-fingers on `F12 F`, `kitten icat` (`icat` alias; byobu now allows passthrough).
- Data and logs: jaq, gron, jc, lnav, rare, VisiData.
- Dev: d2, sops + age, step, grpcurl, websocat, usql, kcat, httpstat.
- Kubernetes and cloud: krew with neat, tree, view-secret, node-shell, df-pv and who-can; kubeshark; helm-diff; helmfile; tflint; terraform-docs; infracost; steampipe; granted (`assume` alias).
- Network: asn, globalping, monocle, gnmic, lldpd, RustScan, nmap-formatter, arp-scan, fping, hping3, scamper, grepcidr, mapcidr, ngrep, tcpflow, conntrack, ethtool, pwru, bpftrace, BCC tools, oha; TTP with ntc-templates (the `ntc` function parses show-command output to JSON).
- containerlab, from its release `.deb`; you're added to `clab_admins` so it runs without sudo (next login). `netshoot` and `knetshoot` functions open nicolaka/netshoot in a container's or pod's network namespace.
- Joplin for notes: the terminal app (`joplin`, with its own Node LTS in `~/.local/share/joplin-cli`), the desktop app on a Linux desktop (Joplin's installer, `~/.joplin`) and on Windows (winget). Sync is set per machine in each app.
- Aliases for drop-in replacements: `top`/`htop` → btop, `watch` → viddy, `ncdu` → gdu, `cloc` → scc, `http`/`https` → xh, `tree` → `eza --tree`.
- `packages.yaml`: `extra:` installs more binaries from the same GitHub release archive; krew entries take `tools:` (kubectl plugins); an entry's apt repo is removed along with it.
- COSMIC: the input method in the panel as `EN` / `あ`, like the Hyprland panel's (click switches, right click opens fcitx5's settings). This repo's own small applet (`linux/cosmic/input-applet`), built with cargo by `packages.yaml`: COSMIC's Input Sources applet shows only the keyboard layout, and fcitx5's tray icon only shows among every other tray icon.
- COSMIC: the panel and dock settings: see-through and small, with the applet layout in `linux/cosmic/panel` (status area, input sources, accessibility and tiling applets out; notifications next to the clock).
- Linux desktops: the DepartureMono (retro-futuristic pixel) and Terminess (Terminus) Nerd Fonts, from the Nerd Fonts release, next to FantasqueSansM and JetBrainsMono.

### Changed
- kitty: Departure Mono Nerd Font at 16.5 pt (22 px, where the pixel font is sharp), instead of FantasqueSansM at 14.
- The Hyprland layer (hyprbars, hyprfocus, Hyprspace, hyprshell, wayle, kanshi, wf-recorder; `when: in-hyprland` in `packages.yaml`) is installed and updated only on a run from inside Hyprland, or where `--hyprland` was chosen. From COSMIC or GNOME it's skipped quietly (and kept): no more hyprbars notice or hyprshell update there.
- helm is always this installer's own, in `~/.local/bin`: an older helm installed some other way can't load the current helm-diff plugin. Remove the other one (e.g. `/usr/local/bin/helm`), which comes first on the PATH.
- terraform comes from tenv (`terraform`, `tofu`, `terragrunt` proxies; the version follows each project), not HashiCorp's apt repo. The next run offers to uninstall the apt terraform.

### Removed
- COSMIC: the Hyprland setup's wallpaper as COSMIC's background. skwd-wall (`Super-W`) sets the wallpaper; COSMIC's own background goes back to what it was before (unless changed in Settings since). A setting dropped from `COSMIC_KEYS` now always goes back this way.
- Duplicates of other tools: httpie (xh), ncdu (gdu), cloc (scc), entr (watchexec), bandwhich (rustnet), jless (fx), tcptraceroute (`trip -P tcp`, `mtr --tcp`). The next run offers to uninstall them.

### Fixed
- A desktop's settings and links were removed whenever its programs were missing during a run (e.g. after apt removed them), as if `--no-cosmic` / `--no-hyprland` had been given: COSMIC's shortcuts, panel and theme were reset, and Hyprland's drop-ins unlinked (so its services crashed in COSMIC). Now only `--no-cosmic`, `--no-hyprland` or `--uninstall` remove them; otherwise the installer warns and leaves them.
- Uninstalling an apt package dropped from `packages.yaml` could remove the whole desktop: `apt-get remove -y` takes every package that depends on it, and the old `--adopt` and every install run claimed libraries already there as dependencies (they were passed to `apt-get install`, which marks them as installed by hand). Now packages already installed aren't passed to apt; only packages apt has as installed by hand count as this repo's; a package something else needs is kept as a dependency instead of removed; each removal is simulated and refused if it would take more, or anything essential or of the desktop; and the system-wide `apt-get autoremove` is gone (only what the removal itself left unneeded goes).
- An entry's own apt steps (build tools for hyprbars, wayle, hyprshell, the COSMIC applets; skwd-wall's and containerlab's packages) used `apt-get install` / `apt-get remove` directly, with the same risk. They now go through `linux/apt-deps`: it installs only what's missing and records it, and removes only what it recorded and apt can remove without taking anything else. Uninstalling containerlab also takes you out of `clab_admins`.
- `Alt-Tab` under COSMIC flipped windows at once, instead of showing the switcher, from apps with Japanese input on (VS Code, Claude Desktop and other Electron apps). fcitx5 let go of `Alt` as the app lost focus; the installer now sets its `PersistentVirtualKeyboard` (`~/.config/fcitx5/conf/waylandim.conf`), which stops that. Restart fcitx5 or log in again.
- kitty has Japanese input again: it was turned off as a workaround for the same `Alt-Tab` problem.
- An apt repo added another way too (e.g. with `add-apt-repository`) got a second, conflicting source from the installer ("Conflicting values set for option Signed-By"), and apt stopped working. The installer now uses the existing one, and removes its own copy from an earlier run.

## [4.3.0] - 2026-11-24

### Added
- `install.cmd --hyprland` (Ubuntu 26.04+) installs the Hyprland desktop setup this repo builds on: LinuxBeginnings/Ubuntu-Hyprland and its config Hyprland-Dots, both pinned, with the answers in `linux/hypr/preset.sh`. `--no-hyprland` drops it again with its own uninstaller (keeping kitty, btop and slurp). On a machine that already has it: `--hyprland --adopt` once. The hyprpm plugins build on the next installer run from inside Hyprland.
- Hyprland: Hyprspace (hyprpm plugin) is the workspace overview on tap-`Super` and `Super-A`: click a workspace to go there, drag windows between workspaces. The desktop setup's Quickshell overview is no longer used, and this installer's earlier edit to it (one row of 5) is undone.
- Hyprland: the hyprfocus plugin (from the same repo as hyprbars) flashes the window that gets keyboard focus.
- Hyprland: wayle, a panel (bar, notifications, OSD) to try in place of waybar + swaync. `~/.config/hypr/dotfiles-panel.sh wayle` switches to it, `... waybar` back; the choice holds across logins. Built with cargo from its latest release; config in `linux/wayle/config.toml` (SynthWave '84 palette), its menu button the distro logo in a SynthWave gradient. With it, the volume and brightness keys use wayle's indicator instead of a notification per press, and its audio modules follow headphones being plugged in or out.
- Hyprland: `Ctrl-Alt-Shift-R` starts and stops screen recording of the focused monitor, as in GNOME (`Ctrl-Alt-Shift-A`: an area), into `~/Videos/Screencasts`. `linux/desktop/record.sh`, with wf-recorder and slurp (`packages.yaml`).
- Hyprland: kanshi, monitor layouts that switch when screens are plugged in or out. Its profiles are per machine (`~/.config/kanshi/config`, untracked); without that file it isn't started.
- Hyprland: wallust colour scheme SynthWave-84 (`linux/wallust`), in the desktop setup's theme menu (`Super-T`); it stays through wallpaper changes.
- COSMIC as an opt-in second desktop: `install.cmd --cosmic` (`--no-cosmic` removes it, PPA included). From the community PPA hepp3n/cosmic-epoch, set up like the Hyprland one: its keys (`linux/cosmic/shortcuts.ron`: tap `Super` for the overview, `Super-Space` launcher, `Super-Return` kitty, `Super-Tab` and `Ctrl-Alt-Left/Right` for workspaces, and the rest in `docs/hotkeys.md`), tiling on for every workspace, workspaces side by side, and the SynthWave '84 theme with frosted glass, imported by the installer. Its settings are copied, not linked (COSMIC Settings replaces links); ones changed in Settings are left alone.
- COSMIC: Japanese input (fcitx5 + Mozc, `Ctrl-Space`) as under Hyprland; `Alt-Tab` with live window previews (pivot, built with cargo at a pinned commit; `Ctrl-Alt-Tab` is COSMIC's own); system monitor (sysmon; right click opens btop) and keep-awake (Caffeine) applets in the panel; the Hyprland setup's wallpaper; `Ctrl-Alt-Shift-R` / `Ctrl-Alt-Shift-A` screen recording (wl-screenrec).
- COSMIC: `Super-W` opens skwd-wall, a wallpaper picker that searches Wallhaven and applies what you pick (from its release's .debs, pinned; beta). Its wallpaper service starts only in COSMIC sessions.
- COSMIC: Bluetooth is COSMIC's own panel applet; blueman's tray icon isn't started there (`linux/cosmic/blueman.desktop`).
- `packages.yaml`: `when: hyprland` and `when: cosmic` entries install only on machines that chose that desktop.
- Windows: a wallpaper picker (`windows/wallpapers.ps1`, `Ctrl-Alt-W` or "Wallpapers" in the Start menu): searches Wallhaven (safe-for-work, at least the screen's resolution, optional purple filter), and sets the thumbnail you click as the wallpaper. Downloads go to `Pictures\Wallpapers`. `--uninstall` removes the shortcut and keeps the downloads.
- byobu: `Ctrl-Shift-N` opens a new session (a new group of tabs) in the same folder, from Windows Terminal and kitty (sent as `ESC[110;6u`, like `Ctrl-Shift-T`).
- kitty: frosted glass behind its see-through background (`background_blur`) where the compositor does it (COSMIC; Hyprland blurs on its own).
- Spotify's official app on desktops, from its snap (`packages.yaml`).

### Changed
- byobu: closing the last tab of a session moves the window to another session instead of closing the terminal (`detach-on-destroy off`).
- kitty: no input method (`wayland_enable_ime no`): fcitx5 released `Alt` on its way out of kitty, so `Alt-Tab` from kitty flipped windows instead of showing the switcher. No Japanese typing in kitty; every other app keeps it.
- Hyprland: `~/.local/bin` is on the PATH of everything Hyprland starts (a session from the login screen didn't have it), so tools installed there by `packages.yaml` work from bars, menus and keys.
- waybar's workspace buttons show the workspaces that exist (was always 5), as Hyprspace adds them.
- hyprshell (Alt-Tab, Super-Space) is smaller (`scale = 3`, about 210 x 120 per window on a 1440p screen) and themed by `linux/hyprshell/styles.css`. Super-Space opens mid-screen, with a narrower launcher.

### Fixed
- Hyprland's hypridle, hyprpaper and swaync no longer start in other desktops (Ubuntu enables their services for every session; hypridle ran hyprlock on idle there). A systemd drop-in (`linux/hypr/hyprland-only.conf`) limits them to Hyprland.
- hyprbars is only installed and updated from a run inside Hyprland. From another desktop hyprpm can't tell which plugin commit matches this Hyprland: it built the latest, which can fail to build, and its update failed outright. The installer says when the plugins are still to come.

### Removed
- Terminator: its `packages.yaml` entry and config. kitty is the Linux terminal. The installer removes the old `~/.config/terminator/config` link (putting back any config it had replaced) and offers to uninstall Terminator where it installed it.

## [4.2.0] - 2026-11-22

### Added
- Hyprland (when installed, e.g. by a Hyprland desktop setup on Ubuntu 26.04 with Hyprland 0.55+ from ppa:cppiber/hyprland): `linux/hypr/dotfiles.lua`, loaded from the end of the desktop setup's `UserConfigs/user_keybinds.lua`, adds GNOME habits on top of tiling. `Super-Space` launcher, tap `Super` for the overview, GNOME-style `Alt-Tab`, `Super-Tab` and `Ctrl-Alt-Left/Right` for workspaces, `Alt-F4`, click to focus, minimize and restore (`Super-Shift-U` / `Super-U`, apps' own minimize buttons, a waybar count), and workspace 10 floating. It also starts the dock at login. `linux/hypr/windows.sh` does the window switching and minimizing. Keys in `docs/hotkeys.md`.
- hyprbars title bars (drag, maximize, minimize, close), built with hyprpm. The update step rebuilds them when the compiler changed (e.g. after an Ubuntu upgrade, when an old build crashes Hyprland) and reinstalls their build packages if an upgrade removed them.
- hyprshell (Ubuntu 26.04 on: GTK 4.18+, Hyprland 0.57+): `Alt-Tab` switcher and `Super-Space` overview with launcher, built with cargo; config in `linux/hyprshell/config.toml`.
- Japanese input: fcitx5 + Mozc under Hyprland, and ibus + Mozc on Ubuntu's GNOME with the input-source switch moved to `Ctrl-Space` (`--uninstall` puts the old GNOME settings back). The same key in both.
- kitty is installed on Linux desktops, with `linux/kitty/theme.conf`: SynthWave '84 colours as in Windows Terminal and Terminator, FantasqueSansM Nerd Font Mono 14 (also installed), 0.9 opacity, opening at 134 × 43 cells. It is included from both kitty configs kitty reads, so GNOME and Hyprland look the same.
- VS Code under Hyprland: `"password-store": "gnome-libsecret"` in `~/.vscode/argv.json`, so it finds the keyring.
- ptpython and bpython (pyenv tools), for the `ptpy` and `bpy` aliases.
- `packages.yaml`: `interactive: true` runs a step in the terminal, without the spinner, so a sudo prompt it can't avoid is seen.

### Changed
- Byobu: `Ctrl-Alt-PgUp` / `Ctrl-Alt-PgDn` move the current tab (was `Ctrl-Alt-Left/Right`, which GNOME and Hyprland use to switch workspaces).
- The installer asks for the sudo password once per run, even when a step (hyprpm) drops sudo's cached password.
- `dkc` runs `docker compose` (Compose v2, which `packages.yaml` installs) instead of `docker-compose`.
- kitty: the include line is now `include ~/.config/kitty/dotfiles.conf` (re-running the installer replaces the old one).

### Fixed
- Terminator 2.1.5 (Ubuntu 26.04): the cursor colour and hidden size text use its new option names too.
- `~/.zprofile` mentions `/etc/profile`, so the Hyprland desktop setup no longer appends `source /etc/profile` (which ran byobu's launcher a second time).
- Font uninstalls no longer fail when fontconfig was removed first.
- The desktop setup's waybar opens its wallpaper menu at a path it doesn't ship: the installer links it, so the clicks work.

## [4.1.0] - 2026-11-21

Replaces 3.3.0, 4.0.0 and 4.0.1, which were withdrawn.

### Changed
- **Breaking:** `install.cmd` installs packages by default; `--no-packages` skips them. `--packages` is still accepted and does nothing.
- Byobu: the prefix is `F12` (byobu's emacs mode), so `Ctrl-A` goes to the shell (start of line). Set in the new `linux/byobu/keybindings.tmux`.
- Byobu: `Ctrl-Shift-T` opens a new tab (was `Ctrl-T`); `F2` renames the tab and `F8` opens one (swapped from byobu's defaults). The `Alt-D` popup follows: `F8` new tab, `F2` rename.
- Windows Terminal: `Ctrl-T` opens a new tab, and `Ctrl-Shift-T` is sent through to byobu (as `ESC[116;6u`). `merge.py` now merges `actions` (by id) and `keybindings` (by keys).

### Added
- Terminator (Linux desktops): installed, with a SynthWave '84 config (`linux/terminator/config`) matching Windows Terminal. It opens login shells, so byobu auto-starts.
- kitty (when installed, e.g. by a Hyprland desktop setup): `linux/kitty/dotfiles.conf` is linked and included at the end of `~/.config/kitty/kitty.conf`. It opens login shells (byobu auto-starts), sets `TERM=xterm-256color`, turns off kitty's own shortcuts except copy/paste, and sends `Ctrl-Shift-T` to byobu. Without kitty the step is skipped. `--uninstall` removes the link and the include line.
- JetBrainsMono Nerd Font on Linux desktops (`~/.local/share/fonts`), for Terminator and starship's icons.

### Fixed
- Ctrl-C during the installer: a running step stops too (it used to keep going in the background), the packages step finishes an interrupted dpkg (`dpkg --configure -a`) on the next run, and what was installed before the Ctrl-C is still recorded, so `--uninstall` removes it.

## [3.2.0] - 2026-11-15

### Added
- README Tour: a recording of byobu (tabs, the `Alt-D` popup searching every tab's text), screenshots of the prompt, tabs and `Alt-D`, and a recording of the installer, in `docs/media/` (made in a demo container).

### Fixed
- The installer no longer fails where `$USER` isn't set (containers, cron, some SSH sessions): it uses `id -un`.

## [3.1.3] - 2026-11-15

### Fixed
- README logo renamed to `docs/logo-v2.svg`, so browsers fetch the transparent version instead of a cached one.

## [3.1.2] - 2026-11-15

### Changed
- README logo has a transparent background; its text follows the viewer's light/dark setting.

## [3.1.1] - 2026-11-15

### Changed
- README opens with a centered logo (`docs/logo.svg`): block-letter "dotfiles" in the SynthWave '84 gradient with the description, drawn as shapes so it renders the same in every browser.

## [3.1.0] - 2026-11-15

### Added
- `install.cmd --uninstall --remove-wsl` (Windows): after the normal uninstall, deletes each WSL distro that has `~/dotfiles`, with all its files (asks per distro unless `--yes`), then uninstalls WSL and turns off its Windows feature if no other distro is left. Virtual Machine Platform stays on. Without the switch, WSL and its distros stay; only what the installer added inside them is removed.

## [3.0.0] - 2026-11-15

### Changed
- **Layout:** Linux/WSL files moved to `linux/` (byobu, git, starship, vim, zsh, `install.sh`, `packages.py`), Windows files to `windows/` (`install.ps1`, `terminal/`, `yasb/`). **Existing machines: run `./install.cmd` once after pulling** to re-point the links (old ones are replaced, not backed up) and git's delta include.
- **One installer:** `install.cmd` in the root is a batch file and a shell script in one. Linux/WSL: `./install.cmd`. Windows: `install.cmd`. The bootstrap one-liner moved to `windows/install.ps1`.
- README split into `docs/`: install, hotkeys, software, packages, layout, FAQ, development.

### Added
- `install.cmd --uninstall` (`--yes` to skip questions): uninstalls the packages and apt repos it installed, removes links and plugins, restores the originals from the oldest backup, and undoes the git, Windows Terminal, `.wslconfig` and YASB changes. On Windows it also runs inside each WSL distro with the repo, then cleans up the Windows side.
- YASB from WSL: config in `%USERPROFILE%\.config\yasb`, autostart on, restart on changes (skipped when a Windows clone manages it).
- `docs/hotkeys.md`: keys this repo defines first, then each app's defaults, and the keys byobu takes from apps.
- `docs/software.md`: everything installed, with links. `docs/faq.md`.
- `CLAUDE.md`: rules, release steps, testing and gotchas for AI agents. Contributing policy in the README.

### Fixed
- Plain mode (`--no-fx`) steps no longer read the terminal (vim plugin install could wait on it).

## [2.4.0] - 2026-11-15

### Added
- Installer look: gradient title and section headers; a spinner with elapsed time on each quiet step (apt, GitHub downloads, scripts, winget, git clones, plugins), ending in `✓`/`✗`. A failed step shows its last 20 lines. Check loops show a counter.
- `install.sh --no-fx` (or `NO_FX=1`): plain output with each step's full output; also the default when output isn't a terminal.

### Changed
- `install.sh --packages` asks for the sudo password once at the start and keeps it fresh during the run.

## [2.3.1] - 2026-11-15

### Fixed
- Package uninstall prompt: it never asked and always demanded `--yes` (Python can't open `/dev/tty` read-write in text mode); also affected the Windows prompt.
- Sysinternals Suite installs from the Microsoft Store (`9P7KNL5RWT25`): winget's `Microsoft.Sysinternals.Suite` fails its hash check whenever Microsoft updates the unversioned zip before the manifest.

## [2.3.0] - 2026-11-14

### Added
- Alt-D tab popup covers every session: tabs grouped by session in aligned, themed columns (boxed tab numbers, current tab highlighted), with a preview of the tab's screen or the lines around a text match.
- Alt-D actions on the selected tab: `Ctrl-T` new tab after it, `F8` rename, `Alt-M` move to another or a new session (following it if it was the session's last tab), `Ctrl-W` twice close.
- `bin/fzf-theme`: shared SynthWave '84 fzf colors for the popups; popups get rounded, themed borders.

### Changed
- Tab search text matches must contain the typed words in the line itself (not only in the tab name), and results stay in session order.

## [2.2.0] - 2026-11-14

### Added
- `settings.upgrade` in `packages.yaml` (on): each `--packages` run also does `apt-get upgrade`.
- GitHub release binaries update to their latest release on later runs (installed tag recorded per binary; only binaries in `~/.local/bin`). Existing machines re-download each once.
- `mtrr` alias: `mtr -z -b -r -w -c 10` (report with AS numbers, hostnames and IPs).

### Removed
- trippy (`trip`): its map needs GeoIP data it can't get from the free DB-IP file, and its reports have no AS column. The next `--packages` run offers to uninstall it.

## [2.1.0] - 2026-11-14

Existing machines: run `install.sh --packages` for the new tools.

### Added
- Modern CLI tools: dust, duf, gdu, yazi, broot, ouch, sd, choose, jless, fx, difftastic (`difft`), hexyl, procs, hyperfine, viddy, watchexec, entr, just, scc, gping, trippy (`trip`), doggo, bandwhich. `trip` and `bandwhich` get capabilities so they run without sudo.
- `packages.yaml` GitHub entries can be `.zip`, `.tar.xz` or a bare binary.
- Tab search (`Alt-D`) also searches pane text and scrollback while typing (exact match), jumps to the line in copy mode; `Alt-D` again closes it.
- `Ctrl-Alt-Left`/`Right` move the current tab; `Ctrl-S` saves tabs now.
- Tab bar scrolls to keep the current tab in view when tabs overflow (◀ ▶ markers); names over 24 characters are cut.
- zsh: Ctrl-Left/Right, Home/End, Ctrl-Backspace/Delete, Shift-Tab, Ctrl-X Ctrl-E (lost with Prezto).

### Changed
- `Ctrl-W` closes a tab on a second `Ctrl-W` (or `y`); any other key cancels.
- Search hint moved to the right of the tab bar.
- `VISUAL` is vim.

### Fixed
- Tabs not restored after `wsl --shutdown` when several terminals start byobu at once: `bin/restore-tabs` replaces continuum's restore and restores into the startup session instead of adding one.

## [2.0.0] - 2026-11-14

Existing machines: run `install.sh --packages --adopt` once (so removing a package from `packages.yaml` uninstalls it), then `wsl --shutdown` from Windows (mirrored networking).

### Added
- `packages.yaml`: every package for Linux and Windows in one file. Plain names for apt/winget; maps add an apt repo, a GitHub release binary, an install script, `skip_if`/`update`/`post`/`uninstall` steps, or `when: desktop|wsl`. Read by `packages.py` (Linux, and Windows under WSL) and `install.ps1` (via the `powershell-yaml` module).
- Removing a package from `packages.yaml` uninstalls it on the next run, after a y/N prompt (`--yes` skips it). Only packages the installer installed are removed (record in `~/.local/state/dotfiles/` and `%LOCALAPPDATA%\dotfiles\`); `--adopt` records what's already installed; core packages are never removed. `settings.autoremove` also clears leftover apt dependencies.
- Language tools as `tools:` under `go` (`go install`), `pyenv` (`uv tool install`) and `rbenv` (`gem install`).
- Go: latest official release in `/usr/local/go`, upgraded each run; gopls.
- Ruby: rbenv + ruby-build with Ruby 3.2, 3.4 (global) and 4.0; Ruby version in the byobu status row.
- Tools: nmap, tcpdump, tshark, termshark, iperf3, ipcalc, mtr, dig, gh, kubectx, k9s, stern, lazygit, AWS CLI v2, shellcheck, delta, direnv, btop, ncdu, tldr.
- Windows apps: Wireshark, Nmap, PowerToys, Sysinternals Suite, Everything.
- WSL2 mirrored networking (`networkingMode=mirrored` in `.wslconfig`).
- git uses delta as its pager (`git/delta.gitconfig`, included from `~/.gitconfig`); direnv hook in zsh; vim-terraform.

### Changed
- `install.sh --packages` keeps going when one package fails and lists failures at the end.
- apt repo keys are refreshed every run.
- `install.ps1` installs Git and clones the repo before reading the app list.
- Proxy references removed from the docs.

### Fixed
- `libncursesw5-dev` (virtual on Ubuntu 24.04) replaced by `libncurses-dev`.

## [1.5.0] - 2026-11-13

### Added
- `install.sh --packages` installs Python 3.11, 3.12 and 3.14 (latest patch of each) with pyenv, and sets 3.12 as global if the global is still `system`.

### Changed
- `install.sh --packages` updates an existing `~/.pyenv` (`git pull --ff-only`) so new Python versions can be installed.

## [1.4.1] - 2026-11-13

### Fixed
- `install.sh --packages` refreshes HashiCorp's apt signing key each run (rotated 2026-09), fixing `NO_PUBKEY FC9CA96ACA026560` on `apt-get update`.

## [1.4.0] - 2026-11-13

### Added
- `install.sh --packages`: jq, yq, httpie, cloc, tcptraceroute, whois, bgpq4, socat, ansible (apt); Docker (`docker.io`, `docker-compose-v2`, `docker-buildx`, user added to `docker` group; skipped if Docker is already installed); xh HTTP client, also as `ht`; Claude Code, Codex and OpenCode CLIs.
- Windows: Claude Desktop and OpenCode Desktop (winget), from both `install.ps1` and `install.sh` under WSL.

## [1.3.0] - 2026-11-13

### Added
- `install.ps1` Windows bootstrap: installs Windows Terminal, VS Code, Git, YASB and the Nerd Font; enables WSL2 (resumes after reboot); offers a Debian/Ubuntu distro menu; then runs `install.sh --packages` inside WSL.
- YASB config in `windows/yasb/`, used in place via `YASB_CONFIG_HOME`, autostart on.

## [1.2.2] - 2026-11-13

### Fixed
- `claude`, `uv` and other `~/.local/bin` tools missing in new byobu tabs: PATH moved from `~/.zprofile` to `~/.zshenv`, which every zsh reads.

### Changed
- Byobu tabs start login shells, so `~/.zprofile` runs in each tab. Byobu auto-launch is skipped inside tmux to avoid nesting.

## [1.2.1] - 2026-11-13

### Added
- MIT license.

## [1.2.0] - 2026-11-13

### Added
- Starship prompt: command duration (3s+), background jobs, cached sudo, exit code of failed commands.
- Status row: Kubernetes contexts matching `prod` turn red.
- Byobu browser-style keys: `Ctrl-T` new, `Ctrl-W` close (asks), `Ctrl-PgUp`/`Ctrl-PgDn` prev/next, `Alt-1`..`Alt-9` jump, `Alt-D` fuzzy tab search popup. `Ctrl-T`/`Ctrl-W` pass through to vim.
- Byobu `Ctrl-F7` toggles logging the pane to `~/logs/`.
- Session save/restore across WSL restarts: tmux-resurrect + tmux-continuum (autosave every 15 min, restore on start; byobu's grouped sessions are not saved).
- zsh fzf bindings: `Ctrl-R` fuzzy history, `Alt-C` fuzzy cd, `Ctrl-T` file path outside byobu.
- Installer: `fzf` package, clones tmux plugins into `~/.tmux/plugins`.

### Changed
- Bottom-row clickable hints show the new keys and add a search hint.

## [1.1.0] - 2026-11-13

### Added
- `install.sh --packages` installs VS Code: winget on the Windows host under WSL, Microsoft apt repo on Linux with a desktop session.
- README: VS Code config comes from Settings Sync.

## [1.0.0] - 2026-11-13

### Added
- Initial repo: zsh (antidote, replaces Prezto), Starship prompt and status config, byobu 4-row status bar, vim (vim-plug, replaces pathogen), Windows Terminal settings merge, `install.sh` with backup-then-link.

[9.2.0]: https://github.com/spanthetree/dotfiles/compare/v9.1.1...v9.2.0
[9.1.1]: https://github.com/spanthetree/dotfiles/compare/v9.1.0...v9.1.1
[9.1.0]: https://github.com/spanthetree/dotfiles/compare/v9.0.0...v9.1.0
[9.0.0]: https://github.com/spanthetree/dotfiles/compare/v8.7.1...v9.0.0
[8.7.1]: https://github.com/spanthetree/dotfiles/compare/v8.7.0...v8.7.1
[8.7.0]: https://github.com/spanthetree/dotfiles/compare/v8.6.0...v8.7.0
[8.6.0]: https://github.com/spanthetree/dotfiles/compare/v8.5.0...v8.6.0
[8.5.0]: https://github.com/spanthetree/dotfiles/compare/v8.4.0...v8.5.0
[8.4.0]: https://github.com/spanthetree/dotfiles/compare/v8.3.2...v8.4.0
[8.3.2]: https://github.com/spanthetree/dotfiles/compare/v8.3.1...v8.3.2
[8.3.1]: https://github.com/spanthetree/dotfiles/compare/v8.3.0...v8.3.1
[8.3.0]: https://github.com/spanthetree/dotfiles/compare/v8.2.0...v8.3.0
[8.2.0]: https://github.com/spanthetree/dotfiles/compare/v8.1.1...v8.2.0
[8.1.1]: https://github.com/spanthetree/dotfiles/compare/v8.1.0...v8.1.1
[8.1.0]: https://github.com/spanthetree/dotfiles/compare/v8.0.0...v8.1.0
[8.0.0]: https://github.com/spanthetree/dotfiles/compare/v7.10.0...v8.0.0
[7.10.0]: https://github.com/spanthetree/dotfiles/compare/v7.9.0...v7.10.0
[7.9.0]: https://github.com/spanthetree/dotfiles/compare/v7.8.2...v7.9.0
[7.8.2]: https://github.com/spanthetree/dotfiles/compare/v7.8.1...v7.8.2
[7.8.1]: https://github.com/spanthetree/dotfiles/compare/v7.8.0...v7.8.1
[7.8.0]: https://github.com/spanthetree/dotfiles/compare/v7.7.1...v7.8.0
[7.7.1]: https://github.com/spanthetree/dotfiles/compare/v7.7.0...v7.7.1
[7.7.0]: https://github.com/spanthetree/dotfiles/compare/v7.6.0...v7.7.0
[7.6.0]: https://github.com/spanthetree/dotfiles/compare/v7.5.1...v7.6.0
[7.5.1]: https://github.com/spanthetree/dotfiles/compare/v7.5.0...v7.5.1
[7.5.0]: https://github.com/spanthetree/dotfiles/compare/v7.4.0...v7.5.0
[7.4.0]: https://github.com/spanthetree/dotfiles/compare/v7.3.0...v7.4.0
[7.3.0]: https://github.com/spanthetree/dotfiles/compare/v7.2.0...v7.3.0
[7.2.0]: https://github.com/spanthetree/dotfiles/compare/v7.1.0...v7.2.0
[7.1.0]: https://github.com/spanthetree/dotfiles/compare/v7.0.0...v7.1.0
[7.0.0]: https://github.com/spanthetree/dotfiles/compare/v6.4.0...v7.0.0
[6.4.0]: https://github.com/spanthetree/dotfiles/compare/v6.3.0...v6.4.0
[6.3.0]: https://github.com/spanthetree/dotfiles/compare/v6.2.1...v6.3.0
[6.2.1]: https://github.com/spanthetree/dotfiles/compare/v6.2.0...v6.2.1
[6.2.0]: https://github.com/spanthetree/dotfiles/compare/v6.1.0...v6.2.0
[6.1.0]: https://github.com/spanthetree/dotfiles/compare/v6.0.0...v6.1.0
[6.0.0]: https://github.com/spanthetree/dotfiles/compare/v5.1.1...v6.0.0
[5.1.1]: https://github.com/spanthetree/dotfiles/compare/v5.1.0...v5.1.1
[5.1.0]: https://github.com/spanthetree/dotfiles/compare/v5.0.1...v5.1.0
[5.0.1]: https://github.com/spanthetree/dotfiles/compare/v5.0.0...v5.0.1
[5.0.0]: https://github.com/spanthetree/dotfiles/compare/v4.4.0...v5.0.0
[4.4.0]: https://github.com/spanthetree/dotfiles/compare/v4.3.0...v4.4.0
[4.3.0]: https://github.com/spanthetree/dotfiles/compare/v4.2.0...v4.3.0
[4.2.0]: https://github.com/spanthetree/dotfiles/compare/v4.1.0...v4.2.0
[4.1.0]: https://github.com/spanthetree/dotfiles/compare/v3.2.0...v4.1.0
[3.2.0]: https://github.com/spanthetree/dotfiles/compare/v3.1.3...v3.2.0
[3.1.3]: https://github.com/spanthetree/dotfiles/compare/v3.1.2...v3.1.3
[3.1.2]: https://github.com/spanthetree/dotfiles/compare/v3.1.1...v3.1.2
[3.1.1]: https://github.com/spanthetree/dotfiles/compare/v3.1.0...v3.1.1
[3.1.0]: https://github.com/spanthetree/dotfiles/compare/v3.0.0...v3.1.0
[3.0.0]: https://github.com/spanthetree/dotfiles/compare/v2.4.0...v3.0.0
[2.4.0]: https://github.com/spanthetree/dotfiles/compare/v2.3.1...v2.4.0
[2.3.1]: https://github.com/spanthetree/dotfiles/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/spanthetree/dotfiles/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/spanthetree/dotfiles/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/spanthetree/dotfiles/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/spanthetree/dotfiles/compare/v1.5.0...v2.0.0
[1.5.0]: https://github.com/spanthetree/dotfiles/compare/v1.4.1...v1.5.0
[1.4.1]: https://github.com/spanthetree/dotfiles/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/spanthetree/dotfiles/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/spanthetree/dotfiles/compare/v1.2.2...v1.3.0
[1.2.2]: https://github.com/spanthetree/dotfiles/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/spanthetree/dotfiles/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/spanthetree/dotfiles/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/spanthetree/dotfiles/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/spanthetree/dotfiles/releases/tag/v1.0.0
