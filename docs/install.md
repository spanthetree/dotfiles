# Install

`install.cmd` in the repo root is the installer for both systems. It is a Windows batch file and a shell script in one: on Linux or WSL it runs `linux/install.sh`, on Windows `windows\install.ps1`.

## Linux / WSL

The installer also installs [project-wiki](https://github.com/spanthetree/project-wiki) and [agents-dotfiles](https://github.com/spanthetree/agents-dotfiles) (project wikis, the artifacts server, and one agent setup for Claude Code, Codex and OpenCode) from their own repos: see the [FAQ](faq.md#where-did-the-wiki-artifacts-and-agent-setup-go-900). Close running agent clients before upgrading. Review the new SessionStart hook in Codex with `/hooks`.

Native Linux or WSL. Installing packages needs Debian/Ubuntu (apt); on other distros only the configs install.

```sh
gh repo clone spanthetree/dotfiles ~/Software/github.com/spanthetree/dotfiles
cd ~/Software/github.com/spanthetree/dotfiles
./install.cmd               # installs tools (Debian/Ubuntu) and links configs
./install.cmd --no-packages # configs only
```

That is ghq's layout, so `workon dotfiles` opens the repo like any other project. The installer links `~/dotfiles` to it, and the configs and the commands below go through that link. A clone in `~/dotfiles` or anywhere else works too: it stays where it is, and the ghq path becomes the link.

Configs are symlinked, so editing `~/.zshrc` etc. edits this repo. Anything already in the way is moved to `~/.dotfiles-backup/<timestamp>/`, never deleted. Re-running is safe.

Update a machine: `git -C ~/dotfiles pull && ~/dotfiles/install.cmd`

| Option | Does |
|---|---|
| `--no-packages` | configs only: skip installing missing tools from [`packages.yaml`](../packages.yaml) and uninstalling removed ones (see [packages](packages.md)) |
| `--adopt` | once per existing machine: treat everything from `packages.yaml` already installed as managed |
| `--yes` | uninstall removed packages without asking |
| `--cosmic` | also install the [COSMIC](https://system76.com/cosmic) desktop, picked at the login screen next to GNOME and Hyprland (see [COSMIC](#cosmic)). Remembered on this machine; `--no-cosmic` drops it and offers to uninstall it |
| `--hyprland` | also install the Hyprland desktop setup (Ubuntu 26.04+; see [Hyprland](#hyprland)), picked at the login screen. Remembered on this machine; `--no-hyprland` drops it and offers to uninstall it. On a machine where it's already installed: `--hyprland --adopt` once |
| `--env <owner/repo>` | this machine's private wiki repo, cloned and used by the agents (see [One wiki per machine](#one-wiki-per-machine---env)). Remembered on this machine; `--no-env` forgets it and keeps the clone |
| `--uninstall` | remove it all (below) |
| `--no-fx` | plain output with each step's full output (also `NO_FX=1`; the default when output isn't a terminal) |
| `--check` | change nothing: list what differs from the repo (missing or replaced links, packages a run would install or uninstall, COSMIC settings changed in Settings, the repo's commit hook). Also compares this checkout, the two agent repos and the selected wiki with their live tracking branches. Uses `git ls-remote` without fetching or prompting. Exits 1 on drift, uncommitted edits or an unknown upstream. If a new commit is missing locally, run `git fetch` in that repo for exact counts. Linux and WSL (from WSL it also checks the Windows apps) |

Output: themed section headers, and a spinner with elapsed time on each step (`✓`/`✗` when done; a failed step shows its last 20 lines). When it installs packages, sudo asks once at the start and stays fresh for the run.

Linux and WSL install the Happier CLI. Run `happier setup` to pair this machine and start its daemon.
If dotfiles previously installed Happier Desktop, the next package run offers to remove it under the normal removal policy. Independently installed copies stay.

Under WSL it also:
- merges the SynthWave '84 scheme and defaults into Windows Terminal's `settings.json` (backup first), and makes this distro the default profile, unless the default is a WSL profile already. Windows Terminal lists a new distro only once it has started after the distro was installed: on a first install, re-run `./install.cmd --no-packages` after opening it
- installs the Herdr app on Windows, and copies its keys and a layout named "dotfiles" into it, with its theme and Projects card, and shows that layout (see [herdr](herdr.md#the-app))
- sets `networkingMode=mirrored` in `%USERPROFILE%\.wslconfig`: WSL shares Windows' network interfaces, so nmap/tcpdump see the real LAN. Also `hostAddressLoopback=true`, so Windows reaches servers in WSL by the PC's own LAN address or name, not just `localhost`. Apply with `wsl --shutdown`
- installs the `windows:` apps with winget, and starts PowerToys if it isn't running
- on a network that re-signs HTTPS (TLS inspection, common on work laptops), where WSL can't verify github.com: shows the root certificate Windows trusts for it and offers to add it to WSL's trusted certificates (`--yes` adds it without asking). Then tools with their own certificate list (uv, Node, the AWS CLI, pip) are pointed at the system's, by `linux/tls-env.sh` from zsh

On a Linux desktop (not WSL) it also:
- installs kitty with this repo's config (`linux/kitty`: SynthWave '84, Terminess Nerd Font, byobu's keys), the JetBrainsMono, FantasqueSansM, Departure Mono and Terminess Nerd Fonts, VS Code, Spotify, and slurp for screen recording
- where Terminator is already installed, links this repo's config for it (`linux/terminator`); your own config is moved to the backup folder and comes back with `--uninstall`
- installs the Herdr app with the same keys and layout as on Windows (see [herdr](herdr.md#the-app))
- installs Beeper, unless software that could read its chats is found: then it asks first (see [packages](packages.md))
- sets up Japanese input with `Ctrl-Space`: ibus + Mozc on GNOME (the input-source switch moves there from `Super-Space`), fcitx5 + Mozc under Hyprland and COSMIC
- adds this repo's layer to Hyprland wherever Hyprland is installed (below), however it got there

On every system it adds three lines at the end of `~/.ssh/config` that include the repo's shared SSH defaults (see [SSH](#ssh) below), points git's pager at delta via `include.path` to `linux/git/delta.gitconfig`, and turns on the privacy check before commits in this repo, project-wiki and agents-dotfiles (`core.hooksPath` in each clone; see [development](development.md#privacy-check-before-commits)). Python, Ruby and Go versions come from mise (`mise use -g python@3.13` changes the global one; `.python-version`, `.ruby-version` and `mise.toml` set one per project).

## One wiki per machine: --env

`./install.cmd --env <owner/repo>` (or `<host>/<owner>/<repo>`) sets up the whole machine and its private [project wiki](https://github.com/spanthetree/project-wiki). On Windows, run it inside WSL. After the packages, it:

1. asks you to sign in to GitHub with `gh`, only when git can't read the repo yet. git then uses that sign-in for https; a credential helper you set up yourself is left alone
2. clones the repo to its ghq path, `~/Software/<host>/<owner>/<repo>`, or fast-forwards a clean clone that's already there
3. writes `~/.config/project-wiki/wikis` (this wiki only, for the repos below) and `~/.config/agents-dotfiles/layer` (the wiki's `agents/` folder: rules, skills and MCP servers added to the shared ones)
4. links `~/.config/dotfiles/private-patterns` to the wiki's `dotfiles/private-patterns`, when it has that file: one list for the [privacy check before commits](development.md#privacy-check-before-commits) on all your machines. A different list already on the machine stays, with a warning

Files you wrote there yourself are backed up first. The choice is kept in `~/.config/dotfiles/env`, so later runs need no flag. If the sign-in or the clone fails, the rest of the machine is still set up, and the next run tries again.

The wiki repo needs `items.tsv` at its root. A `routes` file next to it lists the repos that belong in it, as ghq paths, one per line:

```text
github.com/me/*
git/some-local-repo
```

Without a `routes` file, the patterns this machine already has for that wiki stay; on a new machine there are none.

If another wiki is on the machine, the installer offers to delete its checkout, after showing any git-ignored files that would go with it. It only asks when the remote has everything: a checkout with uncommitted files, unpushed commits, stashes or extra worktrees is kept, and the installer says why. It asks when you pass `--env` or the wiki changes. Without a terminal, or if you just press Enter, it stays.

`--no-env` (and `--uninstall`) forgets the wiki and puts your earlier files back. The clone and the `gh` sign-in stay.

## Hyprland

`install.cmd --hyprland` (Ubuntu 26.04+) installs [LinuxBeginnings/Ubuntu-Hyprland](https://github.com/LinuxBeginnings/Ubuntu-Hyprland) (branch `26.04`): Hyprland from its PPA with waybar, rofi, swaync, hyprlock and the rest, and its Hyprland config [Hyprland-Dots](https://github.com/LinuxBeginnings/Hyprland-Dots). Both are pinned in `packages.yaml` (the `hyprland-desktop` entry), and this repo's Hyprland layer goes on top: `linux/hypr/dotfiles.lua`, hyprbars, hyprfocus, Hyprspace, hyprshell, wayle, kanshi and fcitx5. GDM stays the login screen. Log in to Hyprland and run the installer once more from there: the hyprpm plugins (hyprbars, hyprfocus, Hyprspace) are only built from inside a running Hyprland.

It asks a few questions as it goes: its installer's checklist opens with [`linux/hypr/preset.sh`](../linux/hypr/preset.sh) ticked (its GTK themes, Thunar and Bluetooth; not its SDDM, zsh or AGS overview; NVIDIA setup only where there is an NVIDIA GPU), and its config asks about screen resolution, clock and the like. When the pinned config version moves ahead of the installed one, the next run upgrades it (`copy.sh --express-upgrade`, a few questions again). `--no-hyprland` and `--uninstall` run its own uninstaller, told to leave what this repo also installs (kitty, btop, slurp, `~/.config/kitty`).

The layer works with a Hyprland installed some other way too: its packages (`when: in-hyprland`) install and update on a run from inside a Hyprland session, or wherever `--hyprland` was chosen. From GNOME or COSMIC they are skipped, and stay installed. Its services (hypridle, hyprpaper, swaync) start only in a Hyprland session (`linux/hypr/hyprland-only.conf`), not in GNOME or COSMIC.

## COSMIC

`install.cmd --cosmic` adds System76's COSMIC desktop as a second choice at the login screen. Ubuntu doesn't package it, so it comes from the community PPA [hepp3n/cosmic-epoch](https://launchpad.net/~hepp3n/+archive/ubuntu/cosmic-epoch) (not System76's: report COSMIC-on-Ubuntu bugs there). It brings its own panel, dock, launcher, Alt-Tab, workspace overview and title bars, so the Hyprland additions don't apply to it; it gets the same keys and look instead. From this repo it gets:

- the Hyprland setup's keys, where COSMIC has the action (`linux/cosmic/shortcuts.ron`, listed in [hotkeys](hotkeys.md#cosmic-linuxcosmicshortcutsron-with-installcmd---cosmic))
- tiling on for every workspace, and workspaces side by side (`Super-Y` turns tiling off for one workspace)
- the SynthWave '84 theme with frosted glass (`linux/cosmic/SynthWave-84.ron`), imported by the installer whenever it changes
- `Ctrl-Alt-Shift-R` / `Ctrl-Alt-Shift-A` screen recording (with wl-screenrec, built with cargo)
- Japanese input: fcitx5 + Mozc, `Ctrl-Space`, as under Hyprland (started by `linux/cosmic/fcitx5.desktop`; its environment in `linux/zsh/zprofile`), with `EN` / `あ` in the panel from this repo's own applet (`linux/cosmic/input-applet`; click switches, right click opens fcitx5's settings)
- `Alt-Tab` with live window previews: [pivot](https://github.com/Sigma-studios/pivot), built with cargo at a pinned commit (early software; COSMIC's own switcher while it's missing)
- in the panel: a system monitor ([sysmon](https://github.com/leonardo-panseri/cosmic-ext-applet-sysmon), built with cargo at a pinned commit; numbers in the panel, graphs in its popup, right click opens btop) and keep-awake ([Caffeine](https://github.com/Oussamaberchi/caffeine-cosmic), built with cargo), placed like wayle's on Hyprland
- a wallpaper picker on `Super-W` with a built-in [Wallhaven](https://wallhaven.cc) browser that downloads and applies: [skwd-wall](https://github.com/liixini/skwd-wall), from its release's .debs at a pinned version (beta; its Ubuntu packages are new). It draws the wallpaper itself (its `skwd-walld` service, started only with COSMIC's session) over COSMIC's own background. Its optional AI search models (~1 GB) aren't installed

Its settings are copied into `~/.config/cosmic`, not linked. A setting changed in COSMIC Settings afterwards is left alone, and the installer says so; delete the file and re-run to take the repo's again. `--uninstall` and `--no-cosmic` remove them again. kitty, byobu and the rest are there as on any desktop.

Not possible in COSMIC (late 2026): Hyprland's see-through inactive windows and blur behind every window. COSMIC has no per-window opacity, and blurs only behind apps that ask for it (`ext-background-effect`); kitty asks from 0.46 on, and Ubuntu 26.04 has 0.45.

Known issues (late 2026): fcitx5 can stop responding after the screen is locked and unlocked, and resets Caps Lock / Num Lock (cosmic-epoch [#3475](https://github.com/pop-os/cosmic-epoch/issues/3475), [#3966](https://github.com/pop-os/cosmic-epoch/issues/3966)). `install.cmd --no-cosmic` removes it again, PPA included.

## New Windows machine

From any PowerShell window:

```powershell
irm https://raw.githubusercontent.com/spanthetree/dotfiles/main/windows/install.ps1 -OutFile $env:TEMP\dotfiles.ps1
powershell -ExecutionPolicy Bypass -File $env:TEMP\dotfiles.ps1
```

It asks for admin, then:
1. Installs the `windows:` apps from `packages.yaml` with winget: Windows Terminal, VS Code, Git, Claude Desktop, OpenCode Desktop, PowerToys, Sysinternals, Everything, Wireshark, Nmap and JetBrainsMono Nerd Font. Wireshark/Nmap may show the Npcap setup window: click through it. Starts PowerToys if it isn't running (`Alt-Space` launcher), so it also starts at every sign-in.
2. Clones this repo to `%USERPROFILE%\dotfiles`. Adds a "Wallpapers" Start-menu shortcut (`Ctrl-Alt-W`) for `windows\wallpapers.ps1`, which searches Wallhaven and sets the wallpaper you click.
3. Asks which Debian/Ubuntu distro to install (a re-run uses the one installed already: the one with `~/dotfiles`, or the only Debian/Ubuntu one; `-Distro <name>` picks another), enables WSL2 (reboots once if needed and resumes after sign-in), and installs the distro. Create your Linux user, then type `exit`. If the distro can't verify github.com because the network re-signs HTTPS, it offers to copy the root certificate Windows trusts into it first.
4. Inside WSL, clones this repo to `~/Software/github.com/spanthetree/dotfiles`, links `~/dotfiles` to it (an existing `~/dotfiles` is used as it is), and runs `install.cmd`.

With the repo already cloned on Windows, `install.cmd` from it does the same.

The script installs the `powershell-yaml` module (current user) to read `packages.yaml`. Re-running is safe. Two clones exist: Windows (the wallpaper picker) and WSL (everything else).

## SSH

Your hosts stay in your own `~/.ssh/config`. The installer adds three lines at its end that include two files from [`linux/ssh`](../linux/ssh). They're copied to `~/.ssh` with mode 600, not linked: ssh refuses a config file that others can write, and the repo's files are group-writable under Ubuntu's umask. ssh keeps the first value it finds for each setting, so anything you set yourself wins. `install.cmd --sshconfig` adds two more at the top, for [SecureCRT sessions](#securecrt-sessions).

- **Keepalives for every host** (`dotfiles.conf`): a dead connection is noticed within about 90 seconds and ends, instead of freezing the terminal.
- **Connection reuse, for hosts you tag** (`dotfiles-mux.conf`, OpenSSH 9.4+): a second `ssh`, `scp`, `rsync` or git to the same host opens at once over the first connection, kept 10 minutes after the last session. Turn it on with `Tag mux` under a `Host` block (or `Host *`). It's off by default because network gear often allows one session per connection, and a kept-open connection holds a vty line. `ssh -O exit <host>` closes one.
- **`tun`**: an SSH tunnel that rebuilds itself (autossh), with no shell: `tun bastion -D 1080` (SOCKS proxy), `tun db-jump -L 5432:db.internal:5432`, `tun lab -R 8080:localhost:3000`. It reconnects after a dropped link, stops if the first connection fails (so a wrong password isn't retried), and never shares a connection. Ctrl-C stops it.

### SecureCRT sessions

To use a SecureCRT inventory from Linux or WSL, convert it to SSH config. Then `ssh <Tab>`, scp, rsync, git, `tun` and ansible all know the hosts. A plain `install.cmd` doesn't do this; it reminds you at the end until you have.

```sh
~/dotfiles/install.cmd --sshconfig /mnt/c/Users/<you>/AppData/Roaming/VanDyke/Config/Sessions
~/dotfiles/install.cmd --sshconfig ~/Downloads/SecureCRT-export.xml   # or an XML settings export (File > Export Settings)
ssh-open                                                              # pick hosts (fzf); each opens in a new byobu window
```

On Windows, run it inside WSL: the hosts go to WSL's `~/.ssh`.

- **Where it goes:** `~/.ssh/config.d/securecrt.conf`, mode 600, and never anywhere outside `~/.ssh` (it refuses), so the inventory stays out of the repo. `--sshconfig` includes that file at the **top** of `~/.ssh/config`, so its settings win over your own `Host *`. It does only this, not a whole install.
- **Short hostnames:** sessions often name a device without its domain (`sw1`) and rely on a DNS search domain. When this machine doesn't have one, add `--domain <dns domain>`: names without a dot become `sw1.<domain>`, and IP addresses stay as they are. The domain is noted in the generated file, so later runs keep it; `--domain=` drops it. To find a search domain: `scutil --dns | grep 'search domain'` on a Mac, `resolvectl domain` or `/etc/resolv.conf` on Linux, `ipconfig /all` (DNS Suffix Search List) on Windows, with the VPN connected.
- **Your login:** sessions often leave the username out, so SecureCRT asks. `--user <name>` logs in as name on every session that names no user (a session's own username wins). It goes into the generated file only, not the repo, and later runs keep it; `--user=` drops it. Your own `~/.ssh/config` is the place for a user per folder instead: `Host MEL/*` then `User ...`, below the include.
- **One-way:** SecureCRT stays the source. Re-run `install.cmd --sshconfig <file>` after changing sessions there: it rewrites the file whole, so don't edit it by hand. A file ssh would reject is never written, and the last good one stays.
- **Names:** `folder/sub/name`, with the folders every session shares dropped. The bare `name` also works where it's unique. Characters ssh can't take become `-`: `rtr 1 (old)` is `rtr-1-old`.
- **Converted:** hostname, port, username, key file, and a jump host (the firewall set to a session), through that session's alias with its own settings. Old devices' algorithms (`diffie-hellman-group14-sha1`, CBC ciphers, `ssh-rsa`) are added for the hosts that list them, after the defaults, and only those that this machine's ssh has turned off. `--no-legacy` leaves them out.
- **Not converted:** saved passwords (encrypted), global firewalls (SOCKS/HTTP; a comment marks the host), port forwards, scripts. Telnet and serial sessions go to `~/.ssh/config.d/securecrt.other`. `ssh-open` lists them too and opens telnet ones with `telnet`, if it's installed.
- **ssh-open:** type to filter by folder or name. `Tab` marks several, and `Enter` opens each one in its own byobu window, named after the host. Outside byobu it connects in the same terminal. The preview shows what ssh resolves (`ssh -G`): user, port, jump host, algorithms. Plain `sshs` reads the same hosts, but in a flat list sorted by hostname, one at a time.

### Passwords from 1Password

For devices that take a password, not a key: `ssh-askpass-op` answers ssh's password prompt from 1Password, so there's nothing to copy from the app or the browser.

```sh
ssh-askpass-op --add server.me 'op://Work/Network login/password'   # logins as server.me use this item
ssh-askpass-op --list            # ssh-askpass-op --remove server.me
```

- **The reference:** `op://<vault>/<item>/<field>`. In the 1Password app, the menu next to the password field has **Copy Secret Reference**. `--add` reads it once to check it.
- **What it needs:** the 1Password CLI with the desktop app's CLI integration on (Settings > Developer). On WSL that's the Windows CLI, `op.exe` (`winget install AgileBits.1Password.CLI`), so each unlock is a Windows Hello prompt; on Linux, `op` and the Linux app (its system unlock), or an `op signin` session.
- **Where it's kept:** `~/.config/dotfiles/ssh-askpass` (mode 600) holds only user names and references, on this machine: never the password, never the repo. While it lists anyone, `~/.zshenv` sets `SSH_ASKPASS` and `SSH_ASKPASS_REQUIRE=force` (new shells; `exec zsh` in open ones).
- **What it answers:** a password prompt (password or keyboard-interactive) for a listed user, **once per connection**. When that password is refused, ssh's next prompt comes to the terminal, so a stale password can't use up your attempts and lock the account. Host key questions, MFA codes, key passphrases and other users are asked in the terminal as before.
- `--uninstall` removes the link; the list stays, like your other per-machine files.

## Uninstall

```sh
~/dotfiles/install.cmd --uninstall   # add --yes to skip the questions
```

On Windows, `install.cmd --uninstall` runs this inside every WSL distro that has `~/dotfiles`. Then it removes the Wallpapers shortcut (downloaded wallpapers stay), and uninstalls any Windows apps still recorded (it asks). WSL and its distros stay.

To remove WSL too: `install.cmd --uninstall --remove-wsl` (Windows only). After the steps above, it deletes each distro that has `~/dotfiles`, **with all its files** (it asks for each one, unless `--yes`). If no other distro is left, it also uninstalls WSL and turns off its Windows feature (reboot to finish). Virtual Machine Platform stays on, since Docker Desktop and others use it.

On Linux or in WSL it:
1. Uninstalls the packages this installer installed (it lists them and asks), and the apt repos it added. Under WSL, also the Windows apps it installed. Packages that were already there stay, and so do core ones (git, curl, zsh, python3...).
2. Removes the config links and the plugins it cloned (antidote, tmux-resurrect, tmux-continuum, vim-plug and vim plugins).
3. Puts back what the links replaced, from the oldest backup (from before the first install).
4. Removes the delta include from `~/.gitconfig`, the SSH include lines, `~/.ssh/dotfiles*.conf` and the SecureCRT hosts (`~/.ssh/config.d/securecrt.*`), and turns the repo's pre-commit hook off. Under WSL, it restores Windows Terminal's settings, and `.wslconfig` from before the first install (today's Windows Terminal settings are backed up first). On a desktop it removes the kitty includes, the edits to the Hyprland desktop setup's files (each marked `// dotfiles` or `# dotfiles`), the COSMIC settings and theme (unless changed in COSMIC Settings since), and puts GNOME's input sources back.

Left for you: `chsh -s /bin/bash` if you want another shell, and deleting the clone(s). Backups stay in `~/.dotfiles-backup`.

## Per-machine files (never committed)

| File | For |
|---|---|
| `~/.zshrc.local` | kube contexts, machine-only aliases |
| `~/.config/joplin`, `~/.config/joplin-desktop` | Joplin notes and its sync target and login, set in each app (`joplin config sync.target`) |
| `~/.zsh_secrets.gpg` | tokens; decrypted and sourced at shell start |
| `~/.zsh_secrets` | tokens, unencrypted (keep it `chmod 600`); sourced at shell start, before the `.gpg` one |
| `~/.suzieq/inventory.yml` | devices for SuzieQ to poll (`sq-poller -I ~/.suzieq/inventory.yml`) |
| `~/.config/GeoIP.conf` | MaxMind account ID and license key for trippy's GeoIP data; written by the installer when you enter them |
| `~/.config/byobu/disable-autolaunch` | touch it to stop byobu auto-starting |
| `~/.config/byobu/sidebar-hosts` | ssh hosts whose Claude and Codex sessions the [sidebar](hotkeys.md#byobu-linuxbyobuprofiletmux) lists too, one a line |
| `~/.config/byobu/no-sidebar` | touch it to start byobu without its [sidebar](hotkeys.md#byobu-linuxbyobuprofiletmux) |
| `~/.config/herdr/autolaunch` | touch it to start Herdr instead (see [herdr](herdr.md)) |
| `~/.ssh/config` | your SSH hosts (`Tag mux` turns on connection reuse for one); the installer only adds its three include lines at the end |
| `~/.config/mise/config.toml` | your global Python, Ruby and Go versions (`mise use -g`); the installer sets them only while none is set |
| `~/.config/dotfiles/packages.yaml` | this machine's own Linux package list; replaces the repo's file (an empty file installs none). See [packages](packages.md) |
| `~/.config/project-wiki/`, `~/.config/agents-dotfiles/` | wiki routes and artifacts settings; per-machine skill, MCP and plugin lists. See those repos' install docs |
| `~/.config/dotfiles/env` | this machine's wiki repo, saved by `--env` (see [One wiki per machine](#one-wiki-per-machine---env)) |
| `~/.config/dotfiles/private-patterns` | your own patterns for the pre-commit privacy check: name, email, hostnames, employer, internal domains (one regex per line). With `--env`, a link to the wiki's list |
| `~/.local/state/dotfiles/private.json` | your answers to "install anyway?" for Beeper on a monitored machine (Windows: `%LOCALAPPDATA%\dotfiles\private.json`); delete to be asked again |

## VS Code

`install.cmd` installs it (Windows host under WSL; Linux only with a desktop). Settings, extensions, keybindings and theme come from VS Code Settings Sync: sign in with GitHub. WSL extensions install automatically from the `remote.defaultExtensionsIfInstalledLocally` list in synced settings.
