"""Read the shared skill sources, MCP adapter defaults and agent plugins without user settings."""
from pathlib import Path
import re

import yaml


root = Path(__file__).resolve().parents[2]


def checked_names(entries, filename):
    found = set()
    for entry in entries:
        name = entry['name']
        if not re.fullmatch(r'[a-z0-9][a-z0-9_-]*', name) or name in found:
            raise ValueError(f'{filename}: invalid or duplicate name {name}')
        found.add(name)


def relative(path):
    return path and not path.startswith(('/', '-')) and '..' not in Path(path).parts


local = Path.home() / '.config/dotfiles'


def read(name):
    """The machine's own copy in ~/.config/dotfiles wins (an empty file lists nothing), else the repo's."""
    path = local / name if (local / name).is_file() else root / name
    try:
        return path, yaml.safe_load(path.read_text()) or {}
    except yaml.YAMLError as e:  # one line naming the file, not a parser traceback
        mark = getattr(e, 'problem_mark', None)
        where = f': line {mark.line + 1}, column {mark.column + 1}' if mark else ''
        shown = str(path).replace(str(Path.home()), '~', 1)
        raise SystemExit(f'{shown}{where}: {getattr(e, "problem", None) or e}') from None


skills_file, doc = read('skills.yaml')
skills = doc.get('skills') or []
checked_names(skills, 'skills.yaml')
for skill in skills:
    if not (re.fullmatch(r'[\w.-]+/[\w.-]+', skill['github'])
            and re.fullmatch('[0-9a-f]{40}', skill['revision']) and relative(skill['path'])):
        raise ValueError(f"skills.yaml: invalid source for {skill['name']}")

packages = read('mcp.yaml')[1].get('linux') or []
checked_names(packages, 'mcp.yaml')
checked_names([p['server'] for p in packages], 'mcp.yaml')
servers = {p['server']['name']: p['server'] for p in packages}
for name, server in servers.items():
    if not (relative(server['command']) and isinstance(server['args'], list)
            and all(isinstance(v, str) and (not v.startswith('./') or relative(v)) for v in server['args'])):
        raise ValueError(f'mcp.yaml: invalid command or arguments for {name}')

claude_plugins = read('plugins.yaml')[1].get('claude') or []
for plugin in claude_plugins:
    if not (re.fullmatch(r'[a-z0-9][\w-]*@[a-z0-9][\w-]*', plugin['name'])
            and re.fullmatch(r'[\w.-]+/[\w.-]+', plugin['github'])):
        raise ValueError(f"plugins.yaml: invalid claude plugin {plugin['name']}")
