"""Shared agent discovery for Byobu and Herdr. Standalone JSON scanner on Herdr hosts."""
import io
import json
import os
import re
import shutil
import subprocess
import time
import sys
from pathlib import Path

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


def folder_for(cwd, folders, remote):
    """Where a session is listed: the closest project, else its own folder if it has Remote Control on."""
    return project_for(cwd, folders) or (cwd.split("/.claude/worktrees/")[0] or None if remote else None)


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


def transcript(session_id):
    """(title, first prompt, has a conversation), from the transcript's start and end."""
    if not re.fullmatch(r"[0-9a-f-]{36}", session_id):
        return None, None, False
    path = next((Path.home() / ".claude/projects").glob(f"*/{session_id}.jsonl"), None)
    if not path:
        return None, None, False
    with open(path, "rb") as f:
        size = f.seek(0, 2)
        f.seek(0)
        data = f.read(CHUNK)
        if size > CHUNK:
            f.seek(max(CHUNK, size - CHUNK))
            data += b"\n" + f.read()
    info = describe(data.decode(errors="replace").splitlines())
    title, first = info.get("customTitle") or info.get("aiTitle"), info.get("first")
    return title, first, bool(first) or size > CHUNK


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
            return "busy" if events[-1] == b"task_started" else "idle"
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


def codex_sessions(projects, folders):
    names, terminals, files = codex_files()
    for path, (pid, terminal, shared) in files.items():
        try:
            with path.open("rb") as stream:
                meta = json.loads(stream.readline(CHUNK))["payload"]
                sid, cwd = meta["id"], meta["cwd"]
                if (not UUID.fullmatch(sid) or not cwd.startswith("/") or
                        meta.get("source") not in ("cli", "vscode", "appServer")):
                    continue
                status = codex_status(stream)
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            continue
        projects.setdefault(project_for(cwd, folders) or cwd, []).append({
            "id": sid, "pid": pid, "agent": "Codex", "title": clean(names.get(sid) or sid[:8])[:120],
            "status": status, "terminal": terminals.get(sid) or terminal,
            "codex": True, "shared": shared, "cwd": cwd,
        })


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


def happier_command(sid, active, exe="happier"):
    if not HAPPY_ID.fullmatch(sid):
        raise ValueError("invalid Happier session id")
    # Inside byobu, attach would otherwise try selecting a window on byobu's tmux socket.
    return ["env", "-u", "TMUX", "-u", "TMUX_PANE", exe, "attach" if active else "resume", sid]


def happier_row(row, machine, exe):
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
            "where": "Happier", "argv": happier_command(sid, active, exe)}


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


def merge_happier(native, relay):
    """Match a live runner or a stopped Codex thread bearing the full relay ID."""
    remaining = {s["id"]: s for s in relay}
    owners = {s["runner"]: s for s in relay if s.get("runner")}
    for s in native:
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
        if status in ("busy", "working", "waiting") and owner["status"] != "waiting":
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
                row = happier_row(item, machine, exe)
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


def main():
    try:
        units = subprocess.run(
            ["systemctl", "--user", "list-units", "--output=json", "--state=active,activating", "claude-rc@*.service"],
            capture_output=True, text=True, check=True).stdout
    except (FileNotFoundError, subprocess.CalledProcessError):
        units = "[]"
    projects = {path: [] for path in ghq_projects()}
    for unit in json.loads(units):
        if folder := folder_of(unit["unit"]):
            projects.setdefault(os.path.realpath(folder), [])
    folders = list(projects)
    for s, pid in live_claude():
        served = folder_of(read(f"/proc/{pid}/cgroup"))
        bridge = s.get("bridgeSessionId") or ""
        folder = os.path.realpath(served) if served else folder_for(s.get("cwd", ""), folders, bool(bridge))
        if not folder:
            continue
        title, first, talked = transcript(s.get("sessionId", ""))
        chosen = s.get("name") if s.get("nameSource") != "derived" else None
        projects.setdefault(folder, []).append({
            "id": s["sessionId"], "pid": pid, "agent": "Claude",
            "title": (chosen or title or first or s.get("name") or "Untitled")[:120],
            "status": s.get("status"),
            "waiting": s.get("waitingFor"),
            "remote": bool(served),
            "blank": bool(served) and not talked,
            "terminal": None if served else terminal_of(pid),
            "url": f"https://claude.ai/code/{bridge}" if re.fullmatch(r"session_\w+", bridge) else None,
        })
    codex_sessions(projects, folders)
    native = (s for group in projects.values() for s in group)
    for row in merge_happier(native, happier_sessions()):
        folder = project_for(row["cwd"], folders) or row["cwd"]
        projects.setdefault(folder, []).append(row)
    exe = happier_exe()
    print(json.dumps([{"folder": f, "happierExe": exe, "name": Path(f).name, "sessions": sorted(s, key=lambda x: x["title"].lower())}
                      for f, s in projects.items()]))


def check():
    assert folder_of(r"0::/a/claude-rc@mnt-c-Elder\x20Scrolls-my\x2dapp.service") == "/mnt/c/Elder Scrolls/my-app"
    assert folder_of("hc-hold-1.service") is None
    folders = ["/h/Software", "/h/Software/git/app"]
    assert project_for("/h/Software/git/app/.claude/worktrees/x", folders) == "/h/Software/git/app"
    assert project_for("/h/Software/git/app2", folders) == "/h/Software"
    assert project_for("/tmp", folders) is None
    assert folder_for("/h/Software/git/app/src", folders, False) == "/h/Software/git/app"
    assert folder_for("/h/x/.claude/worktrees/y", folders, True) == "/h/x"
    assert folder_for("/h/x", folders, False) is None
    said = '{"type":"user","message":{"content":[{"type":"text","text":"add  homes"}]}}'
    assert describe(['{"cut', '{"type":"user","isMeta":true,"message":{"content":"x"}}', said])["first"] == "add homes"
    spaced = json.dumps({"type": "user", "message": {"content": "Start now"}})
    assert describe(['{"type":"assistant","cwd":"/repo"}', spaced])["first"] == "Start now"
    assert describe(['{"type":"custom-title","customTitle":"Mine"}', '{"type":"ai-title","aiTitle":"Auto"}'])["title"] == "Mine"
    assert describe(['{"type":"user","message":{"content":"<command-name>/clear"}}'])["title"] is None
    assert alive(os.getpid(), read("/proc/self/stat").rsplit(")", 1)[1].split()[19])
    assert not alive(os.getpid(), 1)
    started = b'{"type":"task_started"}'
    assert codex_status(io.BytesIO(started + b"x" * (CHUNK + 1))) == "busy"
    assert codex_status(io.BytesIO(started + b'{"type":"task_complete"}')) == "idle"
    assert codex_status(io.BytesIO(started + b'{"type":"turn_aborted"}')) == "idle"
    print("ok")


if __name__ == "__main__":
    check() if "--check" in sys.argv else main()
