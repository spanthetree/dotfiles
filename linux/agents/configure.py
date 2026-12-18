"""Install, check or undo the per-user parts of the agent setup. Static files use install.sh LINKS."""
import copy
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import sys
import tempfile
import tomllib

HOME = Path.home()
SOURCE = Path(__file__).parent
CATALOG = runpy.run_path(str(SOURCE / 'catalog.py'))
CACHE = HOME / '.local/share/dotfiles'
SHARED = HOME / '.agents'
OC = HOME / '.config/opencode'
CODEX = HOME / '.codex'
CLAUDE = HOME / '.claude'
BIN = HOME / '.local/bin'
STATE = Path(os.getenv('XDG_STATE_HOME', HOME / '.local/state')) / 'dotfiles/agents.json'
LAUNCH = str(BIN / 'agent-mcp')
action = sys.argv[1]
os.umask(0o077)
changes = []
START, END = '<!-- dotfiles:agents -->', '<!-- /dotfiles:agents -->'

def read(path):
    return path.read_text() if path.is_file() else None


def atomic(path, text):
    if text is None:
        path.unlink(missing_ok=True)
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False) as f:
        f.write(text)
    os.replace(f.name, path)


def jsonc(text):
    # Mask comments, keeping strings (including URLs) intact.
    def clean(m):
        return m[0] if m[0].startswith('"') else ''
    strings = r'"(?:[^"\\]|\\.)*"'
    text = re.sub(strings + r'|//[^\n]*|/\*.*?\*/', clean, text, flags=re.S)
    return json.loads(re.sub(strings + r'|,(?=\s*[}\]])', clean, text))


def update(path, before, after):
    if before != after:
        if path.is_symlink():
            raise ValueError(f'{path} is a custom link. Merge its settings at the source.')
        changes.append((path, before, after))


def encode(data, original):
    # Keep JSONC comments as a header when a structural change requires reformatting.
    tokens = re.findall(r'"(?:[^"\\]|\\.)*"|//[^\n]*|/\*.*?\*/', original or '', flags=re.S)
    comments = ''.join(t + '\n' for t in tokens if t.startswith('/'))
    return comments + json.dumps(data, indent=2, ensure_ascii=False) + '\n'


def merge(path, edit):
    before = read(path)
    data = jsonc(before) if before is not None else {}
    new = copy.deepcopy(data)
    edit(new)
    if new != data:
        update(path, before, encode(new, before))


def reverse(current, old, new):
    """Undo only our JSON changes, retaining subsequent settings and sign-ins."""
    if current == new:
        return old
    if isinstance(current, dict) and isinstance(new, dict) and isinstance(old, (dict, type(None))):
        for k, v in new.items():
            if k not in current or (old and k in old and old[k] == v):
                continue
            if (not old or k not in old) and current[k] == v:
                del current[k]
            else:
                current[k] = reverse(current[k], (old or {}).get(k), v)
        return current
    if isinstance(current, list) and isinstance(new, list):
        for entry in new:
            if entry not in (old or []) and entry in current:
                current.remove(entry)
        return current
    return current


def rollback(path, history):
    original = current = read(path)
    if path.is_symlink():
        raise ValueError(f'Unexpected symlink: {path}')
    for before, after in reversed(history):
        if current == before or current is None:
            continue
        if current == after:
            current = before
        elif path.suffix in ('.json', '.jsonc'):
            data = reverse(jsonc(current), jsonc(before or '{}'), jsonc(after))
            if not data and before is None:
                current = None
            elif data != jsonc(current):
                current = encode(data, current)
        elif path == CODEX / 'config.toml':
            # Remove our intact sections even when the user appended new projects later.
            for section in re.split(r'(?=^\[mcp_servers\.)', after, flags=re.M):
                if not section.startswith('[mcp_servers.') or section in (before or ''):
                    continue
                if section in current:
                    current = current.replace(section, '', 1)
            for line in after.splitlines(keepends=True):
                if line.startswith(('approval_policy = ', 'project_doc_fallback_filenames = ')) and line not in (before or ''):
                    current = current.replace(line, '', 1)
            tomllib.loads(current)
            if LAUNCH in current and LAUNCH not in (before or ''):
                raise ValueError(f'Review edited MCP entries in {path} before uninstalling')
        else:
            # Undo only the marked block, never a prefix that includes local instructions.
            block = after[after.index(START):after.index(END) + len(END)]
            if block in current:
                if before and START in before:
                    previous = before[before.index(START):before.index(END) + len(END)]
                    current = current.replace(block, previous, 1)
                else:
                    addition = ('\n\n' if before else '') + block + '\n'
                    current = current.replace(addition if addition in current else block, '', 1)
            elif START in current:
                raise ValueError(f'Review edited managed section in {path} before uninstalling')
    update(path, original, current)


def skill_rules(name):
    """A skill's SKILL.md without its frontmatter: a local copy first, then the fetched package."""
    revs = [s['revision'] for s in CATALOG['skills'] if s['name'] == name]
    for p in [SHARED / 'skills' / name / 'SKILL.md', *(CACHE / 'agent-skills' / r / name / 'SKILL.md' for r in revs)]:
        if p.is_file():
            return re.sub(r'\A---\n.*?\n---\n', '', p.read_text(), flags=re.S).strip()
    return f'The {name} skill is not installed on this machine. Report it.'


# Inlined, not "load the skill": harnesses skip that, and Claude can't invoke i-have-adhd (disable-model-invocation).
STYLE = [('caveman', 'Always on, from the first reply'), ('i-have-adhd', 'Always on, from the first reply'),
         ('ponytail', 'On from the moment a coding task begins (writing, fixing, reviewing, choosing dependencies)')]


def instructions():
    shared = SHARED / 'AGENTS.md'
    start, end = START, END
    style = ''.join(f'\n## {when}: {name}\n\n{skill_rules(name)}\n' for name, when in STYLE)
    block = start + '\n' + (SOURCE / 'house.md').read_text() + style + end
    for path in [shared, CODEX / 'AGENTS.md', OC / 'AGENTS.md', CLAUDE / 'CLAUDE.md']:
        if path != shared and path.is_symlink() and path.resolve() == shared:
            continue
        before = read(path)
        text = before or ''
        if path != shared and before is None:
            link(path, shared)
            continue
        if path == CLAUDE / 'CLAUDE.md' and '@~/.agents/AGENTS.md' in text.splitlines():
            continue
        if start in text:
            if text.count(start) != 1 or text.count(end) != 1 or text.index(end) < text.index(start):
                raise ValueError(f'Invalid managed section in {path}')
            new = text[:text.index(start)] + block + text[text.index(end) + len(end):]
        else:
            new = text + ('\n\n' if text else '') + block + '\n'
        update(path, before, new)


def link(path, target):
    if path.is_symlink() and path.resolve() == target.resolve():
        return
    if path.is_symlink() or path.exists():
        raise ValueError(f'Conflicting link: {path}')
    links[path] = target


def skills():
    sources = {}
    for directory in [SHARED, CLAUDE, CODEX, OC]:
        for f in (directory / 'skills').glob('*/SKILL.md'):
            if not f.parent.name.startswith('.') and f.parent.name != 'synced':
                sources.setdefault(f.parent.name, []).append(f.parent)
    for skill in CATALOG['skills']:
        name, rev = skill['name'], skill['revision']
        package = CACHE / 'agent-skills' / rev / name
        if (package / 'SKILL.md').is_file():
            sources.setdefault(name, [package])
        elif (CACHE / 'agent-skills/skills.yaml').is_file() and name not in sources:
            raise ValueError(f'Missing skill package: {name}. Re-run with packages enabled.')
    for name, paths in sources.items():
        shared = SHARED / 'skills' / name
        source = paths[0]
        if shared.is_symlink() and shared.resolve().is_relative_to(CLAUDE):
            raise ValueError(f'External provider-owned skill: {shared}. Move the source to shared storage.')
        for p in paths[1:]:
            if p.resolve() != source.resolve() and fingerprint(p) != fingerprint(source):
                raise ValueError(f'Skill conflict: {source} and {p}. Reconcile the two copies first.')
        if source != shared:
            if shared.is_symlink() or shared.exists():
                raise ValueError(f'Occupied skill path: {shared}')
            copies[shared] = source
        for p in set(paths + [CLAUDE / 'skills' / name]):
            if p == shared or p.is_relative_to(CACHE):
                continue
            if p.is_symlink() and p.resolve() == shared.resolve():
                continue
            if p.is_symlink():
                raise ValueError(f'External skill link: {p}. Keep its source under ~/.agents/skills first.')
            links[p] = shared


def fingerprint(root):
    digest = hashlib.sha256()
    for p in sorted(root.rglob('*')):
        if p.is_symlink():
            raise ValueError(f'Cannot migrate nested symlink {p}')
        if p.is_file():
            digest.update(str(p.relative_to(root)).encode() + b'\0' + hashlib.sha256(p.read_bytes()).digest())
    return digest.hexdigest()


def providers():
    native = HOME / '.claude.json'
    registry = SHARED / 'mcp.json'
    raw = jsonc(read(native) or '{}').get('mcpServers', {})
    entries = jsonc(read(registry) or '{}').get('mcpServers', {})
    enabled = {}
    for name, spec in CATALOG['servers'].items():
        wrapper = {'command': LAUNCH, 'args': [name]}
        source = raw.get(name)
        if source == wrapper:
            source = None
        if source and source.get('type') == 'stdio':
            source = {k: v for k, v in source.items() if k != 'type'}
        definition = entries.get(name) or source
        if not definition:
            program = CACHE / spec['command']
            fallback = shutil.which(spec['fallback']) if spec.get('fallback') else None
            command = str(program) if program.is_file() else fallback
            if command:
                args = [str(CACHE / arg) if arg.startswith('./') else arg for arg in spec['args']]
                definition = {'command': command, 'args': args}
        if not definition:
            continue
        if source and definition != source:
            raise ValueError(f'Conflicting {name} definitions in {native} and {registry}')
        if (set(definition) != {'command', 'args'} or not isinstance(definition['args'], list)
                or not all(isinstance(x, str) for x in definition['args'])
                or not os.path.isabs(definition['command']) or definition['command'] == LAUNCH
                or not os.access(definition['command'], os.X_OK)):
            raise ValueError(f'{name}: expected an executable absolute stdio command with args and no secrets')
        entries[name] = definition
        enabled[name] = wrapper
    if enabled:
        merge(registry, lambda d: d.setdefault('mcpServers', {}).update(entries))
        merge(native, lambda d: d.setdefault('mcpServers', {}).update(enabled))
    return enabled


def adapters(servers):
    conf = CODEX / 'config.toml'
    before = read(conf)
    text = before or ''
    data = tomllib.loads(text)
    prefix = ''
    for k, default in [('approval_policy', 'on-request'), ('project_doc_fallback_filenames', ['CLAUDE.md'])]:
        if k not in data:
            prefix += f'{k} = {json.dumps(default)}\n'
    for name, entry in servers.items():
        current = data.get('mcp_servers', {}).get(name)
        if current is not None:
            if any(current.get(k) != v for k, v in entry.items()):
                raise ValueError(f'Custom {name} in {conf}. Resolve conflict before migration.')
            continue
        text += f'\n[mcp_servers.{name}]\ncommand = {json.dumps(LAUNCH)}\nargs = ["{name}"]\ndefault_tools_approval_mode = "prompt"\n'
    tomllib.loads(prefix + text)
    update(conf, before, prefix + text)

    def hooks(d):
        group = d.setdefault('hooks', {}).setdefault('SessionStart', [])
        cmd = str(BIN / 'agent-wiki') + ' codex'
        if not any(h.get('command') == cmd for g in group for h in g.get('hooks', [])):
            group.append({'hooks': [{'type': 'command', 'command': cmd, 'timeout': 5}]})
    merge(CODEX / 'hooks.json', hooks)

    def opencode(d):
        if not d:
            d['disabled_providers'] = ['anthropic']
        perms = d.setdefault('permission', {})
        if isinstance(perms, dict):
            for k in ['bash', 'external_directory']:
                perms.setdefault(k, 'ask')
            for name in servers:
                perms.setdefault(name + '_*', 'ask')
                perms.setdefault(name.replace('-', '_') + '_*', 'ask')
        for name in servers:
            mcp = d.setdefault('mcp', {})
            cmd = [LAUNCH, name]
            if name in mcp and mcp[name].get('command') != cmd:
                raise ValueError(f'Custom OpenCode {name} entry. Resolve conflict before migration.')
            mcp.setdefault(name, {'type': 'local', 'command': cmd})
    path = OC / 'opencode.jsonc'
    merge(path if path.exists() or not (OC / 'opencode.json').exists() else OC / 'opencode.json', opencode)

    def claude(d):
        # plugins.yaml: declare each plugin's marketplace and enable it; setdefault keeps a local `false`
        for plugin in CATALOG['claude_plugins']:
            d.setdefault('extraKnownMarketplaces', {}).setdefault(
                plugin['name'].split('@')[1], {'source': {'source': 'github', 'repo': plugin['github']}})
            d.setdefault('enabledPlugins', {}).setdefault(plugin['name'], True)
    merge(CLAUDE / 'settings.json', claude)


def install():
    instructions()
    skills()
    servers = providers()
    adapters(servers)
    for path, before, after in changes:
        print('agents: configure', path)
    for path in [*copies, *links]:
        print('agents: share', path)
    if action == 'plan':
        return 0
    if action == 'check':
        for name, target in state['links'].items():
            path = Path(name)
            if not path.is_symlink() or path.resolve() != Path(target).resolve() or not path.exists():
                print('agents: missing or changed link', path)
                return 1
        return int(bool(changes or links or copies))
    if changes or links or copies:
        for path in links:
            if path.exists() and (originals / path.relative_to(HOME)).exists():
                raise ValueError(f'Existing backup for {path}. Resolve before migration.')
        for path, before, after in changes:
            if read(path) != before:
                raise ValueError(f'{path} changed during migration. Retry with clients stopped.')
            state['files'].setdefault(str(path), []).append([before, after])
        for path, source in copies.items():
            state['copies'][str(path)] = fingerprint(source)
        for path, target in links.items():
            state['links'][str(path)] = str(target)
        atomic(STATE, json.dumps(state, indent=2) + '\n')
        for path, source in copies.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(dir=path.parent) as d:
                folder = Path(d) / path.name
                shutil.copytree(source, folder)
                folder.rename(path)
        for path, before, after in changes:
            if read(path) != before:
                raise ValueError(f'{path} changed during migration. Retry with clients stopped.')
            atomic(path, after)
        for path, target in links.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            if path.exists():
                backup = originals / path.relative_to(HOME)
                backup.parent.mkdir(parents=True, exist_ok=True)
                if backup.exists():
                    raise ValueError(f'Backup already exists for {path}')
                path.rename(backup)
            path.symlink_to(os.path.relpath(target, path.parent))
        print('agents: private rollback data in', STATE)
    print(f'agents: {len(servers)} MCP adapters. Review SessionStart with /hooks in Codex.')
    return 0


def remove():
    if not STATE.exists():
        return
    for name, history in state['files'].items():
        rollback(Path(name), history)
    for path, before, after in changes:
        atomic(path, after)
    for name, target in state['links'].items():
        path = Path(name)
        backup = originals / path.relative_to(HOME)
        if path.is_symlink() and path.resolve() == Path(target).resolve():
            path.unlink()
        if backup.exists() and not os.path.lexists(path):
            backup.rename(path)
    for name, digest in state['copies'].items():
        path = Path(name)
        if path.is_dir() and not path.is_symlink() and fingerprint(path) == digest:
            shutil.rmtree(path)
        elif path.exists():
            print('agents: kept edited skill', path)
    STATE.unlink()
    print('agents: restored pre-install configuration')


if __name__ == '__main__':
    links, copies = {}, {}
    originals = STATE.parent / 'agent-originals'
    try:
        state = json.loads(read(STATE) or '{"files": {}, "copies": {}, "links": {}}')
        if action == 'remove':
            remove()
        elif action in ('install', 'check', 'plan'):
            sys.exit(install())
        else:
            sys.exit('expected install, plan, check or remove')
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as exc:
        sys.exit(f'agents: {exc}')
