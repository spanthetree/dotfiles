#!/usr/bin/python3 -I
"""A sidebar beside the whole of byobu: projects with their Claude and Codex sessions and subagents, then byobu's tabs.

  sidebar.py            start byobu with the sidebar in this terminal (docs/hotkeys.md has its keys)
  sidebar.py --check    self-check
  sidebar.py ui         the sidebar itself; sidebar.tmux runs it
  sidebar.py dump       this machine's projects and sessions as JSON lines, for another machine's sidebar (over ssh)
  sidebar.py left PID   byobu's Alt-Left at its left edge: enter the sidebar of the terminal with that byobu client

Each terminal gets a small tmux of its own (sidebar.tmux) with two panes: this, and an ordinary byobu client. byobu
doesn't know about it, so tabs, panes and saved sessions stay as they are.

~/.config/byobu/sidebar-hosts names other machines, one ssh host a line, whose sessions are listed too.
"""
import json
import os
import re
import select
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import termios
import threading
import time
import tty
import unicodedata
from pathlib import Path

HOME = Path.home()
UUID = re.compile(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")
DAY = 86400
TMP = tempfile.gettempdir() + "/"
HOSTS = HOME / ".config/byobu/sidebar-hosts"
RECENT = 7 * DAY  # a project with nothing newer is quiet
CHUNK = 64 * 1024
COLORS = {"pink": "#ff7edb", "purple": "#b893ce", "text": "#f4eaff", "dim": "#a99bbd", "muted": "#6a5a7a",
          "green": "#72f1b8", "yellow": "#fede5d", "cyan": "#36f9f6",
          "pulse0": "#72f1b8", "pulse1": "#4fa583", "pulse2": "#2c5a4e", "pulse3": "#4fa583"}
MARKS = {"working": ("●", "green"), "waiting": ("◐", "yellow"), "idle": ("◌", "cyan"), "closed": ("○", "muted")}
URGENCY = ["waiting", "working", "idle", "closed"]
WORDS = {"working": "working", "waiting": "needs you", "idle": "idle", "closed": "closed"}


# ---- text

def clean(text):
    """One line, without control characters: titles come from transcripts and go straight to the terminal."""
    return "".join(c if c.isprintable() else " " for c in " ".join(str(text or "")[:500].split()))


def width(text):
    return sum(0 if unicodedata.combining(c) or c in "\u200d\ufe0f" else 2 if unicodedata.east_asian_width(c) in "WF" else 1
               for c in text)


def cut(text, n):
    if width(text) <= n:
        return text
    text = text[:max(0, n)]
    while text and width(text) > n - 1:
        text = text[:-1]
    return text + "…" if n > 0 else ""


def wrap(text, n, lines):
    n = max(1, n)  # tmux can squeeze the pane to one column while the terminal is resized
    out = []
    while text and len(out) < lines - 1 and width(text) > n:
        head = text[:n]
        while width(head) > n:
            head = head[:-1]
        space = head.rfind(" ") if text[len(head)] != " " else len(head)
        head = head[:space] if space > n // 2 else head
        out.append(head)
        text = text[len(head):].lstrip()
    return (out + [cut(text, n)] + [""] * lines)[:lines]


def age(seconds):
    for size, unit in ((DAY, "d"), (3600, "h"), (60, "m")):
        if seconds >= size:
            return f"{int(seconds // size)}{unit}"
    return "now"


# ---- what is there

def read(path):
    try:
        return Path(path).read_text(errors="replace")
    except OSError:
        return ""


def ends(path, chunk=CHUNK):
    """The first and last part of a file, as lines."""
    try:
        with open(path, "rb") as f:
            data, size = f.read(chunk), f.seek(0, 2)
            if size > chunk:
                f.seek(max(chunk, size - chunk))
                data += b"\n" + f.read()
    except OSError:
        return []
    return data.decode(errors="replace").split("\n")


def alive(pid, start):
    """True if pid is still the process that wrote the session file, not a reused number."""
    stat = read(f"/proc/{pid}/stat")
    return bool(stat) and stat.rsplit(")", 1)[1].split()[19] == str(start)


def parent(pid):
    stat = read(f"/proc/{pid}/stat")
    return int(stat.rsplit(")", 1)[1].split()[1]) if stat else 0


def pane_of(pid, panes):
    """The byobu pane a process runs in, or None."""
    while pid > 1:
        if pid in panes:
            return panes[pid]
        pid = parent(pid)
    return None


def project_of(cwd):
    """The repo a folder belongs to (a worktree counts as its main repo), or the folder itself."""
    path = Path(os.path.realpath(cwd.split("/.claude/worktrees/")[0]))
    for p in (path, *path.parents):
        git = p / ".git"
        if git.is_dir():
            return str(p)
        m = re.match(r"gitdir: (.+)/\.git/worktrees/", read(git)) if git.is_file() else None
        if m:
            return os.path.realpath(m[1])
        if git.is_file():
            return str(p)
    return str(path)


def prompt_of(row):
    """What the person typed in a transcript row, or None."""
    if row.get("type") != "user" or row.get("isMeta"):
        return None
    content = (row.get("message") or {}).get("content")
    if isinstance(content, list):
        content = " ".join(p.get("text", "") for p in content if p.get("type") == "text")
    text = clean(content)
    return text if text and not text.startswith("<") else None


def describe(lines):
    """What a Claude transcript says about its session. A title someone chose beats a generated one."""
    d = {}
    for line in lines:
        if "cwd" not in d and '"cwd":' in line or "first" not in d and '"type":"user"' in line or re.search(r'"(customTitle|aiTitle|lastPrompt)":', line):
            try:
                row = json.loads(line)
            except ValueError:
                continue  # cut off at a chunk's edge
            if not isinstance(row, dict):
                continue
            for key in ("customTitle", "aiTitle", "lastPrompt"):
                if row.get("type") in ("custom-title", "ai-title", "last-prompt") and row.get(key):
                    d[key] = clean(row[key])
            for key, value in (("cwd", row.get("cwd")), ("entrypoint", row.get("entrypoint")), ("first", prompt_of(row))):
                if value:
                    d.setdefault(key, value)
    d["title"] = d.get("customTitle") or d.get("aiTitle") or d.get("first") or d.get("lastPrompt")
    return d


def codex_working(lines):
    """True if the last turn in a Codex rollout hasn't ended."""
    events = re.findall(r'"type":"(task_started|task_complete|turn_aborted)"', "\n".join(lines))
    return bool(events) and events[-1] == "task_started"


class Data:
    """Reads sessions and tabs. Files that haven't changed aren't read again."""

    def __init__(self):
        self.cache = {}
        self.roots = {}
        self.repos, self.repos_at = [], -1e9

    def cached(self, path, mtime, fn):
        hit = self.cache.get(path)
        if not hit or hit[0] != mtime:
            hit = self.cache[path] = (mtime, fn())
        return hit[1]

    def root(self, cwd):
        if cwd not in self.roots:
            self.roots[cwd] = project_of(cwd)
        return self.roots[cwd]

    def subagents(self, path, started):
        """[(status, description)] of a live session: the ones at work, and the last two that finished."""
        found = []
        for meta in Path(path[:-len(".jsonl")]).glob("subagents/**/*.meta.json"):
            try:
                at = os.stat(str(meta)[:-len(".meta.json")] + ".jsonl").st_mtime
                m = json.loads(read(meta))
            except (OSError, ValueError):
                continue
            if at >= started:
                found.append((at, "closed" if m.get("finished") else "working",
                              clean(m.get("description") or m.get("agentType"))))
        found.sort(reverse=True)
        return ([(s, d) for _, s, d in found if s == "working"] + [(s, d) for _, s, d in found if s != "working"][:2])

    def claude(self, panes):
        files = {}
        for f in (HOME / ".claude/projects").glob("*/*.jsonl"):
            if UUID.fullmatch(f.stem):
                files[f.stem] = str(f)
        live = set()
        for path in (HOME / ".claude/sessions").glob("*.json"):
            try:
                s = json.loads(read(path))
                sid, pid = s["sessionId"], int(s["pid"])
            except (ValueError, KeyError, TypeError):
                continue  # being written, or just gone
            if not alive(pid, s.get("procStart")):
                continue
            live.add(sid)
            remote = "claude-rc@" in read(f"/proc/{pid}/cgroup") or s.get("entrypoint") == "remote-control"
            if s.get("entrypoint") == "sdk-cli" and not (remote or s.get("bridgeSessionId")):
                continue  # a script's own claude -p
            file = files.get(sid)
            d = self.cached(file, os.stat(file).st_mtime, lambda: describe(ends(file))) if file else {}
            if remote and not d.get("title"):
                continue  # waiting for its first message
            # Remote Control's server may be in a tab, but its sessions can't be used there
            pane = None if remote or s.get("entrypoint") == "sdk-cli" else pane_of(pid, panes)
            chosen = clean(s.get("name")) if s.get("nameSource") != "derived" else None
            yield {"id": sid, "agent": "Claude", "cwd": s.get("cwd") or d.get("cwd") or "", "pane": pane,
                   "title": chosen or d.get("title") or clean(s.get("name")) or "New session",
                   "status": {"busy": "working", "waiting": "waiting"}.get(s.get("status"), "idle"),
                   "waiting": clean(s.get("waitingFor")), "asked": d.get("lastPrompt"), "at": s.get("startedAt", 0) / 1000,
                   "where": self.where(s, pid, pane, remote), "bridge": s.get("bridgeSessionId"),
                   "subs": self.subagents(file, s.get("startedAt", 0) / 1000) if file else []}
        for sid, file in files.items():
            if sid in live:
                continue
            try:
                at = os.stat(file).st_mtime
            except OSError:
                continue
            d = self.cached(file, at, lambda: describe(ends(file)))
            script = d.get("entrypoint") == "sdk-cli" and "bridge-cse" not in file and not d.get("customTitle")
            if d.get("title") and d.get("cwd") and not script:
                yield {"id": sid, "agent": "Claude", "cwd": d["cwd"], "title": d["title"], "status": "closed", "at": at,
                       "asked": d.get("lastPrompt")}

    @staticmethod
    def where(s, pid, pane, remote):
        """Where a live session is open, when that isn't one of this byobu's tabs."""
        if s.get("entrypoint") == "happier":
            return "Happier"
        if pane:
            return None
        if remote or s.get("entrypoint") == "sdk-cli":
            return "web"
        if s.get("entrypoint") == "claude-vscode":
            return "VS Code"
        env = read(f"/proc/{pid}/environ")
        return "Herdr" if re.search(r"(?:^|\0)(HERDR_ENV|HC_TERMINAL_ID)=", env) else "other"

    def codex(self, panes):
        files = list((HOME / ".codex/sessions").glob("**/*.jsonl"))
        if not files:
            return
        names = {}
        for line in read(HOME / ".codex/session_index.jsonl").splitlines():
            try:
                row = json.loads(line)
                names[row["id"]] = clean(row["thread_name"])
            except (ValueError, KeyError, TypeError):
                continue
        opened = {}
        for proc in Path("/proc").glob("[0-9]*"):
            if read(proc / "comm").strip() == "codex":
                try:
                    for fd in (proc / "fd").iterdir():
                        opened[os.readlink(fd)] = int(proc.name)
                except OSError:
                    continue  # just ended, or someone else's
        for f in files:
            file = str(f)
            try:
                at = f.stat().st_mtime
                with open(file, errors="replace") as h:
                    meta = self.cached(file, 0, lambda: json.loads(h.readline())["payload"])
                sid, cwd = meta["id"], meta["cwd"]
            except (OSError, ValueError, KeyError, TypeError):
                continue
            # not codex exec, nor the helpers Codex runs for itself
            if not UUID.fullmatch(sid) or isinstance(meta.get("source"), dict) or meta.get("originator") == "codex_exec":
                continue
            s = {"id": sid, "agent": "Codex", "cwd": cwd, "title": names.get(sid) or "Codex session", "status": "closed",
                 "at": at}
            if file in opened:
                s["pane"] = pane_of(opened[file], panes)
                s["status"] = "working" if codex_working(ends(file)) else "idle"
                s["where"] = None if s["pane"] else "ChatGPT" if "remote" in meta.get("originator", "") else "other"
            yield s

    def ghq(self):
        if time.monotonic() - self.repos_at > 60:
            self.repos_at = time.monotonic()
            exe = shutil.which("ghq") or str(HOME / ".local/bin/ghq")
            env = {"GHQ_ROOT": str(HOME / "Software"), **os.environ}
            try:
                out = subprocess.run([exe, "list", "-p"], capture_output=True, text=True, env=env, timeout=10).stdout
                self.repos = [os.path.realpath(p) for p in out.splitlines()]
            except (OSError, subprocess.TimeoutExpired):
                self.repos = []
        return self.repos

    def load(self, client):
        """(projects, spaces, the byobu session this terminal shows)"""
        current, spaces, panes = byobu(client)
        projects = {p: [] for p in self.ghq()}
        for s in (*self.claude(panes), *self.codex(panes)):
            root = self.root(s["cwd"])
            if s["status"] != "closed" or root in projects or not root.startswith(TMP):  # not old throwaway folders
                projects.setdefault(root, []).append(s)
        for ss in projects.values():
            ss.sort(key=lambda s: (s["status"] == "closed", -s["at"]))
        return projects, spaces, current


def dump():
    """What another machine's sidebar lists of this one: a JSON line when it changed, else an empty one, which ends this
    once nobody reads it."""
    data, last = Data(), None
    while True:
        projects = {p: [s for s in ss if s["status"] != "closed" or time.time() - s["at"] < RECENT]
                    for p, ss in data.load(None)[0].items()}
        line = json.dumps({"home": str(HOME), "projects": {p: ss for p, ss in projects.items() if ss}})
        print(line if line != last else "", flush=True)
        last = line
        time.sleep(4)


def short(host):
    name = host.rpartition("@")[2]
    return name if re.fullmatch(r"[\d.:]+", name) else name.partition(".")[0]


def adopt(host, line):
    """{project: (its folder there, sessions)} from a line of dump. It comes from another machine: keep only what is known,
    and of the right kind."""
    d, out = json.loads(line), {}
    for root, sessions in d["projects"].items():
        kept = []
        for s in sessions:
            if not (UUID.fullmatch(s["id"]) and s["agent"] in ("Claude", "Codex") and s["status"] in MARKS and s["cwd"].isprintable()):
                continue
            bridge, pane = s.get("bridge"), s.get("pane")
            kept.append({**{k: s[k] for k in ("id", "agent", "status", "cwd")}, "at": float(s["at"]), "host": host,
                         **{k: clean(s.get(k)) for k in ("title", "waiting", "asked", "where")},
                         "bridge": bridge if re.fullmatch(r"\w+", bridge or "") else None,
                         "there": {k: str(pane[k]) for k in ("group", "index", "pane")} if pane else None,
                         "subs": [(a if a == "working" else "closed", clean(b)) for a, b in s.get("subs", ())]})
        if kept and root.isprintable():
            home = d["home"]
            out["~" + root[len(home):] if (root + "/").startswith(home + "/") else root] = (root, kept)
    return out


class Remote(threading.Thread):
    """Another machine's sessions, over an ssh connection that stays open. It runs this same file there, so nothing has to
    be installed or kept in step."""

    def __init__(self, host):
        super().__init__(daemon=True)
        self.host, self.projects, self.state, self.error = host, {}, "connecting", ""

    def run(self):
        while True:
            try:
                self.follow()
            except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
                self.error = clean(e)
            self.projects, self.state = {}, "offline"
            time.sleep(30)

    def follow(self):
        with open(__file__, "rb") as me, tempfile.TemporaryFile() as err, subprocess.Popen(
                ["ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o",
                 "ServerAliveCountMax=2", self.host, "/usr/bin/python3 -I - dump"],
                stdin=me, stdout=subprocess.PIPE, stderr=err) as ssh:
            try:
                for line in ssh.stdout:
                    if line.startswith(b"{"):  # not what a shell's startup files print
                        self.projects, self.state = adopt(self.host, line), ""
            finally:
                ssh.kill()
            err.seek(0)
            self.error = clean((err.read().decode(errors="replace").strip().splitlines() or ["the connection ended"])[-1])


def merge(projects, remotes):
    """Adds other machines' sessions: to the same project here (the same folder under home), else as a project of their own.
    Returns {such a project: (host, folder)}."""
    far = {}
    for r in remotes:
        for key, (root, sessions) in r.projects.items():
            p = str(HOME) + key[1:] if key.startswith("~") else key
            if p not in projects:
                p = f"{r.host}:{key}"
                far[p] = (r.host, root)
            projects[p] = sorted(projects.get(p, []) + sessions, key=lambda s: (s["status"] == "closed", -s["at"]))
    return far


def there(cwd, command=None):
    """A command line for another machine's shell: run command in cwd. Not a login shell: that can start byobu."""
    run = "-ic " + shlex.quote(command) if command else "-i"
    return f'cd {shlex.quote(cwd)} && export PATH="$HOME/.local/bin:$PATH" && exec "$SHELL" {run}'


def attach(tab):
    """A command line for another machine's shell: show a byobu tab, in a view of its own that ends with the connection."""
    return shlex.join(["tmux", "-u", "new-session", "-t", "=" + tab["group"], ";", "set", "destroy-unattached", "on", ";", "set",
                       "status", "off", ";", "select-window", "-t", ":=" + tab["index"], ";", "select-pane", "-t", tab["pane"]])


def browse(url):
    """Open url in the browser; False without one."""
    exe = shutil.which("wslview") or shutil.which("explorer.exe") or shutil.which("xdg-open")
    if exe:
        subprocess.Popen([exe, url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    return bool(exe)


def inner(*args):
    """A command to byobu's tmux server (the default one; TMUX here names the outer one)."""
    env = {k: v for k, v in os.environ.items() if k not in ("TMUX", "TMUX_PANE")}
    return subprocess.run(["tmux", "-u", *args], capture_output=True, text=True, env=env)


def outer(*args):
    return subprocess.run(["tmux", "-u", *args], capture_output=True, text=True).stdout.strip()


def byobu(client):
    """(current session, {session: [tab]}, {pane's pid: tab}). byobu attaches every terminal as a grouped copy of one
    session; a group is listed once, as the copy this terminal shows."""
    current = next((n for t, n in (x.split("\t") for x in inner(
        "list-clients", "-F", "#{client_tty}\t#{session_name}").stdout.splitlines()) if t == client), None)
    rows = [x.split("\t") for x in inner("list-panes", "-a", "-F", "\t".join("#{%s}" % f for f in (
        "session_name", "session_group", "window_index", "window_name", "pane_current_path", "window_active", "pane_active",
        "pane_id", "pane_pid"))).stdout.splitlines()]
    mine = next((g for s, g, *_ in rows if s == current), "")
    spaces, panes = {}, {}
    for s, group, index, name, cwd, win_active, pane_active, pane, pid in rows:
        if group and s != (current if group == mine else group):
            continue
        tab = {"session": s, "group": group or s, "index": index, "name": clean(name), "cwd": cwd, "pane": pane,
               "active": s == current and win_active == "1"}
        panes[int(pid)] = tab
        if pane_active == "1":
            spaces.setdefault(s, []).append(tab)
    return current, dict(sorted(spaces.items(), key=lambda kv: kv[0] != current)), panes


# ---- what is shown

def urgent(sessions):
    return min((s["status"] for s in sessions), key=URGENCY.index, default="closed")


def build(projects, spaces, current, toggled, query="", attention=False, now=None):
    """(project rows, space rows). A row: key, kind, obj, parts [(colour, text, bold)], right (colour, text).
    toggled: the keys whose fold differs from its default."""
    now = now or time.time()
    words = query.lower().split()
    filtered = bool(words or attention)

    def hit(*texts):
        return all(w in " ".join(t or "" for t in texts).lower() for w in words)

    def is_open(key, default):
        return filtered or (key in toggled) != default

    def session_rows(p, s):
        mark, color = MARKS[s["status"]]
        key = s.get("host", "") + s["id"]
        if s["status"] == "closed":
            right = age(now - s["at"])
            if s.get("host"):
                right = f"{cut(short(s['host']), 11 - len(right))} {right}"
        elif s.get("host"):
            right = short(s["host"])
        else:
            right = s.get("where") or (f"tab {s['pane']['index']}" if s["pane"]["session"] == current else s["pane"]["session"])
        if s["agent"] == "Codex":
            right = "codex " + right
        yield {"key": key, "kind": "session", "obj": s, "project": p,
               "parts": [("text", "  ", 0), ("pulse" if s["status"] == "working" else color, mark + " ", 0),
                         ("dim" if s["status"] == "closed" else "text", s["title"], 0)], "right": ("dim", cut(right, 12))}
        for i, (status, what) in enumerate(s.get("subs", ())):
            yield {"key": f"{key}/{i}", "kind": "sub", "obj": s, "project": p, "what": what, "status": status,
                   "parts": [("muted", "    └ ", 0), ("dim", what, 0)],
                   "right": ("pulse", "●") if status == "working" else ("muted", "done")}

    def project_rows(p, sessions, quiet):
        name = os.path.basename(p) or p
        top = urgent(sessions)
        opened = is_open(p, top != "closed")
        mark, color = MARKS[top]
        yield {"key": p, "kind": "project", "obj": p, "project": p, "default": top != "closed",
               "parts": [("purple", " ▾ " if opened else " ▸ ", 0), ("dim" if quiet else "purple", name, not quiet)],
               "right": None if opened or not sessions else ("muted", age(now - sessions[0]["at"])) if top == "closed" else
                        ("pulse" if top == "working" else color, mark)}
        if not opened:
            return
        few = [s for s in sessions if s["status"] != "closed"]
        few += [s for s in sessions if s["status"] == "closed" and (quiet or now - s["at"] < RECENT)][:3]
        for s in sessions if filtered else few:
            yield from session_rows(p, s)
        if not filtered and len(few) < len(sessions):
            key, rest = p + "\0older", sessions[len(few):]
            opened = is_open(key, False)
            yield {"key": key, "kind": "fold", "obj": None, "project": p, "default": False,
                   "parts": [("muted", "  ▾ " if opened else "  ▸ ", 0), ("muted", f"{len(rest)} older", 0)], "right": None}
            if opened:
                for s in rest:
                    yield from session_rows(p, s)

    busy, recent, quiet = [], [], []
    for p, sessions in sorted(projects.items(), key=lambda kv: os.path.basename(kv[0]).lower()):
        if filtered:
            named = hit(os.path.basename(p)) and not attention
            sessions = [s for s in sessions if (not attention or s["status"] == "waiting") and hit(
                os.path.basename(p), s["title"], s["agent"], WORDS[s["status"]], s.get("where"), s.get("host"))]
            if not sessions and not named:
                continue
        live = any(s["status"] != "closed" for s in sessions)
        (busy if live else recent if any(now - s["at"] < RECENT for s in sessions) else quiet).append((p, sessions))
    top = [r for p, s in busy + recent for r in project_rows(p, s, False)]
    if quiet and not filtered:
        opened = is_open("quiet", False)
        top.append({"key": "quiet", "kind": "fold", "obj": None, "project": None, "default": False, "right": None,
                    "parts": [("muted", " ▾ " if opened else " ▸ ", 0), ("dim", f"{len(quiet)} quiet projects", 0)]})
    if filtered or is_open("quiet", False):
        top += [r for p, s in quiet for r in project_rows(p, s, True)]

    bottom = []
    for name, tabs in ({} if attention else spaces).items():
        shown = [t for t in tabs if hit(name, t["name"], os.path.basename(t["cwd"]))]
        if words and not shown:
            continue
        key = "space:" + name
        opened = is_open(key, name == current)
        bottom.append({"key": key, "kind": "space", "obj": tabs, "default": name == current, "name": name,
                       "parts": [("purple", " ▾ " if opened else " ▸ ", 0), ("purple", tabs[0]["group"], name == current)],
                       "right": ("dim", f"{len(tabs)} tab" + "s" * (len(tabs) > 1))})
        for t in shown if opened else ():
            c = "pink" if t["active"] else "dim"
            bottom.append({"key": f"tab:{name}:{t['index']}", "kind": "tab", "obj": t,
                           "parts": [(c, f"   {t['index']} {t['name']}", t["active"])],
                           "right": ("pink" if t["active"] else "muted", cut(os.path.basename(t["cwd"]) or "/", 14))})
    return top, bottom


def paint(parts, right, w, pulse, selected=False):
    """One row as ANSI text, exactly w columns."""
    def ink(color, text, bold=0):
        h = COLORS[f"pulse{pulse}" if color == "pulse" else color]
        return f"\x1b[{'1' if bold else '22'};38;2;{int(h[1:3], 16)};{int(h[3:5], 16)};{int(h[5:7], 16)}m{text}"
    room = w - 1 - (width(right[1]) + 1 if right else 0)
    out = ""
    for color, text, bold in parts:
        text = cut(text, room)
        room -= width(text)
        out += ink(color, text, bold)
    out += " " * (room + (1 if right else 0)) + (ink(*right) if right else "") + " "
    return ("\x1b[48;2;52;41;79m" if selected else "\x1b[49m") + out + "\x1b[0m"


def scroll(offset, index, size, total):
    """The first row to show, so that the selected one (index, or None) is in view."""
    if index is not None:
        offset = min(max(offset, index - size + 1), index)
    return max(0, min(offset, total - size))


class UI:
    def __init__(self):
        self.data = Data()
        self.client = outer("display", "-p", "-t", "%0", "#{pane_tty}")
        self.toggled, self.query, self.attention = set(), "", False
        self.key, self.focused, self.message = None, False, ""
        self.input = self.confirm = None  # input: [label, text, callback]; confirm: (question, callback)
        self.offsets, self.screen, self.hits = [0, 0], [], {}
        self.state, self.far = ({}, {}, None), {}
        hosts = [line.split("#")[0].strip() for line in read(HOSTS).splitlines()]
        self.remotes = [Remote(h) for h in dict.fromkeys(hosts) if re.fullmatch(r"[\w@.:%][\w@.:%-]*", h)]
        for r in self.remotes:
            r.start()
        self.top = self.bottom = []

    # -- state

    def load(self):
        self.state = self.data.load(self.client)
        self.far = merge(self.state[0], self.remotes)
        self.rebuild()

    def rebuild(self):
        rows, at = self.top + self.bottom, self.index()
        self.top, self.bottom = build(*self.state, self.toggled, self.query, self.attention)
        if not (self.query or self.attention):
            self.top += [{"key": "host:" + r.host, "kind": "host", "obj": r, "parts": [("muted", f"   {short(r.host)}", 0)],
                          "right": ("muted", r.state)} for r in self.remotes if r.state]
        keys = [r["key"] for r in self.top + self.bottom]
        if self.key not in keys:  # its row went away: the nearest one before it that is still there
            before = [r["key"] for r in rows[:at or 0]][::-1]
            here = [r["key"] for r in self.bottom if r["kind"] == "tab" and r["obj"]["active"]]  # where it starts
            self.key = next((k for k in before + here if k in keys), keys[0] if keys else None)

    def index(self):
        return next((i for i, r in enumerate(self.top + self.bottom) if r["key"] == self.key), None)

    def row(self):
        i = self.index()
        return None if i is None else (self.top + self.bottom)[i]

    def move(self, by):
        rows = self.top + self.bottom
        if rows:
            self.key = rows[max(0, min(len(rows) - 1, (self.index() or 0) + by))]["key"]

    def fold(self, want=None):
        """Open or close the selected row; want: True to open, False to close, None for the other way."""
        r = self.row()
        if not r:
            return
        if "default" not in r or (want is False and (r["key"] in self.toggled) == r["default"]):
            if want is False:  # already closed, or can't be: go to the row it is under
                rows, i = self.top + self.bottom, self.index()
                while i > 0 and "default" not in rows[i] and "default" not in rows[i - 1]:
                    i -= 1
                self.key = rows[max(0, i - 1)]["key"]
            return
        if want is None or ((r["key"] in self.toggled) != r["default"]) != want:
            self.toggled ^= {r["key"]}
            self.rebuild()

    # -- actions

    def leave(self):
        outer("select-pane", "-t", "%0")

    def do(self, *args):
        """Run a byobu command; its error is shown."""
        r = inner(*args)
        self.message = clean(r.stderr) if r.returncode else ""
        return not r.returncode

    def go(self, tab):
        s = "=" + tab["session"]
        if self.do("switch-client", "-c", self.client, "-t", s, ";", "select-window", "-t", f"{s}:{tab['index']}", ";",
                   "select-pane", "-t", tab["pane"]):
            self.leave()

    def tab(self, cwd, command=None):
        """A new tab in the session this terminal shows. Its shell stays when the command ends."""
        if not os.path.isdir(cwd):
            self.message = f"Its folder is gone: {cwd}"
            return
        shell = os.environ.get("SHELL") or "/bin/sh"
        run = [shell, "-lic", f"{command}; exec {shlex.quote(shell)} -l"] if command else []
        if self.do("new-window", "-t", f"={self.state[2]}:", "-c", cwd, *run):
            self.leave()

    def ssh(self, host, line):
        self.tab(str(HOME), shlex.join(["ssh", "-t", host, line]))

    def start(self, project, command):
        if project in self.far:
            host, cwd = self.far[project]
            self.ssh(host, there(cwd, command))
        else:
            self.tab(project, command)

    def enter(self):
        r = self.row()
        if not r:
            return
        s = r["obj"]
        if r["kind"] in ("session", "sub"):
            if s.get("pane"):
                self.go(s["pane"])
            elif s.get("there"):
                self.ssh(s["host"], attach(s["there"]))
            elif s["status"] != "closed":  # never a second copy of a session that is running
                if s.get("bridge") and (s.get("host") or s["where"] == "web"):
                    url = "https://claude.ai/code/" + s["bridge"]
                    self.message = "Opened in the browser" if browse(url) else url
                else:
                    self.message = {"web": "Open on the web: claude.ai/code", "other": "Open in another terminal"}.get(
                        s["where"], f"Open in {s['where']}") + (f" on {short(s['host'])}" if s.get("host") else "")
            else:
                command = ("codex resume " if s["agent"] == "Codex" else "claude --resume ") + s["id"]
                if s.get("host"):
                    self.ssh(s["host"], there(s["cwd"], command))
                else:
                    self.tab(s["cwd"], command)
        elif r["kind"] == "project":
            self.start(r["obj"], "claude")
        elif r["kind"] == "tab":
            self.go(s)
        elif r["kind"] == "space":
            self.go(next((t for t in s if t["active"]), s[0]))
        else:
            self.fold()

    def new(self, command):
        r = self.row()
        if r and r.get("project"):
            self.start(r["project"], command)
        elif r and r["kind"] in ("tab", "space"):
            t = r["obj"] if r["kind"] == "tab" else r["obj"][-1]
            if self.do("new-window", "-a", "-t", f"={t['session']}:{t['index']}", "-c", t["cwd"], ";", "switch-client", "-c",
                       self.client, "-t", "=" + t["session"]):
                self.leave()

    def rename(self):
        r = self.row()
        if r and r["kind"] == "tab":
            t = r["obj"]
            self.input = ["rename tab", t["name"], lambda n: self.do("rename-window", "-t", f"={t['session']}:{t['index']}", "--", n)]
        elif r and r["kind"] == "space":
            self.input = ["rename session", r["name"], lambda n: self.do("rename-session", "-t", "=" + r["name"], "--", n)]
        else:
            self.message = "Only tabs and byobu sessions can be renamed here"

    def close(self):
        r = self.row()
        pane = r["obj"].get("pane") if r and r["kind"] == "session" else None
        if pane:
            self.confirm = ("Close this session's pane?", lambda: self.do("kill-pane", "-t", pane["pane"]))
        elif r and r["kind"] == "tab":
            t = r["obj"]
            self.confirm = (f"Close tab {t['index']}?", lambda: self.do("kill-window", "-t", f"={t['session']}:{t['index']}"))
        else:
            self.message = "Only tabs, and sessions open in one, can be closed here"

    # -- keys

    def press(self, k):
        """One key or mouse event."""
        if k in ("\x1b[I", "\x1b[O"):
            self.focused = k == "\x1b[I"
            return
        mouse = re.fullmatch(r"\x1b\[<(\d+);(\d+);(\d+)([Mm])", k)
        if mouse:
            button, x, y, down = int(mouse[1]), int(mouse[2]), int(mouse[3]) - 1, mouse[4] == "M"
            if button in (64, 65):
                self.move(-3 if button == 64 else 3)
            elif button == 0 and down and y in self.hits:
                self.key, self.input, self.confirm = self.hits[y], None, None
                # a click folds a project; only Enter and n start something
                self.fold() if self.row()["kind"] in ("project", "fold") or ("default" in self.row() and x < 4) else self.enter()
            return
        self.message = ""
        if self.confirm:
            (_, yes), self.confirm = self.confirm, None
            if k in ("\x17", "y"):
                yes()
                self.load()
            return
        if self.input:
            return self.type(k)
        keys = {"\x1b[A": lambda: self.move(-1), "k": lambda: self.move(-1), "\x1b[B": lambda: self.move(1), "j": lambda: self.move(1),
                "\x1b[5~": lambda: self.move(-10), "\x1b[6~": lambda: self.move(10),
                "\x1b[H": lambda: self.move(-9999), "\x1b[1~": lambda: self.move(-9999), "g": lambda: self.move(-9999),
                "\x1b[F": lambda: self.move(9999), "\x1b[4~": lambda: self.move(9999), "G": lambda: self.move(9999),
                "\x1b[D": lambda: self.fold(False), "h": lambda: self.fold(False), "\x1b[C": lambda: self.fold(True),
                "l": lambda: self.fold(True), " ": self.fold, "\r": self.enter, "n": lambda: self.new("claude"),
                "c": lambda: self.new("codex"), "\x1b[19~": lambda: self.new(None), "\x1bOQ": self.rename, "r": self.rename,
                "\x17": self.close, "x": self.close, "/": self.search, "a": self.only_waiting, "\x1b": self.escape,
                # Alt-Up / Alt-Down: to the other list
                "\x1b[1;3A": lambda: self.jump(self.top), "\x1b[1;3B": lambda: self.jump(self.bottom)}
        if k in keys:
            keys[k]()

    def jump(self, rows):
        if rows and self.key not in [r["key"] for r in rows]:
            self.key = next((r["key"] for r in rows if r["kind"] == "tab" and r["obj"]["active"]), rows[0]["key"])

    def search(self):
        self.input = ["/", self.query, None]

    def only_waiting(self):
        self.attention = not self.attention
        self.rebuild()

    def escape(self):
        if self.query or self.attention:
            self.query, self.attention = "", False
            self.rebuild()
        else:
            self.leave()

    def type(self, k):
        label, text, done = self.input
        if k == "\r":
            self.input = None
            if done and text.strip():
                done(text.strip())
                self.load()
        elif k == "\x1b":
            self.input = None
            text = "" if not done else text
        elif k in ("\x7f", "\x08"):
            text = text[:-1]
        elif k == "\x15":
            text = ""
        elif k in ("\x1b[A", "\x1b[B") and not done:
            return self.move(-1 if k == "\x1b[A" else 1)
        elif k.isprintable():
            text += k
        if self.input:
            self.input[1] = text
        if not done:
            self.query = text
            self.rebuild()

    # -- drawing

    def details(self, w):
        """Four rows on the selected one: its whole title, then what it is doing."""
        r = self.row() or {"kind": None}
        s = r.get("obj")
        if r["kind"] == "session":
            state = " · ".join(x for x in (WORDS[s["status"]], s.get("waiting"), s["agent"], short(s.get("host") or "")) if x)
            asked = s.get("asked") if s.get("asked") != s["title"] else None
            lines = wrap(s["title"], w, 2) + [state, cut(f"asked: {asked}" if asked else "", w)]
        elif r["kind"] == "sub":
            lines = wrap(r["what"], w, 2) + ["subagent · " + ("working" if r["status"] == "working" else "done")]
        elif r["kind"] == "project":
            lines = wrap(r["obj"].replace(str(HOME), "~", 1), w, 2)
        elif r["kind"] == "host":
            lines = [cut(s.host, w)] + wrap(s.error, w, 3)
        elif r["kind"] == "tab":
            lines = [cut(s["name"], w)] + wrap(s["cwd"].replace(str(HOME), "~", 1), w, 2)
        else:
            lines = []
        return (lines + [""] * 4)[:4]

    def frame(self, w, h, pulse):
        """The screen as h rows; fills self.hits with the row each line shows."""
        def text(color, t, bold=0):
            return paint([(color, t, bold)], None, w, pulse)
        bar = f"\x1b[49m\x1b[38;2;52;41;79m{'▄' * w}\x1b[0m"  # as thick as sidebar.tmux's border, and its color
        if self.input:
            head = paint([("cyan", f" {self.input[0]} ", 1), ("text", self.input[1] + "▏", 0)], None, w, pulse)
        elif self.query or self.attention:
            head = paint([("cyan", " / ", 1), ("text", self.query or "needs you", 0)], ("muted", "Esc clears"), w, pulse)
        else:
            head = paint([("pink", " PROJECTS", 1)], ("muted", "/ search"), w, pulse)
        foot = [bar] + [text("text" if i < 2 else "dim", " " + t) for i, t in enumerate(self.details(w - 2))] if h >= 30 else []
        if self.confirm:
            foot += [text("yellow", " " + self.confirm[0], 1), paint([("cyan", " ^W", 1), ("dim", " or ", 0), ("cyan", "y", 1),
                     ("dim", " closes, else cancel", 0)], None, w, pulse)]
        elif self.message:
            foot += [text("yellow", " " + t) for t in wrap(self.message, w - 2, 2)]
        else:
            foot += [paint([(c, m + " ", 0) if i % 2 == 0 else ("dim", m, 0) for i, (c, m) in enumerate(
                         [("pulse", " ●"), (0, "work "), ("yellow", "◐"), (0, "needs you "), ("cyan", "◌"), (0, "idle")])], None, w, pulse),
                     paint([("cyan", " ⏎", 1), ("dim", " open ", 0), ("cyan", "n", 1), ("dim", " new ", 0), ("cyan", "^W", 1),
                            ("dim", " close ", 0), ("cyan", "M-s", 1), ("dim", " hide", 0)], None, w, pulse)]
        room = h - 1 - 2 - len(foot)  # less the heading, the separator and the SPACES heading
        low = min(len(self.bottom), max(3, room * 2 // 5, room - len(self.top)))
        self.hits, out = {}, [head]
        for n, (rows, size) in enumerate(((self.top, max(0, room - low)), (self.bottom, low))):
            if n:
                out += [bar, text("pink", " SPACES", 1)]
            at = next((i for i, r in enumerate(rows) if r["key"] == self.key), None)
            self.offsets[n] = o = scroll(self.offsets[n], at, size, len(rows))
            for i in range(size):
                if o + i < len(rows):
                    r = rows[o + i]
                    self.hits[len(out)] = r["key"]
                    out.append(paint(r["parts"], r["right"], w, pulse, self.focused and r["key"] == self.key))
                else:
                    out.append(text("dim", ""))
        return (out + foot)[:h]

    def draw(self, pulse):
        size = os.get_terminal_size()
        frame = self.frame(size.columns, size.lines, pulse)
        old = self.screen if len(self.screen) == len(frame) else [None] * len(frame)
        out = "".join(f"\x1b[{y + 1};1H{new}" for y, (new, was) in enumerate(zip(frame, old)) if new != was)
        if out:
            sys.stdout.write(out)
            sys.stdout.flush()
        self.screen = frame

    def run(self):
        wake, poke = os.pipe()
        os.set_blocking(poke, False)
        signal.set_wakeup_fd(poke)
        signal.signal(signal.SIGWINCH, lambda *_: None)
        tty.setraw(0)
        sys.stdout.write("\x1b[?25l\x1b[?1000h\x1b[?1006h\x1b[?1004h\x1b[2J")
        self.focused = outer("display", "-p", "-t", os.environ["TMUX_PANE"], "#{pane_active}") == "1"
        due, pulse, hidden = 0, 0, False
        while True:
            now = time.monotonic()
            if now >= due:
                hidden = outer("display", "-p", "-t", os.environ["TMUX_PANE"], "#{window_panes}") == "1"
                if not hidden:
                    self.load()
                due = time.monotonic() + 2
            working = not hidden and any(p[0] == "pulse" for r in self.top + self.bottom for p in [*r["parts"], r["right"] or ("",)])
            if not hidden:
                pulse = int(now / 0.3) % 4 if working else 0
                self.draw(pulse)
            ready, _, _ = select.select([0, wake], [], [], 0.3 if working else max(0.05, due - time.monotonic()))
            if wake in ready:  # resized, or shown again
                os.read(wake, 64)
                self.screen, due = [], 0
            if 0 in ready:
                data = os.read(0, 4096)
                if not data:
                    return
                for k in keys_in(data.decode(errors="ignore")):
                    self.press(k)
                if b"\x1b[I" in data or b"\r" in data:
                    due = 0


def keys_in(text):
    return re.findall(r"\x1b\[<\d+;\d+;\d+[Mm]|\x1b\[[0-9;]*[A-Za-z~]|\x1bO.|\x1b[^\x1b]|.", text, re.S)


# ---- commands

def launch():
    """byobu with the sidebar, until byobu ends or detaches."""
    conf = Path(__file__).resolve().with_name("sidebar.tmux")
    socket = f"byobu-sidebar-{os.getpid()}"
    # tmux leaves its socket file behind; drop those of terminals that are gone
    for old in Path(os.environ.get("TMUX_TMPDIR") or "/tmp", f"tmux-{os.getuid()}").glob("byobu-sidebar-*"):
        if not Path("/proc", old.name.rpartition("-")[2]).exists():
            old.unlink(missing_ok=True)
    size = shutil.get_terminal_size()
    env = {k: v for k, v in os.environ.items() if k not in ("TMUX", "TMUX_PANE")}
    # BYOBU_SIDEBAR tells `left` which outer tmux a byobu client is in
    byobu_client = 'BYOBU_SIDEBAR=${TMUX%%,*}; export BYOBU_SIDEBAR; (unset TMUX TMUX_PANE; exec byobu); tmux kill-session'
    # opened from the start where there is room for it
    show = [";", "split-window", "-dhbf", "-l", "34", "-t", "%0", "$HOME/.config/byobu/bin/sidebar.py ui"] if size.columns >= 110 else []
    return subprocess.run(["tmux", "-u", "-L", socket, "-f", str(conf), "new-session", "-x", str(size.columns), "-y",
                           str(size.lines), "sh", "-c", byobu_client, *show], env=env).returncode


def left(client):
    socket = re.search(r"(?:^|\0)BYOBU_SIDEBAR=([^\0]+)", read(f"/proc/{int(client)}/environ"))
    if socket:
        subprocess.run(["tmux", "-S", socket[1], "if", "-F", "#{!=:#{window_panes},1}", "select-pane -t :.0"],
                       capture_output=True, check=False)


def check():
    assert cut("abcdef", 4) == "abc…" and cut("日本語", 5) == "日本…" and width("é日") == 3
    assert wrap("one two three four", 9, 2) == ["one two", "three fo…"] and wrap("", 5, 2) == ["", ""]
    assert wrap("one two", -1, 2) == ["o", "…"]
    assert clean("a\x1b[31mb\n c") == "a [31mb c"
    assert [age(s) for s in (5, 90, 7200, 200000)] == ["now", "1m", "2h", "2d"]
    assert describe(['{"cut', '{"type":"user","cwd":"/a","entrypoint":"cli"}', '{"type":"user","cwd":"/b"}',
                     '{"type":"custom-title","customTitle":"Mine"}', '{"type":"ai-title","aiTitle":"Auto"}']) == {
        "cwd": "/a", "entrypoint": "cli", "customTitle": "Mine", "aiTitle": "Auto", "title": "Mine"}
    assert describe(['{"type":"user","isMeta":true,"message":{"content":"x"}}', '{"type":"user","message":{"content":"<cmd>"}}',
                     '{"type":"user","message":{"content":[{"type":"text","text":"add  homes"}]}}',
                     '{"type":"last-prompt","lastPrompt":"yes"}'])["title"] == "add homes"
    assert codex_working(['{"type":"task_complete"}', '{"type":"task_started"}'])
    assert not codex_working(['{"type":"task_started"}', '{"type":"turn_aborted"}']) and not codex_working([])
    assert alive(os.getpid(), read("/proc/self/stat").rsplit(")", 1)[1].split()[19]) and not alive(os.getpid(), 1)
    assert pane_of(os.getpid(), {os.getpid(): "tab"}) == "tab" and pane_of(os.getpid(), {}) is None
    assert keys_in("a\x1b[A\x1b[<0;3;4M\x1b") == ["a", "\x1b[A", "\x1b[<0;3;4M", "\x1b"]
    assert [scroll(0, 7, 5, 20), scroll(7, 2, 5, 20), scroll(9, None, 5, 6), scroll(0, 0, 5, 2)] == [3, 2, 1, 0]
    now = 100 * DAY
    s = {"agent": "Claude", "cwd": "/p/app"}
    tab = {"session": "main", "group": "main", "index": "1", "name": "zsh", "cwd": "/p/app", "pane": "%1", "active": True}
    projects = {"/p/app": [{**s, "id": "l", "title": "Live", "status": "working", "at": now, "pane": tab, "subs": [("working", "dig")]}]
                + [{**s, "id": f"c{i}", "title": f"Closed {i}", "status": "closed", "at": now - i * DAY} for i in range(5)],
                "/p/old": []}
    def keys(*a, **k):
        return [[r["key"] for r in rows] for rows in build(projects, {"main": [tab]}, "main", *a, now=now, **k)]
    assert keys(set()) == [["/p/app", "l", "l/0", "c0", "c1", "c2", "/p/app\0older", "quiet"], ["space:main", "tab:main:1"]]
    assert keys({"/p/app", "quiet"})[0] == ["/p/app", "quiet", "/p/old"]
    assert keys(set(), query="closed 4") == [["/p/app", "c4"], []] and keys(set(), attention=True) == [[], []]
    for rows in build(projects, {"main": [tab]}, "main", set(), now=now):
        for r in rows:
            assert width(re.sub(r"\x1b\[[0-9;]*m", "", paint(r["parts"], r["right"], 20, 0))) == 20, r["key"]
    sid = "11111111-1111-4111-8111-111111111111"
    row = {"id": sid, "agent": "Claude", "status": "idle", "cwd": "/home/x/app", "at": 5, "title": "a\x1b[2Jb", "bridge": "s_1", "pane": tab}
    line = json.dumps({"home": "/home/x", "projects": {"/home/x/app": [row, {**row, "id": "$(reboot)"}], "/home/xy": [row]}})
    got = adopt("far.lan", line)
    assert list(got) == ["~/app", "/home/xy"] and len(got["~/app"][1]) == 1
    s = got["~/app"][1][0]
    assert (s["title"], s["there"], "pane" in s) == ("a [2Jb", {"group": "main", "index": "1", "pane": "%1"}, False)
    assert adopt("h", line.replace('"s_1"', '"../x"'))["~/app"][1][0]["bridge"] is None
    remote = Remote("far.lan")
    remote.projects = got
    here = {str(HOME / "app"): []}
    assert merge(here, [remote]) == {"far.lan:/home/xy": ("far.lan", "/home/xy")} and here[str(HOME / "app")] == [s]
    assert [r["right"] for r in build(here, {}, None, set(), now=now)[0] if r["kind"] == "session"] == [("dim", "far")] * 2
    assert short("10.0.0.5") == "10.0.0.5" and short("me@far") == "far" and shlex.split(there("/a b", "x 'y'"))[-1] == "x 'y'"
    print("ok")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else "launch"
    if command == "ui":
        saved = termios.tcgetattr(0)
        try:
            UI().run()
        finally:
            termios.tcsetattr(0, termios.TCSADRAIN, saved)
    elif command == "left":
        left(sys.argv[2])
    elif command == "dump":
        dump()
    elif command == "--check":
        check()
    elif command == "launch":
        sys.exit(launch())
    else:
        sys.exit(__doc__)
