# shellcheck shell=bash
# Real upstream packages, no account or model requests.
step 'real pinned skill and MCP packages, no sign-in'
apt-get install -y -qq zsh libatomic1 >/dev/null
# Keep the include so this exercises the same loader as a full install.
yaml <<'EOF'
linux:
  - name: dotfiles-agent-skills
    skip_if: test -f ~/.local/share/dotfiles/agent-skills/skills.yaml
    script: /usr/bin/python3 -I "$DOT/linux/agents/fetch.py"
    update: /usr/bin/python3 -I "$DOT/linux/agents/fetch.py"
    uninstall: rm -rf ~/.local/share/dotfiles/agent-skills
  - include: mcp.yaml
EOF
mkdir -p ~/.local/bin ~/.antidote ~/.tmux/plugins/tmux-resurrect ~/.tmux/plugins/tmux-continuum
./install.cmd --no-fx </dev/null
./install.cmd --check --no-fx
/usr/bin/python3 -I - <<'PY'
import json, signal, subprocess as sp
from pathlib import Path
import yaml

home = Path.home()
skills = yaml.safe_load(Path('skills.yaml').read_text())['skills']
for entry in skills:
    skill = home/'.agents/skills'/entry['name']/'SKILL.md'
    assert skill.is_file() and skill.stat().st_size, skill
print(len(skills), 'skills installed')
servers = (yaml.safe_load(Path('mcp.yaml').read_text())['linux'] or [])
for entry in servers:
    name = entry['server']['name']
    signal.alarm(60)
    p=sp.Popen(['agent-mcp',name],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    try:
        msg={'jsonrpc':'2.0','id':1,'method':'initialize','params':{'protocolVersion':'2024-11-05','capabilities':{},'clientInfo':{'name':'test','version':'1'}}}
        p.stdin.write(json.dumps(msg)+'\n')
        p.stdin.flush()
        r=json.loads(p.stdout.readline())
        assert r['result']['serverInfo']
        print(name,'initialized',r['result']['serverInfo'])
    finally:
        signal.alarm(0)
        p.stdin.close()
        try:p.wait(timeout=2)
        except sp.TimeoutExpired:p.kill();p.wait()
PY
./install.cmd --no-fx </dev/null
./install.cmd --check --no-fx
./install.cmd --uninstall --no-fx --yes </dev/null
no 'skill cache removed' test -e ~/.local/share/dotfiles/agent-skills
no 'shared skills removed' test -n "$(find ~/.agents/skills -name SKILL.md -print -quit)"
no 'MCP registry removed' test -e ~/.agents/mcp.json
/usr/bin/python3 -I - <<'PYTHON'
from pathlib import Path
import yaml

for entry in (yaml.safe_load(Path('mcp.yaml').read_text())['linux'] or []):
    command = Path.home()/'.local/share/dotfiles'/entry['server']['command']
    assert not command.exists() and not command.is_symlink(), command
PYTHON
