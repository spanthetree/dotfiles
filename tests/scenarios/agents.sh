# shellcheck shell=bash
# Each case runs the real install.cmd with a clean HOME, no accounts and no model traffic.
yaml <<'EOF'
linux:
  - git
EOF
# The repo ships no MCP servers: two fixture servers, run by the stub tools setup makes.
cat >| mcp.yaml <<'EOF'
linux:
  - name: dotfiles-rea
    server:
      name: rea
      command: rea/bin/node
      args:
        - ./rea/bin/rea
        - mcp
    script: 'true'
    uninstall: 'true'
  - name: dotfiles-craft-anything
    server:
      name: craft-anything
      command: craft-anything/bin/craft-anything-cli
      fallback: craft-anything-cli
      args:
        - mcp
    script: 'true'
    uninstall: 'true'
EOF
setup() {
  export HOME="/tmp/home-$1"
  export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
  mkdir -p "$HOME"/{.antidote,.tmux/plugins/tmux-resurrect,.tmux/plugins/tmux-continuum,.local/bin}
  git config --global --add safe.directory /d
  # Give config-only installs synthetic package outputs with the real manifest layout.
  /usr/bin/python3 -I - <<'PYTHON'
from pathlib import Path
import yaml
for entry in yaml.safe_load(Path('skills.yaml').read_text())['skills']:
    path = Path.home()/'.local/share/dotfiles/agent-skills'/entry['revision']/entry['name']
    path.mkdir(parents=True, exist_ok=True)
    (path/'SKILL.md').write_text(entry['name'] + '\n')
PYTHON
  mkdir -p ~/.local/share/dotfiles/rea/bin
  for tool in node rea craft-anything-cli; do
    printf '#!/bin/sh\necho "$@"\n' > "$HOME/.local/bin/$tool"
    chmod +x "$HOME/.local/bin/$tool"
  done
  ln -s ~/.local/bin/{node,rea} ~/.local/share/dotfiles/rea/bin/
}
run_install() { ./install.cmd --no-packages --no-fx </dev/null; }
purge() { ./install.cmd --uninstall --yes --no-fx </dev/null; }
check() { ./install.cmd --check --no-fx; }

step 'fresh, parity, re-run and drift'
setup fresh
run_install
ok 'clean' check
ok 'rules in all three CLIs' /usr/bin/python3 -I - <<'PY'
import json, tomllib, yaml
from pathlib import Path
h = Path.home()
for path in ('.claude/CLAUDE.md', '.config/opencode/AGENTS.md', '.codex/AGENTS.md'):
    assert (h/path).samefile(h/'.agents/AGENTS.md')
rules = (h/'.agents/AGENTS.md').read_text()
for name in ('caveman', 'i-have-adhd', 'ponytail'):
    assert f': {name}\n' in rules and 'Report it.' not in rules, name
skills = {entry['name'] for entry in yaml.safe_load(Path('skills.yaml').read_text())['skills']}
assert {p.name for p in (h/'.agents/skills').iterdir()} == skills
for p in (h/'.agents/skills').iterdir():
    assert p.samefile(h/'.claude/skills'/p.name)
oc = json.loads((h/'.config/opencode/opencode.jsonc').read_text())
codex = tomllib.loads((h/'.codex/config.toml').read_text())
claude = json.loads((h/'.claude.json').read_text())
assert codex['approval_policy'] == 'on-request'
assert 'anthropic' in oc['disabled_providers']
settings = json.loads((h/'.claude/settings.json').read_text())
assert settings['enabledPlugins']['codex@openai-codex'] is True
assert settings['extraKnownMarketplaces']['openai-codex']['source']['repo'] == 'openai/codex-plugin-cc'
for name in ['rea','craft-anything']:
    assert codex['mcp_servers'][name]['default_tools_approval_mode'] == 'prompt'
    assert oc['mcp'][name]['command'] == [claude['mcpServers'][name]['command'], name]
    assert oc['mcp'][name]['command'][0] == codex['mcp_servers'][name]['command']
PY
proof=$(sha256sum ~/.codex/config.toml ~/.codex/hooks.json ~/.claude.json ~/.agents/AGENTS.md ~/.local/state/dotfiles/agents.json)
run_install
ok 'no rewrite or duplicate on rerun' sha256sum -c - <<<"$proof"
command rm ~/.claude/skills/caveman
no 'missing skill detected' check
no 'check did not repair' test -L ~/.claude/skills/caveman
run_install
ok 'rerun repaired missing link' check
mv ~/.claude.json /tmp/unused.json
mv ~/.claude /tmp/unused
ok 'standalone launcher without Claude home' agent-mcp rea
no 'unknown server rejected' agent-mcp unknown
mv /tmp/unused.json ~/.claude.json
mv /tmp/unused ~/.claude
step 'wiki context across agents'
w=$HOME/wiki
mkdir -p "$w/projects/case"
printf 'id\ttype\ttitle\trepo\tpath\ncase\tproject\tCase\tgit/demo\tprojects/case\n' > "$w/items.tsv"
echo '# Case' > "$w/projects/case/case.md"
echo first > "$w/projects/case/handoff.md"
export PROJECT_WIKIS=$w
digest=$(agent-wiki start case | tail -1 | awk '{print $NF}')
no 'unchanged rejected' agent-wiki check case "$digest"
echo updated >> "$w/projects/case/handoff.md"
ok 'changed accepted' agent-wiki check case "$digest"
unset PROJECT_WIKIS
purge
no 'fresh removed' test -e ~/.codex/config.toml
no 'managed skill removed' test -e ~/.agents/skills/caveman
no 'launcher gone' test -L ~/.local/bin/agent-mcp

step 'existing work settings and credentials'
setup work
mkdir -p ~/.claude/skills/caveman ~/.config/opencode ~/.codex ~/.config/dotfiles
echo local > ~/.claude/skills/caveman/SKILL.md
echo '# local' > ~/.claude/CLAUDE.md
echo '# notes' > ~/.codex/AGENTS.md
echo 'approval_policy = "never"' > ~/.codex/config.toml
echo '{"hooks":{"Stop":[{"hooks":[]}]}}' > ~/.codex/hooks.json
echo 'local login' > ~/.codex/auth.json
echo '# local wiki routing' > ~/.config/dotfiles/wikis
echo '{"mcpServers":{"rea":{"command":"/bin/echo","args":["custom"]},"other":{"type":"http"}},"theme":"light"}' > ~/.claude.json
printf '{\n // enterprise\n "model":"internal/model","permission":{"bash":"deny"},\n}\n' > ~/.config/opencode/opencode.jsonc
before=$(sha256sum ~/.claude.json ~/.claude/CLAUDE.md ~/.codex/{hooks.json,config.toml,auth.json,AGENTS.md} ~/.config/opencode/opencode.jsonc ~/.config/dotfiles/wikis ~/.claude/skills/caveman/SKILL.md)
run_install
run_install
ok 'preserved work overrides' grep -q '"bash": "deny"' ~/.config/opencode/opencode.jsonc
ok 'preserved approval choice' grep -q '"never"' ~/.codex/config.toml
ok 'custom skill wins' grep -qx local ~/.agents/skills/caveman/SKILL.md
ok 'custom server wins' grep -qx custom < <(agent-mcp rea)
ok 'no imported memory' test ! -e ~/.agents/memory/MEMORY.md
ok 'clean migration' check
purge
ok 'original files byte for byte' sha256sum -c - <<<"$before"
no 'original skill is no longer a link' test -L ~/.claude/skills/caveman

step 'conflict and invalid settings'
setup conflict
mkdir -p ~/.claude/skills/custom ~/.agents/skills/custom
echo one > ~/.claude/skills/custom/SKILL.md
echo two > ~/.agents/skills/custom/SKILL.md
no 'conflict refused' run_install
ok 'native skill intact' grep -qx one ~/.claude/skills/custom/SKILL.md
ok 'shared skill intact' grep -qx two ~/.agents/skills/custom/SKILL.md
echo two > ~/.claude/skills/custom/SKILL.md
echo '{' > ~/.claude.json
no 'malformed config refused' run_install
ok 'invalid input untouched' grep -qx '{' ~/.claude.json
echo '{}' > ~/.claude.json
run_install
echo after >> ~/.agents/skills/custom/SKILL.md
/usr/bin/python3 -I - <<'PY'
from pathlib import Path
import json
p=Path.home()/'.claude.json'
p.write_text(json.dumps(dict(json.loads(p.read_text()),theme='later')))
PY
purge
ok 'new settings survive rollback' grep -q later ~/.claude.json
ok 'edited skill retained' grep -qx after ~/.agents/skills/custom/SKILL.md

step 'adopt an existing shared setup, keep local memory and later project edits'
setup pilot
mkdir -p ~/.agents/{memory,skills/team} ~/.config/opencode ~/.codex ~/.claude/skills
printf '# prior policy\n' > ~/.agents/AGENTS.md
printf '# team note\n' > ~/.agents/memory/MEMORY.md
echo 'team' > ~/.agents/skills/team/SKILL.md
ln -s ../../.agents/skills/team ~/.claude/skills/team
ln -s ../.agents/AGENTS.md ~/.codex/AGENTS.md
ln -s ../../.agents/AGENTS.md ~/.config/opencode/AGENTS.md
echo '@~/.agents/AGENTS.md' > ~/.claude/CLAUDE.md
echo 'model = "existing"' > ~/.codex/config.toml
echo 'previous helper' > ~/.local/bin/agent-mcp
echo '{"mcpServers":{"rea":{"command":"/bin/echo","args":["pilot"]}}}' > ~/.agents/mcp.json
before=$(sha256sum ~/.agents/{AGENTS.md,memory/MEMORY.md,mcp.json} ~/.local/bin/agent-mcp)
run_install
run_install
ok 'pilot went through twice' check
ok 'shared MCP preserved' grep -qx pilot < <(agent-mcp rea)
ok 'journal is private' test "$(stat -c %a ~/.local/state/dotfiles/agents.json)" = 600
printf '\n[projects.example]\ntrust_level = "trusted"\n' >> ~/.codex/config.toml
purge
ok 'existing setup restored' sha256sum -c - <<<"$before"
ok 'existing link kept' test -L ~/.codex/AGENTS.md
ok 'new Codex project kept' grep -q projects.example ~/.codex/config.toml
no 'new MCP entries removed' grep -q agent-mcp ~/.codex/config.toml

step 'policy upgrade followed by local edits and plain OpenCode JSON'
setup upgrade
mkdir -p ~/.config/opencode ~/.codex
echo '# my original policy' > ~/.codex/AGENTS.md
echo '{"model":"local/first"}' > ~/.config/opencode/opencode.json
run_install
no 'no shadow JSONC' test -e ~/.config/opencode/opencode.jsonc
echo 'upgraded policy' >> linux/agents/house.md
run_install
echo '# later note' >> ~/.codex/AGENTS.md
sed -i 's|local/first|local/second|' ~/.config/opencode/opencode.json
purge
ok 'original policy survives' grep -qx '# my original policy' ~/.codex/AGENTS.md
ok 'later note survives' grep -qx '# later note' ~/.codex/AGENTS.md
no 'managed region removed' grep -q dotfiles:agents ~/.codex/AGENTS.md
ok 'new model retained' grep -q local/second ~/.config/opencode/opencode.json

step 'new YAML entries reach the installer, adapters, permission rules and launcher'
/usr/bin/python3 -I - <<'PYTHON'
from pathlib import Path
import yaml
p = Path('skills.yaml')
doc = yaml.safe_load(p.read_text())
doc['skills'].append(dict(name='example-skill', github='example/repo', revision='1'*40, path='skill'))
p.write_text(yaml.safe_dump(doc))
PYTHON
cat >>mcp.yaml <<'YAML'
  - name: dotfiles-example
    server:
      name: example-test
      command: example/bin/test
      fallback: echo
      args:
        - from-catalog
    script: 'true'
    uninstall: 'true'
YAML
setup catalog
run_install
ok 'additional skill' test -f ~/.agents/skills/example-skill/SKILL.md
ok 'additional server' grep -qx from-catalog < <(agent-mcp example-test)
ok 'additional Codex entry' grep -Fq '[mcp_servers.example-test]' ~/.codex/config.toml
ok 'additional OpenCode permission' grep -Fq 'example_test_*' ~/.config/opencode/opencode.jsonc
ok 'clean with extra entries' check
purge
no 'additional skill removed' test -e ~/.agents/skills/example-skill

step 'per-machine catalogs in ~/.config/dotfiles replace the repo files; an empty one lists nothing'
setup local
mkdir -p ~/.config/dotfiles
/usr/bin/python3 -I -c 'import yaml; from pathlib import Path
skills = [s for s in yaml.safe_load(open("skills.yaml"))["skills"] if s["name"] == "caveman"]
Path.home().joinpath(".config/dotfiles/skills.yaml").write_text(yaml.safe_dump({"skills": skills}))'
: >| ~/.config/dotfiles/mcp.yaml
run_install
ok 'listed skill' test -f ~/.agents/skills/caveman/SKILL.md
no 'unlisted skill' test -e ~/.agents/skills/grilling
no 'no MCP servers' grep -Fq '[mcp_servers.rea]' ~/.codex/config.toml
ok 'clean with local catalogs' check
: >| ~/.config/dotfiles/packages.yaml
/usr/bin/python3 -I - <<'PYTHON'
import runpy
from pathlib import Path
load = runpy.run_path('/repo/linux/packages.py')['load']
assert load('linux') == [], 'empty local packages.yaml lists nothing'
assert load('windows'), 'Windows apps still come from the repo'
Path.home().joinpath('.config/dotfiles/packages.yaml').write_text('linux:\n  - git\n  - include: skills.yaml\n  - include: mcp.yaml\n')
assert [p['name'] for p in load('linux')] == ['git'], 'local includes resolve to the local files'
PYTHON
echo '  ok: local packages.yaml and includes'
cp ~/.config/dotfiles/skills.yaml ~/skills.yaml.good
printf 'skills:\n    github: a/b\n  - name: x\n' >| ~/.config/dotfiles/skills.yaml
status=0; broken=$(/usr/bin/python3 -I /repo/linux/agents/catalog.py 2>&1) || status=$?
ok 'broken catalog fails' test "$status" = 1
ok 'broken catalog names its file and line' grep -qx '[~]/.config/dotfiles/skills.yaml: line 3, column 3: expected <block end>.*' <<<"$broken"
status=0; broken=$(/usr/bin/python3 -I -c 'import runpy; runpy.run_path("/repo/linux/packages.py")["load"]("linux")' 2>&1) || status=$?
ok 'broken include fails' test "$status" = 1
ok 'broken include names its file and line' grep -qx '[~]/.config/dotfiles/skills.yaml: line 3, column 3: .*' <<<"$broken"
mv ~/skills.yaml.good ~/.config/dotfiles/skills.yaml
purge
