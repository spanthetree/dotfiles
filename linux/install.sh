#!/usr/bin/env bash
# Linux/WSL installer (run it through ../install.cmd): symlinks configs into $HOME. Safe to re-run.
#   ./install.cmd             install missing tools from packages.yaml, uninstall removed ones (Debian/Ubuntu),
#                             link configs, bootstrap antidote + vim-plug, patch Windows Terminal (WSL)
#     --no-packages  skip the packages step (configs only)
#     --adopt   once per existing machine: treat everything already installed from packages.yaml as managed
#     --yes     uninstall removed packages without asking
#     --cosmic  also install the COSMIC desktop (kept on later runs); --no-cosmic drops it again
#     --hyprland  also install the Hyprland desktop setup (Ubuntu 26.04+; kept on later runs); --no-hyprland drops it
#     --env <owner/repo>  this machine's private wiki repo (<host>/<owner>/<repo> off GitHub): clone it, use its
#                             routes and its agents/ (kept on later runs); --no-env forgets it, the checkout stays
#   ./install.cmd --uninstall remove it all: links, plugins, settings, packages it installed (asks); restores backups
#   ./install.cmd --no-fx     plain output, no spinners (also off when output isn't a terminal, or NO_FX=1)
#   ./install.cmd --check     change nothing: report what differs from this repo (links, packages, settings);
#                             exits 1 when something does
#   ./install.cmd --sshconfig <file>  only this: SSH hosts from SecureCRT (its Sessions folder or an XML settings
#                             export) into ~/.ssh/config.d/securecrt.conf, included first in ~/.ssh/config. Re-run
#                             it after changing sessions in SecureCRT. With --domain <dns domain>, short hostnames
#                             get that domain; with --user <name>, sessions without a username log in as name (both
#                             kept for later runs)
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"  # the repo, wherever its clone is
# The path links are made through: ~/dotfiles when it leads here, so they're the same whichever path this runs from
DOT=$REPO; [[ $HOME/dotfiles -ef $REPO ]] && DOT=$HOME/dotfiles
BACKUP="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"
PACKAGES=1
UNINSTALL=0
CHECK=0
PKG_FLAGS=()
# A desktop's settings and links are removed only when asked (--no-cosmic / --no-hyprland, or --uninstall), never
# because its programs are missing: an apt mishap that removed COSMIC mid-run once also wiped its settings.
DROP_COSMIC=0 DROP_HYPRLAND=0
ENV_REPO='' ENV_FLAG=0 NO_ENV=0
env_repo() {  # env_repo <[host/]owner/repo>: with its host; fails when it isn't one
  local s='[A-Za-z0-9_][A-Za-z0-9_.-]*'
  if [[ $1 =~ ^$s/$s$ ]]; then printf 'github.com/%s' "$1"
  elif [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9.-]*/$s/$s$ ]]; then printf '%s' "$1"
  else echo "--env needs a wiki repo, <owner>/<repo> or <host>/<owner>/<repo>, not '$1'" >&2; return 2; fi
}
SSHCONFIG='' SSHOPTS=()  # SSHOPTS: --domain/--user, passed to securecrt2ssh
while (($#)); do
  arg=$1; shift
  case $arg in
    --sshconfig) (($#)) || { echo "--sshconfig needs a file: SecureCRT's Sessions folder or an XML export" >&2; exit 2; }
      SSHCONFIG=$1; shift ;;
    --sshconfig=*) SSHCONFIG=${arg#*=} ;;
    --domain) (($#)) || { echo "--domain needs a DNS domain, as in --domain corp.example.com" >&2; exit 2; }
      SSHOPTS+=(--domain "$1"); shift ;;
    --domain=*) SSHOPTS+=(--domain "${arg#*=}") ;;
    --user) (($#)) || { echo "--user needs a user name" >&2; exit 2; }
      SSHOPTS+=(--user "$1"); shift ;;
    --user=*) SSHOPTS+=(--user "${arg#*=}") ;;
    --packages) ;;  # the default now; kept so older commands still work
    --no-packages) PACKAGES=0 ;;
    --adopt|--yes|--cosmic|--no-cosmic|--hyprland|--no-hyprland) PKG_FLAGS+=("$arg")
      case $arg in --no-cosmic) DROP_COSMIC=1 ;; --no-hyprland) DROP_HYPRLAND=1 ;; esac ;;
    --env) ENV_REPO=$(env_repo "${1:-}") || exit 2; ENV_FLAG=1; shift ;;
    --env=*) ENV_REPO=$(env_repo "${arg#*=}") || exit 2; ENV_FLAG=1 ;;
    --no-env) NO_ENV=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --check) CHECK=1 ;;
    --no-fx) export NO_FX=1 ;;  # exported: packages.py draws its own spinners
    -h|--help) sed -n '2,21s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

log()  { printf '  \033[38;2;54;249;246m›\033[0m %s\n' "$*"; }
warn() { printf '  \033[38;2;254;222;93m▲\033[0m %s\n' "$*" >&2; }
# shellcheck source=install-fx.sh
. "$DOT/linux/install-fx.sh"
have() { command -v "$1" >/dev/null 2>&1; }
is_wsl() { grep -qi microsoft /proc/version 2>/dev/null; }
# hyprpm and hyprctl find Hyprland through HYPRLAND_INSTANCE_SIGNATURE. A shell that outlived a Hyprland restart
# (byobu's server keeps the environment it started with) names a dead instance, and hyprpm then fails with
# "failed to get the current hyprland version". Use the running instance instead (none: plugins load at login).
fix_hypr_signature() {
  [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && have hyprctl || return 0
  hyprctl version >/dev/null 2>&1 && return 0
  local d
  for d in "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"/hypr/*/; do
    [[ -S $d.socket.sock ]] || continue
    if HYPRLAND_INSTANCE_SIGNATURE=$(basename "$d") hyprctl version >/dev/null 2>&1; then
      export HYPRLAND_INSTANCE_SIGNATURE; HYPRLAND_INSTANCE_SIGNATURE=$(basename "$d"); return 0
    fi
  done
  unset HYPRLAND_INSTANCE_SIGNATURE
}
# byobu's server keeps the environment it started with, so after pyenv, rbenv or /usr/local/go are removed (mise
# replaced them) its new tabs still get their variables and PATH entries. zshenv drops them in zsh; this fixes the
# server itself, for everything else it starts.
fix_tmux_env() {
  have tmux && tmux has-session 2>/dev/null || return 0
  local d e v p changed=0 gone=() parts=() keep=()
  for d in "$HOME/.pyenv" "$HOME/.rbenv" /usr/local/go; do [[ -d $d ]] || gone+=("$d"); done
  ((${#gone[@]})) || return 0
  for v in $(tmux show-environment -g | sed -n 's/^\(\(PYENV\|RBENV\)_[A-Za-z0-9_]*\)=.*/\1/p'); do
    [[ $v == PYENV_* && -d $HOME/.pyenv || $v == RBENV_* && -d $HOME/.rbenv ]] && continue
    tmux set-environment -g -u "$v"; changed=1
  done
  if p=$(tmux show-environment -g PATH 2>/dev/null) && [[ $p == PATH=* ]]; then
    IFS=: read -ra parts <<<"${p#PATH=}"
    for e in "${parts[@]}"; do
      for d in "${gone[@]}"; do [[ $e == "$d"/* ]] && continue 2; done
      keep+=("$e")
    done
    if ((${#keep[@]} < ${#parts[@]})); then tmux set-environment -g PATH "$(IFS=:; echo "${keep[*]}")"; changed=1; fi
  fi
  ((changed)) && log "byobu: new tabs no longer get pyenv/rbenv/old Go settings (open shells: exec zsh -l)"
  return 0
}
# A running byobu keeps its old keys and look until its config is read again: do what F5 does
reload_byobu() {
  have tmux && tmux show-environment -g BYOBU_CONFIG_DIR >/dev/null 2>&1 || return 0
  tmux source-file /usr/share/byobu/profiles/tmuxrc >/dev/null 2>&1 || true  # fails on an optional file that is missing
  log "byobu: reloaded in the running sessions"
}
mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"
fix_hypr_signature  # before anything runs hyprpm or hyprctl

# Move $1 into the backup dir, keeping its path relative to $HOME. Never deletes.
backup() {
  local rel="${1#"$HOME"/}"
  mkdir -p "$BACKUP/$(dirname "$rel")"
  mv "$1" "$BACKUP/$rel"
  log "backed up ~/$rel -> $BACKUP/$rel"
}

# ours <path>: a link into this repo, by either of its paths (it may dangle)
ours() { [[ -L $1 && ($(readlink "$1") == "$DOT/"* || $(readlink "$1") == "$REPO/"*) ]]; }

# The repo's place among the projects: $GHQ_ROOT/<host>/<owner>/<repo>, from its origin (so a fork gets its own).
# Prints nothing without a remote like that, or for a clone kept somewhere else under $GHQ_ROOT.
project_path() {
  local root=${GHQ_ROOT:-$HOME/Software} s
  have git && s=$(git -C "$REPO" remote get-url origin 2>/dev/null) || return 0
  s=${s#*://}; s=${s#*@}; s=${s%/}; s=${s%.git}; s=${s/://}
  [[ $s =~ ^[A-Za-z0-9.-]+(/[A-Za-z0-9_.-]+){2,}$ && $s != *..* ]] || return 0
  [[ $root/$s -ef $REPO || $REPO != "$root"/* ]] || return 0
  printf '%s' "$root/$s"
}
# ~/dotfiles and the ghq path both lead to this clone, whichever one it is in; the other gets a link. Never moves or
# replaces a clone: when something else is there, it says so.
link_repo() {
  local d=$HOME/dotfiles
  if [[ ! -e $d ]]; then ln -sfn "$REPO" "$d"; log "linked ~/dotfiles -> $REPO"; fi
  if [[ $d -ef $REPO ]]; then DOT=$d; else warn "$d isn't this repo ($REPO): left as it is"; fi
}
link_project() {  # after packages: ghq comes from there
  have ghq || return 0
  local p; p=$(project_path)
  [[ -n $p && ! $p -ef $REPO ]] || return 0
  if [[ -e $p ]]; then warn "ghq: $p isn't this repo ($REPO), so workon opens that one: left as it is"; return 0; fi
  mkdir -p "$(dirname "$p")"; ln -sfn "$REPO" "$p"
  log "ghq: linked $p -> $REPO (workon $(basename "$p"))"
}
unlink_repo() {
  local l
  for l in "$HOME/dotfiles" "$(project_path)"; do
    [[ -L $l && $l -ef $REPO ]] || continue
    command rm -f "$l"; log "unlinked ${l/#$HOME/\~}"
  done
}

# link <path in repo> <destination>
link() {
  local src="$DOT/$1" dest="$2"
  [[ -L $dest && $(readlink "$dest") == "$src" ]] && return 0
  if ours "$dest"; then command rm -f "$dest"  # from an older layout, or through the repo's other path
  elif [[ -e $dest || -L $dest ]]; then backup "$dest"; fi
  mkdir -p "$(dirname "$dest")"
  ln -s "$src" "$dest"
  log "linked $dest"
}

# ---------------------------------------------------------------- sudo
# One password for the whole run. Asked now, then kept fresh: steps run behind spinners, where a prompt would hide.
# Some tools drop sudo's cached password when they're done (hyprpm runs `sudo -k`), so the next step would ask again;
# for this run a `sudo` first in PATH ignores that, and the cache is dropped once, at the end.
SUDO_SHIM=
sudo_session() {
  [[ $EUID -ne 0 && -z $SUDO_SHIM ]] || return 0
  local real; real=$(command -v sudo)
  sudo -v
  SUDO_SHIM=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-sudo.XXXXXX")
  printf '%s\n' '#!/bin/sh' \
    '# dotfiles installer (this run only): keep the cached password; see sudo_session in linux/install.sh' \
    'case "$1" in -K|--remove-timestamp) exit 0 ;; -k|--reset-timestamp) shift; [ $# -eq 0 ] && exit 0 ;; esac' \
    "exec $real \"\$@\"" > "$SUDO_SHIM/sudo"
  chmod 755 "$SUDO_SHIM/sudo"
  export PATH="$SUDO_SHIM:$PATH"
  trap 'sudo_end; fx_exit' EXIT
  ( while sleep 50; do kill -0 $$ 2>/dev/null || exit; "$real" -n true; done ) >/dev/null 2>&1 &
}
sudo_end() {
  [[ -n $SUDO_SHIM ]] || return 0
  PATH=${PATH//"$SUDO_SHIM:"/}; hash -r  # the real sudo again (bash remembered the shim's path)
  command rm -rf "$SUDO_SHIM"; SUDO_SHIM=
  sudo -k  # what those tools asked for
}

# ---------------------------------------------------------------- packages
install_packages() {
  if ! have apt-get; then
    warn "packages: supports Debian/Ubuntu only; install what you need from packages.yaml by hand"
    return 0
  fi
  local sudo=()
  if [[ $EUID -ne 0 ]]; then
    sudo=(sudo)
    sudo_session
  fi
  # packages.py needs the system python3 + PyYAML (not mise's python) to read packages.yaml, and gpg for apt repo keys
  if ! /usr/bin/python3 -c 'import yaml' 2>/dev/null || ! have gpg; then
    spin "apt update" "${sudo[@]}" apt-get update -qq
    spin "python3-yaml, gnupg" "${sudo[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3 python3-yaml gnupg
  fi
  # a Ctrl-C mid-install leaves dpkg half done, and apt refuses to run until it is finished
  if [[ -n $(ls -A /var/lib/dpkg/updates 2>/dev/null) ]]; then spin "dpkg --configure -a" "${sudo[@]}" dpkg --configure -a; fi
  /usr/bin/python3 -I "$DOT/linux/packages.py" linux "${PKG_FLAGS[@]}"
  is_wsl && have winget.exe && /usr/bin/python3 -I "$DOT/linux/packages.py" windows "${PKG_FLAGS[@]}"
  is_wsl && have powershell.exe && start_powertoys

  if [[ $(getent passwd "$(id -un)" | cut -d: -f7) != */zsh ]]; then
    log "default shell -> zsh"
    "${sudo[@]}" chsh -s "$(command -v zsh)" "$(id -un)"
  fi
}

# ---------------------------------------------------------------- configs
retire_old_setup() {
  # Prezto-era links that the new zsh setup doesn't use
  local f
  for f in .zlogin .zlogout .zpreztorc; do
    [[ -L $HOME/$f && $(readlink "$HOME/$f") == */.zprezto/* ]] && backup "$HOME/$f"
  done
  # Old pathogen vim repo; vim-plug manages ~/.vim/plugged now
  if [[ -d $HOME/.vim/bundle && -d $HOME/.vim/.git ]]; then backup "$HOME/.vim"; fi
  retire_split
  return 0
}
# dotfiles 9.0.0 moved project wikis, artifacts and the agent setup to repos of their own (packages.yaml:
# project-wiki, agents-dotfiles), whose install.sh links these again from their checkout. Any still pointing into
# this repo would dangle: remove them. Runs after packages, so the new links are already in place.
SPLIT_LINKS=(.local/bin/artifacts .config/systemd/user/artifacts.service .claude/rules/dotfiles-artifacts.md
  .agents/rules/house.md .local/bin/agent-mcp .config/opencode/plugins/agent-wiki.js
  .config/systemd/user/happier-daemon.default.service.d/90-agent-path.conf .agents/rules/artifacts.md
  .agents/rules/wiki.md .local/bin/agent-wiki .local/bin/wiki .claude/rules/dotfiles-wikis.md
  .config/dotfiles/wiki-schema.md)
retire_split() {
  local f
  for f in "${SPLIT_LINKS[@]}"; do unlink_ours "$HOME/$f"; done
}
# repo path, then where it is linked under $HOME
LINKS=(
  linux/zsh/zshrc                     .zshrc
  linux/zsh/zshenv                    .zshenv
  linux/zsh/zprofile                  .zprofile
  linux/zsh/zsh_aliases               .zsh_aliases
  linux/zsh/projects.zsh              .zsh_projects
  linux/zsh/zsh_plugins.txt           .zsh_plugins.txt
  linux/starship/starship.toml        .config/starship.toml
  linux/starship/starship-status.toml .config/starship-status.toml
  linux/byobu/profile.tmux            .config/byobu/profile.tmux
  linux/byobu/color.tmux              .config/byobu/color.tmux
  linux/byobu/keybindings.tmux        .config/byobu/keybindings.tmux
  linux/byobu/backend                 .config/byobu/backend
  linux/byobu/bin                     .config/byobu/bin
  linux/herdr/config.toml             .config/herdr/config.toml
  linux/herdr/kit.py                  .config/herdr/kit.py
  linux/herdr/plugin                  .config/herdr/plugin
  linux/vim/vimrc                     .vimrc
  linux/trippy/trippy.toml            .config/trippy/trippy.toml
  linux/termscp/theme.toml            .config/termscp/theme.toml
  linux/tealdeer/config.toml          .config/tealdeer/config.toml
  linux/kitty/dotfiles.conf           .config/kitty/dotfiles.conf
  linux/kitty/theme.conf              .config/kitty/theme.conf
  linux/terminator/config             .config/terminator/config
  linux/hypr/dotfiles.lua             .config/hypr/dotfiles.lua
  linux/hypr/windows.sh               .config/hypr/dotfiles-windows.sh
  linux/desktop/record.sh             .config/hypr/dotfiles-record.sh
  linux/desktop/record.sh             .local/bin/dotfiles-record
  linux/cosmic/SynthWave-84.ron       .config/cosmic-themes/SynthWave-84.ron
  linux/cosmic/fcitx5.desktop         .config/autostart/dotfiles-fcitx5.desktop
  linux/cosmic/pivot.desktop          .config/autostart/dotfiles-pivot.desktop
  linux/cosmic/blueman.desktop        .config/autostart/blueman.desktop
  linux/hypr/panel.sh                 .config/hypr/dotfiles-panel.sh
  linux/hypr/hyprland-only.conf       .config/systemd/user/hypridle.service.d/dotfiles-hyprland-only.conf
  linux/hypr/hyprland-only.conf       .config/systemd/user/hyprpaper.service.d/dotfiles-hyprland-only.conf
  linux/hypr/hyprland-only.conf       .config/systemd/user/swaync.service.d/dotfiles-hyprland-only.conf
  linux/hypr/swaync-panel.conf        .config/systemd/user/swaync.service.d/dotfiles-panel.conf
  linux/wayle/config.toml             .config/wayle/config.toml
  linux/wayle/styles/index.scss       .config/wayle/styles/index.scss
  linux/hyprshell/config.toml         .config/hyprshell/config.toml
  linux/hyprshell/styles.css          .config/hyprshell/styles.css
  linux/wallust/SynthWave-84.json     .config/wallust/colorschemes/SynthWave-84.json
  linux/ssh/tun                       .local/bin/tun
  linux/ssh/ssh-open                  .local/bin/ssh-open
  linux/ssh/ssh-askpass-op            .local/bin/ssh-askpass-op
)
unlink_ours() {  # unlink_ours <path>: remove it if it's a link into this repo
  ours "$1" || return 0
  command rm -f "$1"; log "unlinked ${1/#$HOME/\~}"
}
link_skip() {  # link_skip <link under $HOME>: why this machine doesn't get it (nothing: it does). Also used by --check
  local d=$1
  if [[ $d == .config/kitty/* ]] && ! have kitty; then echo kitty  # kitty: packages.yaml, on a desktop
  elif [[ $d == .config/terminator/* ]] && ! have terminator; then echo terminator  # not installed by this repo
  elif [[ $d == .config/hypr/* || ($d == .config/systemd/user/*.service.d/* && $d != .config/systemd/user/happier-*) ]] && ! have Hyprland; then echo hyprland
  elif [[ $d == .config/hyprshell/* && ! -x $HOME/.local/bin/hyprshell ]]; then echo hyprshell  # built only on GTK 4.18+
  elif [[ $d == .config/wayle/* && ! -x $HOME/.local/bin/wayle ]]; then echo wayle  # packages.yaml, under Hyprland
  elif [[ $d == .config/wallust/* ]] && ! have wallust; then echo wallust  # the Hyprland desktop setup's
  elif [[ $d == .config/cosmic* || $d == .config/autostart/dotfiles-* || $d == .config/autostart/blueman.desktop ||
          $d == .local/bin/dotfiles-record ]] && ! have cosmic-session; then echo cosmic
  fi
  return 0
}
ssh_has_tags() {  # OpenSSH 9.4+ (Tag, Match tagged): older ones reject the whole config over it
  local v; v=$(ssh -V 2>&1 | sed -n 's/^OpenSSH_\([0-9]*\)\.\([0-9]*\).*/\1 \2/p')
  [[ -n $v ]] && (( ${v% *} > 9 || (${v% *} == 9 && ${v#* } >= 4) ))
}
link_configs() {
  local i
  for ((i = 0; i < ${#LINKS[@]}; i += 2)); do
    case $(link_skip "${LINKS[i + 1]}") in
      '') link "${LINKS[i]}" "$HOME/${LINKS[i + 1]}" ;;
      # a desktop's links go only with --no-hyprland / --no-cosmic; otherwise they stay as they are
      hyprland) if (( DROP_HYPRLAND )); then unlink_ours "$HOME/${LINKS[i + 1]}"; fi ;;
      cosmic) if (( DROP_COSMIC )); then unlink_ours "$HOME/${LINKS[i + 1]}"; fi ;;
    esac
  done
}

bootstrap_plugins() {
  local p
  for p in tmux-resurrect tmux-continuum; do
    if [[ ! -d $HOME/.tmux/plugins/$p ]] && have git; then
      spin "tmux plugin $p" git clone -q --depth=1 "https://github.com/tmux-plugins/$p" "$HOME/.tmux/plugins/$p"
    fi
  done
  if [[ ! -d $HOME/.antidote ]] && have git; then
    spin "antidote" git clone -q --depth=1 https://github.com/mattmc3/antidote.git "$HOME/.antidote"
  fi
  if have zsh && [[ -r $HOME/.antidote/antidote.zsh ]]; then
    spin "zsh plugins" zsh -c 'source ~/.antidote/antidote.zsh && antidote bundle <~/.zsh_plugins.txt >~/.zsh_plugins.zsh'
  fi
  if have vim && have curl; then
    if [[ ! -f $HOME/.vim/autoload/plug.vim ]]; then
      spin "vim-plug" curl -fsSLo "$HOME/.vim/autoload/plug.vim" --create-dirs \
        https://raw.githubusercontent.com/junegunn/vim-plug/master/plug.vim
    fi
    spin "vim plugins" vim -Nu "$HOME/.vimrc" -i NONE -es -c 'PlugInstall --sync' -c 'qa!' || true
  fi
}

patch_windows_terminal() {
  is_wsl || return 0
  have cmd.exe || return 0
  local appdata settings
  appdata=$(cd /mnt/c && cmd.exe /c 'echo %LOCALAPPDATA%' 2>/dev/null | tr -d '\r')
  settings="$(wslpath "$appdata")/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json"
  if [[ ! -f $settings ]]; then
    warn "Windows Terminal settings.json not found (open Windows Terminal once, then re-run)"
    return 0
  fi
  log "Windows Terminal: merging scheme and defaults; this distro as the default profile"
  mkdir -p "$BACKUP"
  cp "$settings" "$BACKUP/windows-terminal-settings.json"
  python3 -I "$DOT/windows/terminal/merge.py" "$settings" "$DOT/windows/terminal/settings.patch.json" "${WSL_DISTRO_NAME:-}"
}

# The Herdr app (on Windows under WSL): its keys, and a layout named "dotfiles" with its theme and mod. Copied: Windows
# apps can't follow WSL's links, and the app writes to its layouts. The first install also shows that layout; after that,
# the layout, theme and gaps chosen in the app stay.
herdr_app_dir() {  # its settings folder; fails where the app isn't installed
  local home=$HOME app=$HOME/.local/bin/herdr-app
  if is_wsl; then
    have cmd.exe || return 1
    home=$(wslpath "$(win_env USERPROFILE)") app=$(wslpath "$(win_env LOCALAPPDATA)")/Programs/herdr-app
  fi
  [[ -e $app || -d $home/.config/herdr-app/layouts ]] && printf '%s/.config/herdr-app' "$home"
}
configure_herdr_app() {
  local dir f src dest changed='' first='' app=$HOME/.local/bin/herdr-app mod=mods/claude-rc; dir=$(herdr_app_dir) || return 0
  is_wsl && app=$(wslpath "$(win_env LOCALAPPDATA)")/Programs/herdr-app/herdr-app.exe
  [[ -f $dir/layouts/dotfiles.json ]] || first=1
  # What a file needs goes before it: the layout names the theme and the mod, and without mod.json the app docks main.js
  for f in $mod/{mod.json,sessions.py,external.svg,main.js} theme.json layout.json keys.json; do
    src=$DOT/linux/herdr-app/$f dest=$dir/$f
    [[ $f != "$mod/sessions.py" ]] || src=$DOT/linux/agents/sessions.py
    [[ $f == */* || $f == keys.json ]] || dest=$dir/${f%.json}s/dotfiles.json
    cmp -s "$src" "$dest" && continue
    if [[ -f $dest ]]; then mkdir -p "$BACKUP"; cp "$dest" "$BACKUP/herdr-app-${f##*/}"; fi  # the app can edit it
    mkdir -p "${dest%/*}"; cp "$src" "$dest"; changed=1
  done
  python3 -I "$DOT/linux/herdr-app/choices.py" set "$dir" || warn "Herdr app: theme and pane gaps not set"
  # An open window holds the choice in memory, so it is asked; otherwise it goes in the file
  if [[ -n $first ]] && ! timeout 15 "$app" "do" layout.switch --name dotfiles </dev/null &>/dev/null; then
    python3 -I "$DOT/linux/herdr-app/choices.py" layout "$dir" || warn "Herdr app: press Ctrl-Shift-L in it to pick the layout \"dotfiles\""
  fi
  [[ -n $changed ]] && log "Herdr app: keys, layout \"dotfiles\", its theme and mod copied; Ctrl-Shift-L in the app switches layouts"
  return 0
}

# WSL2 mirrored networking: WSL shares Windows' interfaces, so nmap/tcpdump see the real LAN. hostAddressLoopback:
# Windows itself can reach WSL's servers by the PC's LAN address or name too (not just localhost), as other machines do.
# Takes effect after `wsl --shutdown`.
WSLCONFIG_OURS=($'[wsl2]\nnetworkingMode=mirrored' $'[wsl2]\nnetworkingMode=mirrored\n\n[experimental]\nhostAddressLoopback=true')
wslconfig_ours() {  # the file holds only what install.sh wrote (this version's or an older one's)
  local c; c=$(tr -d '\r' <"$1" 2>/dev/null) || return 1
  [[ $c == "${WSLCONFIG_OURS[0]}" || $c == "${WSLCONFIG_OURS[1]}" ]]
}
wsl_set() {  # wsl_set <file> <section> <key> <value>: set it, adding the section if needed
  local f=$1 sec=$2 key=$3 val=$4
  if grep -qiE "^\s*$key\s*=" "$f" 2>/dev/null; then sed -i -E "s/^\s*$key\s*=.*/$key=$val/I" "$f"
  elif grep -q "^\[$sec\]" "$f" 2>/dev/null; then sed -i "/^\[$sec\]/a $key=$val" "$f"
  else { [[ -s $f ]] && printf '\n'; printf '[%s]\n%s=%s\n' "$sec" "$key" "$val"; } >> "$f"; fi
}
configure_wsl() {
  is_wsl && have cmd.exe || return 0
  local f; f="$(wslpath "$(cd /mnt/c && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')")/.wslconfig"
  grep -qiE '^\s*networkingMode\s*=\s*mirrored' "$f" 2>/dev/null &&
    grep -qiE '^\s*hostAddressLoopback\s*=\s*true' "$f" 2>/dev/null && return 0
  # the user's own file: keep a copy for --uninstall (one we wrote is just removed)
  if [[ -f $f ]] && ! wslconfig_ours "$f"; then mkdir -p "$BACKUP"; cp "$f" "$BACKUP/wslconfig"; fi
  wsl_set "$f" wsl2 networkingMode mirrored
  wsl_set "$f" experimental hostAddressLoopback true
  warn "WSL: mirrored networking and hostAddressLoopback set in $f; run 'wsl --shutdown' from Windows to apply"
}


# git: delta as pager via an include, so ~/.gitconfig (identity, credentials) stays per machine
win_env() {  # win_env <name>: a Windows environment variable, empty if unset
  (cd /mnt/c && cmd.exe /c "echo %$1%" 2>/dev/null) | tr -d '\r' | grep -vx "%$1%" || true
}
# TLS inspection (work laptops): a proxy re-signs HTTPS with the company's root, which Windows trusts and WSL
# doesn't, so git, curl and apt fail here. When github.com can't be verified, offer to copy the root Windows trusts
# for it (windows/tls-root.ps1: the root and any intermediates) into WSL's trusted certificates, one file each.
# windows/install.ps1 does the same before cloning, with the same file names (TLS_SPLIT).
TLS_DIR=/usr/local/share/ca-certificates
TLS_SPLIT="rm -f $TLS_DIR/dotfiles-windows-*.crt; tr -d '\\r' | awk -v d=$TLS_DIR/dotfiles-windows- -v s=.crt '/-----BEGIN/ { n++; f = d n s } f { print > f }'"
trust_windows_root() {
  is_wsl && have powershell.exe && have curl || return 0
  local rc=0 pem subjects a
  curl -sS -o /dev/null https://github.com 2>/dev/null || rc=$?
  (( rc == 60 )) || return 0  # 60: certificate not trusted (else fine, or offline)
  pem=$(powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$DOT/windows/tls-root.ps1")" | tr -d '\r') || true  # its errors say why
  subjects=$(openssl crl2pkcs7 -nocrl -certfile <(printf '%s\n' "$pem") 2>/dev/null | openssl pkcs7 -print_certs -noout 2>/dev/null |
             sed -n 's/^subject=/    /p')
  if [[ -z $subjects ]]; then
    warn "TLS: github.com's certificate isn't trusted here, and Windows' certificates for it couldn't be read: downloads will fail"
    return 0
  fi
  warn "TLS: this network re-signs HTTPS (TLS inspection). WSL doesn't trust its certificates; Windows does:"
  printf '%s\n' "$subjects"
  if [[ " ${PKG_FLAGS[*]} " != *" --yes "* ]]; then
    if ! { : </dev/tty; } 2>/dev/null; then warn "TLS: no terminal to ask; re-run interactively, or with --yes"; return 0; fi
    read -r -p '  Trust them in WSL too? [y/N] ' a </dev/tty
    [[ $a == [yY]* ]] || { warn "TLS: not trusted; downloads will fail on this network"; return 0; }
  fi
  printf '%s\n' "$pem" | sudo sh -c "$TLS_SPLIT" && sudo update-ca-certificates >/dev/null 2>&1
  log "TLS: Windows' certificates trusted in WSL ($TLS_DIR/dotfiles-windows-*.crt)"
  . "$DOT/linux/tls-env.sh"  # and for this run's downloads (new shells get it from zshenv)
}

# PowerToys (Windows' Alt-Space launcher and the rest) doesn't start after winget installs it, and only sets itself
# to start at sign-in once it has run: start it if it isn't running. windows/install.ps1 does the same.
start_powertoys() {
  local ps started
  ps='if (Get-Process PowerToys -ErrorAction SilentlyContinue) { exit }
$exe = @((Join-Path $env:LOCALAPPDATA "PowerToys\PowerToys.exe"), (Join-Path $env:ProgramFiles "PowerToys\PowerToys.exe")) |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if ($exe) { Start-Process $exe; "yes" }'
  # -EncodedCommand (UTF-16LE base64): no quoting to get through WSL's handoff to a Windows program
  started=$(powershell.exe -NoProfile -EncodedCommand "$(printf '%s' "$ps" | iconv -t UTF-16LE | base64 -w0)" 2>/dev/null |
            tr -d '\r') || true
  [[ $started == yes ]] && log "PowerToys: started (from now on it starts at sign-in)"
  return 0
}

# YASB (a Windows status bar) was dropped in 6.0.0; PowerToys' launcher has Alt-Space. Undo its setup once:
# the config it replaced comes back (or ours goes), YASB_CONFIG_HOME goes, autostart off. Its backups are then
# renamed, so later runs (and --uninstall) find nothing to do. packages.py offers to uninstall YASB itself.
YASBC="/mnt/c/Program Files/YASB/yasbc.exe"
retire_yasb() {
  is_wsl && have cmd.exe || return 0
  local acted=0 dir b
  dir="$(wslpath "$(win_env USERPROFILE)")/.config/yasb"
  b=$(oldest_backup yasb-config)
  if [[ -n $b ]]; then
    command rm -rf "$dir"; cp -r "$b" "$dir"; acted=1; log "YASB: config from before the first install restored"
  elif [[ -n $(oldest_backup yasb-config.created) ]]; then  # ours: there was none before
    command rm -rf "$dir"; acted=1; log "YASB: config removed"
  fi
  for b in "$HOME"/.dotfiles-backup/*/yasb-config "$HOME"/.dotfiles-backup/*/yasb-config.created; do
    [[ -e $b ]] && mv "$b" "$b.retired"
  done
  if [[ -n $(win_env YASB_CONFIG_HOME) ]]; then
    powershell.exe -NoProfile -Command "[Environment]::SetEnvironmentVariable('YASB_CONFIG_HOME', \$null, 'User')" >/dev/null
    acted=1; log "YASB: YASB_CONFIG_HOME removed"
  fi
  if (( acted )) && [[ -x $YASBC ]]; then
    "$YASBC" disable-autostart >/dev/null 2>&1 || true; "$YASBC" stop >/dev/null 2>&1 || true
    log "YASB: autostart off, stopped (no longer part of these dotfiles)"
  fi
  return 0
}

# The repo's pre-commit hook (.githooks/pre-commit): a privacy check before every commit to this public repo.
# Set in the clone's own config (not ~/.gitconfig), so it applies to this repo only.
configure_git_hooks() {
  have git && git -C "$DOT" rev-parse --git-dir >/dev/null 2>&1 || return 0
  [[ $(git -C "$DOT" config --local core.hooksPath) == .githooks ]] && return 0
  git -C "$DOT" config --local core.hooksPath .githooks
  log "git: this repo's privacy check runs before each commit (.githooks/pre-commit)"
}
configure_git() {
  configure_git_hooks
  have delta && have git || return 0
  git config --global --fixed-value --unset-all include.path "$DOT/git/delta.gitconfig" 2>/dev/null || true  # pre-3.0 path
  if [[ $DOT != "$REPO" ]]; then  # added when it ran from the repo's other path
    git config --global --fixed-value --unset-all include.path "$REPO/linux/git/delta.gitconfig" 2>/dev/null || true
  fi
  git config --global --get-all include.path 2>/dev/null | grep -qxF "$DOT/linux/git/delta.gitconfig" && return 0
  git config --global --add include.path "$DOT/linux/git/delta.gitconfig"
  log "git: delta pager"
}

# ghq.user in ~/.gitconfig: the GitHub name mkproject puts new projects under (~/Software/github.com/<name>/...);
# ghq falls back to $USER, which is rarely it. Asked once when it isn't set, suggesting gh's login when gh is signed in.
# Enter with no suggestion skips it, remembered in GHQ_SKIP; delete that file to be asked again. The name set here is
# kept in GHQ_SET, so --uninstall unsets it only while it's still ours.
GHQ_SKIP="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/ghq-user-skipped"
GHQ_SET="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/ghq-user"
configure_ghq() {
  have ghq && have git || return 0
  local cur; cur=$(git config --global ghq.user 2>/dev/null || true)
  if [[ -n $cur ]]; then log "ghq: ghq.user = $cur"; return 0; fi
  if [[ -f $GHQ_SKIP ]]; then log "ghq: ghq.user not set; new projects go under \$USER (${USER:-$(id -un)})"; return 0; fi
  if ! { : </dev/tty; } 2>/dev/null; then
    warn "ghq: no terminal to ask for your GitHub name; set it with: git config --global ghq.user <name>"
    return 0
  fi
  local def='' name
  if have gh && gh auth status >/dev/null 2>&1; then def=$(timeout 10 gh api user --jq .login 2>/dev/null || true); fi
  printf '\n  ghq: your GitHub name, for new projects (mkproject: ~/Software/github.com/<name>/...).\n' >/dev/tty
  [[ -z $def ]] && printf '  Enter skips (asked again if you delete %s).\n' "${GHQ_SKIP/#$HOME/\~}" >/dev/tty
  read -r -p "  GitHub username${def:+ [$def]}: " name </dev/tty
  name=${name:-$def}
  if [[ -z $name ]]; then
    mkdir -p "$(dirname "$GHQ_SKIP")"; : >"$GHQ_SKIP"
    log "ghq: skipped; new projects go under \$USER (${USER:-$(id -un)})"
    return 0
  fi
  if [[ ! $name =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,38})$ ]]; then
    warn "ghq: '$name' isn't a GitHub username (letters, digits and -, up to 39); not set (asked again next run)"
    return 0
  fi
  git config --global ghq.user "$name"
  mkdir -p "$(dirname "$GHQ_SET")"; printf '%s\n' "$name" >|"$GHQ_SET"
  log "ghq: ghq.user = $name"
}
uninstall_ghq() {
  command rm -f "$GHQ_SKIP"
  [[ -f $GHQ_SET ]] || return 0
  if have git && [[ $(git config --global ghq.user 2>/dev/null) == "$(<"$GHQ_SET")" ]]; then
    git config --global --unset ghq.user
    log "git: ghq.user removed"
  fi
  command rm -f "$GHQ_SET"
}

# --env <owner/repo>: this machine's one wiki repo, its choice kept in ENV_FILE until --no-env. Cloned to its ghq path,
# then written into the two files that point the others at it: project-wiki's routes (the patterns come from the wiki's
# own `routes` file) and agents-dotfiles' `layer` (the wiki's agents/). Whatever goes wrong, it warns, the rest of the
# machine stays as it was, and the next run tries again.
ENV_FILE="$HOME/.config/dotfiles/env"
ENV_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/env"  # the folder we last wrote to `layer`
ENV_GIT="$ENV_STATE-git"  # the hosts whose git sign-in we set up, for --uninstall
ENV_ROUTES="$HOME/.config/project-wiki/wikis"
ENV_LAYER="$HOME/.config/agents-dotfiles/layer"
ENV_MARK="# Written by dotfiles' install.cmd --env: change the patterns in the wiki's own routes file, then re-run it"
PATTERNS="$HOME/.config/dotfiles/private-patterns"  # what the commit hook looks for; the wiki's copy, if it has one
ENV_PATTERNS="$ENV_STATE-patterns"  # where our link to that copy points
env_dir() { printf '%s' "${GHQ_ROOT:-$HOME/Software}/$ENV_REPO"; }
env_git() { GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=true git "$@"; }  # fail instead of asking behind the output
env_lines() {  # env_lines <routes file>: its lines without comments and extra spaces, folders absolute
  [[ ! -f $1 ]] || sed -E 's/#.*//; s/[[:space:]]+/ /g; s/^ //; s/ $//; /^$/d; s,^(~|\$HOME)/,'"$HOME/," "$1"
}
env_want() {  # the one line the routes file should have. Without a routes file in the wiki: the patterns it has now
  local dir d rest; dir=$(env_dir)
  if [[ -f $dir/routes ]]; then rest=$(env_lines "$dir/routes" | tr '\n' ' ')
  else
    while read -r d rest; do [[ $d -ef $dir ]] && break; done < <(env_lines "$ENV_ROUTES")
  fi
  rest="$dir $rest"; printf '%s' "${rest% }"
}
env_signin() {  # git can read the repo, after signing in with gh if it takes that
  local host=${ENV_REPO%%/*} url=https://$ENV_REPO.git
  env_git ls-remote "$url" HEAD >/dev/null 2>&1 && return 0
  have gh || { warn "env: can't read $url, and gh isn't here to sign in with"; return 1; }
  if ! gh auth status --hostname "$host" >/dev/null 2>&1; then
    if ! { : </dev/tty; } 2>/dev/null; then warn "env: no terminal to sign in to $host; run: gh auth login --hostname $host"; return 1; fi
    log "env: sign in to $host with an account that can read $ENV_REPO"
    gh auth login --hostname "$host" --git-protocol https --web </dev/tty || { warn "env: not signed in to $host"; return 1; }
  fi
  if git config --global --get-all "credential.https://$host.helper" >/dev/null && ! grep -qxF "$host" "$ENV_GIT" 2>/dev/null; then
    :  # a helper of your own: not replaced
  else
    gh auth setup-git --hostname "$host" || { warn "env: gh auth setup-git failed"; return 1; }
    mkdir -p "$(dirname "$ENV_GIT")"
    grep -qxF "$host" "$ENV_GIT" 2>/dev/null || printf '%s\n' "$host" >>"$ENV_GIT"
  fi
  env_git ls-remote "$url" HEAD >/dev/null 2>&1 && return 0
  warn "env: the account signed in to $host can't read $ENV_REPO, or git signs in some other way (see: gh auth status; git config --get-regexp credential)"
  return 1
}
env_clone() {
  local dir; dir=$(env_dir)
  have git || { warn "env: git isn't installed"; return 1; }
  [[ -d $dir/.git ]] || env_signin || return 1
  "$DOT/linux/repo-setup" clone "$ENV_REPO" || return 1
  [[ -f $dir/items.tsv ]] || { warn "env: $ENV_REPO has no items.tsv at its root, so it isn't a wiki: not used"; return 1; }
}
env_apply() {  # the wiki command's Claude Code settings and the agent setup, after the files that point them at a wiki changed
  if have wiki; then
    if [[ -n $(wiki list) ]]; then wiki claude install; else wiki claude remove; fi || return 1
  fi
  local ad
  ad=$(readlink -f "$HOME/.local/bin/agent-mcp") && ad=${ad%/agents/agent-mcp} && [[ -x $ad/install.sh ]] || return 0
  "$ad/install.sh" --check >/dev/null 2>&1 || spin "agents-dotfiles, with the wiki's agents/" "$ad/install.sh"
}
env_patterns_ours() { [[ -L $PATTERNS && -f $ENV_PATTERNS && $(readlink "$PATTERNS") == "$(<"$ENV_PATTERNS")" ]]; }
env_patterns() {  # link the commit hook's private patterns to the wiki's list. A different list of your own stays
  local src; src=$(env_dir)/dotfiles/private-patterns
  if env_patterns_ours && [[ $(readlink "$PATTERNS") == "$src" && -f $src ]]; then return 0; fi
  [[ -f $src ]] || { drop_env_patterns; return 0; }  # no list in this wiki: your own file comes back, if you had one
  if env_patterns_ours; then command rm -f "$PATTERNS"; fi  # another wiki's list
  if [[ -e $PATTERNS || -L $PATTERNS ]]; then
    if ! cmp -s "$PATTERNS" "$src"; then
      warn "env: ${PATTERNS/#$HOME/\~} isn't the same as the wiki's dotfiles/private-patterns: yours stays. Merge them in the wiki, delete yours and re-run to use one list"
      return 0
    fi
    backup "$PATTERNS"
  fi
  mkdir -p "$(dirname "$PATTERNS")" "$(dirname "$ENV_PATTERNS")"
  ln -s "$src" "$PATTERNS"; printf '%s\n' "$src" >|"$ENV_PATTERNS"
  log "env: the commit hook's private patterns come from the wiki"
}
drop_env_patterns() {
  if env_patterns_ours; then command rm -f "$PATTERNS"; restore "${PATTERNS#"$HOME"/}"; fi
  command rm -f "$ENV_PATTERNS"
}
configure_env() {
  local dir want old='' changed=$ENV_FLAG; dir=$(env_dir)
  if ! env_clone; then warn "env: $ENV_REPO isn't set up; the rest is as it was. The next run tries again"; return 0; fi
  have wiki && old=$(wiki list)  # before its routes change
  want=$(env_want)
  if [[ $(env_lines "$ENV_ROUTES") != "$want" ]]; then
    if [[ -f $ENV_ROUTES ]] && ! grep -qxF "$ENV_MARK" "$ENV_ROUTES"; then backup "$ENV_ROUTES"; fi
    mkdir -p "$(dirname "$ENV_ROUTES")"
    printf '%s\n%s\n' "$ENV_MARK" "$want" >|"$ENV_ROUTES"; changed=1
    log "env: this machine's wiki is ${dir/#$HOME/\~}"
  fi
  [[ $want != "$dir" ]] || warn "env: no routes file in the wiki, so new repos don't go in it: list their ghq paths there (github.com/me/*)"
  if [[ ! -f $ENV_LAYER || ! $(<"$ENV_LAYER") -ef $dir ]]; then
    if [[ -f $ENV_LAYER && $(<"$ENV_LAYER") != "$(cat "$ENV_STATE" 2>/dev/null)" ]]; then backup "$ENV_LAYER"; fi
    mkdir -p "$(dirname "$ENV_LAYER")" "$(dirname "$ENV_STATE")"
    printf '%s\n' "$dir" >|"$ENV_LAYER"; printf '%s\n' "$dir" >|"$ENV_STATE"
  fi
  env_patterns
  if ! env_apply; then warn "env: the agent setup didn't take the wiki's agents/ (above). The next run tries again"; return 0; fi
  if (( changed )); then env_retire "$old"; fi
}
env_loses() {  # env_loses <checkout>: what deleting it would lose, a line each; nothing when its remote has it all
  local d=$1 x
  env_git -C "$d" fetch -q --prune origin 2>/dev/null || echo "its remote can't be reached, to see that it has everything"
  x=$(git -C "$d" status --porcelain) || echo "git status failed"
  [[ -z $x ]] || echo "uncommitted: $(wc -l <<<"$x") files"
  x=$(git -C "$d" log --oneline HEAD --branches --tags --not --remotes=origin) || echo "git log failed"
  [[ -z $x ]] || echo "not pushed: $(wc -l <<<"$x") commits"
  x=$(git -C "$d" stash list) || echo "git stash failed"
  [[ -z $x ]] || echo "stashed: $(wc -l <<<"$x")"
  x=$(git -C "$d" worktree list) || echo "git worktree failed"
  [[ $(wc -l <<<"$x") -le 1 ]] || echo "worktrees: $(($(wc -l <<<"$x") - 1))"
}
env_retire() {  # env_retire <wikis listed before>: offer to delete the checkouts of other wikis, if that loses nothing
  local d why a ignored dir; dir=$(env_dir)
  while IFS= read -r d <&3; do
    [[ -d $d/.git && ! $d -ef $dir ]] || continue
    why=$(env_loses "$d")
    if [[ -n $why ]]; then
      warn "env: another wiki is on this machine, ${d/#$HOME/\~}. Kept: ${why//$'\n'/; }"; continue
    fi
    if ! { : </dev/tty; } 2>/dev/null; then warn "env: another wiki is on this machine, ${d/#$HOME/\~}. Kept: no terminal to ask"; continue; fi
    ignored=$(git -C "$d" status --porcelain --ignored | sed -n 's/^!! //p' | tr '\n' ' ')
    {
      printf '\n  env: another wiki is on this machine: %s\n' "${d/#$HOME/\~}"
      printf '  Agents here no longer use it, and its remote has everything that was committed.\n'
      [[ -z $ignored ]] || printf '  Files git ignores there would go with it: %s\n' "$ignored"
    } >/dev/tty
    read -r -p '  Delete this checkout? [y/N] ' a </dev/tty || a=''
    if [[ $a != [yY]* ]]; then log "env: kept ${d/#$HOME/\~}"
    elif [[ -n $(env_loses "$d") ]]; then warn "env: ${d/#$HOME/\~} changed meanwhile: kept"
    else command rm -rf "$d"; log "env: deleted ${d/#$HOME/\~} (its remote still has it)"; fi
  done 3< <({ printf '%s\n' "$1"; for d in "${GHQ_ROOT:-$HOME/Software}"/*/*/*/items.tsv; do readlink -f "$(dirname "$d")"; done; } | sort -u)
}
drop_env() {  # --no-env, --uninstall: forget the choice and what it wrote. The checkout and the gh sign-in stay
  [[ -f $ENV_FILE || -f $ENV_STATE ]] || return 0
  if [[ -f $ENV_LAYER && -f $ENV_STATE && $(<"$ENV_LAYER") == "$(<"$ENV_STATE")" ]]; then
    command rm -f "$ENV_LAYER"; restore "${ENV_LAYER#"$HOME"/}"
  fi
  if grep -qxF "$ENV_MARK" "$ENV_ROUTES" 2>/dev/null; then command rm -f "$ENV_ROUTES"; restore "${ENV_ROUTES#"$HOME"/}"; fi
  drop_env_patterns
  command rm -f "$ENV_FILE" "$ENV_STATE"
  log "env: this machine's wiki is forgotten; its checkout stays"
}
uninstall_env() {
  drop_env
  local h
  [[ -f $ENV_GIT ]] || return 0
  while IFS= read -r h; do
    for h in "$h" "gist.$h"; do git config --global --unset-all "credential.https://$h.helper" 2>/dev/null || true; done
  done <"$ENV_GIT"
  command rm -f "$ENV_GIT"; log "git: gh's sign-in helper removed"
}
check_env() {
  [[ -n $ENV_REPO ]] || return 0
  local dir; dir=$(env_dir)
  if [[ ! -f $dir/items.tsv ]]; then drift "env: $ENV_REPO isn't cloned to $dir"; return 0; fi
  [[ $(env_lines "$ENV_ROUTES") == "$(env_want)" ]] || drift "env: ${ENV_ROUTES/#$HOME/\~} doesn't list just $ENV_REPO, with its routes"
  [[ -f $ENV_LAYER && $(<"$ENV_LAYER") -ef $dir ]] || drift "env: ${ENV_LAYER/#$HOME/\~} doesn't name $dir"
  if [[ -f $dir/dotfiles/private-patterns ]]; then
    [[ $PATTERNS -ef $dir/dotfiles/private-patterns ]] || drift "env: ${PATTERNS/#$HOME/\~} isn't the wiki's dotfiles/private-patterns"
  elif [[ ! -f $PATTERNS ]]; then
    log "no private patterns here or in the wiki (dotfiles/private-patterns): the commit hook checks only secrets and emails"
  fi
}

# ~/.ssh/config: the repo's shared defaults (linux/ssh: keepalives; connection reuse for hosts tagged `mux`) included at
# its END, after `Match all` so they apply whatever block the file ends in. ssh keeps the first value it finds for each
# setting, so your own settings, above, win. A missing file in Include is skipped (dotfiles-mux.conf on old OpenSSH).
# The two files are COPIED to ~/.ssh with mode 600, not linked: ssh rejects a config file others can write ("Bad owner
# or permissions") and then refuses every connection, and the repo's files are group-writable under Ubuntu's umask 002.
SSH_CONF="$HOME/.ssh/config"
SSH_MARK="# dotfiles: shared defaults from linux/ssh, last so your settings above win (install.cmd --uninstall removes this)"
SSH_LINES=("Match all" "Include ~/.ssh/dotfiles.conf ~/.ssh/dotfiles-mux.conf")
# The hosts `install.cmd --sshconfig <file>` converts from SecureCRT (never in the repo: they're private) are included
# at the TOP instead, so their settings win over your own Host * blocks. Only that option adds the include.
SSH_TOP_MARK="# dotfiles: generated hosts (securecrt2ssh), first so their settings win (install.cmd --uninstall removes this)"
SSH_TOP_LINE="Include ~/.ssh/config.d/securecrt.conf"
SSH_GEN="$HOME/.ssh/config.d/securecrt"  # .conf and .other: securecrt2ssh's output
ssh_copy_ok() {  # ssh_copy_ok <name>: ~/.ssh/<name> is the repo's linux/ssh/<name>, mode 600
  [[ -f $HOME/.ssh/$1 && ! -L $HOME/.ssh/$1 && $(stat -c %a "$HOME/.ssh/$1") == 600 ]] &&
    cmp -s "$DOT/linux/ssh/$1" "$HOME/.ssh/$1"
}
ssh_wanted() {  # the copies this machine gets: the reuse one only on OpenSSH 9.4+
  echo dotfiles.conf; if ssh_has_tags; then echo dotfiles-mux.conf; fi
}
configure_ssh() {
  have ssh || return 0
  [[ -d $HOME/.ssh ]] || mkdir -m 700 "$HOME/.ssh"
  local f changed=0
  for f in $(ssh_wanted); do
    ssh_copy_ok "$f" && continue
    command rm -f "$HOME/.ssh/$f"; install -m 600 "$DOT/linux/ssh/$f" "$HOME/.ssh/$f"; changed=1
  done
  if ! ssh_has_tags && [[ -e $HOME/.ssh/dotfiles-mux.conf ]]; then command rm -f "$HOME/.ssh/dotfiles-mux.conf"; fi
  if ! grep -qxF "$SSH_MARK" "$SSH_CONF" 2>/dev/null; then
    local new=0; [[ -e $SSH_CONF ]] || new=1
    { [[ -s $SSH_CONF ]] && printf '\n'; printf '%s\n' "$SSH_MARK" "${SSH_LINES[@]}"; } >>"$SSH_CONF"
    (( new )) && chmod 600 "$SSH_CONF"
    changed=1
  fi
  (( changed )) && log "ssh: keepalives for every host; connection reuse for hosts you tag (Tag mux); tun for tunnels"
  return 0
}
ssh_from_securecrt() {  # install.cmd --sshconfig <file>: convert, then include the result first in ~/.ssh/config
  have ssh || { warn "ssh isn't installed: run install.cmd first"; return 1; }
  /usr/bin/python3 -I "$DOT/linux/ssh/securecrt2ssh.py" "${SSHOPTS[@]}" "$1" || return 1
  [[ -e $SSH_CONF ]] || install -m 600 /dev/null "$SSH_CONF"
  if ! grep -qxF "$SSH_TOP_MARK" "$SSH_CONF"; then  # first in the file; cat >| keeps its owner and mode
    local tmp; tmp=$(mktemp)
    { printf '%s\n' "$SSH_TOP_MARK" "$SSH_TOP_LINE" ''; cat "$SSH_CONF"; } >"$tmp" && cat "$tmp" >| "$SSH_CONF"
    command rm -f "$tmp"; log "ssh: ~/.ssh/config includes the SecureCRT hosts first"
  fi
  log "ssh: pick and open hosts with ssh-open; re-run install.cmd --sshconfig after changing sessions in SecureCRT"
}
ssh_hint() {  # end of a plain run: how to bring in SecureCRT's hosts, until that's done
  [[ -e $SSH_GEN.conf ]] && return 0
  log "SSH hosts from SecureCRT: install.cmd --sshconfig <Sessions folder or XML export> generates the ssh config"
}
uninstall_ssh() {
  local f; for f in dotfiles.conf dotfiles-mux.conf; do command rm -f "$HOME/.ssh/$f"; done
  for f in "$SSH_GEN.conf" "$SSH_GEN.other"; do  # only what securecrt2ssh wrote (--sshconfig makes them again)
    if [[ -f $f ]] && head -1 "$f" | grep -q '^# Generated by securecrt2ssh'; then
      command rm -f "$f"; log "ssh: removed ${f/#$HOME/\~} (install.cmd --sshconfig makes it again)"
    fi
  done
  rmdir "$HOME/.ssh/config.d" 2>/dev/null || true
  grep -qxF -e "$SSH_MARK" -e "$SSH_TOP_MARK" "$SSH_CONF" 2>/dev/null || return 0
  local rest  # everything but our lines: the end mark and the two after it, the top mark, its include and blank line
  rest=$(awk -v m="$SSH_MARK" -v t="$SSH_TOP_MARK" '
    skip > 0 { skip--; next }
    blank { blank = 0; if ($0 == "") next }
    $0 == t { skip = 1; blank = 1; next }
    $0 == m { skip = 2; next }
    { print }' "$SSH_CONF")
  if [[ -z ${rest//[[:space:]]/} ]]; then command rm -f "$SSH_CONF"  # only ours was in it
  else printf '%s\n' "$rest" >| "$SSH_CONF"; fi
  log "ssh: shared defaults and the SecureCRT include removed from ~/.ssh/config"
}

# trippy's map and locations: MaxMind's free GeoLite2 City database, fetched and kept fresh by geoipupdate (it only
# downloads when MaxMind has a newer one). That needs a free MaxMind account: asked once for its account ID and a
# license key, saved for geoipupdate in GEOIP_CONF (readable only by you; per machine, never in the repo). Enter at
# the prompt skips it, remembered in GEOIP_SKIP; delete that file to be asked again.
GEOIP_CONF="$HOME/.config/GeoIP.conf"
GEOIP_DIR="$HOME/.local/share/GeoIP"
GEOIP_SKIP="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/geoip-skipped"
GEOIP_MARK="# dotfiles installer: MaxMind GeoLite2 for trippy (configure_geoip in linux/install.sh)"
configure_geoip() {
  have trip && have geoipupdate || return 0
  if [[ ! -f $GEOIP_CONF ]]; then
    [[ -f $GEOIP_SKIP ]] && return 0
    if ! { : </dev/tty; } 2>/dev/null; then
      warn "GeoIP: no terminal to ask for a MaxMind license key; trip runs without its map (re-run interactively)"
      return 0
    fi
    local id key
    {
      printf '\n  GeoIP for trip'"'"'s map: a free MaxMind account (https://www.maxmind.com/en/geolite2/signup),\n'
      printf '  then Account > Manage license keys > Generate. Enter skips (asked again if you delete %s).\n' \
        "${GEOIP_SKIP/#$HOME/\~}"
    } >/dev/tty
    read -r -p '  MaxMind account ID: ' id </dev/tty
    if [[ -z $id ]]; then
      mkdir -p "$(dirname "$GEOIP_SKIP")"; : >"$GEOIP_SKIP"
      log "GeoIP: skipped; trip runs without its map"
      return 0
    fi
    read -r -s -p '  MaxMind license key: ' key </dev/tty; printf '\n' >/dev/tty
    if [[ ! $id =~ ^[0-9]+$ || -z $key ]]; then warn "GeoIP: the account ID is a number and the key can't be empty; not saved"; return 0; fi
    mkdir -p "$(dirname "$GEOIP_CONF")" "$GEOIP_DIR"
    ( umask 077; printf '%s\nAccountID %s\nLicenseKey %s\nEditionIDs GeoLite2-City\nDatabaseDirectory %s\n' \
        "$GEOIP_MARK" "$id" "$key" "$GEOIP_DIR" >"$GEOIP_CONF" )
    if ! spin "GeoIP: GeoLite2 City" geoipupdate -f "$GEOIP_CONF" -d "$GEOIP_DIR"; then
      command rm -f "$GEOIP_CONF"  # asked again next run
      warn "GeoIP: download failed; check the account ID and license key (asked again on the next run)"
    fi
    return 0
  fi
  mkdir -p "$GEOIP_DIR"
  spin "GeoIP: GeoLite2 City" geoipupdate -f "$GEOIP_CONF" -d "$GEOIP_DIR" || warn "GeoIP: update failed; trip keeps the database it has"
}
uninstall_geoip() {
  command rm -f "$GEOIP_SKIP"
  [[ -f $GEOIP_CONF && $(head -n 1 "$GEOIP_CONF") == "$GEOIP_MARK" ]] || return 0
  command rm -f "$GEOIP_CONF" "$GEOIP_DIR/GeoLite2-City.mmdb" "$GEOIP_DIR/.geoipupdate.lock"
  rmdir "$GEOIP_DIR" 2>/dev/null || true
  log "GeoIP: MaxMind key and GeoLite2 database removed"
}

# SuzieQ: ~/.suzieq/suzieq-cfg.yml from linux/suzieq/suzieq-cfg.yml. A copy, not a link: SuzieQ doesn't expand `~`
# in paths, so the template's @HOME@ and @TZ@ (this machine's timezone; SuzieQ shows UTC otherwise) are filled in.
# Rewritten each run while it's ours (first line SUZIEQ_MARK); a config you wrote yourself is left alone. The
# inventory (~/.suzieq/inventory.yml) and the collected data (~/.suzieq/parquet) are yours: never touched.
SUZIEQ_CFG="$HOME/.suzieq/suzieq-cfg.yml"
SUZIEQ_MARK="# dotfiles installer: from linux/suzieq/suzieq-cfg.yml (configure_suzieq in linux/install.sh)"
configure_suzieq() {
  [[ -x $HOME/.local/share/uv/tools/suzieq/bin/sq-poller ]] || return 0
  if [[ -f $SUZIEQ_CFG && $(head -n 1 "$SUZIEQ_CFG") != "$SUZIEQ_MARK" ]]; then
    log "suzieq: ${SUZIEQ_CFG/#$HOME/\~} is your own, left as is"; return 0
  fi
  local tz; tz=$(timedatectl show -p Timezone --value 2>/dev/null) || true
  [[ -n $tz ]] || tz=$(cat /etc/timezone 2>/dev/null) || true
  mkdir -p "$(dirname "$SUZIEQ_CFG")"
  { printf '%s\n' "$SUZIEQ_MARK"
    sed -e "s|@HOME@|$HOME|g" -e "s|@TZ@|${tz:-UTC}|g" "$DOT/linux/suzieq/suzieq-cfg.yml"; } >|"$SUZIEQ_CFG"
  log "suzieq: ${SUZIEQ_CFG/#$HOME/\~} (timezone ${tz:-UTC})"
}
uninstall_suzieq() {
  [[ -f $SUZIEQ_CFG && $(head -n 1 "$SUZIEQ_CFG") == "$SUZIEQ_MARK" ]] || return 0
  command rm -f "$SUZIEQ_CFG"
  rmdir "$(dirname "$SUZIEQ_CFG")" 2>/dev/null || true  # only if no inventory or data is left in it
  log "suzieq: config removed (inventory and data kept)"
}

# kitty: include our dotfiles.conf (byobu settings + theme.conf) last in each kitty.conf kitty reads, so it wins
# and every session looks the same; the rest of those files stays the user's (or a desktop setup's).
#   ~/.config/kitty/kitty.conf: kitty's default, e.g. Ubuntu's GNOME (created if missing)
#   ~/.config/hypr/UserConfigs/kitty.conf: the Hyprland desktop setup's, if there; it points $KITTY_CONFIG_DIRECTORY
#     there under Hyprland
KITTY_CONF="$HOME/.config/kitty/kitty.conf"
KITTY_HYPR_CONF="$HOME/.config/hypr/UserConfigs/kitty.conf"
KITTY_INCLUDE="include ~/.config/kitty/dotfiles.conf"
KITTY_CONFS=("$KITTY_CONF" "$KITTY_HYPR_CONF")  # every place we may have added it
KITTY_OLD_INCLUDE="include dotfiles.conf"  # before 4.2: relative, so only right in ~/.config/kitty
# Unreleased: ~/.config/kitty/kitty.conf included the Hyprland desktop setup's kitty.conf for its look; theme.conf has it now
KITTY_HYPR_INCLUDE="include ~/.config/hypr/UserConfigs/kitty.conf"
unkitty() {  # unkitty <kitty.conf> <line>...: remove the lines; delete the file (and its empty dir) if only they were in it
  local f=$1 rest; shift
  local args=(); for l; do args+=(-e "$l"); done
  grep -qxF "${args[@]}" "$f" 2>/dev/null || return 1
  rest=$(grep -vxF "${args[@]}" "$f" || true)
  if [[ -z ${rest//[[:space:]]/} ]]; then command rm -f "$f"; rmdir "$(dirname "$f")" 2>/dev/null || true
  else printf '%s\n' "$rest" >| "$f"; fi
}
configure_kitty() {
  have kitty || return 0
  unkitty "$KITTY_CONF" "$KITTY_OLD_INCLUDE" "$KITTY_HYPR_INCLUDE" || true
  local f
  for f in "${KITTY_CONFS[@]}"; do
    [[ $f == "$KITTY_CONF" || -f $f ]] || continue  # the desktop setup's: only if it's there
    grep -qxF "$KITTY_INCLUDE" "$f" 2>/dev/null && continue
    mkdir -p "$(dirname "$f")"
    printf '\n%s\n' "$KITTY_INCLUDE" >> "$f"
    log "kitty: dotfiles.conf included from ${f/#$HOME/\~}"
  done
}

# Hyprland: load our dotfiles.lua from the end of the desktop setup's user_keybinds.lua (its updates keep that file)
HYPR_KEYS="$HOME/.config/hypr/UserConfigs/user_keybinds.lua"
HYPR_INCLUDE='local ok, err = pcall(dofile, os.getenv("HOME") .. "/.config/hypr/dotfiles.lua"); if not ok then print("[WARN] dotfiles.lua: " .. tostring(err)) end -- dotfiles'
HYPR_OLD_INCLUDE='pcall(dofile, os.getenv("HOME") .. "/.config/hypr/dotfiles.lua") -- dotfiles'  # before 4.2: errors unseen
# Waybar: custom/minimized (count of minimized windows, click for the restore menu; linux/hypr/windows.sh).
# Defined in the desktop setup's UserModules (its updates keep that file) and listed first in modules-right of
# every layout that includes UserModules, so switching layouts keeps it.
WAYBAR_DIR="$HOME/.config/hypr/waybar"
WAYBAR_MODULE='"custom/minimized": {"exec": "$HOME/.config/hypr/dotfiles-windows.sh count", "return-type": "json", "interval": 5, "signal": 11, "on-click": "$HOME/.config/hypr/dotfiles-windows.sh restore"}, // dotfiles'
WAYBAR_ITEM='	"custom/minimized", // dotfiles'
# fcitx5's input methods for Hyprland and COSMIC: US keyboard and Mozc (fcitx5 alone starts with the keyboard only)
# The desktop setup's Quickshell overview: older versions of this installer set it to one row of 5 workspaces
# (instead of 2 x 5). Hyprspace replaced it, so that edit is undone on install and uninstall
# Waybar's workspace modules: 1 persistent workspace instead of 5, so the bar shows the ones that exist
# (Hyprspace and new windows add them). One "*": 5 line per module in the desktop setup's ModulesWorkspaces.
WAYBAR_WS="$WAYBAR_DIR/ModulesWorkspaces"
# Our wallust colour schemes (linux/wallust, linked into ~/.config/wallust/colorschemes): the desktop setup's
# theme menu (ThemeChanger.sh) and wallpaper script (WallustSwww.sh) only know `wallust theme <built-in>`.
# These edits list our schemes in the menu and apply them with `wallust cs`; built-in themes work as before.
WALLUST_CS_DIR='"${XDG_CONFIG_HOME:-$HOME/.config}"/wallust/colorschemes'
WALLUST_THEME_SCRIPTS=("$HOME/.config/hypr/scripts/WallustSwww.sh" "$HOME/.config/hypr/scripts/ThemeChanger.sh")
WALLUST_LIST_OLD='  wallust "${wallust_args[@]}" theme list \'
WALLUST_LIST_NEW='  { for f in '"$WALLUST_CS_DIR"'/*.json; do [ -e "$f" ] && echo "- $(basename "$f" .json)"; done; wallust "${wallust_args[@]}" theme list; } \'
# `theme -- "$x"` -> `$(... cs or theme) -- "$x"`, for the variable each script uses
wallust_verb() { printf '$([ -f %s/"%s".json ] && echo cs || echo theme)' "$WALLUST_CS_DIR" "$1"; }
swap_text() {  # swap_text <file> <old> <new>: replace that literal text everywhere in the file; 1 if it wasn't there
  grep -qF -- "$2" "$1" 2>/dev/null || return 1
  A=$2 B=$3 perl -i -pe 's/\Q$ENV{A}\E/$ENV{B}/g' "$1"
}
QS_OVERVIEW="$HOME/.config/quickshell/overview/common/Config.qml"
QS_ROWS='            property int rows: 2'
QS_OUR_ROWS='            property int rows: 1  // dotfiles: 5 workspaces (was 2)'
# The desktop setup's waybar opens the wallpaper menu as UserScripts/WallpaperSelect.sh, but ships it in scripts/
# (its bug, as of Hyprland-Dots 2026-11): a link there makes those clicks work. Its updates keep UserScripts.
WALLSEL_LINK="$HOME/.config/hypr/UserScripts/WallpaperSelect.sh"
WALLSEL="$HOME/.config/hypr/scripts/WallpaperSelect.sh"
# The desktop setup starts and restarts waybar through WaybarStartup.sh (login, Refresh.sh, lid, display profiles,
# wallpaper changes). This line after its first makes it do nothing while wayle is the panel (linux/hypr/panel.sh),
# instead of waybar appearing until panel.sh's watcher closes it. Its updates replace the script: re-added each run.
WAYBAR_STARTUP="$HOME/.config/hypr/scripts/WaybarStartup.sh"
WAYBAR_SKIP='[ "$("$HOME/.config/hypr/dotfiles-panel.sh" 2>/dev/null)" = wayle ] && exit 0  # dotfiles: wayle is the panel'
FCITX_PROFILE="$HOME/.config/fcitx5/profile"
# fcitx5's Wayland frontend: keep its virtual keyboard when focus leaves an app. Without it, fcitx5 drops the virtual
# keyboard as the app loses focus, which lets go of the keys it held, Alt too: Alt-Tab's switcher (pivot under COSMIC)
# took Alt as released and flipped windows at once, from any app with Japanese input on (kitty, VS Code, Electron).
FCITX_WAYLANDIM="$HOME/.config/fcitx5/conf/waylandim.conf"
FCITX_WAYLANDIM_TEXT='PersistentVirtualKeyboard=True'
FCITX_PROFILE_TEXT='[Groups/0]
# Group Name
Name=Default
# Layout
Default Layout=us
# Default Input Method
DefaultIM=mozc

[Groups/0/Items/0]
# Name
Name=keyboard-us
# Layout
Layout=

[Groups/0/Items/1]
# Name
Name=mozc
# Layout
Layout=

[GroupOrder]
0=Default'
# Line edits that leave the rest of the file byte for byte (a missing final newline stays missing), so uninstalling
# gives back the original. perl is in every Debian/Ubuntu (perl-base).
# insert_after <file> <perl regex> <line>: add the line after the first line matching the regex
insert_after() {
  RE=$2 L=$3 perl -i -pe 'if (!$d && /$ENV{RE}/) { $_ .= "\n" unless /\n\z/; $_ .= "$ENV{L}\n"; $d = 1 }' "$1"
}
# drop_line <file> <line>: remove that exact line (and the blank line before it, if both were appended at the end);
# return 1 if it wasn't there
drop_line() {
  grep -qxF -e "$2" "$1" 2>/dev/null || return 1
  L=$2 perl -0777 -i -pe 's/\n\n\Q$ENV{L}\E\n\z/\n/ or s/^\Q$ENV{L}\E(\n|\z)//mg' "$1"
}
hypr_version() { Hyprland --version 2>/dev/null | awk 'NR == 1 {print $2}'; }
configure_hyprland() {
  have Hyprland || { (( DROP_HYPRLAND )) && drop_hypr_dropins; return 0; }  # --no-hyprland: the drop-ins' dirs too
  # the hyprland-only.conf drop-ins (LINKS): systemd reads them on a reload
  systemctl --user daemon-reload 2>/dev/null || true
  local v; v=$(hypr_version)
  if [[ -n $v ]] && ! dpkg --compare-versions "$v" ge 0.55 2>/dev/null; then  # Lua config: 0.55+
    warn "Hyprland $v is too old for dotfiles.lua (needs 0.55+, e.g. from ppa:cppiber/hyprland); Hyprland settings skipped"
    return 0
  fi
  [[ -f $HYPR_KEYS ]] || { warn "Hyprland: no ${HYPR_KEYS/#$HOME/\~} (desktop setup not copied yet?); Hyprland settings skipped"; return 0; }
  # the hyprpm plugins (packages.yaml) are only built from inside a running Hyprland
  if [[ -z ${HYPRLAND_INSTANCE_SIGNATURE:-} && -e ${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/desktop-hyprland ]] && have hyprpm &&
     ! hyprpm list 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | grep -A1 'Plugin Hyprspace$' | grep -q 'enabled: true'; then
    log "Hyprland: title bars and overview (hyprpm plugins) come on a run of the installer inside Hyprland"
  fi
  drop_line "$HYPR_KEYS" "$HYPR_OLD_INCLUDE" || true
  if ! grep -qxF "$HYPR_INCLUDE" "$HYPR_KEYS"; then
    printf '\n%s\n' "$HYPR_INCLUDE" >> "$HYPR_KEYS"
    log "Hyprland: dotfiles.lua loaded from user_keybinds.lua"
  fi
  local changed='' f
  if [[ -f $WAYBAR_DIR/UserModules ]] && ! grep -qxF "$WAYBAR_MODULE" "$WAYBAR_DIR/UserModules"; then
    if grep -qx '[[:space:]]*{[[:space:]]*' "$WAYBAR_DIR/UserModules"; then
      insert_after "$WAYBAR_DIR/UserModules" '^[[:space:]]*\{[[:space:]]*$' "$WAYBAR_MODULE"; changed=1
    else warn "waybar: UserModules has no '{' line of its own; minimized-windows module not added"; fi
  fi
  if grep -qxF "$WAYBAR_MODULE" "$WAYBAR_DIR/UserModules" 2>/dev/null; then
    for f in "$WAYBAR_DIR"/configs/*; do
      [[ -f $f && ! -L $f ]] && grep -q 'waybar/UserModules' "$f" && ! grep -qxF "$WAYBAR_ITEM" "$f" || continue
      grep -q '"modules-right"[[:space:]]*:[[:space:]]*\[[[:space:]]*$' "$f" || continue
      insert_after "$f" '"modules-right"[[:space:]]*:[[:space:]]*\[[[:space:]]*$' "$WAYBAR_ITEM"; changed=1
    done
  fi
  if [[ -n $changed ]]; then
    pkill -USR2 -x waybar 2>/dev/null || true  # reload its config
    log "waybar: minimized-windows indicator"
  fi
  if grep -qE '^\s*"\*": 5$' "$WAYBAR_WS" 2>/dev/null; then
    perl -i -pe 's{^(\s*"\*": )5$}{${1}1 // dotfiles: only the workspaces that exist (was 5)}' "$WAYBAR_WS"
    pkill -USR2 -x waybar 2>/dev/null || true
    log "waybar: workspace buttons for the workspaces that exist (was always 5)"
  fi
  local ws_var wallust_changed=''
  for f in "${WALLUST_THEME_SCRIPTS[@]}"; do
    [[ -f $f ]] || continue
    for ws_var in '$global_theme' '${choice}'; do
      swap_text "$f" 'wallust "${wallust_args[@]}" theme -- "'"$ws_var"'"' 'wallust "${wallust_args[@]}" '"$(wallust_verb "$ws_var")"' -- "'"$ws_var"'"' && wallust_changed=1
    done
    swap_text "$f" "$WALLUST_LIST_OLD" "$WALLUST_LIST_NEW" && wallust_changed=1
  done
  if [[ -n $wallust_changed ]]; then
    command rm -f "${XDG_CACHE_HOME:-$HOME/.cache}/wallust_theme_list.txt"  # the menu's cached theme list
    log "wallust: SynthWave-84 in the theme menu (Super-T)"
  fi
  # Hyprspace is the overview now (tap Super): the Quickshell one goes back to how the desktop setup ships it
  if grep -qxF -e "$QS_OUR_ROWS" "$QS_OVERVIEW" 2>/dev/null; then
    A=$QS_OUR_ROWS B=$QS_ROWS perl -i -pe 's/^\Q$ENV{A}\E$/$ENV{B}/' "$QS_OVERVIEW"
    log "Quickshell overview: back to the desktop setup's (Hyprspace replaces it)"
  fi
  if [[ -f $WAYBAR_STARTUP ]] && ! grep -qxF -e "$WAYBAR_SKIP" "$WAYBAR_STARTUP"; then
    insert_after "$WAYBAR_STARTUP" '^#!' "$WAYBAR_SKIP"
    log "waybar: not started while wayle is the panel"
  fi
  if [[ -x $WALLSEL && ! -e $WALLSEL_LINK && ! -L $WALLSEL_LINK ]] && grep -rqF 'UserScripts/WallpaperSelect.sh' "$WAYBAR_DIR" 2>/dev/null; then
    mkdir -p "$(dirname "$WALLSEL_LINK")" && ln -s "$WALLSEL" "$WALLSEL_LINK"
    log "waybar: wallpaper menu clicks fixed (UserScripts/WallpaperSelect.sh -> scripts/)"
  fi
  if [[ -x $HOME/.local/bin/hyprshell ]]; then  # unknown keys are errors in its config: say so now, not at login
    if "$HOME/.local/bin/hyprshell" -c "$DOT/linux/hyprshell/config.toml" config check >/dev/null 2>&1; then
      log "hyprshell: Alt-Tab and Super-Space (log in to Hyprland again, or run: hyprshell run)"
    else warn "hyprshell: linux/hyprshell/config.toml has errors: hyprshell -c ~/.config/hyprshell/config.toml config check"; fi
  fi
  configure_fcitx_profile
}
configure_fcitx_profile() {  # Hyprland and COSMIC
  if have fcitx5 && [[ ! -e $FCITX_PROFILE ]]; then
    mkdir -p "$(dirname "$FCITX_PROFILE")"
    printf '%s\n' "$FCITX_PROFILE_TEXT" >| "$FCITX_PROFILE"
    log "fcitx5: US keyboard + Mozc (Ctrl-Space switches)"
  fi
  if have fcitx5 && [[ ! -e $FCITX_WAYLANDIM ]]; then  # one the user made stays theirs
    mkdir -p "$(dirname "$FCITX_WAYLANDIM")"
    printf '%s\n' "$FCITX_WAYLANDIM_TEXT" >| "$FCITX_WAYLANDIM"
    log "fcitx5: keeps its virtual keyboard across focus changes (Alt-Tab; restart fcitx5 or log in again)"
  fi
}
drop_hypr_dropins() {  # the hyprland-only.conf drop-ins, once unlinked: their empty dirs, and tell systemd
  local u
  for u in hypridle hyprpaper swaync; do rmdir "$HOME/.config/systemd/user/$u.service.d" 2>/dev/null || true; done
  systemctl --user daemon-reload 2>/dev/null || true
}
uninstall_hyprland() {
  drop_hypr_dropins
  if drop_line "$HYPR_KEYS" "$HYPR_INCLUDE" || drop_line "$HYPR_KEYS" "$HYPR_OLD_INCLUDE"; then
    log "Hyprland: include removed from user_keybinds.lua"
  fi
  local removed='' f
  for f in "$WAYBAR_DIR/UserModules" "$WAYBAR_DIR"/configs/*; do
    [[ -f $f ]] || continue
    drop_line "$f" "$WAYBAR_MODULE" && removed=1
    drop_line "$f" "$WAYBAR_ITEM" && removed=1
  done
  if [[ -n $removed ]]; then
    pkill -USR2 -x waybar 2>/dev/null || true
    log "waybar: minimized-windows indicator removed"
  fi
  if [[ -L $WALLSEL_LINK && $(readlink "$WALLSEL_LINK") == "$WALLSEL" ]]; then
    command rm -f "$WALLSEL_LINK"; log "waybar: wallpaper menu link removed"
  fi
  if drop_line "$WAYBAR_STARTUP" "$WAYBAR_SKIP"; then log "waybar: WaybarStartup.sh as the desktop setup ships it"; fi
  if [[ -f $HOME/.config/hypr/dotfiles-panel ]]; then  # the wayle choice (linux/hypr/panel.sh): waybar again at login
    command rm -f "$HOME/.config/hypr/dotfiles-panel"; log "panel: back to waybar at the next login"
  fi
  if grep -qxF -e "$QS_OUR_ROWS" "$QS_OVERVIEW" 2>/dev/null; then
    A=$QS_OUR_ROWS B=$QS_ROWS perl -i -pe 's/^\Q$ENV{A}\E$/$ENV{B}/' "$QS_OVERVIEW"
    log "overview: back to 10 workspaces"
  fi
  if grep -q '// dotfiles: only the workspaces that exist' "$WAYBAR_WS" 2>/dev/null; then
    perl -i -pe 's{^(\s*"\*": )1 // dotfiles: only the workspaces that exist.*$}{${1}5}' "$WAYBAR_WS"
    pkill -USR2 -x waybar 2>/dev/null || true
    log "waybar: 5 workspace buttons again"
  fi
  local ws_var wallust_changed=''
  for f in "${WALLUST_THEME_SCRIPTS[@]}"; do
    [[ -f $f ]] || continue
    for ws_var in '$global_theme' '${choice}'; do
      swap_text "$f" 'wallust "${wallust_args[@]}" '"$(wallust_verb "$ws_var")"' -- "'"$ws_var"'"' 'wallust "${wallust_args[@]}" theme -- "'"$ws_var"'"' && wallust_changed=1
    done
    swap_text "$f" "$WALLUST_LIST_NEW" "$WALLUST_LIST_OLD" && wallust_changed=1
  done
  if [[ -n $wallust_changed ]]; then
    command rm -f "${XDG_CACHE_HOME:-$HOME/.cache}/wallust_theme_list.txt"
    log "wallust: theme menu and wallpaper script back to built-in themes only"
  fi
  # ours unless changed since: compare without fcitx5's comments and blank lines (it rewrites the file)
  local strip='/^#/d; /^[[:space:]]*$/d'
  if [[ -f $FCITX_WAYLANDIM ]] && [[ $(sed "$strip" "$FCITX_WAYLANDIM") == "$FCITX_WAYLANDIM_TEXT" ]]; then
    command rm -f "$FCITX_WAYLANDIM"; rmdir "$(dirname "$FCITX_WAYLANDIM")" 2>/dev/null || true
    log "fcitx5: Wayland frontend setting removed"
  fi
  if [[ -f $FCITX_PROFILE ]] && [[ $(sed "$strip" "$FCITX_PROFILE") == "$(sed "$strip" <<<"$FCITX_PROFILE_TEXT")" ]]; then
    command rm -f "$FCITX_PROFILE"; rmdir "$(dirname "$FCITX_PROFILE")" 2>/dev/null || true
    log "fcitx5: input-method profile removed"
  fi
}

# VS Code under Hyprland: Electron picks its secret store from XDG_CURRENT_DESKTOP, doesn't know Hyprland,
# wayle's dashboard (menu) button: the distro logo in SynthWave '84 colours. Made from the Simple Icons logo wayle
# installs (wayle icons setup), so no logo file sits in this repo: its single solid fill becomes a diagonal
# yellow -> pink -> cyan gradient. A full-colour icon, so GTK draws it as is (linux/wayle/config.toml: icon-override).
WAYLE_LOGO="$HOME/.local/share/icons/hicolor/scalable/apps/dotfiles-distro-logo.svg"
configure_wayle_logo() {
  [[ -x $HOME/.local/bin/wayle ]] || return 0
  local id src new
  id=$(. /etc/os-release 2>/dev/null && printf '%s' "${ID:-}")
  src="$HOME/.local/share/wayle/icons/hicolor/scalable/actions/si-$id-symbolic.svg"
  [[ -n $id && -f $src ]] || { warn "wayle: no $id logo in its icons (wayle icons setup?); menu button logo left as is"; return 0; }
  new=$(perl -0777 -pe '
    s/\s+gpa:fill=\x27[^\x27]*\x27//g;
    s/<svg(?![^>]*xmlns=)/<svg xmlns=\x27http:\/\/www.w3.org\/2000\/svg\x27/;   # GTK draws it as a plain SVG now
    s/fill=\x27rgb\(0,0,0\)\x27/fill=\x27url(#dotfiles-synthwave)\x27/g;
    s{(<svg[^>]*>)}{$1\n  <defs><linearGradient id=\x27dotfiles-synthwave\x27 x1=\x270\x27 y1=\x270\x27 x2=\x271\x27 y2=\x271\x27><stop offset=\x270\x27 stop-color=\x27#fede5d\x27/><stop offset=\x270.5\x27 stop-color=\x27#ff7edb\x27/><stop offset=\x271\x27 stop-color=\x27#36f9f6\x27/></linearGradient></defs>};
  ' "$src")
  [[ $new == *dotfiles-synthwave* ]] || { warn "wayle: the $id logo's format changed; menu button logo left as is"; return 0; }
  [[ -f $WAYLE_LOGO && $(<"$WAYLE_LOGO") == "$new" ]] && return 0
  mkdir -p "$(dirname "$WAYLE_LOGO")"
  printf '%s\n' "$new" >| "$WAYLE_LOGO"
  log "wayle: menu button logo in SynthWave colours"
}

# and says "An OS keyring couldn't be identified". Point it at gnome-keyring (libsecret) in argv.json (JSONC).
VSCODE_ARGV="$HOME/.vscode/argv.json"
VSCODE_LINE='	"password-store": "gnome-libsecret", // dotfiles'
configure_vscode() {
  have Hyprland && have code || return 0
  grep -qxF -e "$VSCODE_LINE" -e "${VSCODE_LINE/,/}" "$VSCODE_ARGV" 2>/dev/null && return 0
  if grep -q '"password-store"' "$VSCODE_ARGV" 2>/dev/null; then warn "VS Code: password-store already set in argv.json, left alone"; return 0; fi
  if [[ ! -f $VSCODE_ARGV ]]; then
    mkdir -p "$(dirname "$VSCODE_ARGV")"
    printf '{\n%s\n}\n' "${VSCODE_LINE/,/}" >| "$VSCODE_ARGV"  # no trailing comma when it's the only key
  elif grep -qx '[[:space:]]*{[[:space:]]*' "$VSCODE_ARGV"; then
    local argv; argv=$(awk -v l="$VSCODE_LINE" '!done && /^[[:space:]]*\{[[:space:]]*$/ {print; print l; done=1; next} 1' "$VSCODE_ARGV")
    printf '%s\n' "$argv" >| "$VSCODE_ARGV"
  else warn "VS Code: argv.json has no '{' line of its own, left alone"; return 0; fi
  log "VS Code: gnome-libsecret password store (restart VS Code)"
}

# Japanese input under Ubuntu's GNOME, like Hyprland's fcitx5: ibus Mozc in place of Anthy (or added), and Ctrl-Space
# (in place of Super-Space) to switch. The old values go to the backup dir, for --uninstall.
GNOME_IS=org.gnome.desktop.input-sources
GNOME_KB=org.gnome.desktop.wm.keybindings
gset() {  # gset <schema> <key> <value> <backup name>: set it, keeping the old value (and ours) in the backup dir
  local cur; cur=$(gsettings get "$1" "$2") || return 1
  [[ $cur == "$3" ]] && return 1
  mkdir -p "$BACKUP"
  printf '%s\n' "$cur" >| "$BACKUP/$4"; printf '%s\n' "$3" >| "$BACKUP/$4.ours"
  gsettings set "$1" "$2" "$3"
}
gunset() {  # gunset <schema> <key> <backup name>: put the old value back, unless it was changed since
  local b ours; b=$(oldest_backup "$3")
  [[ -n $b && -f $b.ours ]] || return 1
  ours=$(<"$b.ours")
  [[ $(gsettings get "$1" "$2" 2>/dev/null) == "$ours" ]] || return 1
  gsettings set "$1" "$2" "$(<"$b")"
}
configure_gnome_input() {
  have gnome-shell && have gsettings && [[ -f /usr/share/ibus/component/mozc.xml ]] || return 0
  gsettings list-keys "$GNOME_IS" >/dev/null 2>&1 || return 0  # not `list-schemas | grep -q`: SIGPIPE + pipefail
  local s k b changed=''
  s=$(gsettings get "$GNOME_IS" sources) || return 0
  if [[ $s != *"('ibus', 'mozc-jp')"* ]]; then
    s=${s//"('ibus', 'anthy')"/"('ibus', 'mozc-jp')"}
    if [[ $s != *mozc-jp* ]]; then
      if [[ $s == *'[]' ]]; then s="[('xkb', 'us'), ('ibus', 'mozc-jp')]"; else s="${s%]}, ('ibus', 'mozc-jp')]"; fi
    fi
    gset "$GNOME_IS" sources "$s" gnome-input-sources && changed=1
  fi
  k=$(gsettings get "$GNOME_KB" switch-input-source) b=$(gsettings get "$GNOME_KB" switch-input-source-backward)
  if [[ $k != *"'<Control>space'"* ]]; then
    if [[ $k == *"'<Super>space'"* ]]; then k=${k//"'<Super>space'"/"'<Control>space'"}
    elif [[ $k == *'[]' ]]; then k="['<Control>space']"; else k="['<Control>space', ${k#\[}"; fi
    gset "$GNOME_KB" switch-input-source "$k" gnome-switch-input-source && changed=1
  fi
  if [[ $b != *"'<Shift><Control>space'"* ]]; then
    if [[ $b == *"'<Shift><Super>space'"* ]]; then b=${b//"'<Shift><Super>space'"/"'<Shift><Control>space'"}
    elif [[ $b == *'[]' ]]; then b="['<Shift><Control>space']"; else b="['<Shift><Control>space', ${b#\[}"; fi
    gset "$GNOME_KB" switch-input-source-backward "$b" gnome-switch-input-source-backward && changed=1
  fi
  [[ -n $changed ]] && log "GNOME: Mozc for Japanese, Ctrl-Space switches"
  return 0
}
uninstall_gnome_input() {
  have gsettings || return 0
  local changed=''
  gunset "$GNOME_IS" sources gnome-input-sources && changed=1
  gunset "$GNOME_KB" switch-input-source gnome-switch-input-source && changed=1
  gunset "$GNOME_KB" switch-input-source-backward gnome-switch-input-source-backward && changed=1
  [[ -n $changed ]] && log "GNOME: input sources and switch key restored"
  return 0
}

# ---------------------------------------------------------------- COSMIC
# COSMIC's settings: one file per key under ~/.config/cosmic. Copied, not linked: COSMIC Settings saves by replacing
# the file, link and all. What we last wrote is kept in $COSMIC_STATE; a file that no longer matches it was changed in
# COSMIC Settings, and is left alone. What was there before the first time goes to the backup dir.
COSMIC_CFG="$HOME/.config/cosmic"
COSMIC_STATE="$HOME/.local/state/dotfiles/cosmic"
COSMIC_KEYS=(  # <key file under ~/.config/cosmic> <value, or @file in this repo; empty: not set on this machine>
  com.system76.CosmicSettings.Shortcuts/v1/custom  @linux/cosmic/shortcuts.ron  # the Hyprland setup's keys
  com.system76.CosmicComp/v1/autotile              true      # tiling, as in Hyprland: on for every workspace
  com.system76.CosmicComp/v1/autotile_behavior     Global
  com.system76.CosmicComp/v1/workspaces            '(workspace_mode: OutputBound, workspace_layout: Horizontal)'
  # The panel (top) and dock: see-through, small, and their applets (linux/cosmic/panel; in the format COSMIC
  # Settings writes, so an unchanged one compares equal). Left: workspaces. Middle: Caffeine, clock, notifications.
  # Right: system monitor and the input method (EN / あ, linux/cosmic/input-applet) first, where wayle has cpu/ram
  # and the input method, then audio, Bluetooth, network, battery, power. An applet that isn't installed is skipped.
  com.system76.CosmicPanel.Panel/v1/plugins_center @linux/cosmic/panel/panel-plugins_center.ron
  com.system76.CosmicPanel.Panel/v1/plugins_wings  @linux/cosmic/panel/panel-plugins_wings.ron
  com.system76.CosmicPanel.Panel/v1/opacity        0.45
  com.system76.CosmicPanel.Panel/v1/size           S
  com.system76.CosmicPanel.Dock/v1/plugins_center  @linux/cosmic/panel/dock-plugins_center.ron
  com.system76.CosmicPanel.Dock/v1/plugins_wings   @linux/cosmic/panel/dock-plugins_wings.ron
  com.system76.CosmicPanel.Dock/v1/opacity         0.45
  com.system76.CosmicPanel.Dock/v1/size            S
  com.system76.CosmicPanel.Dock/v1/border_radius   8
  # The system monitor's right click (and "Process monitor" in its popup): btop in kitty, as Hyprland's panel does
  io.github.leonardo_panseri.cosmic-ext-applet-sysmon/v1/process_monitor '"kitty -e btop"'
  # (No wallpaper: skwd-wall, Super-W, draws it. The Hyprland setup's, set here once, is taken back below.)
)
# A key dropped from COSMIC_KEYS (its copy is still in $COSMIC_STATE): unless it was changed in COSMIC Settings since,
# put back what was there before this installer first set it (or remove it: COSMIC's default), and forget it.
retire_cosmic_keys() {
  local s rel f k keys=" "
  for ((k = 0; k < ${#COSMIC_KEYS[@]}; k += 2)); do keys+="${COSMIC_KEYS[k]} "; done
  [[ -d $COSMIC_STATE ]] || return 0
  while IFS= read -r s; do
    rel=${s#"$COSMIC_STATE"/}
    [[ $rel == theme || $keys == *" $rel "* ]] && continue
    f=$COSMIC_CFG/$rel
    if [[ -f $f && $(<"$f") == "$(<"$s")" ]]; then
      command rm -f "$f"; restore ".config/cosmic/$rel"
      log "COSMIC: ~/.config/cosmic/$rel back to how it was (no longer set by these dotfiles)"
    fi
    command rm -f "$s"
  done < <(find "$COSMIC_STATE" -type f)
  find "$COSMIC_STATE" -mindepth 1 -depth -type d -empty -delete 2>/dev/null || true
}
cosmic_value() {  # cosmic_value <value or @file>
  if [[ $1 == @* ]]; then cat "$DOT/${1#@}"; else printf '%s' "$1"; fi
}
configure_cosmic() {
  if ! have cosmic-session; then  # its settings go only with --no-cosmic (or --uninstall), not when it's just missing
    if (( DROP_COSMIC )); then uninstall_cosmic
    elif [[ -d $COSMIC_STATE ]]; then warn "COSMIC: not installed (removed some other way?); its settings left as they are"; fi
    return 0
  fi
  local i f s v changed=''
  for ((i = 0; i < ${#COSMIC_KEYS[@]}; i += 2)); do
    f=$COSMIC_CFG/${COSMIC_KEYS[i]} s=$COSMIC_STATE/${COSMIC_KEYS[i]}
    v=$(cosmic_value "${COSMIC_KEYS[i + 1]}")
    [[ -n $v ]] || continue  # empty: not set on this machine
    ours "$f" && command rm -f "$f"  # linked by older versions
    if [[ -f $f && $(<"$f") == "$v" ]]; then
      mkdir -p "$(dirname "$s")"; printf '%s' "$v" >| "$s"; continue
    fi
    if [[ -e $f && -f $s ]] && [[ $(<"$f") != "$(<"$s")" ]]; then
      warn "COSMIC: ~/${f#"$HOME"/} was changed in COSMIC Settings; left as it is (delete it and re-run for ours)"
      continue
    fi
    if [[ -e $f && ! -f $s ]]; then backup "$f"; fi  # from before the first install
    mkdir -p "$(dirname "$f")" "$(dirname "$s")"
    printf '%s' "$v" >| "$f"; printf '%s' "$v" >| "$s"
    changed=1
  done
  [[ -n $changed ]] && log "COSMIC: Hyprland's keys, tiling on, workspaces side by side, panel and dock"
  retire_cosmic_keys
  configure_fcitx_profile
  configure_cosmic_theme
}
# The SynthWave '84 theme (linux/cosmic/SynthWave-84.ron), imported when it's new or changed: COSMIC keeps the theme it
# builds from it in ~/.config/cosmic/com.system76.CosmicTheme.Dark*, and tweaks made in Settings stay until then.
# Its importer takes no comments, hence the grep.
COSMIC_THEME_DIRS=(com.system76.CosmicTheme.Dark com.system76.CosmicTheme.Dark.Builder)
configure_cosmic_theme() {
  local src=$DOT/linux/cosmic/SynthWave-84.ron s=$COSMIC_STATE/theme sum tmp d
  have cosmic-settings || return 0
  sum=$(sha256sum "$src" | cut -d' ' -f1)
  [[ -f $s && $(<"$s") == "$sum" ]] && return 0
  if [[ ! -f $s ]]; then  # the first time: keep the theme from before
    for d in "${COSMIC_THEME_DIRS[@]}"; do [[ -e $COSMIC_CFG/$d ]] && backup "$COSMIC_CFG/$d"; done
  fi
  tmp=$(mktemp --suffix=.ron)
  grep -v '^[[:space:]]*//' "$src" >| "$tmp"
  if timeout 60 cosmic-settings appearance import "$tmp" 2>&1 | grep -q '^Successfully imported'; then
    mkdir -p "$COSMIC_STATE"; printf '%s' "$sum" >| "$s"
    log "COSMIC: SynthWave '84 theme, frosted glass"
  else
    warn "COSMIC: the theme import failed; import ~/.config/cosmic-themes/SynthWave-84.ron in Settings > Appearance"
  fi
  command rm -f "$tmp"
  return 0
}
uninstall_cosmic() {  # put back what was there, unless it was changed in COSMIC Settings since
  local i f s rel changed=''
  for ((i = 0; i < ${#COSMIC_KEYS[@]}; i += 2)); do
    rel=.config/cosmic/${COSMIC_KEYS[i]} f=$HOME/$rel s=$COSMIC_STATE/${COSMIC_KEYS[i]}
    [[ -f $s ]] || continue
    if [[ -f $f && $(<"$f") == "$(<"$s")" ]]; then command rm -f "$f"; restore "$rel"; changed=1; fi
    command rm -f "$s"
  done
  if [[ -f $COSMIC_STATE/theme ]]; then  # back to the theme from before (COSMIC's own if there was none)
    local d
    for d in "${COSMIC_THEME_DIRS[@]}"; do command rm -rf "${COSMIC_CFG:?}/$d"; restore ".config/cosmic/$d"; done
    command rm -f "$COSMIC_STATE/theme"; changed=1
  fi
  [[ -d $COSMIC_STATE ]] && find "$COSMIC_STATE" -depth -type d -empty -delete
  [[ -n $changed ]] && log "COSMIC: keys, tiling settings and theme removed"
  return 0
}

# ---------------------------------------------------------------- uninstall
# Undo everything above. Only removes what is ours (links into this repo, our plugin clones, packages this
# installer recorded); everything it replaced comes back from the oldest backup, i.e. from before the first install.
oldest_backup() {  # oldest_backup <path relative to the backup dirs>: prints it, if any
  local b
  for b in "$HOME"/.dotfiles-backup/*/"$1"; do
    if [[ -e $b || -L $b ]]; then printf '%s' "$b"; return 0; fi
  done
}

restore() {  # restore <path relative to $HOME>: put its oldest backup back, if its place is free
  local b; b=$(oldest_backup "$1")
  [[ -n $b && ! -e $HOME/$1 && ! -L $HOME/$1 ]] || return 0
  mkdir -p "$(dirname "$HOME/$1")"
  cp -a "$b" "$HOME/$1"
  log "restored ~/$1"
}

uninstall_packages() {
  have apt-get && /usr/bin/python3 -c 'import yaml' 2>/dev/null || { warn "packages: not on apt or no python3-yaml; skipped"; return 0; }
  sudo_session
  /usr/bin/python3 -I "$DOT/linux/packages.py" linux --purge "${PKG_FLAGS[@]}"
  if is_wsl && have winget.exe; then /usr/bin/python3 -I "$DOT/linux/packages.py" windows --purge "${PKG_FLAGS[@]}"; fi
}

uninstall_configs() {
  local i dest
  retire_split  # a machine uninstalled before it ran 9.0.0's installer
  for ((i = 0; i < ${#LINKS[@]}; i += 2)); do
    dest=$HOME/${LINKS[i + 1]}
    unlink_ours "$dest"
  done
  command rm -rf "$HOME/.antidote" "$HOME/.zsh_plugins.zsh" "$HOME/.tmux/plugins/tmux-resurrect" \
    "$HOME/.tmux/plugins/tmux-continuum" "$HOME/.vim/plugged" "$HOME/.vim/autoload/plug.vim"
  rmdir "$HOME/.vim/autoload" "$HOME/.vim" "$HOME/.tmux/plugins" "$HOME/.tmux" "$HOME/.config/byobu" "$HOME/.config/herdr" "$HOME/.config/terminator" 2>/dev/null || true
  log "removed plugins (antidote, tmux-resurrect, tmux-continuum, vim-plug)"
  # what the links and the old-setup cleanup moved aside
  for ((i = 1; i < ${#LINKS[@]}; i += 2)); do restore "${LINKS[i]}"; done
  for i in .zlogin .zlogout .zpreztorc .vim; do restore "$i"; done
}

uninstall_system() {
  if compgen -G "$TLS_DIR/dotfiles-windows-*.crt" >/dev/null; then
    sudo sh -c "rm -f $TLS_DIR/dotfiles-windows-*.crt" && sudo update-ca-certificates --fresh >/dev/null 2>&1
    log "TLS: Windows' certificates removed from WSL's trusted certificates (on a TLS-inspecting network, downloads fail again)"
  fi
  if have git && [[ $(git -C "$DOT" config --local core.hooksPath 2>/dev/null) == .githooks ]]; then
    git -C "$DOT" config --local --unset core.hooksPath
    log "git: this repo's pre-commit hook turned off"
  fi
  local inc
  for inc in "$DOT" "$REPO"; do
    have git && git config --global --fixed-value --unset-all include.path "$inc/linux/git/delta.gitconfig" 2>/dev/null || continue
    log "git: delta pager include removed"
  done
  local kc; for kc in "${KITTY_CONFS[@]}"; do
    if unkitty "$kc" "$KITTY_INCLUDE" "$KITTY_OLD_INCLUDE" "$KITTY_HYPR_INCLUDE"; then log "kitty: include removed from ${kc/#$HOME/\~}"; fi
  done
  uninstall_ghq
  uninstall_env
  uninstall_ssh
  uninstall_geoip
  uninstall_suzieq
  uninstall_hyprland
  if [[ -f $WAYLE_LOGO ]]; then command rm -f "$WAYLE_LOGO"; log "wayle: menu button logo removed"; fi
  uninstall_gnome_input
  uninstall_cosmic
  if grep -qxF -e "$VSCODE_LINE" -e "${VSCODE_LINE/,/}" "$VSCODE_ARGV" 2>/dev/null; then
    local argv; argv=$(grep -vxF -e "$VSCODE_LINE" -e "${VSCODE_LINE/,/}" "$VSCODE_ARGV" || true)
    if [[ -z ${argv//[[:space:]\{\}]/} ]]; then command rm -f "$VSCODE_ARGV"  # only our key: we created it
    else printf '%s\n' "$argv" >| "$VSCODE_ARGV"; fi
    log "VS Code: password-store removed from argv.json"
  fi
  local app keys
  if app=$(herdr_app_dir) && [[ -f $app/layouts/dotfiles.json || -f $app/themes/dotfiles.json || -d $app/mods/claude-rc ]]; then
    command rm -rf "$app/layouts/dotfiles.json" "$app/themes/dotfiles.json" "$app/mods/claude-rc"
    python3 -I "$DOT/linux/herdr-app/choices.py" unset "$app" || true
    # shortcut: with no keys.json before the first install, this can be an older copy of ours; fix if that matters
    keys=$(oldest_backup herdr-app-keys.json)
    if [[ -n $keys ]]; then
      # today's, in case; not over the one to restore, when both runs started in the same second
      mkdir -p "$BACKUP"; [[ -e $BACKUP/herdr-app-keys.json ]] || cp "$app/keys.json" "$BACKUP/herdr-app-keys.json" || true
      cp "$keys" "$app/keys.json"
    elif cmp -s "$DOT/linux/herdr-app/keys.json" "$app/keys.json"; then command rm -f "$app/keys.json"; fi
    log "Herdr app: keys, layout, theme and mod removed"
  fi
  is_wsl && have cmd.exe || return 0
  local appdata profile settings f b
  appdata=$(cd /mnt/c && cmd.exe /c 'echo %LOCALAPPDATA%' 2>/dev/null | tr -d '\r')
  settings="$(wslpath "$appdata")/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json"
  b=$(oldest_backup windows-terminal-settings.json)
  if [[ -n $b && -f $settings ]]; then
    mkdir -p "$BACKUP"; cp "$settings" "$BACKUP/windows-terminal-settings.json"  # today's, in case
    cp "$b" "$settings"
    log "Windows Terminal: settings from before the first install restored (today's kept in $BACKUP)"
  fi
  profile=$(wslpath "$(cd /mnt/c && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')")
  f=$profile/.wslconfig b=$(oldest_backup wslconfig)
  if [[ -n $b ]]; then
    cp "$b" "$f"; log "WSL: .wslconfig restored (apply with 'wsl --shutdown')"
  elif [[ -f $f ]] && wslconfig_ours "$f"; then  # created by install.sh
    command rm -f "$f"; log "WSL: .wslconfig removed (apply with 'wsl --shutdown')"
  fi
  retire_yasb
}

uninstall() {
  sudo_session  # before the header, so the password prompt doesn't land under it
  typed "  ✦ dotfiles: uninstall ✦"
  section packages; uninstall_packages
  section configs; uninstall_configs
  section system; uninstall_system
  unlink_repo  # last: everything above goes through it
  printf '\n'
  log "done. Backups stay in ~/.dotfiles-backup; saved byobu tabs in ~/.local/share/tmux/resurrect"
  if [[ $(getent passwd "$(id -un)" | cut -d: -f7) == */zsh ]]; then log "default shell is still zsh; to change it: chsh -s /bin/bash"; fi
  log "to finish: rm -rf $REPO$(is_wsl && printf ' (and %%USERPROFILE%%\\dotfiles on Windows)')"
}

# ---------------------------------------------------------------- check
# --check: compare this machine with the repo and change nothing. Reports links that are missing or point elsewhere,
# packages that would be installed or uninstalled (packages.py --check), COSMIC keys changed in Settings, and git
# settings. Exit 1 when anything differs.
DRIFT=0
drift() { warn "$*"; DRIFT=1; }
check_links() {
  local i d src
  for ((i = 0; i < ${#LINKS[@]}; i += 2)); do
    d=${LINKS[i + 1]} src=$DOT/${LINKS[i]}
    [[ -z $(link_skip "$d") ]] || continue
    if [[ -L $HOME/$d && $(readlink "$HOME/$d") == "$src" ]]; then
      [[ -e $HOME/$d ]] || drift "links: ~/$d points to $src, which is missing"
    elif [[ -L $HOME/$d ]]; then drift "links: ~/$d points to $(readlink "$HOME/$d"), not ${LINKS[i]}"
    elif [[ -e $HOME/$d ]]; then drift "links: ~/$d is a file of its own, not a link to ${LINKS[i]}"
    else drift "links: ~/$d is missing (-> ${LINKS[i]})"; fi
  done
}
check_ssh() {
  have ssh || return 0
  grep -qxF "$SSH_MARK" "$SSH_CONF" 2>/dev/null || drift "ssh: ~/.ssh/config doesn't include the shared defaults (a re-run adds them)"
  if [[ -e $SSH_GEN.conf ]] && ! grep -qxF "$SSH_TOP_MARK" "$SSH_CONF" 2>/dev/null; then
    drift "ssh: ~/.ssh/config doesn't include the SecureCRT hosts (install.cmd --sshconfig <file> adds it)"
  fi
  local f; for f in $(ssh_wanted); do
    ssh_copy_ok "$f" || drift "ssh: ~/.ssh/$f differs from linux/ssh/$f, or isn't mode 600 (a re-run copies it)"
  done
}
check_cosmic() {
  have cosmic-session || return 0
  local i f s v
  for ((i = 0; i < ${#COSMIC_KEYS[@]}; i += 2)); do
    f=$COSMIC_CFG/${COSMIC_KEYS[i]} s=$COSMIC_STATE/${COSMIC_KEYS[i]}
    v=$(cosmic_value "${COSMIC_KEYS[i + 1]}")
    [[ -n $v && ! ( -f $f && $(<"$f") == "$v" ) ]] || continue
    if [[ -f $f && -f $s && $(<"$f") != "$(<"$s")" ]]; then drift "COSMIC: ${COSMIC_KEYS[i]} was changed in COSMIC Settings"
    else drift "COSMIC: ${COSMIC_KEYS[i]} isn't the repo's (a re-run sets it)"; fi
  done
  have cosmic-settings || return 0  # as configure_cosmic_theme: imported only with it
  local sum; sum=$(sha256sum "$DOT/linux/cosmic/SynthWave-84.ron" | cut -d' ' -f1)
  [[ -f $COSMIC_STATE/theme && $(<"$COSMIC_STATE/theme") == "$sum" ]] || drift "COSMIC: the SynthWave '84 theme isn't imported (a re-run does it)"
}
check_git() {
  have git && git -C "$DOT" rev-parse --git-dir >/dev/null 2>&1 || return 0  # as configure_git_hooks: a clone only
  [[ $(git -C "$DOT" config --local core.hooksPath) == .githooks ]] || drift "git: this repo's pre-commit hook is off (a re-run turns it on)"
  local r
  "$DOT/linux/repo-setup" upstream dotfiles "$REPO" || DRIFT=1
  if [[ -n $ENV_REPO ]]; then
    "$DOT/linux/repo-setup" upstream wiki "$(env_dir)" || DRIFT=1
  fi
  while IFS= read -r r; do
    "$DOT/linux/repo-setup" upstream "$r" || DRIFT=1
    "$DOT/linux/repo-setup" hooked "$r" || drift "git: the privacy check is off in $r (a re-run turns it on)"
  done < <(sed -n 's/^ *script:.*repo-setup" install \([^ '"'"']*\).*/\1/p' "$DOT/packages.yaml")
  if have delta && ! git config --global --get-all include.path 2>/dev/null | grep -qxF "$DOT/linux/git/delta.gitconfig"; then
    drift "git: the delta pager include is missing from ~/.gitconfig"
  fi
}
check_repo() {
  [[ $HOME/dotfiles -ef $REPO ]] || drift "links: ~/dotfiles doesn't lead to this repo ($REPO)"
  have ghq || return 0
  local p; p=$(project_path)
  [[ -z $p || $p -ef $REPO ]] || drift "ghq: $p doesn't lead to this repo ($REPO), so workon doesn't open it"
}
check() {
  section links; check_repo; check_links
  section packages
  if have apt-get && /usr/bin/python3 -c 'import yaml' 2>/dev/null; then
    /usr/bin/python3 -I "$DOT/linux/packages.py" linux --check || DRIFT=1
    if is_wsl && have winget.exe; then /usr/bin/python3 -I "$DOT/linux/packages.py" windows --check || DRIFT=1; fi
  else warn "packages: not on apt or no python3-yaml; not checked"; fi
  section settings; check_git; check_env; check_ssh; check_cosmic
  printf '\n'
  if (( DRIFT )); then warn "differs from the repo: a re-run of install.cmd fixes most of it"; return 1; fi
  log "matches the repo"
}

(( ENV_FLAG && NO_ENV )) && { echo "--env and --no-env exclude each other" >&2; exit 2; }
if [[ $ENV_FLAG -eq 0 && $NO_ENV -eq 0 && -f $ENV_FILE ]]; then ENV_REPO=$(env_repo "$(<"$ENV_FILE")") || exit 2; fi
if [[ $CHECK -eq 1 ]]; then check; exit $?; fi
if [[ $UNINSTALL -eq 1 ]]; then uninstall; exit 0; fi
((${#SSHOPTS[@]})) && [[ -z $SSHCONFIG ]] && { echo "--domain and --user go with --sshconfig <file>" >&2; exit 2; }
if [[ -n $SSHCONFIG ]]; then section ssh; ssh_from_securecrt "$SSHCONFIG"; exit $?; fi
if [[ $ENV_FLAG -eq 1 ]]; then mkdir -p "$(dirname "$ENV_FILE")"; printf '%s\n' "$ENV_REPO" >|"$ENV_FILE"; fi  # first: a run that stops early is picked up by the next
if [[ $PACKAGES -eq 1 ]]; then sudo_session; fi  # before the header, so the password prompt doesn't land under it
intro
trust_windows_root  # first: everything after downloads
. "$DOT/linux/tls-env.sh"  # trusted on an earlier run: tools with their own certificate list use the system's
link_repo  # before anything links into the repo
retire_yasb  # before packages: packages.py offers to uninstall YASB, so it is stopped first
if [[ $NO_ENV -eq 1 ]]; then drop_env; fi  # before packages: agents-dotfiles installs from there
# agents-dotfiles stops when `layer` names a checkout that's gone, and a failed package stops this run: get it back first
if [[ -n $ENV_REPO && -f $ENV_LAYER && ! -d $(<"$ENV_LAYER") ]]; then env_clone || true; fi
if [[ $PACKAGES -eq 1 ]]; then section packages; install_packages; fi
if [[ -n $ENV_REPO ]]; then section wiki; configure_env
elif [[ $NO_ENV -eq 1 ]]; then env_apply || warn "env: the agent setup failed (above); the next run tries again"; fi
section configs
link_project
fix_tmux_env  # after packages: that's where pyenv, rbenv and /usr/local/go are removed
retire_old_setup
link_configs
section plugins
bootstrap_plugins
reload_byobu  # after the configs and tmux's plugins
section system
patch_windows_terminal
configure_herdr_app
configure_wsl
configure_git
configure_ghq
configure_ssh
configure_geoip
configure_suzieq
configure_kitty
configure_hyprland
configure_wayle_logo
configure_vscode
configure_gnome_input
configure_cosmic
[[ -d $BACKUP ]] && log "backups in $BACKUP"
ssh_hint
outro
