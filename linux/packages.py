#!/usr/bin/python3
"""Install the packages listed in packages.yaml, and remove ones taken out of it. Called by linux/install.sh.

  packages.py linux   [--adopt] [--yes]   apt repos + packages, github/script installs, update/post hooks
  packages.py windows [--adopt] [--yes]   winget ids on the Windows host (run from WSL)
  packages.py linux|windows --purge [--yes]   uninstall everything this installer recorded (install.cmd --uninstall)
  packages.py linux|windows --check   change nothing: list what a run would install or uninstall; exit 1 if any
  packages.py linux --cosmic | --no-cosmic   choose (or drop) the opt-in COSMIC desktop on this machine (when: cosmic)
  packages.py linux --hyprland | --no-hyprland   the same for the Hyprland desktop setup (when: hyprland)

Removal: each machine records what this installer installed (linux: ~/.local/state/dotfiles/linux.json,
windows: %LOCALAPPDATA%\\dotfiles\\windows.installed, shared with install.ps1). A recorded package that is no longer
in packages.yaml is uninstalled after a y/N prompt (--yes skips it). Packages already on the machine are not
recorded, so they are never removed, unless --adopt records everything in packages.yaml that is installed now.
Core packages in PROTECTED are never removed. Keys are documented at the top of packages.yaml.
"""
import atexit, glob, http.client, io, json, os, platform, shlex, subprocess, sys, tarfile, threading, time, zipfile
import urllib.error, urllib.request

import yaml

DOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # the repo
os.environ['DOT'] = DOT  # for packages.yaml's scripts (e.g. a file from this repo)
HOME = os.path.expanduser('~')
BIN = os.path.join(HOME, '.local', 'bin')
STATE = os.path.join(os.environ.get('XDG_STATE_HOME', os.path.join(HOME, '.local', 'state')), 'dotfiles')
PRIVATE = os.path.join(STATE, 'private.json')  # answers for `private:` entries (private_ok)
SUDO = [] if os.geteuid() == 0 else ['sudo']
# The installer, the shell and the repo itself depend on these
PROTECTED = {'git', 'curl', 'ca-certificates', 'gnupg', 'gpg', 'openssl', 'python3', 'python3-yaml', 'zsh', 'sudo',
             'Git.Git'}
ADOPT = '--adopt' in sys.argv
YES = '--yes' in sys.argv
PURGE = '--purge' in sys.argv  # as if packages.yaml were empty
CHECK = '--check' in sys.argv  # read-only: report only (install.cmd --check)
# Opt-in desktops (when: cosmic, when: hyprland): chosen per machine with --cosmic / --hyprland, kept in the state dir
# until --no-cosmic / --no-hyprland. Their entries (and apt repos) are only used while chosen; dropping the choice
# offers to uninstall what they installed.
OPT_IN = ('cosmic', 'hyprland')
failed = []


# Terminal look (install-fx.sh's): one spinner line shows what's running; finished steps print ✓/✗ above it
FX = sys.stdout.isatty() and not os.environ.get('NO_FX') and os.environ.get('TERM', 'dumb') != 'dumb'
PINK, CYAN, YELL, DIM = (f'\033[38;2;{c}m' for c in ('255;126;219', '54;249;246', '254;222;93', '169;155;189'))
RST = '\033[0m'
LOCK = threading.Lock()
SPIN = {'text': '', 't0': 0.0}


def spinner():  # background thread: redraws the spinner line
    i = 0
    while True:
        time.sleep(0.08)
        i += 1
        with LOCK:
            if SPIN['text']:
                w = os.get_terminal_size().columns - 12
                print(f'\r\033[2K  {PINK}{"⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"[i % 10]}{RST} {SPIN["text"][:w]} '
                      f'{DIM}{int(time.time() - SPIN["t0"])}s{RST}', end='', flush=True)


def status(text):  # set the spinner line ('' hides it); its clock restarts
    with LOCK:
        SPIN.update(text=text, t0=time.time())
        if FX and not text:
            print('\r\033[2K', end='', flush=True)


def say(line, err=False):  # a permanent line, above the spinner
    with LOCK:
        print(('\r\033[2K' if FX else '') + line, file=sys.stderr if err else sys.stdout, flush=True)


def log(msg): say(f'  {CYAN}›{RST} {msg}')
def warn(msg): say(f'  {YELL}▲{RST} {msg}', err=True)


def done(label, ok=True):  # ✓/✗ for a step started with status(label)
    secs = int(time.time() - SPIN['t0'])
    say(f'  {CYAN + "✓" if ok else YELL + "✗"}{RST} {label}' + (f' {DIM}{secs}s{RST}' if secs else ''))


def run(label, cmd, interactive=False, **kw):
    """Run cmd (a list, or a bash string) as one step: spinner, then ✓/✗; output only if it fails. True if it worked.
    interactive: no spinner, the terminal stays attached, so prompts it can't avoid (sudo) are seen and answered."""
    if isinstance(cmd, str):
        cmd = ['bash', '-c', cmd]
    if not FX:
        log(label)
        return subprocess.run(cmd, **kw).returncode == 0
    prev = SPIN['text']
    if interactive:
        status('')
        log(label)
        ok = subprocess.run(cmd, **kw).returncode == 0
        done(label, ok)
        status(prev)
        return ok
    status(label)
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, **kw)
    done(label, r.returncode == 0)
    if r.returncode:
        for line in r.stdout.decode(errors='replace').splitlines()[-20:]:
            say(f'    {DIM}{line}{RST}')
    status(prev)
    return r.returncode == 0


def quiet(cmd, **kw): return subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **kw).returncode == 0


LOCAL = os.path.join(HOME, '.config', 'dotfiles')  # per-machine catalogs that replace the repo's


def catalog(name, local=True):
    """~/.config/dotfiles/<name> when this machine has one (an empty file lists nothing), else the repo's."""
    path = os.path.join(LOCAL, name)
    if not (local and os.path.isfile(path)):
        path = os.path.join(DOT, name)
    with open(path) as f:
        try:
            return yaml.safe_load(f) or {}
        except yaml.YAMLError as e:  # one line naming the file, not a parser traceback
            mark = getattr(e, 'problem_mark', None)
            where = f': line {mark.line + 1}, column {mark.column + 1}' if mark else ''
            raise SystemExit(f'{path.replace(HOME, "~", 1)}{where}: {getattr(e, "problem", None) or e}') from None


def doc(): return catalog('packages.yaml')


def load(section):
    key = 'name' if section == 'linux' else 'id'
    entries = []
    # Windows apps always come from the repo: install.ps1 installs them before WSL (and its home) exists
    for item in catalog('packages.yaml', section == 'linux').get(section) or []:
        if section == 'linux' and isinstance(item, dict) and 'include' in item:
            entries.extend(catalog(item['include']).get('linux') or [])
        else:
            entries.append({key: item} if isinstance(item, str) else item)
    return entries


def confirm(what, names, detail=''):
    status('')
    print(f'\n{what} no longer in packages.yaml (or for a desktop no longer chosen): {", ".join(sorted(names))}')
    if detail:
        print(detail)
    if YES:
        return True
    try:
        # separate read and write handles: text-mode 'r+' on a tty raises "not seekable" (an OSError)
        with open('/dev/tty', 'w') as out, open('/dev/tty') as inp:
            out.write('Uninstall them? [y/N] ')
            out.flush()
            return inp.readline().strip().lower() in ('y', 'yes')
    except OSError:
        warn('no terminal to ask; not uninstalling (re-run interactively, or pass --yes)')
        return False


# ---- `private:` entries (apps holding private data, e.g. Beeper's chats). Before installing one, look for what could
# let someone else see that data here: device management, endpoint security, data loss prevention, screen monitoring,
# traffic inspection (linux/monitoring-check, windows/monitoring-check.ps1). Nothing found: install as usual. Found:
# say what, and ask (default no). The answer is kept per app until the findings change; --yes and no terminal both
# mean no. Linux answers in the state dir; Windows ones next to windows.installed, shared with install.ps1.
_checks = {}


def monitoring(os_):
    if os_ not in _checks:
        if os_ == 'linux':
            cmd, kw = [os.path.join(DOT, 'linux', 'monitoring-check')], {}
        else:
            ps1 = subprocess.run(['wslpath', '-w', os.path.join(DOT, 'windows', 'monitoring-check.ps1')],
                                 capture_output=True, text=True).stdout.strip()
            cmd, kw = ['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ps1], \
                {'cwd': '/mnt/c'}
        r = subprocess.run(cmd, capture_output=True, text=True, **kw) if cmd[-1] else None
        if r is None or r.returncode != 0:  # a failed check is no clean bill: report it as a finding, so it asks
            err = (r.stderr.strip().splitlines() or [''])[-1][:100] if r else 'no path to the script'
            _checks[os_] = [f'the check itself failed ({err}): what runs here is unknown']
        else:
            _checks[os_] = sorted({l.strip() for l in r.stdout.splitlines() if l.strip()})
    return _checks[os_]


def private_ok(key, why, os_, answers_path, installed=False):
    """May the `private:` entry `key` be installed here? why: its private: text (what it keeps)."""
    found = monitoring(os_)
    if not found:
        return True
    # utf-8-sig: Windows PowerShell writes a BOM
    answers = json.load(open(answers_path, encoding='utf-8-sig')) if os.path.exists(answers_path) else {}
    a = answers.get(key) or {}
    if installed and a.get('found') == found and a.get('install'):
        return True
    if not installed and a.get('found') == found:
        if not a.get('install'):
            log(f'{key}: not installed, as you chose (this machine is monitored; to be asked again, delete '
                f'{answers_path.replace(HOME, "~")})')
        return a.get('install', False)

    def keep(ok):
        answers[key] = {'found': found, 'install': ok}
        os.makedirs(os.path.dirname(answers_path), exist_ok=True)
        with open(answers_path, 'w') as f:
            json.dump(answers, f, indent=1)
        return ok
    status('')
    lines = '\n'.join(f'    {f}' for f in found)
    if installed:  # already here (installed before, or by hand): say so once per change, don't ask
        warn(f'{key} is installed, and this machine now shows:\n{lines}\n  {why}: whoever runs these may see it')
        return keep(True)
    print(f'\n{YELL}{key}{RST}: {why}. This machine shows:\n{lines}\n'
          'Software like this can read this machine\'s files or record its screen, so whoever runs it (e.g. your '
          'employer) could see them. Nothing found would be no proof either: agents can be hidden, or added later.',
          flush=True)
    if YES:
        warn(f'{key}: not installed (--yes never says yes to this; re-run without --yes to choose)')
        return False
    try:
        with open('/dev/tty', 'w') as out, open('/dev/tty') as inp:
            out.write(f'Install {key} anyway? [y/N] ')
            out.flush()
            return keep(inp.readline().strip().lower() in ('y', 'yes'))
    except OSError:
        warn(f'{key}: no terminal to ask; not installed (re-run interactively to choose)')
        return False


# ---- apt removal safety. An apt package this installer recorded can still be one the system needs (e.g. a library
# listed for a tool, that the desktop also depends on). `apt-get remove` takes everything that depends on what it
# removes with it: dropping three libxcb libraries once removed the whole desktop. So: a package is only removed when
# apt would remove nothing else with it; one still needed is handed back to apt (marked automatic) and stays. The
# final removal is simulated again and refused if it would take more than planned, or anything essential.
NEVER_REMOVE = ('ubuntu-desktop', 'ubuntu-desktop-minimal', 'ubuntu-minimal', 'ubuntu-standard', 'gdm3', 'sddm',
                'cosmic-session', 'cosmic-comp', 'cosmic-greeter', 'gnome-shell', 'gnome-session', 'xwayland',
                'xserver-xorg-core', 'libgtk-3-0t64', 'libgtk-4-1', 'systemd', 'sudo', 'apt', 'dpkg', 'libc6')


def apt_sim(args):  # the packages `apt-get <args> -s` would remove (None: apt refused)
    r = subprocess.run(['apt-get', '-s', '-qq'] + args, capture_output=True, text=True,
                       env=dict(os.environ, LC_ALL='C'))
    if r.returncode != 0:
        return None
    return {l.split()[1] for l in r.stdout.splitlines() if l.startswith('Remv ')}


def apt_manual():  # packages marked as installed by hand (not as some other package's dependency)
    return set(subprocess.run(['apt-mark', 'showmanual'], capture_output=True, text=True).stdout.split())


def apt_critical(names):  # the ones that must never go: essential, required/important priority, or the desktop
    bad = {n for n in names if n.split(':')[0] in NEVER_REMOVE}
    if names:
        out = subprocess.run(['dpkg-query', '-W', '-f', '${Package} ${Essential} ${Priority}\n'] + sorted(names),
                             capture_output=True, text=True).stdout
        for l in out.splitlines():
            f = l.split()
            if len(f) >= 3 and (f[1] == 'yes' or f[2] in ('required', 'important')):
                bad.add(f[0])
    return bad


def apt_plan(names):
    """Split apt packages to uninstall into (removable, kept): removable when apt would remove nothing but packages
    from this list along with it; kept ones are still needed by something else."""
    names = set(names)
    removable = set()
    for n in sorted(names):
        sim = apt_sim(['remove', n])
        if sim is not None and {s.split(':')[0] for s in sim} <= names and not apt_critical(sim):
            removable.add(n)
    return removable, names - removable


def apt_remove_safely(names, autoremove):
    """Remove exactly `names` (already planned), refusing if apt would take anything more. Then, with autoremove,
    only the dependencies this removal itself left unneeded (never other leftovers). True if it worked."""
    before = apt_sim(['autoremove']) or set()
    sim = apt_sim(['remove'] + sorted(names))
    if sim is None or {s.split(':')[0] for s in sim} - set(names) or apt_critical(sim):
        warn('apt would remove more than planned (' + ', '.join(sorted(sim or [])) + '); nothing removed')
        return False
    if not run('apt remove ' + ' '.join(sorted(names)), SUDO + ['apt-get', 'remove', '-y', '-qq'] + sorted(names)):
        return False
    if autoremove:
        freed = (apt_sim(['autoremove']) or set()) - before
        if freed and not apt_critical(freed):
            pkgs = sorted(f.split(':')[0] for f in freed)
            sim = apt_sim(['remove'] + pkgs)
            if sim is not None and {s.split(':')[0] for s in sim} <= set(pkgs) and not apt_critical(sim):
                run(f'apt: {len(pkgs)} dependencies they left', SUDO + ['apt-get', 'remove', '-y', '-qq'] + pkgs)
    return True


def is_wsl():
    try:
        return 'microsoft' in open('/proc/version').read().lower()
    except OSError:
        return False


def chosen(name):
    return os.path.exists(os.path.join(STATE, f'desktop-{name}'))


def choose():  # --cosmic / --no-cosmic: record the choice (before anything reads it). --purge forgets them
    for name in OPT_IN:
        f = os.path.join(STATE, f'desktop-{name}')
        if PURGE:
            if os.path.exists(f):
                os.remove(f)
        elif f'--{name}' in sys.argv:
            os.makedirs(STATE, exist_ok=True)
            open(f, 'w').close()
        elif f'--no-{name}' in sys.argv and os.path.exists(f):
            os.remove(f)


def desktop():  # WSLg sets DISPLAY too, but WSL gets the Windows app instead
    return not is_wsl() and any(os.environ.get(v) for v in ('XDG_CURRENT_DESKTOP', 'DISPLAY', 'WAYLAND_DISPLAY'))


def wanted(p):
    when = p.get('when')
    if when == 'wsl':
        return is_wsl()
    if when == 'desktop':
        return desktop()
    if when in OPT_IN:
        return desktop() and chosen(when)
    if when == 'in-hyprland':  # the Hyprland layer: skipped (kept, not uninstalled) in other desktops
        return desktop() and (in_hyprland() or chosen('hyprland'))
    return True


def in_hyprland():  # a run from inside a Hyprland session (install.sh drops a dead instance's signature first)
    return 'Hyprland' in os.environ.get('XDG_CURRENT_DESKTOP', '') or bool(os.environ.get('HYPRLAND_INSTANCE_SIGNATURE'))


def dropped(p):  # an opt-in desktop's entry while that desktop isn't chosen: as if not in packages.yaml
    return p.get('when') in OPT_IN and not chosen(p['when'])


def kind(p):
    return 'github' if 'github' in p else 'script' if 'script' in p else 'apt'


def skip(p):
    test = p.get('skip_if')
    if test is None and kind(p) != 'apt':
        test = f'command -v {shlex.quote(p["name"])}'
    return bool(test) and quiet(['bash', '-c', test])


# `tools:` under a language entry: how that language's own installer checks, installs and removes a tool.
# {n}: tool name (go: module path), {b}: its command (go: last path part), {v}: version ('' if none)
# upgrade (optional): run on every run for an installed tool of ours
# go, gem: mise's global Go and Ruby, run from ~ so a project's version file in the current directory doesn't pick another
# MISE_EXEC_AUTO_INSTALL=false: a check never installs a missing version (the go and ruby entries install them)
MX = 'cd && MISE_EXEC_AUTO_INSTALL=false ~/.local/bin/mise exec'
# GOBIN pinned: mise's go sets it to its own install's bin, which check/uninstall don't look in and a Go upgrade drops
GO, UV = MX + ' go -- env GOBIN="$HOME/go/bin" go', '~/.local/bin/uv'
GEM, RESHIM = MX + ' ruby -- gem', '~/.local/bin/mise reshim'
KREW = '~/.krew/bin/kubectl-krew'
TOOLKITS = {
    'krew': dict(check=KREW + ' list 2>/dev/null | grep -qx {n}', install=KREW + ' install {n}',
                 uninstall=KREW + ' uninstall {n}'),  # kubectl plugins, in ~/.krew (piped, `krew list` prints names)
    # upgrade: the same `go install`; with the version unchanged it only rebuilds from the cache
    'go': dict(check='test -x ~/go/bin/{b}', install=GO + ' install {n}@{v}', uninstall='rm -f ~/go/bin/{b}',
               upgrade=GO + ' install {n}@{v}', default='latest'),
    # one isolated env per tool, command in ~/.local/bin. Installed = listed and its Python still runs: an env built
    # on a Python that's gone (e.g. pyenv's, deleted) is reinstalled. --force: the tool's commands replace any already
    # in ~/.local/bin that uv doesn't manage (e.g. left by `pip install --user`), which uv otherwise refuses
    'uv': dict(check=UV + " tool list | grep -q '^{n} ' && \"$(" + UV + " tool dir)\"/{n}/bin/python -c ''",
               install=UV + ' tool install --reinstall --force {qs}', uninstall=UV + ' tool uninstall {n}',
               upgrade=UV + ' tool upgrade {n}'),  # within the version it was installed with
    # into the global Ruby. upgrade: `gem update` ignores a version, so with one it's `gem install` (newest that fits)
    'ruby': dict(check=GEM + " list -i '^{n}$' {gv}", install=GEM + ' install --no-document {n} {gv} && ' + RESHIM,
                 uninstall=GEM + ' uninstall -a -x {n} && ' + RESHIM, upgrade=GEM + ' {gup} && ' + RESHIM),
}
# tools: that moved to another entry: old record prefix -> new (pyenv's uv tools, before mise replaced pyenv)
MOVED_TOOLS = {'pyenv:': 'uv:'}
# entries whose install method changed under the same name: a record still holding the old uninstall step moves to
# the new name, so the run offers to uninstall the old install (as for a removed entry) and installs the new one
RETIRED = {('go', 'sudo rm -rf /usr/local/go'): 'go (/usr/local/go)'}
# old installs an entry replaced, and that one: offered for uninstall only once the replacement is installed, with a
# question of their own (they hold your own versions, virtualenvs, gems); no keeps them for good, no longer managed
REPLACED_BY = {'pyenv': 'python', 'rbenv': 'ruby', 'go (/usr/local/go)': 'go'}
# entries whose work moved to a repo of its own (dotfiles 9.0.0), which manages it from then on: their records are
# dropped quietly, so nothing is uninstalled or asked about (that repo's install.sh moved or reuses what they made)
MOVED_OUT = {'mermaid-js', 'dotfiles-agent-skills', 'python3-markdown'}


def migrate(record):
    """Rewrite an older record in place for today's packages.yaml (MOVED_TOOLS, RETIRED, MOVED_OUT)."""
    for n in MOVED_OUT & set(record):
        del record[n]
    for n in list(record):
        for old, new in MOVED_TOOLS.items():
            if n.startswith(old):
                moved = record.pop(n)
                record.setdefault(new + n[len(old):], moved)  # already under the new name: just drop the old one
    for (n, old), new in RETIRED.items():
        if (record.get(n) or {}).get('uninstall') == old and new not in record:
            record[new] = record.pop(n)
    return record


def tools(p):
    """(record id, check, install, uninstall, upgrade or '') for each tool of language entry p."""
    kit = TOOLKITS.get(p['name'])
    if 'tools' in p and not kit:
        warn(f"{p['name']}: tools: is only supported under {', '.join(TOOLKITS)}")
    out = []
    for t in (p.get('tools') or []) if kit else []:
        t = {'name': t} if isinstance(t, str) else t
        n, v = t['name'], str(t.get('version', kit.get('default', '')))
        f = dict(n=n, b=n.rstrip('/').rsplit('/', 1)[-1], v=v, qs=shlex.quote(n + v),
                 gv=f'-v {shlex.quote(v)}' if v else '')
        f['gup'] = f'install --no-document {n} {f["gv"]}' if v else f'update --no-document {n}'
        steps = ('check', 'install', 'uninstall', 'upgrade')
        out.append((f"{p['name']}:{n}", *(kit.get(k, '').format(**f) for k in steps)))
    return out


def dpkg_installed():
    out = subprocess.run(['dpkg-query', '-W', '-f', '${Package} ${Status}\n'], capture_output=True, text=True).stdout
    return {l.split()[0] for l in out.splitlines() if l.endswith(' installed')}


def other_source(r):
    """An apt source file, not ours, that already has r's URL (e.g. from add-apt-repository), or None."""
    ours = f'/etc/apt/sources.list.d/{r["name"]}.list'
    url = r['url'].rstrip('/')
    for f in ['/etc/apt/sources.list'] + sorted(glob.glob('/etc/apt/sources.list.d/*.list') +
                                                glob.glob('/etc/apt/sources.list.d/*.sources')):
        try:
            if f != ours and any(url in l and not l.lstrip().startswith('#') for l in open(f)):
                return f
        except OSError:
            pass
    return None


def add_repo(r, arch, codename):
    # apt refuses to read any source when one URL has two different keys (Signed-By): use the one already there
    other = other_source(r)
    if other:
        drop_repo(r['name'])  # ours from an earlier run, if any
        log(f'apt repo {r["name"]}: {other} already has {r["url"]}; using that one')
        return
    keyring = f'/usr/share/keyrings/{r["name"]}-archive-keyring.gpg'
    key = fetch(r['key'])
    subprocess.run(SUDO + ['gpg', '--dearmor', '--yes', '-o', keyring], input=key, check=True)
    line = f'deb [arch={arch} signed-by={keyring}] {r["url"]} {r.get("suite", codename)} {r.get("components", "main")}\n'
    subprocess.run(SUDO + ['tee', f'/etc/apt/sources.list.d/{r["name"]}.list'], input=line.encode(),
                   stdout=subprocess.DEVNULL, check=True)


def fill(s, tag, arch):
    m = platform.machine()
    return s.format(tag=tag, version=tag.lstrip('v'), arch=arch, m=m, xarch='x86_64' if arch == 'amd64' else arch,
                    x64='x64' if arch == 'amd64' else arch)


def fetch(url, tries=4, pause=2.0):
    """A download that survives dropped connections (a proxy that resets large downloads, errno 104): up to `tries`
    attempts, each resuming where the last stopped when the server supports ranges (GitHub's does). HTTP errors such
    as 404 aren't retried; 5xx are."""
    data = bytearray()
    for attempt in range(tries):
        req = urllib.request.Request(url, headers={'Range': f'bytes={len(data)}-'} if data else {})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                if data and r.status != 206:
                    data.clear()  # the server ignored the range: start over
                while chunk := r.read(1 << 20):
                    data += chunk
            return bytes(data)
        except urllib.error.HTTPError as e:
            if e.code < 500 or attempt == tries - 1:
                raise
        except (OSError, http.client.HTTPException):  # reset, timeout, refused, cut short (IncompleteRead)
            if attempt == tries - 1:
                raise
        time.sleep(pause * 2 ** attempt)


def latest_tag(p):  # the releases/latest redirect, not the API: no rate limit
    url = f'https://github.com/{p["github"]}/releases/latest'
    for attempt in range(4):
        try:
            with urllib.request.urlopen(url, timeout=60) as r:
                return r.geturl().rstrip('/').rsplit('/', 1)[1]
        except urllib.error.HTTPError:
            raise
        except (OSError, http.client.HTTPException):
            if attempt == 3:
                raise
            time.sleep(2 * 2 ** attempt)


def github_install(p, arch, tag):
    url = f'https://github.com/{p["github"]}/releases/download/{tag}/{fill(p["asset"], tag, arch)}'
    member = fill(p.get('file', p['name']), tag, arch)
    blob = fetch(url)
    # named files only from an archive, each written to BIN under its own name: no path traversal
    if not p['asset'].endswith(('.tar.gz', '.tgz', '.tar.xz', '.tar.bz2', '.zip')):
        files = {p['name']: blob}  # the asset is the binary itself
    else:
        members = {p['name']: member} | {extra_name(e): fill(e, tag, arch) for e in p.get('extra') or []}
        if zipfile.is_zipfile(io.BytesIO(blob)):
            z = zipfile.ZipFile(io.BytesIO(blob))
            files = {n: z.read(m) for n, m in members.items()}
        else:
            t = tarfile.open(fileobj=io.BytesIO(blob))
            files = {n: t.extractfile(m).read() for n, m in members.items()}
    for n, data in files.items():
        dest = os.path.join(BIN, n)
        with open(dest + '.new', 'wb') as f:  # not in place: a running one (herdr's server) can't be written to
            f.write(data)
        os.chmod(dest + '.new', 0o755)
        os.replace(dest + '.new', dest)


def extra_name(path):  # an `extra:` file's name in BIN: its last path part
    return path.rstrip('/').rsplit('/', 1)[-1]


def drop_repo(name):
    files = [f'/usr/share/keyrings/{name}-archive-keyring.gpg', f'/etc/apt/sources.list.d/{name}.list']
    if any(os.path.exists(f) for f in files):
        run(f'apt repo {name} removed', SUDO + ['rm', '-f'] + files)


def check_linux():
    """--check: what a run would install (missing) or uninstall (recorded, no longer listed). Read-only."""
    path = os.path.join(STATE, 'linux.json')
    record = migrate(json.load(open(path)) if os.path.exists(path) else {})  # as a run would see it; not saved
    every = load('linux')
    pkgs = [p for p in every if wanted(p)]
    installed, issues = dpkg_installed(), []
    answers = json.load(open(PRIVATE, encoding='utf-8-sig')) if os.path.exists(PRIVATE) else {}
    for i, p in enumerate(pkgs, 1):
        name = p['name']
        status(f'checking {i}/{len(pkgs)}  {name}')
        have = (name in installed or skip(p)) if kind(p) == 'apt' else skip(p)
        if not have and kind(p) == 'apt' and not quiet(['apt-cache', 'show', name]):
            log(f'{name}: not available on this release (a run skips it too)')
            continue
        if not have:
            a = answers.get(name) or {}
            if p.get('private') and a.get('install') is False:
                log(f'{name}: not installed, as you chose (monitored machine)')
            else:
                issues.append(f'not installed: {name}')
            continue
        for tid, check, *_ in tools(p):
            if not quiet(['bash', '-c', check]):
                issues.append(f'not installed: {tid}')
    kept = [p for p in every if not dropped(p)]
    names = {p['name'] for p in kept} | {t[0] for p in kept for t in tools(p)}
    for n in sorted(n for n in record if n not in names and n not in PROTECTED):
        issues.append(f'would be offered for uninstall (replaced by {REPLACED_BY[n]}): {n}' if n in REPLACED_BY
                      else f'would be uninstalled (no longer in packages.yaml): {n}')
    status('')
    for m in issues:
        warn(f'packages: {m}')
    return not issues


def linux():
    if CHECK:
        return check_linux()
    arch = subprocess.run(['dpkg', '--print-architecture'], capture_output=True, text=True).stdout.strip()
    codename = subprocess.run(['bash', '-c', '. /etc/os-release && echo "$VERSION_CODENAME"'],
                              capture_output=True, text=True).stdout.strip()
    every = [] if PURGE else load('linux')
    pkgs = [p for p in every if wanted(p)]
    path = os.path.join(STATE, 'linux.json')
    record = migrate(json.load(open(path)) if os.path.exists(path) else {})
    before, apt = None, []

    def save():  # at exit, also on Ctrl-C, so what this run installed can still be uninstalled
        if before is not None and apt:  # apt installs the loop below may not have reached
            now = dpkg_installed()
            for p in pkgs:
                if p['name'] in apt and p['name'] in now and p['name'] not in before:
                    record.setdefault(p['name'], {'kind': 'apt', 'uninstall': p.get('uninstall')})
        os.makedirs(STATE, exist_ok=True)
        with open(path, 'w') as f:
            json.dump(record, f, indent=1, sort_keys=True)
    atexit.register(save)

    for p in pkgs:
        if 'repo' in p:
            try:
                add_repo(p['repo'], arch, codename)
            except Exception as e:
                warn(f'apt repo {p["repo"]["name"]}: {e}')

    if pkgs:
        run('apt update', SUDO + ['apt-get', 'update', '-qq'])
    before = dpkg_installed()
    apt = []
    for i, p in enumerate(pkgs, 1):
        status(f'checking apt packages {i}/{len(pkgs)}  {p["name"]}')
        if kind(p) != 'apt' or skip(p):
            continue
        # already installed: leave it out. `apt-get install` on it would mark it as installed by hand, and a library
        # present only as another package's dependency would then look like ours (apt upgrade keeps it current)
        if p['name'] in before:
            continue
        if quiet(['apt-cache', 'show', p['name']]):
            apt.append(p['name'])
        else:
            warn(f'apt: {p["name"]} not available here, skipping')
    if apt and not run(f'apt packages ({len(apt)})', SUDO + ['env', 'DEBIAN_FRONTEND=noninteractive', 'apt-get', 'install', '-y', '-qq'] + apt):
        failed.append('apt packages')
    if pkgs and (doc().get('settings') or {}).get('upgrade', False):
        if not run('apt upgrade', SUDO + ['env', 'DEBIAN_FRONTEND=noninteractive', 'apt-get', 'upgrade', '-y', '-qq']):
            failed.append('apt upgrade')
    after = dpkg_installed()
    # apt packages count as this installer's only when installed by hand (apt-mark showmanual): one present only as a
    # dependency of something else (a library the desktop needs) is never ours, so never ours to remove
    manual = apt_manual()
    for n in [n for n, r in record.items() if r['kind'] == 'apt' and n in after and n not in manual]:
        warn(f'{n}: installed as a dependency of other packages; no longer tracked as installed by dotfiles')
        del record[n]

    for i, p in enumerate(pkgs, 1):
        name, k = p['name'], kind(p)
        mine = name in record
        tag = None
        status(f'checking {i}/{len(pkgs)}  {name}')
        try:
            if k == 'apt':
                mine = mine or (name in after and name in manual and (ADOPT or name not in before))
            elif skip(p):
                mine = mine or ADOPT
                if p.get('private'):
                    private_ok(name, p['private'], 'linux', PRIVATE, installed=True)
                if 'update' in p and not run(f'{name} update', p['update'], p.get('interactive', False)):
                    warn(f'{name}: update failed')
                # our GitHub binaries: fetch again when a newer release is out (not one installed some other way)
                if k == 'github' and os.path.exists(os.path.join(BIN, name)):
                    tag = latest_tag(p)
                    if (record.get(name) or {}).get('tag') != tag:
                        status(f'{name} {tag}')
                        github_install(p, arch, tag)
                        done(f'{name} {tag}')
                        mine = True
            else:
                if p.get('private') and not private_ok(name, p['private'], 'linux', PRIVATE):
                    continue
                if k == 'github':
                    tag = latest_tag(p)
                    status(f'{name} {tag}')
                    github_install(p, arch, tag)
                    done(f'{name} {tag}')
                elif not run(name, p['script'], p.get('interactive', False)):
                    raise RuntimeError('install script failed')
                mine = True
            if 'post' in p and not run(f'{name} setup', p['post'], p.get('interactive', False)):
                warn(f'{name}: post step failed')
        except Exception as e:
            warn(f'{name}: {e}')
            failed.append(name)
            continue  # no language, no tools
        if mine:  # keep how to uninstall it, since its entry is gone once it's removed from packages.yaml
            record[name] = {'kind': k, 'uninstall': p.get('uninstall')}
            if p.get('interactive'):
                record[name]['interactive'] = True
            if tag:
                record[name]['tag'] = tag
            if k == 'github' and p.get('extra'):
                record[name]['extra'] = [extra_name(e) for e in p['extra']]
            if 'repo' in p:  # its apt source goes when it does
                record[name]['repo'] = p['repo']['name']
        for tid, check, install, uninstall, upgrade in tools(p):
            if quiet(['bash', '-c', check]):
                mine = tid in record or ADOPT
                if mine and upgrade and not run(f'{tid} update', upgrade):
                    warn(f'{tid}: update failed')
            else:
                mine = run(tid, install)
                if not mine:
                    warn(f'{tid}: install failed')
                    failed.append(tid)
            if mine:
                record[tid] = {'kind': 'tool', 'uninstall': uninstall, 'check': check}

    kept = [p for p in every if not dropped(p)]
    names = {p['name'] for p in kept} | {t[0] for p in kept for t in tools(p)}
    # tools first: their uninstall needs the language, which may be going too. Then the rest in the reverse of
    # packages.yaml's order, so what builds on an entry goes before it (hyprbars' uninstall needs hyprpm, which goes
    # with hyprland-desktop above it). Names no longer in packages.yaml go first.
    pos = {p['name']: i for i, p in enumerate(load('linux'))}
    gone = sorted((n for n in record if n not in names),
                  key=lambda n: (record[n]['kind'] != 'tool', -pos.get(n, len(pos))))
    for n in [n for n in gone if n in PROTECTED]:
        warn(f'{n}: core package, not uninstalling')
        del record[n]
    gone = [n for n in gone if n not in PROTECTED]
    # apt packages: only those apt can remove without taking anything else (apt_plan); the rest stay as dependencies
    installed = dpkg_installed()
    apt_all = [n for n in gone if record[n]['kind'] == 'apt' and not record[n]['uninstall']]
    for n in [n for n in apt_all if n not in installed]:  # already gone (removed some other way)
        del record[n]
    apt_all = [n for n in apt_all if n in installed]
    apt_gone, apt_kept = apt_plan(apt_all) if apt_all else (set(), set())
    gone = [n for n in gone if n in record and n not in apt_kept]
    for n in sorted(apt_kept):
        warn(f'{n}: other installed packages need it; kept, as an ordinary dependency (no longer tracked)')
        quiet(SUDO + ['apt-mark', 'auto', n])
        del record[n]
    approved = []
    replaced = [n for n in gone if n in REPLACED_BY and not PURGE]
    gone = [n for n in gone if n not in replaced]
    byname = {p['name']: p for p in pkgs}
    for n in list(replaced):
        new = byname.get(REPLACED_BY[n])
        if new is None or not (REPLACED_BY[n] in record or skip(new)):
            warn(f'{n}: kept until its replacement ({REPLACED_BY[n]}) is installed')
            replaced.remove(n)
    if replaced:
        if confirm('Replaced installs', replaced, detail='  Their own versions, virtualenvs and gems go with them. '
                   'No keeps them, no longer managed by this installer.'):
            approved += replaced
        else:
            for n in replaced:
                log(f'{n}: kept; no longer managed (remove it by hand when you like)')
                del record[n]
    if gone and confirm('Linux packages', gone):
        approved += gone
    gone = approved
    if gone:
        removed_repos = {n: record[n].get('repo') for n in gone}
        if apt_gone:
            if apt_remove_safely(apt_gone, (doc().get('settings') or {}).get('autoremove', True)):
                for n in apt_gone:
                    del record[n]
            else:
                failed.append('apt remove')
        for n in [n for n in gone if n in record]:
            r = record[n]
            if r['kind'] == 'tool':  # gone already counts as removed
                ok = run(f'uninstall {n}', r['uninstall']) or not quiet(['bash', '-c', r['check']])
            elif r['uninstall']:
                ok = run(f'uninstall {n}', r['uninstall'], r.get('interactive', False))
            elif r['kind'] == 'github':
                for f in [n] + r.get('extra', []):
                    if os.path.exists(os.path.join(BIN, f)):
                        os.remove(os.path.join(BIN, f))
                log(f'uninstall {n}')
                ok = True
            else:
                warn(f'{n}: no uninstall step in packages.yaml; remove it by hand')
                ok = True  # stop tracking it either way
            if ok:
                del record[n]
            else:
                failed.append(f'uninstall {n}')
        # their apt sources, unless an entry still in packages.yaml uses the same one
        kept_repos = {p['repo']['name'] for p in kept if 'repo' in p}
        for n in gone:
            repo = removed_repos.get(n)
            if repo and n not in record and repo not in kept_repos:
                drop_repo(repo)

    if PURGE and os.path.exists(PRIVATE):
        os.remove(PRIVATE)
    # the apt repos it added: all with --purge, an opt-in desktop's once it's dropped
    for r in [p['repo'] for p in load('linux') if 'repo' in p and (PURGE or dropped(p))]:
        drop_repo(r['name'])


def font_installed(prefix):
    dirs = ['/mnt/c/Windows/Fonts'] + glob.glob('/mnt/c/Users/*/AppData/Local/Microsoft/Windows/Fonts')
    return any(f.lower().startswith(prefix.lower()) for d in dirs if os.path.isdir(d) for f in os.listdir(d))


def winget(*args):
    return ['winget.exe', *args, '-e', '--accept-source-agreements']


def windows():
    appdata = subprocess.run(['cmd.exe', '/c', 'echo %LOCALAPPDATA%'], capture_output=True, text=True,
                             cwd='/mnt/c').stdout.strip()
    path = os.path.join(subprocess.run(['wslpath', appdata], capture_output=True, text=True).stdout.strip(),
                        'dotfiles', 'windows.installed')
    record = set(open(path).read().split()) if os.path.exists(path) else set()
    answers = os.path.join(os.path.dirname(path), 'private.json')  # shared with install.ps1
    if CHECK:
        said = json.load(open(answers, encoding='utf-8-sig')) if os.path.exists(answers) else {}
        missing = []
        for p in load('windows'):
            if ('font' in p and font_installed(p['font'])) or quiet(winget('list', '--id', p['id']), cwd='/mnt/c'):
                continue
            if p.get('private') and (said.get(p['id']) or {}).get('install') is False:
                log(f"{p['id']}: not installed, as you chose (monitored machine)")
            else:
                missing.append(p['id'])
        for pid in missing:
            warn(f'Windows: not installed: {pid}')
        listed = {p['id'] for p in load('windows')}
        leaving = sorted(i for i in record if i not in listed and i not in PROTECTED)
        for pid in leaving:
            warn(f'Windows: would be uninstalled (no longer in packages.yaml): {pid}')
        return not (missing or leaving)

    def save():  # at exit, also on Ctrl-C
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            f.write(''.join(f'{i}\n' for i in sorted(record)))
    atexit.register(save)
    every = [] if PURGE else load('windows')

    for i, p in enumerate(every, 1):
        pid = p['id']
        status(f'checking Windows apps {i}/{len(every)}  {pid}')
        if ('font' in p and font_installed(p['font'])) or quiet(winget('list', '--id', pid), cwd='/mnt/c'):
            if ADOPT:
                record.add(pid)
            if p.get('private'):
                private_ok(pid, p['private'], 'windows', answers, installed=True)
            continue
        if p.get('private') and not private_ok(pid, p['private'], 'windows', answers):
            continue
        if not run(f'{pid} (Windows)', winget('install', '--id', pid, '--accept-package-agreements'), cwd='/mnt/c'):
            warn(f'{pid} install failed; install it by hand')
            failed.append(pid)
        else:
            record.add(pid)

    if PURGE and os.path.exists(answers):
        os.remove(answers)
    gone = [i for i in record if i not in {p['id'] for p in every}]
    record -= {i for i in gone if i in PROTECTED}
    gone = [i for i in gone if i not in PROTECTED]
    if gone and confirm('Windows apps', gone):
        for pid in gone:
            if run(f'winget uninstall {pid}', winget('uninstall', '--id', pid), cwd='/mnt/c'):
                record.discard(pid)
            else:
                failed.append(f'uninstall {pid}')


if __name__ == '__main__':
    if FX:
        threading.Thread(target=spinner, daemon=True).start()
    choose()
    ok = {'linux': linux, 'windows': windows}[sys.argv[1]]()
    status('')
    if failed:
        warn('failed: ' + ', '.join(failed))
    if CHECK and ok is False:
        sys.exit(1)
