# shellcheck shell=bash  # sourced by tests/lib.sh
# byobu's sidebar (linux/byobu/bin/sidebar.py), driven by keys through a second tmux that plays the terminal.
apt-get install -y -qq byobu tmux zsh locales openssh-server openssh-client >/dev/null 2>&1
export LANG=C.UTF-8 SHELL=/bin/bash
mkdir -p ~/.config/byobu ~/.local/bin ~/Software/app/.git ~/Software/other/.git ~/.claude/{sessions,projects/-root-Software-app}
for f in backend bin color.tmux datetime.tmux keybindings.tmux profile.tmux; do
  [[ -e /d/linux/byobu/$f ]] && ln -s "/d/linux/byobu/$f" ~/.config/byobu/
done
# a stand-in for Claude: a live session, as Claude records it, until its tab closes
cat > ~/.local/bin/claude <<'SH'
#!/bin/bash
id=${2:-22222222-2222-4222-8222-222222222222}
printf '{"pid":%s,"sessionId":"%s","cwd":"%s","procStart":"%s","entrypoint":"cli","status":"busy","name":"Started here","startedAt":1}' \
  $$ "$id" "$PWD" "$(sed 's/.*) //' /proc/$$/stat | cut -d' ' -f20)" > ~/.claude/sessions/$$.json
echo "claude $*"; sleep 1000
SH
printf '%s\n' '#!/bin/sh' 'echo "happier $*"; sleep 1000' > ~/.local/bin/happier
chmod +x ~/.local/bin/{claude,happier}
old=11111111-1111-4111-8111-111111111111
printf '%s\n' '{"type":"user","cwd":"/root/Software/app","entrypoint":"cli","message":{"content":"hi"}}' \
  '{"type":"custom-title","customTitle":"Fix the login page"}' > ~/.claude/projects/-root-Software-app/$old.jsonl

# A killed server can still own its socket when the next terminal starts.
term=wide
tty_() { tmux -L "term-$term" "$@"; }
screen() { tty_ capture-pane -p; }
keys() { local k; for k in "$@"; do tty_ send-keys -t :. "$k"; sleep 0.4; done; }
raw() { tty_ send-keys -t :. -l "$1"; sleep 0.4; }
shows() { screen | grep -qF -- "$1"; }
want() { local what=$1 i; shift; for ((i = 0; i < 40; i++)); do "$@" && break; sleep 0.25; done; "$@" || screen; ok "$what" "$@"; }
is() { [[ $(tmux display -p "$1" 2>&1) == "$2" ]]; }
wide() { [[ $(tmux list-clients -F '#{client_width}') == "$1" ]]; }
in_sidebar() { [[ $(tmux -S /tmp/tmux-0/byobu-sidebar-* display -p '#{pane_id}') != %0 ]]; }
in_byobu() { ! in_sidebar; }

step "starts beside byobu"
ok "its self-check" /d/linux/byobu/bin/sidebar.py --check
cd ~/Software/other || exit 1
tty_ -f /dev/null new -d -x 142 -y 40 "$HOME/.config/byobu/bin/sidebar.py; echo exited \$?; exec sleep 1000"
tty_ set -g status off; tty_ set -g extended-keys on; tty_ set -s set-clipboard on
want "the sidebar" shows PROJECTS
want "byobu, in what is left" wide 107
want "the session's tab" shows " ▾ "
ok "focus is in byobu" in_byobu
no "no line drawn with a glyph a pipe would show through" eval 'tty_ capture-pane -pe | grep "│" | grep -vq "48;2;52;41;79m│"'

step "Alt-arrows"
tmux split-window -h; tmux split-window -v
keys M-Up; ok "up" is '#{pane_index}' 2
keys M-Up M-Right; ok "stops at the edges" is '#{pane_index}' 2
keys M-Left; ok "left, still in byobu" is '#{pane_index}' 1
ok "  not yet in the sidebar" in_byobu
keys M-Left; want "left again: the sidebar" in_sidebar
keys M-Right; want "right: byobu" in_byobu
tmux kill-pane -a

step "Ctrl-Shift-T and Ctrl-Shift-N, as kitty and Windows Terminal send them"
raw $'\e[116;6u'; want "new tab" is '#{session_windows}' 2
tmux kill-window; want "  closed" is '#{session_windows}' 1
keys M-Left; want "in the sidebar" in_sidebar
raw $'\e[116;6u'; want "new tab from there" is '#{session_windows}' 2
want "  and focus is in it" in_byobu
tmux kill-window
first=$(tmux display -p '#{session_name}')
raw $'\e[110;6u'; want "new session" eval '[[ $(tmux list-clients -F "#{session_name}") != "$first" ]]'
new=$(tmux list-clients -F '#{session_name}'); tmux switch-client -t "=$first"; tmux kill-session -t "=$new"

step "hide and show"
keys M-s; want "Alt-S hides it when it is open" wide 142
keys M-s; want "Alt-S shows it" wide 107
want "  and enters it" in_sidebar
want "  drawn again" shows PROJECTS
keys Escape; want "Esc: back to byobu" in_byobu

step "resizing the terminal"
tty_ resize-window -x 60 -y 40; want "narrow: the sidebar keeps its width" wide 25
tty_ resize-window -x 30 -y 40; sleep 1
tty_ resize-window -x 142 -y 40; want "wide again: the same width" wide 107
keys M-Left a; want "  and it takes keys" shows "Esc clears"
keys Escape Escape; want "  Esc: back to byobu" in_byobu

step "tabs"
first=$(tmux display -p '#{window_index}')
tmux new-window -n second; second=$(tmux display -p '#{window_index}')
keys M-Left; want "lists the new tab" shows "$second second"
keys G k Enter; want "Enter goes to a tab" is '#{window_index}' "$first"
ok "  and into byobu" in_byobu
keys M-Left; keys G F2 C-u; raw renamed; keys Enter
want "F2 renames" eval 'tmux list-windows -F "#{window_name}" | grep -qx renamed'
keys C-w j; ok "Ctrl-W then another key: kept" eval 'tmux list-windows -F "#{window_name}" | grep -qx renamed'
keys C-w; want "Ctrl-W asks" shows "Close tab $second?"
keys C-w; want "Ctrl-W Ctrl-W closes" eval '! tmux list-windows -F "#{window_name}" | grep -qx renamed'

step "projects and sessions"
keys / ; raw login; want "/ finds a closed session" shows "Fix the login"
keys Down Enter Enter; want "Enter resumes it in a new tab" shows "claude --resume $old"
ok "  in its folder" is '#{pane_current_path}' /root/Software/app
ok "  keys go to byobu" in_byobu
keys M-Left Escape
want "it is listed as open, in this tab" eval 'screen | grep -q "● Claude · Started here  *tab "'
for _ in 1 2 3; do tty_ capture-pane -pe | grep -a "Started here"; sleep 0.35; done | sort -u > /tmp/pulse
ok "its mark pulses" test "$(wc -l < /tmp/pulse)" -gt 1
tabs=$(tmux list-windows | wc -l)
tmux select-window -t ":$first"
keys g j Enter; want "Enter on an open session goes to its tab" is '#{pane_current_path}' /root/Software/app
ok "  without a second copy" test "$(tmux list-windows | wc -l)" = "$tabs"
keys M-Left; raw $'\e[<0;5;2M'; raw $'\e[<0;5;2m'; want "a click folds a project" eval '! shows "● Claude · Started here"'
keys Enter; want "Enter on a project: a new session there" test "$(tmux list-windows | wc -l)" != "$tabs"

want "project defaults to Happier Claude" shows "happier claude"

step "another machine's sessions (sidebar-hosts): a user of its own behind an sshd"
useradd -m -s /bin/bash far
mkdir -p /run/sshd ~/.ssh ~far/.ssh ~far/.local/bin ~far/Software/{app,far-only}/.git ~far/.claude/{sessions,projects/x}
chmod 700 ~/.ssh ~far/.ssh
ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~far/.ssh/authorized_keys
/usr/sbin/sshd
# The container owns the server key. Don't race sshd's first listen with ssh-keyscan.
awk '{print "localhost", $1, $2}' /etc/ssh/ssh_host_ed25519_key.pub > ~/.ssh/known_hosts
cp ~/.local/bin/claude ~far/.local/bin/
printf '%s\n' '{"type":"user","cwd":"/home/far/Software/far-only","entrypoint":"cli","message":{"content":"hi"}}' \
  '{"type":"custom-title","customTitle":"Far and closed"}' > ~far/.claude/projects/x/33333333-3333-4333-8333-333333333333.jsonl
chown -R far: ~far
as_far() { su far -c "cd ~/Software/app && $1"; }
as_far 'tmux new-session -d -s main "exec ~/.local/bin/claude --resume 44444444-4444-4444-8444-444444444444"; tmux new-window -t main'
# one that only Remote Control shows
as_far 'setsid sleep 1000 >/dev/null 2>&1 & echo $! > ~/pid'; pid=$(< ~far/pid)
printf '{"pid":%s,"sessionId":"55555555-5555-4555-8555-555555555555","cwd":"/home/far/Software/app","procStart":"%s","entrypoint":"sdk-cli","status":"idle","name":"From the phone","startedAt":2,"bridgeSessionId":"session_abc"}' \
  "$pid" "$(sed 's/.*) //' "/proc/$pid/stat" | cut -d' ' -f20)" > ~far/.claude/sessions/phone.json
chmod 644 ~far/.claude/sessions/phone.json
printf '#!/bin/sh\necho "$1" > /tmp/opened\n' > ~/.local/bin/xdg-open; chmod +x ~/.local/bin/xdg-open
printf '# a comment\nfar@localhost\nnobody@localhost\n' > ~/.config/byobu/sidebar-hosts
side() { local s; for s in /tmp/tmux-0/byobu-sidebar-*; do tmux -S "$s" "$@"; done; }
side kill-pane -t :.0; keys M-s; want "the sidebar again" shows PROJECTS
want "its session, in the same project here" eval 'screen | grep -q "Claude · From the .*localhost"'
no "a remote project with only closed history stays folded away" shows far-only
want "one that refuses: offline" eval 'screen | grep -q "localhost  *offline"'
keys / ; raw phone; keys Down Down Enter Enter
want "Enter on a Remote Control session: its page" grep -qx 'https://claude.ai/code/session_abc' /tmp/opened
keys Escape / ; raw "started here localhost"; keys Down Down Enter Enter
want "Enter on one in a tab there: that tab" shows "claude --resume 44444444"
ok "  live, not a copy" test "$(pgrep -u far -fc '^/bin/bash .*bin/claude')" = 1
ok "  in a view of its own" eval '[[ $(as_far "tmux list-clients" | wc -l) == 1 && $(as_far "tmux list-sessions" | wc -l) == 2 ]]'
tmux kill-window; want "  gone with its tab here" eval '[[ $(as_far "tmux list-sessions" | wc -l) == 1 ]]'
keys M-Left Escape M-Left / ; raw "far and closed"
want "search reveals the remote project" shows far-only
keys Down Enter Enter
want "Enter on a closed one: resumed there" pgrep -u far -f 'claude --resume 33333333'
tmux kill-window; want "  and ends with its tab" eval '! pgrep -u far -f "claude --resume 33333333"'
as_far 'tmux kill-server'

step "ends with byobu, and byobu outlives it"
inner=$(tmux display -p '#{session_name}')
tmux detach-client -s "$inner"; want "byobu detached: the terminal is back" shows "exited 0"
ok "byobu is still there" tmux has-session -t "$inner"
no "no outer tmux left" pgrep -f 'byobu-sidebar-[0-9]'
want "no connection left" eval '! pgrep -x ssh && ! pgrep -u far -f "python3 -I - dump"'
tty_ kill-server
term=narrow
tty_ -f /dev/null new -d -x 90 -y 40 "$HOME/.config/byobu/bin/sidebar.py"; sleep 3
ok "a narrow terminal starts without it" eval '! shows PROJECTS'
tty_ kill-server; sleep 1
no "terminal closed: no outer tmux left" pgrep -f 'byobu-sidebar-[0-9]'
ok "byobu is still there" tmux has-session
tmux kill-server

step ".zprofile starts it, unless it is turned off"
mkdir -p ~/zd; cp /d/linux/zsh/zprofile ~/zd/.zprofile; : > ~/zd/.zshrc
login() { term=$1; tty_ -f /dev/null new -d -x 142 -y 40 "env -u TMUX -u TMUX_PANE ZDOTDIR=$HOME/zd zsh -l"; sleep 4; }
login default; want "by default: with the sidebar" shows PROJECTS; tty_ kill-server; tmux kill-server
touch ~/.config/byobu/no-sidebar
login plain; ok "off: plain byobu" eval '! shows PROJECTS && tmux has-session'; tty_ kill-server; tmux kill-server
command rm -f ~/.config/byobu/no-sidebar
touch ~/.config/byobu/disable-autolaunch
login disabled; ok "byobu turned off: neither" eval '! shows PROJECTS && ! tmux has-session 2>/dev/null'; tty_ kill-server
