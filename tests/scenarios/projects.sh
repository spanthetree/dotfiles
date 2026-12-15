# shellcheck shell=bash  # sourced by tests/lib.sh
# Project commands (linux/zsh/projects.zsh): mkproject / workon / addproject / rmproject over ghq repos in ~/Software,
# old virtualenvwrapper venvs still used by workon, migrate-venv moving a project to its own .venv, and workon reaching
# items in project wikis (PROJECT_WIKIS, items.tsv), and the wiki command keeping wikis in step with the repos.
step "ghq and glow as packages.yaml installs them, uv, zsh"
mkdir -p ~/.local/bin
pick ghq glow
pk
ok "ghq installed" command -v ghq
ok "glow installed, and runs" glow --version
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

step "project wikis: PROJECT_WIKIS and items.tsv; workon reaches items too"
WK=$S/github.com/tester/wiki E=projects/EXAMPLE-10-widgets
mkdir -p "$WK" && git -C "$WK" init -q
for d in $E $E/items/EXAMPLE-12-widget-support $E/items/EXAMPLE-120-metrics $E/items/EXAMPLE-13-guide \
  $E/items/EXAMPLE-14-old-widget $E/items/EXAMPLE-15-hello $E/items/EXAMPLE-16-lost projects/widget-ideas; do
  mkdir -p "$WK/$d"
done
{
  printf 'id\ttype\ttitle\trepo\tpath\n'
  printf 'EXAMPLE-10\tepic\tWidgets everywhere\t-\t%s\n' $E
  printf 'EXAMPLE-12\tstory\tAdd widget support\tgithub.com/tester/foo\t%s\n' $E/items/EXAMPLE-12-widget-support
  printf 'EXAMPLE-120\tstory\tWidget metrics\t-\t%s\n' $E/items/EXAMPLE-120-metrics
  printf 'EXAMPLE-13\tstory\tWrite the widget guide\t-\t%s\n' $E/items/EXAMPLE-13-guide
  printf 'EXAMPLE-14\ttask\tPort the old widget\tgit/Legacy\t%s\n' $E/items/EXAMPLE-14-old-widget
  printf 'EXAMPLE-15\tstory\tSay hello\tgithub.com/octocat/Hello-World\t%s\n' $E/items/EXAMPLE-15-hello
  printf 'EXAMPLE-16\ttask\tFix the lost one\tgit/Gone\t%s\n' $E/items/EXAMPLE-16-lost
  printf 'widget-ideas\tnote\tFollow-ups to the widget support\t-\tprojects/widget-ideas\n'
} >| "$WK/items.tsv"
mkdir -p /tmp/stub
printf '#!/bin/sh\nprintf "%%s\\n" "$*" > /tmp/fzf-args; cat > /tmp/fzf-in; head -n 1 /tmp/fzf-in\n' >| /tmp/stub/fzf
printf '#!/bin/sh\necho "claude $*"\n' >| /tmp/stub/claude
chmod +x /tmp/stub/fzf /tmp/stub/claude
zw() { PROJECT_WIKIS=$WK PATH=/tmp/stub:$PATH z "$1"; }  # zw <zsh code>: z with the fake wiki, fzf and claude stubbed
fz() { command rm -f /tmp/fzf-in; zw "$1"; }               # fz <zsh code>: zw, forgetting what fzf was last given

ok "without PROJECT_WIKIS: lsproject counts the wiki as a repo" eval '[[ $(z lsproject | wc -l) == 8 ]]'
no "without PROJECT_WIKIS: an item id finds nothing" z 'workon EXAMPLE-13 2>/dev/null'
ok "without PROJECT_WIKIS: repos still exact" is "$(z 'workon foo; pwd')" "$S/github.com/tester/foo"
ok "a repo substring, one hit: jumps" is "$(PATH=/tmp/stub:$PATH z 'workon hello-w; pwd')" "$S/github.com/octocat/Hello-World"
command rm -f /tmp/fzf-in; PATH=/tmp/stub:$PATH z 'workon tester/ >/dev/null' 2>/dev/null
ok "a repo substring, several hits: fzf asks with all of them" is "$(cut -f7 /tmp/fzf-in | sort | paste -sd' ')" \
  "github.com/tester/busy github.com/tester/early github.com/tester/foo github.com/tester/py github.com/tester/wiki"
ok "with --query" grep -q -- '--query=tester/' /tmp/fzf-args

ok "an item with a cloned repo: lands in the repo" is "$(zw 'workon EXAMPLE-12 2>/dev/null; pwd')" "$S/github.com/tester/foo"
ok "WORK_* set" is "$(zw 'workon EXAMPLE-12 2>/dev/null; print -r -- $WORK_ITEM $WORK_WIKI $WORK_ITEM_DIR')" \
  "EXAMPLE-12 $WK $WK/$E/items/EXAMPLE-12-widget-support"
ok "and exported" is "$(zw 'workon EXAMPLE-12 2>/dev/null; printenv WORK_ITEM')" EXAMPLE-12
ok "one hint line" is "$(zw 'workon EXAMPLE-12' 2>&1 >/dev/null)" "EXAMPLE-12 → github.com/tester/foo"
ok "a git/<name> repo, cloned" is "$(zw 'workon EXAMPLE-14 2>/dev/null; pwd')" "$S/git/Legacy"
ok "an item without a repo: its wiki folder" is "$(zw 'workon EXAMPLE-13 2>/dev/null; pwd')" "$WK/$E/items/EXAMPLE-13-guide"
ok "-w: the wiki folder, though it has a repo" is "$(zw 'workon -w EXAMPLE-12 2>/dev/null; pwd')" "$WK/$E/items/EXAMPLE-12-widget-support"
no "-w with no query: usage" zw 'workon -w 2>/dev/null'
ok "a repo after an item clears WORK_*" is "$(zw 'workon EXAMPLE-12 2>/dev/null; workon py; print -r -- ${WORK_ITEM-x}${WORK_WIKI-x}${WORK_ITEM_DIR-x}')" xxx

ok "exact id, case ignored" is "$(fz 'workon example-12 2>/dev/null; pwd')" "$S/github.com/tester/foo"
no "and wins over substrings (EXAMPLE-120): no fzf" test -e /tmp/fzf-in
ok "an epic's id is the epic, not its items" is "$(fz 'workon EXAMPLE-10 2>/dev/null; pwd')" "$WK/$E"
ok "a substring doesn't match an item's path (its parent's folder)" is "$(fz 'workon AMPLE-10 2>/dev/null; pwd')" "$WK/$E"
no "  so no fzf" test -e /tmp/fzf-in
ok "a substring, one hit: a bare number" is "$(fz 'workon 13 2>/dev/null; pwd')" "$WK/$E/items/EXAMPLE-13-guide"
fz 'workon widget >/dev/null 2>&1'
ok "a substring, several hits: fzf asks with ids, titles and repos" is "$(cut -f3 /tmp/fzf-in | paste -sd' ')" \
  "EXAMPLE-10 EXAMPLE-12 EXAMPLE-120 EXAMPLE-13 EXAMPLE-14 widget-ideas"
ok "shown as id, type, title and wiki" is "$(sed -n 1p /tmp/fzf-in | cut -f7)" "EXAMPLE-10  epic  Widgets everywhere  (wiki)"
fz 'workon >/dev/null 2>&1'
ok "no query: fzf over every repo (8) and item (8)" is "$(wc -l </tmp/fzf-in)" 16

command rm -rf "$S/github.com/octocat/Hello-World"
ok "not cloned, answered n: the wiki folder" is "$(echo n | zw 'workon EXAMPLE-15 2>/dev/null; pwd')" "$WK/$E/items/EXAMPLE-15-hello"
no "  nothing cloned" test -e "$S/github.com/octocat/Hello-World"
ok "not cloned, answered y: cloned, lands there" is "$(echo y | zw 'workon EXAMPLE-15 2>/dev/null; pwd')" "$S/github.com/octocat/Hello-World"
ok "  and WORK_* set" is "$(echo y | zw 'workon EXAMPLE-15 2>/dev/null; print -r -- $WORK_ITEM')" EXAMPLE-15
fz 'workon hello >/dev/null 2>&1'
ok "a repo and an item pointing at it are both offered" is "$(cut -f7 /tmp/fzf-in | paste -sd'|')" \
  "github.com/octocat/Hello-World|EXAMPLE-15  story  Say hello  (wiki)"
ok "a git/<name> repo that doesn't exist: no question, the wiki folder" \
  is "$(echo y | zw 'workon EXAMPLE-16 2>/dev/null; pwd')" "$WK/$E/items/EXAMPLE-16-lost"

no "rmproject never reaches a repo through an item" eval "echo y | zw 'rmproject -f EXAMPLE-12' 2>/dev/null"
no "  nor a wiki folder" eval "echo y | zw 'rmproject -f EXAMPLE-13' 2>/dev/null"
ok "  both still there" test -d "$S/github.com/tester/foo/.git" -a -d "$WK/$E/items/EXAMPLE-13-guide"

mkdir -p "$S/github.com/tester/notes"
ok "a missing wiki, or one without items.tsv, is skipped quietly" \
  is "$(PROJECT_WIKIS="/nope:$S/github.com/tester/notes::$WK" z 'workon EXAMPLE-13 2>&1; pwd')" \
  "EXAMPLE-13 → github.com/tester/wiki/$E/items/EXAMPLE-13-guide
$WK/$E/items/EXAMPLE-13-guide"
ok "cs without an item: plain claude" is "$(zw 'cs hi')" "claude hi"
ok "cs after workon <item>: the wiki attached" is "$(zw 'workon EXAMPLE-13 2>/dev/null; cs hi')" "claude --add-dir $WK hi"

step "wiki: repos kept in step with the wiki their path routes them to; Claude Code's hooks"
WK2=$S/github.com/tester/notes2
mkdir -p "$WK2" /tmp/wbin ~/.config/dotfiles && git -C "$WK2" init -q
printf 'id\ttype\ttitle\trepo\tpath\n' >| "$WK2/items.tsv"; printf '# Log\n' >| "$WK2/log.md"
printf '# for tests\n%s  github.com/tester/new*  git/*\n' "$WK2" >| ~/.config/dotfiles/wikis
ln -sf /d/linux/wiki/wiki /tmp/wbin/wiki
zk() { PATH=/tmp/wbin:/tmp/stub:$PATH z "$1"; }  # zk <zsh code>: z with the wiki command
row() { awk -F'\t' -v r="$1" '$4 == r {print $1}' "$WK2/items.tsv"; }  # row <repo>: its item's id

zk 'mkproject newone >/dev/null 2>&1'
ok "mkproject: a routed repo gets a project stub" is "$(row github.com/tester/newone)" newone
ok "  page, handoff and a log entry" eval "grep -q 'not read yet' '$WK2/projects/newone/newone.md' && test -f '$WK2/projects/newone/handoff.md' && grep -q 'sync | newone added' '$WK2/log.md'"
zk 'mkproject other >/dev/null 2>&1'
ok "  a repo no route takes: left out" is "$(row github.com/tester/other)" ""
mkdir -p /tmp/newfolder && git -C /tmp/newfolder init -q
zk 'addproject /tmp/newfolder >/dev/null 2>&1'
ok "addproject: git/<name> too" is "$(row git/newfolder)" newfolder
echo y | zk 'rmproject -f newone >/dev/null 2>&1'
ok "rmproject: out of items.tsv" is "$(row github.com/tester/newone)" ""
ok "  its page kept, marked removed" grep -q '^status: removed' "$WK2/projects/newone/newone.md"
ok "sync: a repo cloned some other way joins" eval "PATH=/tmp/wbin:\$PATH wiki sync >/dev/null && [[ \$(row git/Legacy) == legacy ]]"
no "  the wiki itself never does" eval "grep -q notes2 '$WK2/items.tsv'"
ok "wiki of <path>: the item, and what a session should do" eval "PATH=/tmp/wbin:\$PATH wiki of '$S/git/Legacy' | grep -q 'tracked as legacy'"
git -C "$S/git/Legacy" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$S/git/Legacy" worktree add -q --detach .claude/worktrees/rc  # where Remote Control puts a session
ok "  from a worktree: its main repo's" eval "PATH=/tmp/wbin:\$PATH wiki of '$S/git/Legacy/.claude/worktrees/rc' | grep -q 'tracked as legacy'"
mkdir -p /tmp/addon && git -C /tmp/addon init -q && ln -s /tmp/addon "$S/git/Addon"  # a repo that lives elsewhere
PATH=/tmp/wbin:$PATH wiki add "$S/git/Addon" >/dev/null
ok "  from a linked repo's real folder (a session's cwd): the link's" eval "PATH=/tmp/wbin:\$PATH wiki of /tmp/addon | grep -q 'tracked as addon'"
command rm -f /tmp/fzf-in; zk 'workon >/dev/null 2>&1'
ok "workon offers the routed wiki's items, with no PROJECT_WIKIS" grep -q 'newfolder  project  newfolder  (notes2)' /tmp/fzf-in

H() { PATH=/tmp/wbin:/tmp/stub:$PATH wiki hook "$1"; }
printf '{"type":"assistant","message":{"content":[{"type":"tool_use"}]}}\n' >| /tmp/tr.jsonl
printf '# Rules\n' >| "$WK2/CLAUDE.md"  # a wiki with operations: start <id>, handoff <id>
out=$(printf '{"session_id":"t1","cwd":"%s","transcript_path":"/tmp/tr.jsonl"}' "$S/git/Legacy" | H session-start)
ok "SessionStart in a tracked repo: start, then handoff" eval 'grep -q "start legacy" <<<"$out" && grep -q "handoff legacy" <<<"$out"'
out=$(printf '{"session_id":"t1","prompt":"also fix newfolder please"}' | H prompt)
ok "a prompt naming another repo: its item too" grep -q 'tracked as newfolder' <<<"$out"
ok "  once a session" is "$(printf '{"session_id":"t1","prompt":"newfolder again"}' | H prompt)" ""
touch "$WK2/projects/legacy/handoff.md"
printf '{"session_id":"t1","transcript_path":"/tmp/tr.jsonl"}' | H session-end; sleep 1
ok "SessionEnd: a headless handoff for the item without one" grep -q 'claude -p .*wiki item newfolder' ~/.local/state/dotfiles/wiki-backstop.log
no "  none for the one that had it" grep -q 'wiki item legacy' ~/.local/state/dotfiles/wiki-backstop.log
mkdir -p ~/.claude && printf '{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine"}]}]}}\n' >| ~/.claude/settings.json
PATH=/tmp/wbin:$PATH wiki claude install
ok "claude install: our three hooks, theirs kept, the wiki's folder allowed" /usr/bin/python3 -c "
import json; d = json.load(open('$HOME/.claude/settings.json'))
assert sorted(d['hooks']) == ['SessionEnd', 'SessionStart', 'Stop', 'UserPromptSubmit'] and d['theme'] == 'dark'
assert d['permissions']['additionalDirectories'] == ['$WK2']"
ok "  check passes" env PATH=/tmp/wbin:$PATH wiki claude check
PATH=/tmp/wbin:$PATH wiki claude remove
ok "claude remove: only ours out" is "$(cat ~/.claude/settings.json | tr -d ' \n')" '{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine"}]}]}}'
command rm -rf ~/.config/dotfiles/wikis ~/.claude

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
ok "wiki rule and shared schema linked" test -L ~/.claude/rules/dotfiles-wikis.md -a -L ~/.config/dotfiles/wiki-schema.md
./install.cmd --uninstall --yes --no-fx </dev/null >/dev/null
no "--uninstall unsets the name it set" git config --global ghq.user
no "shared schema unlinked" test -e ~/.config/dotfiles/wiki-schema.md
git config --global ghq.user mine
./install.cmd --uninstall --yes --no-fx </dev/null >/dev/null
ok "--uninstall keeps a name set by hand" is "$(git config --global ghq.user)" mine
