# shellcheck shell=bash  # sourced by tests/lib.sh
# project-wiki and agents-dotfiles: repos of their own since 9.0.0, installed through packages.yaml (linux/repo-setup).
# A machine from 8.x moves over with no question; checkouts are never pulled over local work; --uninstall.
step "a machine as 8.x left it: links into the repo, its records, per-machine config"
pick project-wiki agents-dotfiles
track_fixture
mkdir -p ~/.local/bin ~/.claude/rules ~/.config/dotfiles "$STATE"
for l in .local/bin/wiki .local/bin/artifacts .claude/rules/dotfiles-wikis.md .config/dotfiles/wiki-schema.md; do
  ln -s "/d/linux/${l##*/}" ~/"$l"  # where 8.x linked them: gone from the repo now, so they dangle
done
printf '# for tests\n%s/wiki  github.com/tester/*\n' "$HOME" > ~/.config/dotfiles/wikis
mkdir -p ~/wiki && printf 'id\ttype\ttitle\trepo\tpath\n' > ~/wiki/items.tsv
cat > "$STATE/linux.json" <<'EOF'
{"mermaid-js": {"kind": "script", "uninstall": "touch /tmp/asked-to-uninstall"},
 "dotfiles-agent-skills": {"kind": "script", "uninstall": "touch /tmp/asked-to-uninstall"}}
EOF
out=$(./install.cmd --no-fx </dev/null 2>&1); echo "$out" | grep -E 'project-wiki|agents-dotfiles' | head -20
no "no question about the moved entries" grep -q 'no longer in packages.yaml' <<<"$out"
no "  nor their uninstall" test -e /tmp/asked-to-uninstall
no "  their records dropped" grep -qE 'mermaid-js|dotfiles-agent-skills' "$STATE/linux.json"
ok "both recorded" eval 'recorded project-wiki && recorded agents-dotfiles'

step "the new layout"
PW=~/.local/share/project-wiki/repo AD=~/.local/share/agents-dotfiles/repo  # no ghq here: the fallback checkouts
ok "project-wiki cloned (no ghq: ~/.local/share)" test -d $PW/.git
ok "agents-dotfiles cloned" test -d $AD/.git
ok "wiki and artifacts linked from the checkout" eval '[[ $(readlink ~/.local/bin/wiki) == $PW/wiki/wiki && $(readlink ~/.local/bin/artifacts) == $PW/artifacts/artifacts ]]'
ok "agent-mcp from agents-dotfiles" eval '[[ $(readlink ~/.local/bin/agent-mcp) == $AD/agents/agent-mcp ]]'
no "old dangling links gone" eval 'test -L ~/.claude/rules/dotfiles-wikis.md -o -L ~/.config/dotfiles/wiki-schema.md'
ok "wiki config moved" eval 'test -f ~/.config/project-wiki/wikis -a ! -e ~/.config/dotfiles/wikis'
ok "--check clean" ./install.cmd --check --no-fx

step "updates: fast-forward only, never over local work"
git -C $PW reset -q --hard HEAD~1
ok "behind and clean: pulled" eval 'linux/repo-setup install spanthetree/project-wiki >/dev/null && [[ $(git -C $PW rev-parse HEAD) == $(git -C $PW rev-parse @{upstream}) ]]'
git -C $PW reset -q --hard HEAD~1 && echo mine >> $PW/README.md
out=$(linux/repo-setup install spanthetree/project-wiki)
ok "behind with local changes: left alone, and says so" grep -q "not pulled: local changes" <<<"$out"
ok "  the change kept" grep -qx mine $PW/README.md
git -C $PW checkout -q README.md && git -C $PW pull -q --ff-only

step "uninstall"
./install.cmd --uninstall --yes --no-fx </dev/null >/dev/null
no "links gone" eval 'test -e ~/.local/bin/wiki -o -e ~/.local/bin/agent-mcp'
no "fallback checkouts removed (nothing of yours in them)" eval 'test -e $PW -o -e $AD'

step "ghq installed later: the fallback checkout becomes a project, linked"
linux/repo-setup install spanthetree/project-wiki >/dev/null
printf '#!/bin/sh\n' > ~/.local/bin/ghq && chmod +x ~/.local/bin/ghq
GP=~/Software/github.com/spanthetree/project-wiki
linux/repo-setup install spanthetree/project-wiki >/dev/null
ok "linked from the ghq path" test "$(readlink $GP)" = $PW
ok "  still installed from the same checkout" test "$(readlink ~/.local/bin/wiki)" = $PW/wiki/wiki
linux/repo-setup uninstall spanthetree/project-wiki >/dev/null
no "  link and checkout gone on uninstall" eval 'test -L $GP -o -e $PW'

step "with ghq: a checkout in its layout, kept on uninstall"
linux/repo-setup install spanthetree/project-wiki >/dev/null
ok "cloned as a ghq project" test -d ~/Software/github.com/spanthetree/project-wiki/.git
linux/repo-setup uninstall spanthetree/project-wiki >/dev/null
ok "  kept on uninstall" test -d ~/Software/github.com/spanthetree/project-wiki/.git
no "  but not installed" test -e ~/.local/bin/wiki
