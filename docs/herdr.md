# Herdr

[Herdr](https://github.com/herdrdev/herdr) set up to feel like this repo's byobu, in the terminal and as a desktop [app](#the-app). In the terminal byobu is the default: Herdr starts by itself only on a machine where you ask for it.

- **Turn it on for new terminals:** `touch ~/.config/byobu/disable-autolaunch ~/.config/herdr/autolaunch`
- **Back to byobu:** `\rm -f ~/.config/byobu/disable-autolaunch ~/.config/herdr/autolaunch`
- **One terminal without either:** set `BYOBU_DISABLE=1`, for example `BYOBU_DISABLE=1 zsh -l`.

A running byobu isn't touched by either command: `byobu` attaches to it. If Herdr is missing, fails or is gone within a second, the terminal goes on to a plain shell. After an update of Herdr, a server still running the old version can refuse new terminals: `herdr server stop` ends it (and what runs in its tabs), and the next terminal restores the tabs.

## Files

| File | Does |
|---|---|
| `linux/herdr/config.toml` | colours, tab row, keys |
| `linux/herdr/kit.py` | what settings can't do: starting it, the two status rows, `Ctrl-PgUp`/`PgDn`, `Alt-PgUp`/`PgDn` and `Alt-9`, swapping and breaking out panes, tab names, `Alt-D`, `Ctrl-W`, `Ctrl-S`, logging, hints |
| `linux/herdr/plugin/` | Herdr plugin that starts the tab names and holds the `Ctrl-W` prompt |

## The status rows

Herdr's own bar is one row of plain text, so `kit.py launch` draws two rows itself. It tells Herdr that the terminal is two rows shorter and paints below it, from byobu's own status scripts and in their colours. A click on a hint there sends Herdr the matching key. In a terminal of fewer than 10 rows they're left out.

## The app

The Herdr app is a separate program from the `herdr` in the terminal, with its own settings. The installer installs it on Windows (from WSL) and on a Linux desktop, with Herdr's own installer. It also adds a layout named "dotfiles": SynthWave '84 colours, 8 px between panes, and Spaces, [Projects](#the-projects-card) and Agents as cards of their own beside the terminal. The first install shows that layout; `Ctrl-Shift-L` in the app switches to another.

- **Keys:** `linux/herdr-app/keys.json`, close to byobu's: `Ctrl-Shift-T` or `F8` new tab, `Alt-1`…`Alt-9` and `Ctrl-PgUp`/`PgDn` switch tabs, `Ctrl-F2` / `Shift-F2` split, `Shift-arrows` move between panes, `Alt-D` finds, `F6` closes the window. They replace the app's `keys.json`, and keep the old one in `~/.dotfiles-backup`.
- **Per machine:** zoom, sounds and the WSL distro aren't touched. The theme and the gaps in the `main` layout are set only where you haven't chosen any. Usage telemetry is on by default: Settings > Privacy.
- **Changing the layout:** edit it in `linux/herdr-app/` and re-run the installer. It replaces the app's copy, and keeps an edited one in `~/.dotfiles-backup`. The theme and the Projects card's mod are copied the same way. The layout started as a copy of Herdr 0.1.21's own `main`, so later changes to `main` don't reach it.
- **Updates:** the app updates itself.
- **Needs:** 64-bit x86 on Windows; a working Vulkan driver on Linux.
- **Uninstall:** `--uninstall` removes the app if this installer installed it, and the layout, theme and mod, and puts your earlier keys back. `herdr-core` stays, as terminals run in it: close them, then delete `~/.local/bin/herdr-core` and `~/.local/bin/hc`, or `%LOCALAPPDATA%\Programs\herdr-core` on Windows.

### The Projects card

Every project with Claude Code's Remote Control, on this computer and on each machine connected in the app (Settings > Machines), with its Claude sessions underneath. A project is listed when it has a running `claude-rc@<folder>` user service (`claude remote-control`, kept running by systemd; this repo doesn't set those up), or a session with Remote Control on. It reads them every 10 seconds while the window is visible. Nothing is installed on the other machines.

| On | Does |
|---|---|
| the arrow in the "Projects" row | collapse all projects, or expand everything when none is open |
| a machine | fold or unfold its projects; shown when there is more than one |
| a project | fold or unfold its sessions |
| `+` on a project | new session: `claude --remote-control` in a new tab there, on the project's machine |
| a session | show its terminal if it runs in Herdr, otherwise open it on claude.ai |
| the terminal button, on an idle session started remotely | continue in Herdr: copies `/herdr-teleport` and opens the session on claude.ai, where you paste it. Needs that skill, from [agents-dotfiles](https://github.com/spanthetree/agents-dotfiles) |
| the arrow button | open on claude.ai |

- **Marks:** a spinner is working, "Needs you" is waiting for an answer, a ring is idle.
- **Needs:** `python3`, `claude` and systemd user services on each machine, in WSL when the app is on Windows.
- **Not shown:** closed sessions, and Codex. byobu's [sidebar](hotkeys.md#byobu-linuxbyobuprofiletmux) lists both.

## Compared with byobu

| byobu | In Herdr | |
|---|---|---|
| `Ctrl-Shift-T`, `F8` new tab in the same folder | same | same |
| `Ctrl-Shift-N` new session | new workspace, in the same folder | same |
| `F2` rename, `Ctrl-PgUp`/`PgDn` switch, `Ctrl-Shift-PgUp`/`PgDn` move, `Alt-1`…`Alt-9` | same | same |
| `F12` prefix, F-keys, split, zoom and pane keys | the common ones, in `config.toml` | same |
| `Ctrl-F3`/`F4`, `F12 {` `}` swap panes; `Alt-F11`, `F12 !` pane to its own tab; `F12 X` asks before closing | same | same |
| `Alt-PgUp`/`PgDn` scroll | same: opens copy mode, `Q` leaves it | same |
| `Ctrl-W` twice closes, or goes to vim | same, in a popup | same |
| Tabs named after the program, numbered boxes, your own names kept | same | same |
| Each terminal has its own current tab | same | same |
| Mouse, tabs in the current folder | same | same |
| Tabs, names, folders and splits back after a restart | same; programs aren't restarted | same |
| `Alt-D` list, search in all text, preview, new, rename, move, close | same; a split tab moves as columns, a hit in the other half of a split moves every terminal, and closing the tab you're on closes the list | nearly |
| Status in colour: git, languages, kube, AWS, virtualenv, OS, host, CPU, RAM, disk, clock, red for `prod` | same, each terminal for its own pane | same |
| Clickable key hints left and right | same; `search` is in the bottom row. In a narrow terminal the machine's numbers give way first | same |
| Four rows: blank, tabs, status, hints | three: tabs, status, hints. Session name and pane count are in the status row | nearly |
| Boxed tabs, each with its own colours | Herdr's plain tab row | different |
| Yellow tab on activity | `●` after the name; a tab open in another terminal can get it too | different |
| `F12 F` hints on the screen itself | the same finds as a list in a popup, one letter copies | different |
| `Ctrl-F7` logs a pane's raw output | logs finished lines as plain text; little from full-screen programs, and it stops when the pane's history is full | different |
| 20,000 lines of history | 28 MB, about 20,000 lines of 150 columns | different |
| `Ctrl-S` saves the tabs | Herdr saves by itself, so it only says so; vim, nano and Claude Code still get the key | different |
| Popups in one terminal | shown in every terminal attached to Herdr | different |
| Closing the last tab ends the session | opens a new one; `F6` leaves | different |
| Pulsing current tab | steady pink | missing |
| `F12 J` jump to a hint | none | missing |
| Synchronised panes, ready-made layouts | none | missing |

On WSL, text selected with the mouse may not reach the clipboard ([herdr#4341](https://github.com/herdrdev/herdr/issues/4341)): hold `Shift` while dragging.
