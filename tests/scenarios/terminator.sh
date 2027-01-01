# shellcheck shell=bash  # sourced by tests/lib.sh
# Terminator on a virtual display, with real key presses: byobu and its sidebar start in it and get their keys.
apt-get install -y -qq terminator xvfb xdotool xclip dbus-x11 byobu tmux zsh locales openbox >/dev/null 2>&1
yaml <<<'linux: []'
# WSL is read from /proc/version, which a container shares with its host
sed -i "s/^if '! grep -qi microsoft .*' {/if true {/" linux/byobu/profile.tmux
run() { ./install.cmd --no-packages --no-fx </dev/null; }

step "linked only where Terminator is installed"
run
ok "config linked" cmp ~/.config/terminator/config linux/terminator/config

step "byobu starts in Terminator"
chsh -s /bin/zsh
mkdir -p ~/Software/app/.git
export DISPLAY=:9 LANG=C.UTF-8 SHELL=/bin/zsh
Xvfb :9 -screen 0 2400x1000x24 >/dev/null 2>&1 &
sleep 1; openbox >/dev/null 2>&1 &
cd ~/Software/app || exit 1
dbus-run-session -- terminator -u -m >/tmp/terminator.log 2>&1 &
outer() { local s; for s in /tmp/tmux-0/byobu-sidebar-*; do tmux -S "$s" "$@"; done; }
want() { local what=$1 i; shift; for ((i = 0; i < 80; i++)); do "$@" && break; sleep 0.25; done
  "$@" || { command cat /tmp/terminator.log; outer capture-pane -p -t %0; tmux list-clients; } || true; ok "$what" "$@"; }
is() { [[ $(tmux display -p "$1" 2>/dev/null) == "$2" ]]; }
# F8 as its keycode, 74: with 26.04's keymap, xdotool presses Alt with it when given the name
key() { xdotool key "$@"; sleep 0.6; }
focus() { [[ $(outer display -p '#{pane_id}' 2>/dev/null) == "$1" ]]; }
in_sidebar() { [[ $(outer display -p '#{pane_id}' 2>/dev/null) == %[1-9]* ]]; }
want "with the sidebar" eval '[[ $(outer list-panes 2>/dev/null | wc -l) == 2 ]]'
want "byobu attached" eval '[[ -n $(tmux list-clients 2>/dev/null) ]]'
sleep 3

step "keys reach byobu"
tmux split-window -h
key alt+Left; want "Alt-Left: the left pane" is '#{pane_at_left}' 1
key alt+Left; want "again: the sidebar" in_sidebar
key alt+Right; want "Alt-Right: back" focus %0
key alt+s; key alt+s; want "Alt-S hides and shows it" in_sidebar
key Escape; want "Esc: back" focus %0
n=$(tmux display -p '#{window_index}')
key 74; want "F8: new tab" is '#{window_index}' $((n + 1))
key ctrl+Prior; want "Ctrl-PgUp: previous tab" is '#{window_index}' "$n"
key ctrl+Next; want "Ctrl-PgDn: next tab" is '#{window_index}' $((n + 1))
tmux rename-window moved
key ctrl+shift+Prior; want "Ctrl-Shift-PgUp moves the tab" eval '[[ $(tmux list-windows -F "#W" | head -n 1) == moved ]]'
key alt+1; want "Alt-1: first tab" is '#{window_index}' 1

step "text copied in byobu reaches the desktop's clipboard"
tmux send-keys 'clear; echo copied-in-byobu' Enter; sleep 1
tmux copy-mode; tmux send-keys -X cursor-up; tmux send-keys -X select-line; tmux send-keys -X copy-pipe-and-cancel
want "clipboard" eval 'timeout 2 xclip -o -sel c 2>/dev/null | grep -q .'

step "a re-run reloads the running byobu, and keeps its tabs"
tmux list-windows -aF '#S #I #W #{pane_pid}' >/tmp/tabs
cd /d || exit 1
tmux unbind -n M-Left
run
ok "the key is back" eval 'tmux list-keys -T root | grep -q "M-Left .*sidebar.py left"'
sleep 3
ok "same tabs" eval 'tmux list-windows -aF "#S #I #W #{pane_pid}" | diff /tmp/tabs -'

step "uninstall"
pkill terminator || true
./install.cmd --uninstall --yes --no-fx </dev/null
no "config link gone" test -L ~/.config/terminator/config
