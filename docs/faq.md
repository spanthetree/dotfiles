# FAQ

**What does it change on my machine?**
It symlinks configs into `~` (list in [layout](layout.md)), clones a few plugins, installs the tools in [software](software.md). Under WSL it also merges a theme into Windows Terminal, sets mirrored networking in `.wslconfig`, and installs the Windows apps. On a Linux desktop it also sets up kitty, Japanese input, and its layer on Hyprland or COSMIC where they are installed (see [install](install.md#linux--wsl)). Anything it replaces is moved to `~/.dotfiles-backup/<timestamp>/`. Nothing is deleted.

**I don't like it. How do I undo it?**
`install.cmd --uninstall`, on Linux, in WSL, or on Windows (see [install](install.md#uninstall)). It removes the links, plugins and settings, and puts back what was there before the first install. It also uninstalls the packages it installed (it asks first; `--yes` skips the question). Packages that were already on the machine stay. Your default shell stays zsh: `chsh -s /bin/bash` to change it. Then delete the clone. On Windows, add `--remove-wsl` to also delete the WSL distro(s) with the repo, and WSL itself if nothing else uses it. Backups stay in `~/.dotfiles-backup`.

**Does it work on native Linux, not just WSL?**
Yes. `./install.cmd` works the same. Steps for WSL and Windows are skipped. Installing packages needs Debian or Ubuntu (apt). On other distros, the configs still install. Install the tools you want by hand from [software](software.md).

**Can I try Hyprland or COSMIC?**
On Ubuntu with a desktop: `install.cmd --hyprland` (Ubuntu 26.04+) or `install.cmd --cosmic`, then pick it at the login screen. Both get the same keys and SynthWave '84 look. `--no-hyprland` / `--no-cosmic` remove them again. See [install](install.md#hyprland).

**macOS?**
Not supported. The configs mostly work, but installing packages needs apt.

**If I run it inside WSL, does it set up Windows too?**
Yes. From WSL it installs the Windows apps with winget, merges the Windows Terminal theme, and sets `.wslconfig`. Only installing WSL itself needs the Windows side (`install.cmd` from Windows, or the PowerShell one-liner in [install](install.md)).

**Why `install.cmd` on Linux?**
It's one file that works as both a Windows batch file and a shell script. On Linux, `./install.cmd` (or `sh install.cmd`) runs `linux/install.sh`. On Windows, `install.cmd` runs `windows\install.ps1`.

**Why does it ask for my sudo password at the start?**
Steps run behind spinners, where a sudo prompt would be hidden. It asks once and keeps it fresh for the run.

**A step failed. Where's the output?**
A failed step prints its last 20 lines. For everything, run it with `--no-fx`.

**How do I update?**
`git -C ~/dotfiles pull && ~/dotfiles/install.cmd`. Each run also upgrades apt packages and the GitHub-release tools.

**How do I add or remove a tool?**
Edit [`packages.yaml`](../packages.yaml) and re-run `install.cmd`. See [packages](packages.md).

**Does this machine still match the repo?**
`install.cmd --check` lists what differs (links, packages a run would install or uninstall, settings) and changes nothing. A re-run of `install.cmd` fixes most of it.

**How do I use another Python, Ruby or Go version?**
They come from mise. `mise use -g python@3.13` changes the global one; in a project, `mise use python@3.11` (writes `mise.toml`), or a `.python-version` / `.ruby-version` file. `mise ls` shows what's installed. pyenv and rbenv are no longer used.

**How do projects work (mkproject, workon)?**
Projects are git repos under `~/Software`, laid out by ghq as `host/user/repo`; older ones such as `~/Software/git/<name>` count too. virtualenvwrapper's names still work, without virtualenvwrapper:
- `mkproject [-t python|rust|go] <name>` creates `~/Software/github.com/<ghq.user>/<name>`, runs `git init`, and cds into it. `-t python` adds a uv project with its own `.venv` and a `mise.toml` that turns it on when you enter the folder. `install.cmd` asks for your GitHub name (`ghq.user`) once when it isn't set, suggesting `gh`'s login when gh is signed in, and shows it on later runs; or set it yourself: `git config --global ghq.user <name>` (otherwise `$USER`).
- `getproject <owner/repo>` clones a repo into the same layout (`~/Software/github.com/owner/repo`) and cds into it. GitHub repos go through `gh repo clone`: your gh sign-in, so private repos work, and a fork gets an `upstream` remote. It also takes `host/owner/repo` or any clone URL (cloned with git). `getproject <owner/repo> <project>` fills a project you made earlier with `mkproject`, as long as it has no commits yet: `origin` becomes the upstream and its default branch is checked out. A project that already has commits is refused; add the upstream as a second remote instead (`git remote add upstream <url> && git fetch upstream`).
- `workon` (`wo`) opens an fzf picker; `workon <name>` cds straight there. A part of a name works too: one match jumps, several ask with fzf.
- `addproject [dir]` (`setvirtualenvproject`) moves an existing folder in: ghq's layout when it has a git remote, `~/Software/git/<name>` otherwise.
- `rmproject [-f] <name>` (`rmvirtualenv`) deletes the folder after asking. It refuses when there are uncommitted changes or commits on no remote, unless you pass `-f`.
- `lsproject` (`lsvirtualenv`) lists projects; `cdproject` goes to the current repo's root.

Old virtualenvwrapper venvs in `~/Software/.virtualenvs` keep working: `workon` turns a project's old venv on until the project has its own env. `migrate-venv`, run in the project, builds its `.venv` from the old venv's packages (or `uv sync` when there's a `pyproject.toml`), adds `mise.toml`, and offers to delete the old venv. Do it before a distro upgrade changes the system Python those venvs use.

**What are project wikis (workon with a ticket)?**
A project wiki is a markdown repo of your own, cloned under `~/Software` like any other. It catalogs projects and work items (tickets such as `EXAMPLE-12`, or slugs for work without one), and each item can name the repo its work happens in. Then `workon EXAMPLE-12` takes you to that work.
- List your wikis in `~/.config/dotfiles/wikis`, one per line with the repos it takes (see below), or in `PROJECT_WIKIS`, colon-separated, in `~/.zshrc.local`: `export PROJECT_WIKIS=$GHQ_ROOT/github.com/<you>/wiki`. The repo sets neither. With no wiki, `workon` only knows repos.
- Each wiki has an `items.tsv` at its root, which the wiki generates (with its `tools/gen.py`, when it has one). A header, then one tab-separated row per item, `-` for an empty field; `path` is the item's folder in the wiki:
  ```
  id	type	title	repo	path
  EXAMPLE-10	epic	Widgets everywhere	-	projects/EXAMPLE-10-widgets
  EXAMPLE-12	story	Add widget support	github.com/someone/widgets	projects/EXAMPLE-10-widgets/items/EXAMPLE-12-widget-support
  ```
- `workon <query>` stops at the first of these that matches: a repo name exactly, an item id exactly (case ignored), an old venv's name, then a substring (case ignored) of repo paths and of items' ids, titles and repos, not their paths. One hit jumps there; several ask with fzf. `workon` alone picks from every repo and item.
- An item lands in its repo, or in its wiki folder when it has none. `workon -w <item>` always goes to the wiki folder.
- When the item's repo isn't cloned, `workon` offers `getproject` for it; say no and it goes to the wiki folder. A `git/<name>` repo has nothing to clone from, so it goes there without asking.
- After an item, `WORK_ITEM` (its id), `WORK_WIKI` (the wiki's root) and `WORK_ITEM_DIR` (its folder) are exported. Going to a plain repo clears them.
- `cs` starts Claude Code with the item's wiki attached (`--add-dir $WORK_WIKI`): `workon EXAMPLE-12 && cs "start $WORK_ITEM"` begins work with the item's notes in reach.
- `rmproject` and `getproject <repo> <project>` take repos only, never items, so an item can't lead them to a folder.
- To read a wiki in the terminal: `glow -t` in it browses its pages; `glow $WORK_ITEM_DIR/$WORK_ITEM.md` shows the current item.
- To read it in a browser (WSL; on other machines and phones with `firewall=open`, below): open `artifacts url ~/Software` and pick the wiki under **Wikis**, or open the address `artifacts url <wiki folder>` prints. The wiki's folder lists its items above its files, each linked to its page, its `board`, `handoff` and `notes` pages, and its repo (or "not cloned"). Pages show their frontmatter as one line (type, status as a coloured chip, parent, repo, issue), draw ```` ```mermaid ```` diagrams, and end with the pages that link to them. Any Markdown page also gets: `- [ ]` / `- [x]` items as checkboxes with an "n of m done" bar under the title, `> [!NOTE]` (or TIP, IMPORTANT, WARNING, CAUTION) and `> **Warning:**` quotes as coloured callouts, a Contents list of its headings when it has three or more (beside the page on wide screens), and wide tables that scroll on their own. This needs the wiki under `~/Software`.

**How do I use the same wiki from another agent?**
See [shared coding-agent setup](agents.md) for the common start and handoff commands, Codex and OpenCode adapters, migration and rollback.

**How do wikis keep up with my repos and with Claude Code?**
`wiki` (`~/.local/bin/wiki`) does it, from routes in `~/.config/dotfiles/wikis` (per machine, never in the repo). One wiki per line: its folder, then the repos it takes, as ghq paths with shell globs. The first wiki that matches a repo gets it, so a work wiki and a personal one can sit side by side:
```
~/Software/github.com/<you>/wiki      github.com/<you>/* git/notes
~/Software/git.example.com/team/wiki  git.example.com/*
```
To set it up on a machine, new or existing (once per machine):
1. Update dotfiles: `git -C ~/dotfiles pull`.
2. Clone each wiki under `~/Software` (`getproject`), if it isn't there yet.
3. Write `~/.config/dotfiles/wikis`: one line per wiki on this machine, with the repos it takes. Keep work repos out of a personal wiki's patterns: list `git/<name>` repos one by one rather than `git/*` when both kinds live there.
4. In each wiki with a `tools/gen.py`, make it leave out removed items, where it builds `items.tsv` (once per wiki, not per machine): `rows = sorted((p for p in all_pages if p[0].get('status') != 'removed'), key=...)`. Add `removed` to the statuses its `CLAUDE.md` lists.
5. Run the installer (`~/dotfiles/install.cmd`; `--no-packages` is enough): it links `wiki`, adds the Claude Code hooks, then `wiki sync` gives every routed repo a project stub. Review the stubs in the wiki and commit them.

Claude Code sessions started before step 5 don't have the hooks; new ones do.
- A repo you make or clone (`mkproject`, `getproject`, `addproject`) gets a project page in its wiki: a stub with a `<!-- wiki add: not read yet -->` line, which the first Claude Code session on it fills in. `workon` adds repos that got there some other way (`wiki sync`, in the background). Wikis themselves are never added.
- `rmproject` marks the project `status: removed`: its pages stay, but it leaves `items.tsv`, so `workon` no longer offers it. Making or cloning the repo again brings it back.
- The installer adds Claude Code hooks to `~/.claude/settings.json` when you have a wiki, and the wikis' folders to its `additionalDirectories`. A session that starts in a tracked repo, or whose prompt names one (a path, an item id, a repo name), is told to do the wiki's `start`, keep the item's pages current, and write its `handoff` at the end. A session that ends with work done but no handoff gets one from a headless `claude -p` run over its transcript (log: `~/.local/state/dotfiles/wiki-backstop.log`).
- `wiki of <path>` prints what a session should do for a repo; `wiki list` shows the wikis.
- Every wiki shares one schema, `linux/wiki/schema.md` (linked to `~/.config/dotfiles/wiki-schema.md`): its layers, page kinds, frontmatter, operations (`ingest`, `query`, `lint`, `sync`, `start`, `handoff`) and rules. A wiki's `CLAUDE.md` says only what's its own (id format, item types, its tracker and `sync`) and wins where they differ. The Claude rule the installer links (`~/.claude/rules/dotfiles-wikis.md`) points every session at both.
- Changes land in the wiki's working tree. Nothing commits or pushes a wiki for you.
- A wiki with `tools/gen.py` must leave `status: removed` items out of `items.tsv`. Without one, `wiki` edits `items.tsv` itself.
- `install.cmd --uninstall` takes the hooks out again, and so does the installer once you have no wiki.

**What is the artifacts server, and who can see it?**
Under WSL, `artifacts` (a user service) serves `~/Software` over HTTP on port 8765, so pages, reports and notes that tools or Claude Code sessions write there open in a browser: `artifacts url <file>` prints a file's address. Its front page lists recent files by project as rows, newest first, with a preview of the one under the pointer on wide screens (filters: docs, proposals, pages, code, images, tests; the wiki's generated `board.md` files are hidden unless you ask), and your project wikis (the project and wiki lists fold into their headings, folded at first): each wiki's items as a tree of projects and their items, filtered by status, type and last update (open and in-progress shown at first), and its other pages in a second tab. The filters are kept in the address (`#wiki=…&status=open&type=task`), so a filtered view can be bookmarked. Hidden paths (`.env`, `.git`, anything starting with `.`), private ones (a file others can't read, such as a `chmod 600` kubeconfig, or anything in a folder they can't enter) and symlinks out of `~/Software` are never served. To serve it over HTTPS on your own domain, put a reverse proxy in front of port 8765 and write its base address (`https://artifacts.<your domain>`) to `~/.config/dotfiles/artifacts-url` on that machine: `artifacts url` then prints that. The one exception is a linked repo: a symlink in a repo's place (`git/<name>`, `host/owner/<name>`) to a git repo kept elsewhere, such as a game addon that has to live in the game's folder. It is served like any repo, with the same rules inside it, and `wiki` tracks it too.
- **This machine only, by default.** It listens on `127.0.0.1` only, and Windows' Hyper-V firewall keeps other machines out; its browsers reach it at `127.0.0.1` (WSL forwards localhost), the address `artifacts url` prints. To open it to your other machines and phone, put a line `firewall=open` in `~/.config/dotfiles/artifacts` (per machine, never in the repo) and re-run the installer: it opens the port in the Hyper-V firewall for private networks only, never public ones, and the server listens on every interface, and `artifacts url` prints the LAN address. Take the line out and re-run to close it again (the rule is removed).
- **It has no login.** With the port open, anyone who can reach port 8765 can read every other file under `~/Software`, and a VPN into your network (WireGuard, Tailscale) reaches it too. Don't keep secrets in non-hidden files there.
- **Pages run sandboxed.** Everything served from `~/Software` (HTML files, rendered Markdown, listings) gets `Content-Security-Policy: sandbox`, so a page in a repo you cloned can run its own scripts but can't read your other files or the front page's API with them.
- To turn it off: `systemctl --user disable --now artifacts`. `install.cmd --uninstall` removes it and the firewall rule.

**Why wasn't Beeper installed?**
Before installing it, the installer looks for software that can read the machine's files or record its screen (endpoint security, DLP, screen monitoring, as on many work machines). If it finds some, it names it and asks; no, `--yes` and a run with no terminal all mean it isn't installed. The answer is remembered until what's found changes. See [packages](packages.md).

**My commit was stopped by a "privacy check".**
This repo is public, so its pre-commit hook stops commits that add secrets, email addresses, or anything matching your own patterns in `~/.config/dotfiles/private-patterns`. Fix the lines it shows; if they're fine, `git commit --no-verify`. See [development](development.md#privacy-check-before-commits).

**How do I keep an SSH tunnel up?**
`tun bastion -D 1080` (or `-L` / `-R`, as with ssh). It reconnects by itself after a dropped link; Ctrl-C stops it. See [install: SSH](install.md#ssh).

**Can I use my SecureCRT sessions?**
Yes: `install.cmd --sshconfig <file>`, with SecureCRT's Sessions folder or an XML settings export, writes them to `~/.ssh/config.d/securecrt.conf` and includes that in `~/.ssh/config`. `ssh-open` picks from them. See [install: SecureCRT sessions](install.md#securecrt-sessions).

**My SSH session froze when the network dropped.**
The shared SSH settings end a dead connection within about 90 seconds, instead of leaving it frozen. For a long-lived session, run byobu on the far end and reattach.

**Where do my own settings and secrets go?**
`~/.zshrc.local` for machine-only settings, `~/.zsh_secrets.gpg` for tokens. Neither is committed. See [install](install.md#per-machine-files-never-committed).

**Byobu starts in every terminal. How do I stop that?**
`touch ~/.config/byobu/disable-autolaunch`.

**An app's shortcut doesn't work inside byobu.**
Byobu takes some keys first. See [hotkeys: clashes](hotkeys.md#clashes).

**Why does `Ctrl-S` save my tabs instead of freezing the terminal?**
Byobu binds it to save tabs. vim, nano and Claude Code still get it.

**I see boxes instead of icons.**
Your terminal needs a Nerd Font. The Windows installer installs JetBrainsMono Nerd Font and Windows Terminal uses it. On a Linux desktop the installer adds the JetBrainsMono, FantasqueSansM, Departure Mono and Terminess Nerd Fonts, and kitty uses Departure Mono. Elsewhere, install one from https://www.nerdfonts.com and select it in your terminal.

**Can I contribute?**
Only verified bug fixes and interface improvements. For anything else, fork it. See the [README](../README.md#contributing).
