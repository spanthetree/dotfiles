# shellcheck shell=bash  # sourced by tests/lib.sh
# Project commands (linux/zsh/projects.zsh): mkproject / workon / addproject / rmproject over ghq repos in ~/Software,
# old virtualenvwrapper venvs still used by workon, and migrate-venv moving a project to its own .venv.
step "ghq as packages.yaml installs it, uv, zsh"
mkdir -p ~/.local/bin
pick ghq
pk
ok "ghq installed" command -v ghq
apt-get install -y -qq zsh >/dev/null 2>&1
curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh >/dev/null 2>&1
git config --global user.name test && git config --global user.email test@users.noreply.github.com
git config --global init.defaultBranch main && git config --global ghq.user tester
S=$HOME/Software W=$HOME/Software/.virtualenvs
z() { zsh -f -c "source /d/linux/zsh/projects.zsh; $1"; }  # z <zsh code>: run it with the project commands loaded
is() { [[ $1 == "$2" ]] || { echo "    got: $1"; return 1; }; }   # is <got> <want>

step "mkproject: a repo under ~/Software, and cd into it"
ok "plain" is "$(z 'mkproject foo >/dev/null 2>&1; pwd')" "$S/github.com/tester/foo"
ok "a git repo" test -d "$S/github.com/tester/foo/.git"
ok "user/name" is "$(z 'mkproject someone/bar >/dev/null 2>&1; pwd')" "$S/github.com/someone/bar"
no "an unknown -t" z 'mkproject -t cobol baz 2>/dev/null'
no "two names" z 'mkproject a b 2>/dev/null'
ok "-t python: uv project with its .venv, mise turns it on" \
  z 'mkproject -t python py >/dev/null 2>&1 && test -x .venv/bin/python -a -f pyproject.toml && grep -q python.venv mise.toml'

step "workon: by name, also older flat repos and an old venv's name"
mkdir -p "$S/git/Legacy" && git -C "$S/git/Legacy" init -q
ok "ghq name" is "$(z 'workon foo; pwd')" "$S/github.com/tester/foo"
ok "older git/<name> repo" is "$(z 'workon Legacy; pwd')" "$S/git/Legacy"
no "unknown name" z 'workon nope 2>/dev/null'
mkdir -p "$W" && uv venv -q "$W/legacy" && echo "$S/git/Legacy" >| "$W/legacy/.project"
uv pip install -q --python "$W/legacy/bin/python" six
ok "the old venv's name finds its project" is "$(z 'workon legacy; pwd')" "$S/git/Legacy"
ok "and turns the old venv on" is "$(z 'workon Legacy; print $VIRTUAL_ENV')" "$W/legacy"
ok "lsproject lists them all" eval '[[ $(z lsproject | wc -l) == 4 ]]'

step "migrate-venv: the project's own .venv, from the old venv's packages"
ok "migrated, old venv deleted on y" eval "echo y | z 'workon Legacy; migrate-venv' >/dev/null"
ok "its packages came along" "$S/git/Legacy/.venv/bin/python" -c 'import six'
ok "mise.toml for it" grep -q python.venv "$S/git/Legacy/mise.toml"
ok "old venv gone" test ! -e "$W/legacy"
ok "workon no longer turns an old venv on" is "$(z 'workon Legacy; print -r -- "$VIRTUAL_ENV"')" ""

step "addproject: an existing folder joins"
mkdir -p /tmp/side && echo x >| /tmp/side/f
uv venv -q "$W/side" && echo /tmp/side >| "$W/side/.project"
ok "no remote: moved to git/<name>, made a repo" is "$(z 'addproject /tmp/side; pwd')" "$S/git/side"
ok "a repo now" test -d "$S/git/side/.git" -a ! -e /tmp/side
ok "its old venv follows" is "$(cat "$W/side/.project")" "$S/git/side"
mkdir -p /tmp/withremote && git -C /tmp/withremote init -q && git -C /tmp/withremote remote add origin https://github.com/someone/withremote.git
ok "with a remote: ghq's layout" is "$(z 'addproject /tmp/withremote 2>/dev/null; pwd')" "$S/github.com/someone/withremote"
ok "already a project" z 'addproject ~/Software/git/side >/dev/null'

step "rmproject: asks, and keeps work that's on no remote"
git -C "$S/git/side" add -A
no "uncommitted changes: refused" z 'rmproject side 2>/dev/null </dev/null'
git -C "$S/git/side" commit -q -m one
no "commits on no remote: refused" z 'rmproject side 2>/dev/null </dev/null'
no "-f, answered n: stays" eval "echo n | z 'rmproject -f side' >/dev/null"
ok "still there" test -d "$S/git/side"
ok "-f, answered y: deleted" eval "echo y | z 'rmproject -f side' >/dev/null"
ok "gone" test ! -e "$S/git/side"
ok "a clean repo with nothing unpushed needs no -f" eval "echo y | z 'rmproject withremote' >/dev/null"
ok "gone too" test ! -e "$S/github.com/someone/withremote"

step "getproject: clone into ghq's layout, or into an empty project made earlier"
ok "owner/repo: GitHub" is "$(z '_repo octocat/Hello-World' | paste -sd' ')" "github.com octocat/Hello-World https://github.com/octocat/Hello-World.git"
ok "host/owner/repo" is "$(z '_repo gitlab.com/group/sub/repo' | paste -sd' ')" "gitlab.com group/sub/repo https://gitlab.com/group/sub/repo.git"
ok "https URL kept" is "$(z '_repo https://github.com/octocat/Hello-World.git' | paste -sd' ')" "github.com octocat/Hello-World https://github.com/octocat/Hello-World.git"
ok "scp-style ssh URL" is "$(z '_repo git@github.com:octocat/Hello-World.git' | sed -n 2p)" "octocat/Hello-World"
ok "ssh:// with a port" is "$(z '_repo ssh://git@example.com:2222/team/repo' | sed -n 1,2p | paste -sd' ')" "example.com team/repo"
no "a bare name: refused" z '_repo foo 2>/dev/null'
ok "cloned, cd'd into it" is "$(z 'getproject octocat/Hello-World; pwd')" "$S/github.com/octocat/Hello-World"
ok "it's the upstream" test -f "$S/github.com/octocat/Hello-World/README"
ok "again: just cd" is "$(z 'getproject octocat/Hello-World; pwd')" "$S/github.com/octocat/Hello-World"
z 'mkproject early >/dev/null 2>&1'
ok "into an empty project" is "$(z 'getproject octocat/Hello-World early; pwd')" "$S/github.com/tester/early"
ok "its origin is the upstream" is "$(git -C "$S/github.com/tester/early" remote get-url origin)" https://github.com/octocat/Hello-World.git
ok "default branch checked out, tracking" is "$(git -C "$S/github.com/tester/early" rev-parse --abbrev-ref '@{u}')" origin/master
z 'mkproject busy >/dev/null 2>&1' && git -C "$S/github.com/tester/busy" commit -q --allow-empty -m mine
no "a project with commits: refused" z 'getproject octocat/Hello-World busy 2>/dev/null'
out=$(z 'getproject octocat/Hello-World busy' 2>&1 || true)
ok "says how to add it as upstream" grep -q 'git remote add upstream' <<<"$out"

step "installer: asks for ghq.user once when it isn't set, reports it when it is"
inst() { script -qec "./install.cmd --no-packages --no-fx" /dev/null <<<"$1" | tr -d '\r'; }
git config --global --unset ghq.user
out=$(inst octocat); echo "$out" | grep ghq
ok "asked" grep -q 'GitHub username' <<<"$out"
ok "set" is "$(git config --global ghq.user)" octocat
out=$(inst ''); echo "$out" | grep ghq
no "not asked again" grep -q 'GitHub username' <<<"$out"
ok "its value reported" grep -q 'ghq.user = octocat' <<<"$out"
git config --global --unset ghq.user
out=$(inst 'not valid!')
ok "a bad name: refused" grep -q "isn't a GitHub username" <<<"$out"
no "not set" git config --global ghq.user
out=$(inst '')
ok "Enter skips" grep -q 'ghq: skipped' <<<"$out"
no "not asked once skipped" grep -q 'GitHub username' <<<"$(inst '')"
git config --global --unset ghq.user 2>/dev/null || true
inst octocat >/dev/null
no "still skipped" git config --global ghq.user
command rm -f "$STATE/ghq-user-skipped"
inst octocat >/dev/null
ok "asked again once the skip file is gone" is "$(git config --global ghq.user)" octocat
./install.cmd --uninstall --yes --no-fx </dev/null >/dev/null
no "--uninstall unsets the name it set" git config --global ghq.user
git config --global ghq.user mine
./install.cmd --uninstall --yes --no-fx </dev/null >/dev/null
ok "--uninstall keeps a name set by hand" is "$(git config --global ghq.user)" mine
