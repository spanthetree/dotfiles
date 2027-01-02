# shellcheck shell=bash  # sourced by tests/lib.sh
# shellcheck disable=SC2088  # "~/..." here is text: labels and the installer's messages
# Where this repo's clone is: in ghq's tree with ~/dotfiles a link to it (new machines), or in ~/dotfiles with the ghq
# path a link to it (older ones). Same links and a clean --check from either path; workon finds it and the two repos.
P=~/Software/github.com/tester/dotfiles   # from origin, so a fork gets its own path
S=~/Software/github.com/spanthetree
apt-get install -y -qq zsh >/dev/null 2>&1
git config --global ghq.user tester
pick ghq project-wiki agents-dotfiles
track_fixture
git remote rename origin fixture
git remote add origin git@github.com:tester/dotfiles.git
at() { zsh -f -c "source $P/linux/zsh/projects.zsh; workon $1 >/dev/null 2>&1; pwd -P"; }   # where workon lands
clean() { "$1/install.cmd" --check --no-fx; }
run() { "$1/install.cmd" --no-fx </dev/null >/tmp/out 2>&1 || { cat /tmp/out; return 1; }; }

step "a new machine: cloned in ghq's tree"
mkdir -p "${P%/*}" && cp -a /d $P
ok "installs" run $P
ok "~/dotfiles links to the clone" test "$(readlink ~/dotfiles)" = $P
ok "configs linked through it" test "$(readlink ~/.zshrc)" = ~/dotfiles/linux/zsh/zshrc
ok "--check clean by the ghq path" clean $P
ok "  and by ~/dotfiles" clean ~/dotfiles
ok "workon dotfiles" test "$(at dotfiles)" = $P
ok "workon project-wiki" test "$(at project-wiki)" = $S/project-wiki
ok "workon agents-dotfiles" test "$(at agents-dotfiles)" = $S/agents-dotfiles

step "links made straight to the clone (before ~/dotfiles was the link): remade, not backed up"
command rm -rf ~/.dotfiles-backup && ln -sfn $P/linux/zsh/zshrc ~/.zshrc
ok "re-run" run $P
ok "remade" test "$(readlink ~/.zshrc)" = ~/dotfiles/linux/zsh/zshrc
no "no backup" test -e ~/.dotfiles-backup

step "--uninstall: the link goes, the clone stays"
~/dotfiles/install.cmd --uninstall --yes --no-fx </dev/null >/dev/null
no "~/dotfiles gone" test -L ~/dotfiles
no "configs unlinked" test -L ~/.zshrc
ok "clone kept" test -f $P/install.cmd

step "an older machine: the clone is ~/dotfiles"
command mv $P ~/dotfiles
ok "installs" run ~/dotfiles
ok "clone not moved" test -d ~/dotfiles/.git -a ! -L ~/dotfiles
ok "ghq path links to it" test "$(readlink $P)" = ~/dotfiles
ok "workon dotfiles" test "$(at dotfiles)" = ~/dotfiles
ok "--check clean by the ghq path" clean $P

step "another clone at the ghq path: left alone, and named"
command rm -f $P && cp -a /d $P
ok "installs" run ~/dotfiles
ok "warned" grep -q "isn't this repo" /tmp/out
ok "still a clone of its own" test -d $P/.git -a ! -L $P
no "--check reports it" clean ~/dotfiles
command rm -rf $P

step "--uninstall from ~/dotfiles"
~/dotfiles/install.cmd --uninstall --yes --no-fx </dev/null >/dev/null
no "ghq link gone" test -L $P
ok "clone kept" test -d ~/dotfiles/.git
