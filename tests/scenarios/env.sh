# shellcheck shell=bash  # sourced by tests/lib.sh
# install.cmd --env: this machine's wiki repo. Sign-in, clone, routes, layer; remembered; the old wiki's checkout goes
# only when asked and nothing is lost; a failed clone leaves the machine as it was; --no-env, --check, --uninstall.
CONF=~/.config OLD=~/Software/github.com/tester/home-wiki NEW=~/Software/git.test/acme/work-wiki
ROUTES=$CONF/project-wiki/wikis LAYER=$CONF/agents-dotfiles/layer
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t
wiki_repo() {  # wiki_repo <remote dir> <rule>: a wiki with an agents/ folder
  local w; w=$(mktemp -d)
  git init -q -b main "$w"; mkdir -p "$w/agents/rules"
  printf 'id\ttype\ttitle\trepo\tpath\n' >"$w/items.tsv"
  printf '%s\n' "$2" >"$w/agents/rules/house.md"
  printf '.cache/\n' >"$w/.gitignore"
  git -C "$w" add -A; git -C "$w" commit -qm wiki
  mkdir -p "$(dirname "$1")"; git clone -q --bare "$w" "$1"
}
wiki_repo /srv/tester/home-wiki.git 'Rule of the home wiki.'
wiki_repo /srv/acme/work-wiki.git 'Rule of the work wiki.'
git config --global url./srv/tester/.insteadOf https://github.com/tester/
mkdir -p ~/.local/bin
cat >~/.local/bin/gh <<'EOF'
#!/bin/sh
echo "$*" >>/tmp/gh.log
case "$1 $2" in
  "auth status") test -e /tmp/signed-in ;;
  "auth login") touch /tmp/signed-in; git config --global url./srv/acme/.insteadOf https://git.test/acme/ ;;
  "auth setup-git") git config --global credential.https://git.test.helper '!gh auth git-credential' ;;
esac
EOF
chmod +x ~/.local/bin/gh
run() { out=$(./install.cmd --no-fx "$@" </dev/null 2>&1) || { echo "$out"; return 1; }; }
answer() {  # answer <text> <flags>: with a terminal
  out=$(script -qec "./install.cmd --no-fx ${*:2}" /dev/null <<<"$1" | tr -d '\r')
}
said() { grep -qF -- "$1" <<<"$out" || { echo "$out"; return 1; }; }
check() { ./install.cmd --check --no-fx "$@" >/tmp/check.log 2>&1; }
rule() { grep -qF "Rule of the $1 wiki." ~/.agents/AGENTS.md; }
routes() { [[ $(grep -v '^#' "$ROUTES") == "$1" ]] || { cat "$ROUTES"; return 1; }; }

step "a machine with a wiki, set up by hand"
pick project-wiki agents-dotfiles
track_fixture
mkdir -p "$(dirname $OLD)" $CONF/project-wiki
git clone -q https://github.com/tester/home-wiki.git $OLD
# shellcheck disable=SC2088  # the file has the ~ itself
printf '# by hand\n~/Software/github.com/tester/home-wiki  github.com/tester/* git/thing\n' >$ROUTES
cp $ROUTES /tmp/by-hand
run
ok "nothing about --env without it" eval '[[ ! -e $CONF/dotfiles/env && ! -e $LAYER ]] && cmp -s $ROUTES /tmp/by-hand'

step "bad names are refused before anything runs"
for bad in wiki ../x/y -a/b a/../b https://github.com/a/b ''; do
  no "'$bad'" ./install.cmd --no-fx --env "$bad" </dev/null 2>/dev/null
done
no "--env with --no-env" ./install.cmd --no-fx --env a/b --no-env </dev/null 2>/dev/null
no "nothing saved" test -e $CONF/dotfiles/env

step "--env with the wiki it already has: patterns kept, its agents/ used"
no "--check --env reports it" check --env tester/home-wiki
no "  and saves nothing" test -e $CONF/dotfiles/env
run --env tester/home-wiki
ok "saved" test "$(<$CONF/dotfiles/env)" = github.com/tester/home-wiki
ok "routes file that already says so: untouched" cmp $ROUTES /tmp/by-hand
ok "layer written" test "$(<$LAYER)" = $OLD
ok "its rule is in AGENTS.md" rule home
no "no sign-in needed" test -e /tmp/gh.log
ok "--check clean" eval 'check || { cat /tmp/check.log; false; }'

step "again, without the flag: fast-forwarded, routes from the wiki's own file"
w=$(mktemp -d); git clone -q /srv/tester/home-wiki.git "$w"
printf '# repos\ngithub.com/tester/*  # mine\ngit/other\n' >"$w/routes"
git -C "$w" add routes; git -C "$w" commit -qm routes; git -C "$w" push -q
before=$(git -C "$OLD" rev-parse origin/main)
no "new wiki commit upstream" check
ok "names the wiki" grep -q "wiki: upstream differs" /tmp/check.log
ok "tracking ref unchanged" test "$(git -C "$OLD" rev-parse origin/main)" = "$before"
run
ok "routes from the wiki" routes "$OLD github.com/tester/* git/other"
no "  not asked about wikis" grep -q 'another wiki' <<<"$out"
ok "--check clean" eval 'check || { cat /tmp/check.log; false; }'

step "private patterns for the commit hook: one list, from the wiki"
PAT=$CONF/dotfiles/private-patterns
linked() { test -L $PAT && [[ $(readlink $PAT) == "$OLD/dotfiles/private-patterns" ]]; }
no "none in the wiki: none here" test -e $PAT
git -C "$w" pull -q; mkdir -p "$w/dotfiles"; echo 'home-host' >"$w/dotfiles/private-patterns"
git -C "$w" add -A; git -C "$w" commit -qm patterns; git -C "$w" push -q
echo 'my own' >$PAT
run
ok "a different list of your own stays, with a warning" eval '[[ ! -L $PAT && $(<$PAT) == "my own" ]] && said "yours stays"'
no "  --check reports it" check
echo 'home-host' >$PAT
run
ok "the same list: linked" linked
ok "--check clean" eval 'check || { cat /tmp/check.log; false; }'
run
ok "  still linked on the next run" linked
run --no-env
ok "--no-env: your own file is back" eval '[[ ! -L $PAT && $(<$PAT) == home-host ]]'
command rm $PAT
run --env tester/home-wiki
ok "none here: linked" linked
wiki_repo /srv/tester/third-wiki.git 'Rule of the third wiki.'
t=$(mktemp -d); git clone -q /srv/tester/third-wiki.git "$t"; mkdir "$t/dotfiles"; echo third-host >"$t/dotfiles/private-patterns"
git -C "$t" add -A; git -C "$t" commit -qm patterns; git -C "$t" push -q
run --env tester/third-wiki
ok "another wiki with a list: linked to that one" eval '[[ -L $PAT && $(<$PAT) == third-host ]]'
run --env tester/home-wiki
ok "  and back" linked
command rm -rf ~/Software/github.com/tester/third-wiki

step "another wiki that can't be read: warned, everything as it was, tried again"
run --env git.test/acme/work-wiki
ok "says there's no terminal to sign in" said "no terminal to sign in to git.test"
ok "still on the old wiki" eval 'routes "$OLD github.com/tester/* git/other" && [[ $(<$LAYER) == "$OLD" ]] && rule home && test -d $OLD/.git'
no "--check reports the missing clone" check

step "with a terminal: signs in, clones to the ghq path, switches; work in the old wiki keeps it"
echo draft >$OLD/draft.md
answer y
ok "signed in" grep -q 'auth login --hostname git.test' /tmp/gh.log
ok "cloned" test -f $NEW/items.tsv
ok "routes and layer" eval 'routes "$NEW" && [[ $(<$LAYER) == "$NEW" ]]'
ok "says the wiki has no routes file" said "no routes file in the wiki"
ok "no list in the new wiki: your own file is back" eval '[[ ! -L $PAT && $(<$PAT) == home-host ]]'
ok "its rule replaced the old wiki's" eval 'rule work && ! rule home'
no "Claude Code no longer has the old folder" grep -q "$OLD" ~/.claude/settings.json
ok "old wiki kept: uncommitted" eval 'said "uncommitted: 1 files" && test -f $OLD/draft.md'

step "unpushed commits, a stash, a worktree or an unreachable remote keep it too"
git -C $OLD add draft.md; git -C $OLD commit -qm draft
answer y --env git.test/acme/work-wiki
ok "unpushed" eval 'said "not pushed: 1 commits" && test -d $OLD'
git -C $OLD reset -q --hard HEAD~1; echo x >>$OLD/items.tsv; git -C $OLD stash -q
answer y --env git.test/acme/work-wiki
ok "stashed" eval 'said "stashed: 1" && test -d $OLD'
git -C $OLD stash drop -q; git -C $OLD worktree add -q --detach /tmp/wt
answer y --env git.test/acme/work-wiki
ok "worktree" eval 'said "worktrees: 1" && test -d $OLD'
git -C $OLD worktree remove /tmp/wt; mv /srv/tester /srv/away
answer y --env git.test/acme/work-wiki
ok "remote gone" eval "said \"remote can't be reached\" && test -d \$OLD"
mv /srv/away /srv/tester

step "nothing to lose: asked, and only a yes deletes"
mkdir $OLD/.cache; touch $OLD/.cache/x
run --yes --env git.test/acme/work-wiki
ok "kept without a terminal, --yes too" eval 'said "no terminal to ask" && test -d $OLD'
answer '' --env git.test/acme/work-wiki
ok "kept on Enter; ignored files named" eval 'said "would go with it: .cache/" && test -d $OLD'
run
no "not asked on a plain run" grep -q 'another wiki' <<<"$out"
answer y --env git.test/acme/work-wiki
no "deleted on y" test -e $OLD
ok "the new one is still there" test -f $NEW/items.tsv
ok "--check clean" eval 'check || { cat /tmp/check.log; false; }'

step "the clone is gone: back on the next run"
command rm -rf $NEW
run
ok "cloned again" test -f $NEW/items.tsv
ok "--check clean" eval 'check || { cat /tmp/check.log; false; }'

step "--no-env: forgotten, earlier files back, the clone stays"
run --no-env
no "forgotten" eval 'test -e $CONF/dotfiles/env -o -e $LAYER'
ok "the routes written by hand are back" cmp $ROUTES /tmp/by-hand
no "its rule is gone" rule work
ok "clone kept" test -f $NEW/items.tsv

step "not a wiki: not used"
git init -q --bare -b main /srv/tester/plain.git
run --env tester/plain
ok "says so" said "isn't a wiki"
no "layer not written" test -e $LAYER

step "--uninstall"
run --env git.test/acme/work-wiki
ok "set up again" eval 'rule work'
run --uninstall --yes
no "choice, layer and sign-in helper gone" eval 'test -e $CONF/dotfiles/env -o -e $LAYER || git config --global --get-all credential.https://git.test.helper'
ok "the routes written by hand are back" cmp $ROUTES /tmp/by-hand
ok "clone kept" test -f $NEW/items.tsv
