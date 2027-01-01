"""Prints every claude-rc@ project with its running Claude sessions, and the folders of other sessions with Remote
Control on, plus live Codex sessions, as JSON for main.js. main.js also sends this file to other machines, so it uses nothing beside it.

Self-check: python3 -I sessions.py --check
"""
import io
import json
import os
import re
import subprocess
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
    """Where a session is listed: its service's project, else its own folder if it has Remote Control on."""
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


def prompt_of(row):
    """What the person typed in a transcript row, or None."""
    if row.get("type") != "user" or row.get("isMeta"):
        return None
    content = (row.get("message") or {}).get("content")
    if isinstance(content, list):
        content = " ".join(p.get("text", "") for p in content if p.get("type") == "text")
    text = " ".join((content or "").split())
    return text if text and not text.startswith("<") else None


def describe(lines):
    """(title, first prompt) from transcript lines. A title someone chose beats a generated one."""
    titles, first = {}, None
    for line in lines:
        try:
            row = json.loads(line)
        except ValueError:
            continue  # cut off at a chunk's edge
        if not isinstance(row, dict):
            continue
        for kind, key in (("custom-title", "customTitle"), ("ai-title", "aiTitle")):
            if row.get("type") == kind and row.get(key):
                titles[kind] = row[key]
        first = first or prompt_of(row)
    return titles.get("custom-title") or titles.get("ai-title"), first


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
    title, first = describe(data.decode(errors="replace").splitlines())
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


def codex_sessions(projects, services):
    home = Path.home() / ".codex"
    if not (home / "sessions").is_dir():
        return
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
                    files[path] = (terminal, proc.name == daemon)
        except OSError:
            continue  # process exited or belongs to another user
    for path, (terminal, shared) in files.items():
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
        projects.setdefault(project_for(cwd, services) or cwd, []).append({
            "id": sid, "title": "Codex · " + str(names.get(sid) or sid[:8])[:120],
            "status": status, "terminal": terminals.get(sid) or terminal,
            "codex": True, "shared": shared, "cwd": cwd,
        })


def main():
    try:
        units = subprocess.run(
            ["systemctl", "--user", "list-units", "--output=json", "--state=active,activating", "claude-rc@*.service"],
            capture_output=True, text=True, check=True).stdout
    except (FileNotFoundError, subprocess.CalledProcessError):
        if not (Path.home() / ".codex/sessions").is_dir():
            raise
        units = "[]"
    projects = {folder_of(u["unit"]): [] for u in json.loads(units)}
    services = list(projects)
    for path in (Path.home() / ".claude/sessions").glob("*.json"):
        try:
            s = json.loads(read(path))
        except ValueError:
            continue  # being written, or just gone
        pid = s.get("pid")
        if not alive(pid, s.get("procStart")):
            continue
        served = folder_of(read(f"/proc/{pid}/cgroup"))
        bridge = s.get("bridgeSessionId") or ""
        folder = served or folder_for(s.get("cwd", ""), services, bool(bridge))
        if not folder:
            continue
        title, first, talked = transcript(s.get("sessionId", ""))
        chosen = s.get("name") if s.get("nameSource") != "derived" else None
        projects.setdefault(folder, []).append({
            "id": s["sessionId"],
            "title": (chosen or title or first or s.get("name") or "Untitled")[:120],
            "status": s.get("status"),
            "waiting": s.get("waitingFor"),
            "remote": bool(served),
            "blank": bool(served) and not talked,
            "terminal": None if served else terminal_of(pid),
            "url": f"https://claude.ai/code/{bridge}" if re.fullmatch(r"session_\w+", bridge) else None,
        })
    codex_sessions(projects, services)
    print(json.dumps([{"folder": f, "name": Path(f).name, "sessions": sorted(s, key=lambda x: x["title"].lower())}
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
    assert describe(['{"cut', '{"type":"user","isMeta":true,"message":{"content":"x"}}', said]) == (None, "add homes")
    assert describe(['{"type":"custom-title","customTitle":"Mine"}', '{"type":"ai-title","aiTitle":"Auto"}'])[0] == "Mine"
    assert describe(['{"type":"user","message":{"content":"<command-name>/clear"}}']) == (None, None)
    assert alive(os.getpid(), read("/proc/self/stat").rsplit(")", 1)[1].split()[19])
    assert not alive(os.getpid(), 1)
    started = b'{"type":"task_started"}'
    assert codex_status(io.BytesIO(started + b"x" * (CHUNK + 1))) == "busy"
    assert codex_status(io.BytesIO(started + b'{"type":"task_complete"}')) == "idle"
    assert codex_status(io.BytesIO(started + b'{"type":"turn_aborted"}')) == "idle"
    print("ok")


if __name__ == "__main__":
    check() if "--check" in sys.argv else main()
