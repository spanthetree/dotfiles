"""Shared session discovery and commands. Emit Herdr JSON once or stream Byobu snapshots with dump."""
import io
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
import sys
from pathlib import Path

HOME = Path.home()
DAY = 86400
RECENT = 7 * DAY
TMP = tempfile.gettempdir() + "/"
CHUNK = 256 * 1024
UNIT = re.compile(r"claude-rc@(.+)\.service")


def folder_of(unit):
    """The project folder in a unit name (systemd's path escaping)."""
    m = UNIT.search(unit)
    if not m:
        return None
    path = m[1].replace("-", "/")
    return "/" + re.sub(r"\\x([0-9a-f]{2})", lambda h: chr(int(h[1], 16)), path)


def project_for(cwd, folders):
    """The closest project folder that holds cwd."""
    inside = [f for f in folders if cwd == f or cwd.startswith(f.rstrip("/") + "/")]
    return max(inside, key=len, default=None)


def read(path):
    try:
        return Path(path).read_text(errors="replace")
    except OSError:
        return ""


def alive(pid, start):
    """True if pid is still the process that wrote the session file, not a reused number."""
    stat = read(f"/proc/{pid}/stat")
    return bool(stat) and stat.rsplit(")", 1)[1].split()[19] == str(start)


def clean(text):
    """One line, without control characters: titles come from transcripts and go straight to the terminal."""
    return "".join(c if c.isprintable() else " " for c in " ".join(str(text or "")[:500].split()))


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
        if (("cwd" not in d and '"cwd"' in line) or ("first" not in d and '"user"' in line)
                or re.search(r'"(customTitle|aiTitle|lastPrompt)"', line)):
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


def ends(path, chunk=64 * 1024):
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


UUID = re.compile(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")


def terminal_of(pid):
    match = re.search(r"(?:^|\0)HC_TERMINAL_ID=([^\0]+)", read(f"/proc/{pid}/environ"))
    return match[1] if match else None


def codex_status(stream):
    # A single tool result can push the last turn boundary out of the final chunk.
    end = stream.seek(0, 2)
    overlap = b""
    while end:
        start = max(0, end - CHUNK)
        stream.seek(start)
        data = stream.read(end - start) + overlap
        events = re.findall(rb'"type"\s*:\s*"(task_started|task_complete|turn_aborted)"', data)
        if events:
            return "working" if events[-1] == b"task_started" else "idle"
        end, overlap = start, data[:64]
    return "idle"


def codex_files():
    home = Path.home() / ".codex"
    if not (home / "sessions").is_dir():
        return {}, {}, {}
    try:
        daemon = str(json.loads(read(home / "app-server-daemon/daemon.pid"))["pid"])
    except (ValueError, KeyError, TypeError):
        daemon = None
    names = {}
    for line in read(home / "session_index.jsonl").splitlines():
        try:
            row = json.loads(line)
            names[row["id"]] = row["thread_name"]
        except (ValueError, KeyError, TypeError):
            continue
    # A shared server owns the rollout even when a Herdr tab is viewing it.
    terminals, files = {}, {}
    for proc in Path("/proc").glob("[0-9]*"):
        if read(proc / "comm").strip() != "codex":
            continue
        terminal = terminal_of(proc.name) if proc.name != daemon else None
        args = read(proc / "cmdline").split("\0")
        if terminal and "resume" in args:
            for arg in args[args.index("resume") + 1:]:
                if UUID.fullmatch(arg):
                    terminals[arg] = terminal
                    break
        try:
            for fd in (proc / "fd").iterdir():
                try:
                    path = Path(os.readlink(fd))
                except OSError:
                    continue
                if path.is_relative_to(home / "sessions") and path.match("rollout-*.jsonl"):
                    files[path] = (int(proc.name), terminal, proc.name == daemon)
        except OSError:
            continue  # process exited or belongs to another user
    return names, terminals, files


def live_claude():
    for path in (Path.home() / ".claude/sessions").glob("*.json"):
        try:
            row = json.loads(read(path))
            pid = int(row["pid"])
            if UUID.fullmatch(row["sessionId"]) and alive(pid, row.get("procStart")):
                yield row, pid
        except (ValueError, KeyError, TypeError, IndexError):
            continue  # the process or its session file changed during the scan


HAPPY_ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_-]{5,127}")


def launch_commands(desktop=False):
    exe = happier_exe() if desktop else "happier"
    return {"claude": [exe, "claude"], "codex": [exe, "codex"],
            "nativeClaude": ["claude", "--remote-control"] if desktop else ["claude"], "nativeCodex": ["codex"]}


def resume_command(row, desktop=False):
    """Rebuild commands from validated fields. Never execute argv supplied over SSH."""
    sid = row["id"]
    if row.get("happier"):
        if not HAPPY_ID.fullmatch(sid):
            raise ValueError("invalid Happier session id")
        # Otherwise attach tries to select a window on Byobu's tmux socket.
        action = "resume" if row["status"] == "closed" else "attach"
        return ["env", "-u", "TMUX", "-u", "TMUX_PANE", happier_exe() if desktop else "happier", action, sid]
    if not UUID.fullmatch(sid):
        raise ValueError("invalid native session id")
    if row["agent"] == "Codex":
        if desktop and row.get("shared"):
            return ["codex", "resume", "--remote", "unix://", sid]
        if row["status"] == "closed":
            return ["codex", "resume", sid]
    if row["agent"] == "Claude" and row["status"] == "closed":
        return ["claude", "--resume", sid]
    return None


def claude_url(bridge):
    return f"https://claude.ai/code/{bridge}" if re.fullmatch(r"session_\w+", bridge or "") else None


def live_sessions(rows):
    """Both sidebars hide history unless explicitly searched in Byobu."""
    return [s for s in rows if s["status"] != "closed"]


def happier_row(row, machine):
    if not isinstance(row, dict) or row.get("machineId") != machine or row.get("archivedAt") is not None:
        return None
    sid, cwd, active = row.get("id"), row.get("path"), row.get("active")
    if not (isinstance(sid, str) and HAPPY_ID.fullmatch(sid) and isinstance(cwd, str)
            and cwd.startswith("/") and cwd.isprintable() and isinstance(active, bool)):
        return None
    if not active and row.get("vendorResumeEligible") is not True:
        return None
    backend = clean(row.get("agentId"))
    agent = {"claude": "Claude", "codex": "Codex", "opencode": "OpenCode"}.get(backend, backend or "Agent")
    at = row.get("updatedAt") or row.get("createdAt")
    if not isinstance(at, int) or not 0 <= at < 10**14:
        return None
    status = "closed" if not active else "waiting" if row.get("pendingBlockedCount") else "idle"
    return {"id": sid, "happier": True, "agent": agent, "cwd": cwd, "at": at / 1000,
            "title": clean(row.get("title")) or sid[:8], "status": status,
            "where": "Happier"}


def runner_pid(home, sid):
    # Runner locks can outlive the process. Check Linux start ticks before trusting a PID.
    try:
        lock = json.loads(read(home / "tmp/session-runner-locks" / (sid + ".json")))
        pid = int(lock["pid"])
        kind, _, start = str(lock["processInstanceFingerprint"]).partition(":")
        if pid > 1 and lock["sessionId"] == sid and kind == "linux-proc" and alive(pid, start):
            return pid
    except (ValueError, TypeError, KeyError, IndexError):
        pass
    return None


def ancestor(pid, owners):
    while pid and pid > 1:
        if pid in owners:
            return owners[pid]
        stat = read(f"/proc/{pid}/stat")
        pid = int(stat.rsplit(")", 1)[1].split()[1]) if stat else 0
    return None


def publish_title(sid, title):
    try:
        subprocess.run([happier_exe(), "session", "set-title", sid, title], stdin=subprocess.DEVNULL,
                       capture_output=True, timeout=8, check=True)
    except (OSError, subprocess.SubprocessError):
        pass  # The next relay refresh retries any mismatch.


def merge_happier(native, relay):
    """Match a live runner or a stopped Codex thread bearing the full relay ID."""
    remaining = {s["id"]: s for s in relay}
    owners = {s["runner"]: s for s in relay if s.get("runner")}
    for s in native:
        named = s.pop("named", False)
        pid = s.pop("pid", None)
        owner = ancestor(pid, owners) if owners else None
        if s["agent"] == "Codex" and s["status"] == "closed" and s["title"].startswith("Happier session "):
            # On exit the runner is gone. Only accept an exact ID on this host in the same folder.
            owner = remaining.get(s["title"].removeprefix("Happier session "))
            if owner and (owner["status"] != "closed" or owner["cwd"] != s["cwd"]):
                continue
        if not owner or owner["agent"] != s["agent"] or owner["id"] not in remaining:
            continue
        remaining.pop(owner["id"])
        title = s["title"]
        status = s["status"]
        s.update(owner)
        if title and title not in ("Codex session", "New session", "Untitled", "Happier session " + owner["id"]):
            s["title"] = title
            if named and pid and title != owner["title"] and not title.startswith("--"):
                # Byobu reuses each relay snapshot over many redraws. Send once per change.
                owner["title"] = title
                threading.Thread(target=publish_title, args=(owner["id"], title)).start()
        if status in ("working", "waiting") and owner["status"] != "waiting":
            s["status"] = status
        s.pop("url", None)
    return remaining.values()


def happier_exe():
    return shutil.which("happier") or str(Path.home() / ".local/bin/happier")


def happier_sessions():
    """Only this machine on its selected relay. Each SSH host runs its own scan."""
    home = Path(os.environ.get("HAPPIER_HOME_DIR") or Path.home() / ".happier")
    result = {}
    try:
        settings = json.loads(read(home / "settings.json"))
        machine = settings["machineIdByServerId"][settings["activeServerId"]]
        exe = happier_exe()
        if not isinstance(machine, str) or not machine:
            return []
        args = [exe, "session", "list", "--json", "--limit", "100"]
        deadline = time.monotonic() + 6
        cursor = None
        while time.monotonic() < deadline:
            out = subprocess.run(args + (["--cursor", cursor] if cursor else []), stdin=subprocess.DEVNULL,
                                 capture_output=True, timeout=max(0.1, deadline - time.monotonic()), check=True)
            data = json.loads(out.stdout)["data"]
            for item in data["sessions"]:
                row = happier_row(item, machine)
                if row:
                    if item["active"]:
                        row["runner"] = runner_pid(home, row["id"])
                    result[row["id"]] = row
            nxt = data.get("nextCursor")
            if not data.get("hasNext") or not isinstance(nxt, str) or not nxt or nxt == cursor:
                break
            cursor = nxt
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError):
        pass  # offline, not paired or missing: native sessions still work
    return list(result.values())


def ghq_projects():
    home = Path.home()
    exe = shutil.which("ghq") or str(home / ".local/bin/ghq")
    env = {"GHQ_ROOT": str(home / "Software"), **os.environ}
    try:
        out = subprocess.run([exe, "list", "-p"], capture_output=True, text=True, env=env, timeout=10, check=True)
    except (OSError, subprocess.SubprocessError):
        return []
    return [os.path.realpath(path) for path in out.stdout.splitlines() if os.path.isabs(path)]


def service_folders():
    try:
        units = subprocess.run(
            ["systemctl", "--user", "list-units", "--output=json", "--state=active,activating", "claude-rc@*.service"],
            capture_output=True, text=True, check=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        units = "[]"
    for unit in json.loads(units):
        if folder := folder_of(unit["unit"]):
            yield os.path.realpath(folder)


class Scanner:
    """One scan for Herdr, or incremental scans with history and pane matching for Byobu."""

    def __init__(self):
        self.cache = {}
        self.happier, self.refresh_at = [], 0
        self.refreshing = threading.Lock()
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
        history = panes is not None
        files = {f.stem: str(f) for f in (HOME / ".claude/projects").glob("*/*.jsonl") if UUID.fullmatch(f.stem)}
        live = set()
        for s, pid in live_claude():
            sid = s["sessionId"]
            live.add(sid)
            served = folder_of(read(f"/proc/{pid}/cgroup"))
            remote = bool(served) or s.get("entrypoint") == "remote-control"
            bridge = s.get("bridgeSessionId") or ""
            sdk = s.get("entrypoint") == "sdk-cli"
            if sdk and not (remote or bridge or ancestor(pid, {r["runner"]: r for r in self.happier
                                                              if r.get("runner") and r["agent"] == "Claude"})):
                continue
            file = files.get(sid)
            try:
                stat = os.stat(file) if file else None
            except OSError:
                file = stat = None
            chunk = 64 * 1024 if history else CHUNK
            d = self.cached(file, stat.st_mtime, lambda: describe(ends(file, chunk))) if stat else {}
            if history and remote and not d.get("title"):
                continue
            cwd = s.get("cwd") or d.get("cwd") or served
            if not isinstance(cwd, str) or not cwd.startswith("/"):
                continue
            chosen = clean(s.get("name")) if s.get("nameSource") != "derived" else None
            title = chosen or d.get("title") or clean(s.get("name")) or "New session"
            started = s.get("startedAt", 0) / 1000
            row = {"id": sid, "pid": pid, "agent": "Claude", "cwd": cwd, "title": title,
                   "status": {"busy": "working", "waiting": "waiting"}.get(s.get("status"), "idle"),
                   "named": bool(chosen or d.get("customTitle") or d.get("aiTitle")),
                   "waiting": clean(s.get("waitingFor")), "at": started, "bridge": bridge}
            if history:
                pane = None if remote or sdk else ancestor(pid, panes)
                row.update(pane=pane, where=self.where(s, pid, pane, remote), asked=d.get("lastPrompt"),
                           subs=self.subagents(file, started) if file else [])
            else:
                row.update(served=served, remote=bool(served), terminal=None if served else terminal_of(pid),
                           blank=bool(served) and not (d.get("first") or stat and stat.st_size > CHUNK),
                           url=claude_url(bridge))
            yield row
        if not history:
            return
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
        names, terminals, opened = codex_files()
        paths = opened if panes is None else (HOME / ".codex/sessions").glob("**/*.jsonl")
        for path in paths:
            try:
                at = path.stat().st_mtime
                with path.open("rb") as stream:
                    meta = self.cached(path, 0, lambda: json.loads(stream.readline(CHUNK if panes is None else -1))["payload"])
                    sid, cwd = meta["id"], meta["cwd"]
                    if (not UUID.fullmatch(sid) or not cwd.startswith("/") or isinstance(meta.get("source"), dict)
                            or meta.get("originator") == "codex_exec"):
                        continue
                    if panes is None and meta.get("source") not in ("cli", "vscode", "appServer"):
                        continue
                    status = codex_status(stream) if path in opened else "closed"
            except (OSError, ValueError, KeyError, TypeError, AttributeError):
                continue
            row = {"id": sid, "agent": "Codex", "cwd": cwd, "title": clean(names.get(sid)) or (sid[:8] if panes is None else "Codex session"),
                   "status": status, "at": at}
            if path in opened:
                pid, terminal, shared = opened[path]
                row["pid"] = pid
                row["named"] = bool(names.get(sid))
                if panes is None:
                    row.update(terminal=terminals.get(sid) or terminal, shared=shared)
                else:
                    row["pane"] = ancestor(pid, panes)
                    row["where"] = None if row["pane"] else "ChatGPT" if "remote" in meta.get("originator", "") else "other"
            yield row

    def ghq(self):
        if time.monotonic() - self.repos_at > 60:
            self.repos_at = time.monotonic()
            self.repos = ghq_projects()
        return self.repos

    def refresh_happier(self):
        try:
            self.happier = happier_sessions()
        finally:
            self.refreshing.release()

    def projects(self, panes=None):
        """Herdr requests live native sessions. Byobu supplies its panes and includes native history."""
        desktop = panes is None
        projects = {p: [] for p in self.ghq()}
        if desktop:
            projects.update((p, []) for p in service_folders())
            self.happier = live_sessions(happier_sessions())
        elif time.monotonic() >= self.refresh_at and self.refreshing.acquire(False):
            # The relay must not block keyboard input or local discovery.
            self.refresh_at = time.monotonic() + 10
            threading.Thread(target=self.refresh_happier, daemon=True).start()
        folders = list(projects)
        native = [*self.claude(panes), *self.codex(panes)]
        extra = merge_happier(native, self.happier)
        for row in (*native, *extra):
            cwd = row["cwd"]
            served = row.pop("served", None)
            folder = os.path.realpath(served) if served else project_for(cwd, folders)
            if desktop and not folder and row["agent"] == "Claude" and not (row.get("bridge") or row.get("happier")):
                continue
            root = folder or self.root(cwd)
            if not row.get("happier") and row["status"] == "closed" and root not in projects and root.startswith(TMP):
                continue
            projects.setdefault(root, []).append(row)
        for rows in projects.values():
            rows.sort(key=lambda s: (s["status"] == "closed", -s["at"]))
        return projects


def inner(*args):
    """Use Byobu's default tmux server even when running inside the sidebar server."""
    env = {k: v for k, v in os.environ.items() if k not in ("TMUX", "TMUX_PANE")}
    return subprocess.run(["tmux", "-u", *args], capture_output=True, text=True, env=env)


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


def snapshot(projects, repos):
    """Include idle repositories, but omit folders with only stale native history."""
    roots = set(repos)
    recent = {p: [s for s in ss if s.get("happier") or s["status"] != "closed" or time.time() - s["at"] < RECENT]
              for p, ss in projects.items()}
    return json.dumps({"home": str(HOME), "projects": {p: ss for p, ss in recent.items() if ss or p in roots}})


def dump():
    """What another machine's sidebar lists of this one: a JSON line when it changed, else an empty one, which ends this
    once nobody reads it."""
    data, last = Scanner(), None
    while True:
        line = snapshot(data.projects(byobu(None)[2]), data.repos)
        print(line if line != last else "", flush=True)
        last = line
        time.sleep(4)


def main():
    launches = launch_commands(desktop=True)
    result = []
    for folder, rows in Scanner().projects().items():
        for row in rows:
            row["argv"] = resume_command(row, desktop=True)
            row["title"] = row["title"][:120]
        result.append({"folder": folder, "launch": launches, "name": Path(folder).name,
                       "sessions": sorted(rows, key=lambda x: x["title"].lower())})
    print(json.dumps(result))


def check():
    assert folder_of(r"0::/a/claude-rc@mnt-c-Elder\x20Scrolls-my\x2dapp.service") == "/mnt/c/Elder Scrolls/my-app"
    assert folder_of("hc-hold-1.service") is None
    assert claude_url("session_abc") == "https://claude.ai/code/session_abc"
    assert not claude_url("../other")
    folders = ["/h/Software", "/h/Software/git/app"]
    assert project_for("/h/Software/git/app/.claude/worktrees/x", folders) == "/h/Software/git/app"
    assert project_for("/h/Software/git/app2", folders) == "/h/Software"
    assert project_for("/tmp", folders) is None
    said = '{"type":"user","message":{"content":[{"type":"text","text":"add  homes"}]}}'
    assert describe(['{"cut', '{"type":"user","isMeta":true,"message":{"content":"x"}}', said])["first"] == "add homes"
    spaced = json.dumps({"type": "user", "message": {"content": "Start now"}})
    assert describe(['{"type":"assistant","cwd":"/repo"}', spaced])["first"] == "Start now"
    assert describe(['{"type":"custom-title","customTitle":"Mine"}', '{"type":"ai-title","aiTitle":"Auto"}'])["title"] == "Mine"
    assert describe(['{"type":"user","message":{"content":"<command-name>/clear"}}'])["title"] is None
    assert alive(os.getpid(), read("/proc/self/stat").rsplit(")", 1)[1].split()[19])
    assert not alive(os.getpid(), 1)
    assert describe(['{"cut', '{"type":"user","cwd":"/a","entrypoint":"cli"}', '{"type":"user","cwd":"/b"}',
                     '{"type":"custom-title","customTitle":"Mine"}', '{"type":"ai-title","aiTitle":"Auto"}']) == {
        "cwd": "/a", "entrypoint": "cli", "customTitle": "Mine", "aiTitle": "Auto", "title": "Mine"}
    assert describe(['{"type":"user","isMeta":true,"message":{"content":"x"}}', '{"type":"user","message":{"content":"<cmd>"}}',
                     '{"type":"user","message":{"content":[{"type":"text","text":"add  homes"}]}}',
                     '{"type":"last-prompt","lastPrompt":"yes"}'])["title"] == "add homes"
    assert alive(os.getpid(), read("/proc/self/stat").rsplit(")", 1)[1].split()[19]) and not alive(os.getpid(), 1)
    assert ancestor(os.getpid(), {os.getpid(): "tab"}) == "tab" and ancestor(os.getpid(), {}) is None
    started = b'{"type":"task_started"}'
    assert codex_status(io.BytesIO(started + b"x" * (CHUNK + 1))) == "working"
    assert codex_status(io.BytesIO(started + b'{"type":"task_complete"}')) == "idle"
    assert codex_status(io.BytesIO(started + b'{"type":"turn_aborted"}')) == "idle"
    print("ok")


if __name__ == "__main__":
    if "--check" in sys.argv:
        check()
    elif "dump" in sys.argv:
        dump()
    else:
        main()
