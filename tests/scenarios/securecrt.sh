# shellcheck shell=bash  # sourced by tests/lib.sh
# SecureCRT import: install.cmd --sshconfig turns the sample sessions (tests/securecrt: fake hosts) into
# ~/.ssh/config.d and includes that first so its settings win (a plain run only says how); ssh-open lists and opens
# them; --uninstall takes it all out.
step "an sshd, a config of the user's own, the installer"
apt-get install -y -qq openssh-server openssh-client tmux fzf zsh >/dev/null 2>&1
mkdir -p /run/sshd ~/.ssh && chmod 700 ~/.ssh
ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519 && cat ~/.ssh/id_ed25519.pub >> ~/.ssh/authorized_keys
/usr/sbin/sshd
printf 'Host custom\n  HostName 127.0.0.1\nHost zz-broken\n  HostName nowhere.invalid\nHost *\n  User wrong\n  StrictHostKeyChecking accept-new\n' >| ~/.ssh/config
yaml <<'EOF2'
linux:
  - git
  - curl
EOF2
track_fixture
out=$(./install.cmd --no-fx </dev/null 2>&1)
opt() { ssh -n -G "$1" | awk -v k="$2" '$1 == k { sub(/^[^ ]+ /, ""); print }'; }
s2s() { /usr/bin/python3 -I linux/ssh/securecrt2ssh.py "$@"; }
no "a plain run doesn't convert or include anything" grep -q securecrt ~/.ssh/config
ok "  but says how, at the end" grep -q 'install.cmd --sshconfig <Sessions folder or XML export>' <<<"$out"
ok "ssh-open linked" test -x ~/.local/bin/ssh-open
no "--sshconfig needs a file" ./install.cmd --sshconfig

step "install.cmd --sshconfig with the sample Sessions directory"
ok "converts" ./install.cmd --no-fx --sshconfig tests/securecrt/Sessions
ok "the include is first" eval 'head -2 ~/.ssh/config | tail -1 | grep -qx "Include ~/.ssh/config.d/securecrt.conf"'
ok "a re-run doesn't add it twice" eval './install.cmd --no-fx --sshconfig=tests/securecrt/Sessions >/dev/null &&
  [[ $(grep -c "^Include ~/.ssh/config.d/securecrt.conf" ~/.ssh/config) == 1 ]]'
no "a plain run no longer shows the hint" eval './install.cmd --no-fx </dev/null 2>&1 | grep -q "install.cmd --sshconfig <"'
ok "mode 600, dir 700" eval '[[ $(stat -c %a ~/.ssh/config.d/securecrt.{conf,other} ~/.ssh/config.d | xargs) == "600 600 700" ]]'
no "writes nowhere but ~/.ssh" s2s -o /d/inventory.conf tests/securecrt/Sessions
no "  (nothing written)" test -e /d/inventory.conf
ok "folders kept, shared top folder dropped" test "$(opt Core/rtr-1-old hostname)" = localhost
ok "short alias where unique" test "$(opt rtr-1-old hostname)" = localhost
ok "no short alias for a name in two folders" test "$(opt sw-2 hostname)" = sw-2
ok "its user wins over the user's Host *" test "$(opt Core/rtr-1-old user)" = root
ok "Host * still applies where it sets none" test "$(opt Edge/sw-2 user)" = wrong
ok "jump host: through its session" test "$(opt Core/rtr-1-old proxycommand)" = "ssh -W '[%h]:%p' Jump/bastion"
ok "old algorithms for that host only" eval 'opt Core/rtr-1-old kexalgorithms | grep -q diffie-hellman-group14-sha1 &&
  ! opt Jump/bastion kexalgorithms | grep -q diffie-hellman-group14-sha1'
ok "port, key file" eval '[[ $(opt Core/sw-2 port) == 2222 && $(opt Core/sw-2 identityfile) == /mnt/c/Users/tester/.ssh/id_lab ]]'
ok "unconverted firewall noted" grep -q 'firewall "Corp SOCKS" not converted' ~/.ssh/config.d/securecrt.conf
no "no saved password" grep -rq deadbeef ~/.ssh/config.d
no "Default and folder data skipped" grep -qiE 'Default|FolderData' ~/.ssh/config.d/securecrt.conf
ok "telnet and serial listed apart" eval 'grep -qP "^Console/cs-1-port-5\ttelnet\t192.0.2.50\t2005$" ~/.ssh/config.d/securecrt.other &&
  grep -qP "^Console/usb-console\tserial\tCOM3\t9600$" ~/.ssh/config.d/securecrt.other'
ok "connects through the jump host (with zsh as the login shell: ssh runs ProxyCommand in it)" ssh -o BatchMode=yes Core/rtr-1-old true
ok "a short hostname stays as it is without --domain" test "$(opt Edge/fw-1 hostname)" = fw-1
ok "--domain completes short hostnames" eval './install.cmd --no-fx --sshconfig tests/securecrt/Sessions --domain lab.example.test >/dev/null &&
  [[ $(opt Edge/fw-1 hostname) == fw-1.lab.example.test ]]'
ok "  but not IP addresses or localhost" eval '[[ $(opt Edge/sw-2 hostname) == 192.0.2.22 && $(opt Core/rtr-1-old hostname) == localhost ]]'
ok "  and a later run keeps it" eval './install.cmd --no-fx --sshconfig tests/securecrt/Sessions >/dev/null &&
  [[ $(opt Edge/fw-1 hostname) == fw-1.lab.example.test ]]'
ok "  until --domain= drops it" eval './install.cmd --no-fx --sshconfig tests/securecrt/Sessions --domain= >/dev/null &&
  [[ $(opt Edge/fw-1 hostname) == fw-1 ]]'
no "--domain needs --sshconfig" ./install.cmd --domain lab.example.test
ok "--user: for sessions that name no user, over the user's Host *" eval './install.cmd --no-fx --sshconfig tests/securecrt/Sessions --user ops.tester >/dev/null &&
  [[ $(opt Edge/sw-2 user) == ops.tester ]]'
ok "  a session's own user still wins" test "$(opt Core/rtr-1-old user)" = root
ok "  and a later run keeps it" eval './install.cmd --no-fx --sshconfig tests/securecrt/Sessions >/dev/null && [[ $(opt Edge/fw-1 user) == ops.tester ]]'
ok "  until --user= drops it" eval './install.cmd --no-fx --sshconfig tests/securecrt/Sessions --user= >/dev/null && [[ $(opt Edge/fw-1 user) == wrong ]]'
no "--user rejects what isn't a user name" s2s -n --user 'a b' tests/securecrt/Sessions
no "--domain rejects what isn't a domain" s2s -n --domain 'a b' tests/securecrt/Sessions
cp -a tests/securecrt/Sessions /tmp/bad && cp ~/.ssh/config.d/securecrt.conf /tmp/good.conf
printf 'S:"Hostname"=192.0.2.22 two words\r\n' >> /tmp/bad/Lab/Edge/sw-2.ini
no "a config ssh would reject isn't written (one bad line stops every connection)" ./install.cmd --no-fx --sshconfig /tmp/bad
ok "  the last good one stays" cmp -s /tmp/good.conf ~/.ssh/config.d/securecrt.conf

step "an XML settings export"
xml=$(s2s -n tests/securecrt/export.xml)
ok "jump host, port, user" eval 'grep -qE "ProxyCommand ssh -W .\[%h\]:%p. dc-1/oob" <<<"$xml" && grep -q "Port 2022" <<<"$xml" && grep -q "User netops" <<<"$xml"'
no "telnet not in the ssh config" grep -q 198.51.100.9 <<<"$xml"

step "ssh-open"
# shellcheck disable=SC2034  # used in the eval'd checks
rows=$(ssh-open --list)
ok "lists the hosts, telnet, serial and the user's own" eval 'grep -qP "^Core/rtr-1-old\tlocalhost\tssh$" <<<"$rows" &&
  grep -qP "^Console/cs-1-port-5\t192.0.2.50 2005\ttelnet$" <<<"$rows" && grep -qP "\tserial$" <<<"$rows" &&
  grep -qP "^custom\t127.0.0.1\tssh$" <<<"$rows"'
ok "grouped by folder" eval '[[ $(cut -f1 <<<"$rows" | grep -n "^Core/" | cut -d: -f1 | tr "\n" " ") == "3 4 " ]]'
ok "preview: the jump host" eval 'ssh-open --preview Core/rtr-1-old ssh | grep -qE "^proxycommand ssh -W .\[%h\]:%p. Jump/bastion$"'
tmux -L test new -d -x 120 -y 30 -s t
tmux -L test new-window -t t: "FZF_DEFAULT_OPTS=--filter=rtr-1-old ssh-open; sleep 30"
for _ in $(seq 20); do tmux -L test list-windows -t t -F '#W' | grep -qx rtr-1-old && break; sleep 0.5; done
ok "opens it in a new window, named after the host" eval 'tmux -L test list-windows -t t -F "#W" | grep -qx rtr-1-old'
connected() { local _; for _ in $(seq 20); do pgrep -f '^ssh Core/rtr-1-old' >/dev/null && return 0; sleep 0.5; done; return 1; }
ok "  connected" connected
tmux -L test set -g default-shell "$(command -v zsh)"   # byobu's usual shell, as installed
tmux -L test new-window -t t: "FZF_DEFAULT_OPTS=--filter=zz-broken ssh-open; sleep 30"
failed() { local _; for _ in $(seq 20); do tmux -L test capture-pane -p -t t:zz-broken 2>/dev/null |
  grep -q 'exited (255): press a key' && return 0; sleep 0.5; done; return 1; }
ok "a failed connection keeps its window, with the error (zsh as tmux's shell)" failed
tmux -L test kill-server

step "--check, then --uninstall"
ok "--check: matches" ./install.cmd --check --no-fx
cp ~/.ssh/config /tmp/cfg && grep -vF -e 'Include ~/.ssh/config.d/securecrt.conf' -e '# dotfiles: generated hosts' /tmp/cfg >| ~/.ssh/config
no "--check: converted hosts that aren't included" ./install.cmd --check --no-fx
cp /tmp/cfg ~/.ssh/config
./install.cmd --uninstall --yes --no-fx </dev/null
no "include gone" grep -q 'securecrt' ~/.ssh/config
ok "the user's own config kept" grep -qx 'Host custom' ~/.ssh/config
no "generated files gone" test -e ~/.ssh/config.d
no "ssh-open gone" test -e ~/.local/bin/ssh-open
