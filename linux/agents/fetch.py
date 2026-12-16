"""Stage pinned public skills outside agent homes. Never execute setup hooks from the checkout."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import runpy
import shutil
import subprocess
import tempfile

root = Path.home() / '.local/share/dotfiles/agent-skills'
catalog = runpy.run_path(str(Path(__file__).with_name('catalog.py')))
os.umask(0o077)
root.mkdir(parents=True, exist_ok=True)


def fetch(skill):
    name, repo, rev, path = (skill[k] for k in ('name', 'github', 'revision', 'path'))
    dest = root / rev / name
    if (dest / 'SKILL.md').is_file():
        return
    dest.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        def git(*args):
            subprocess.run(['git', '-C', tmp, '-c', 'core.hooksPath=/dev/null', *args],
                           check=True, timeout=180, env=dict(os.environ, GIT_TERMINAL_PROMPT='0'))

        git('init', '-q')
        git('remote', 'add', 'origin', 'https://github.com/' + repo + '.git')
        git('fetch', '-q', '--depth=1', '--filter=blob:none', 'origin', rev)
        git('checkout', '-q', rev, '--', path)
        src = Path(tmp) / path
        if src.is_file():
            folder = Path(tmp) / 'skill'
            folder.mkdir()
            shutil.copyfile(src, folder / 'SKILL.md')
            src = folder
        if not (src / 'SKILL.md').is_file() or any(p.is_symlink() for p in [src, *src.rglob('*')]):
            raise ValueError(f'Invalid upstream skill: {name}')
        src.rename(dest)


with ThreadPoolExecutor(4) as pool:
    list(pool.map(fetch, catalog['skills']))
shutil.copyfile(catalog['skills_file'], root / 'Skills.yaml')
