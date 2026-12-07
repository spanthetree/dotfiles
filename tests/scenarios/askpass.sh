# shellcheck shell=bash  # sourced by tests/lib.sh
# ssh-askpass-op: ssh password prompts answered from 1Password (a stub op.exe here, with a fake password), only for
# the users listed, only once per connection; zshenv turns it on once a user is listed; --uninstall takes it out.
step "an sshd that takes passwords, a stub 1Password CLI, the installer"
apt-get install -y -qq openssh-server openssh-client zsh >/dev/null 2>&1
mkdir -p /run/sshd ~/.ssh && chmod 700 ~/.ssh
printf 'PasswordAuthentication yes\nKbdInteractiveAuthentication yes\n' >| /etc/ssh/sshd_config.d/test.conf
/usr/sbin/sshd
useradd -m tester && echo 'tester:fake-Pass-123' | chpasswd
mkdir -p /opt/op && cat >| /opt/op/op.exe <<'EOF2'
#!/bin/sh
# stub: `op.exe read --no-newline op://Test/Login/password` prints the password in /opt/op/pw, and counts the reads
[ "$1" = read ] || exit 1
echo x >> /opt/op/reads
case "$3" in op://Test/Login/password) printf '%s\r\n' "$(cat /opt/op/pw)" ;; *) echo "no item" >&2; exit 1 ;; esac
EOF2
chmod +x /opt/op/op.exe && echo fake-Pass-123 >| /opt/op/pw
export PATH=/opt/op:$PATH
yaml <<'EOF2'
linux:
  - git
EOF2
./install.cmd --no-fx </dev/null >/dev/null 2>&1
ok "linked" test -x ~/.local/bin/ssh-askpass-op
no "off until a user is listed" zsh -c '[[ -n ${SSH_ASKPASS:-} ]]'
login() {  # login <user> [auth]: ssh in with no terminal, so only ssh-askpass-op can answer
  setsid -w zsh -c "ssh -o StrictHostKeyChecking=accept-new -o PreferredAuthentications=${2:-password} \
    -o NumberOfPasswordPrompts=3 $1@127.0.0.1 true" </dev/null >/dev/null 2>&1
}
reads() { [[ -f /opt/op/reads ]] && wc -l </opt/op/reads || echo 0; }

step "ssh-askpass-op --add"
no "refuses an item it can't read" ssh-askpass-op --add tester op://Test/Nope/password
no "  (nothing listed)" test -e ~/.config/dotfiles/ssh-askpass
ok "lists a user" ssh-askpass-op --add tester op://Test/Login/password
ok "  mode 600" test "$(stat -c %a ~/.config/dotfiles/ssh-askpass)" = 600
ok "  a re-add replaces it" eval 'ssh-askpass-op --add tester op://Test/Login/password && [[ $(ssh-askpass-op --list | wc -l) == 1 ]]'
ok "zshenv turns it on" zsh -c '[[ $SSH_ASKPASS == ~/.local/bin/ssh-askpass-op && $SSH_ASKPASS_REQUIRE == force ]]'

step "logging in"
: >| /opt/op/reads
ok "password login, from 1Password" login tester
ok "keyboard-interactive login too" login tester keyboard-interactive
ok "  one read each" test "$(reads)" = 2
ok "a prompt that isn't a password isn't answered" eval '! SSH_ASKPASS_OP=/bin/false setsid -w ssh-askpass-op "Enter passphrase for key /k: " </dev/null'
no "a user not listed gets no password" eval 'ssh-askpass-op "other@127.0.0.1'"'"'s password: " </dev/null 2>/dev/null'
echo wrong-password >| /opt/op/pw; : >| /opt/op/reads
no "a stale password fails" login tester
ok "  and is tried once, not three times (no lockout)" test "$(reads)" = 1

mv /opt/op/op.exe /opt/op/op; echo fake-Pass-123 >| /opt/op/pw
ok "Linux: the op CLI when there's no op.exe" login tester
mv /opt/op/op /opt/op/op.exe

step "--remove, --uninstall"
echo fake-Pass-123 >| /opt/op/pw
ssh-askpass-op --add tester op://Test/Login/password >/dev/null
ok "--remove: the last user takes the list away" eval 'ssh-askpass-op --remove tester && [[ ! -e ~/.config/dotfiles/ssh-askpass ]]'
no "  and zshenv stops pointing ssh at it" zsh -c '[[ -n ${SSH_ASKPASS:-} ]]'
./install.cmd --uninstall --yes --no-fx </dev/null >/dev/null 2>&1
no "--uninstall: unlinked" test -e ~/.local/bin/ssh-askpass-op
