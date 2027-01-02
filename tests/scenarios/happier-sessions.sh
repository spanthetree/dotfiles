# shellcheck shell=bash
step "same relay, two machines and two pages"
mkdir -p ~/.local/bin ~/.happier
echo '{"activeServerId":"test","machineIdByServerId":{"test":"here"}}' > ~/.happier/settings.json
cat > ~/.local/bin/happier <<'PY'
#!/usr/bin/python3 -I
import json, sys
if sys.argv[1:3] == ["session", "set-title"]:
    with open("/tmp/titles", "a") as f:
        print(json.dumps(sys.argv[3:]), file=f)
    sys.exit()
assert sys.argv[1:5] == ["session", "list", "--json", "--limit"]
row = dict(machineId="here", path="/tmp/a b", active=True, id="live123", agentId="codex", updatedAt=1000)
first = "--cursor" not in sys.argv
rows = [row, dict(row, id="elsewhere", machineId="away"), dict(row, id="noresume", active=False),
        dict(row, id="archived", archivedAt=2000), dict(row, id="unsafe;cmd"), None] if first else [
        dict(row, id="past123", active=False, vendorResumeEligible=True, agentId="opencode"),
        dict(row, id="wait123", pendingBlockedCount=1, agentId="claude")]
print(json.dumps(dict(data=dict(sessions=rows, hasNext=first, nextCursor="next"))))
PY
cat > ~/.local/bin/ghq <<'SH'
#!/bin/sh
[ "$*" = "list -p" ] && echo "$GHQ_ROOT/idle project"
SH
chmod +x ~/.local/bin/{ghq,happier}
python3 -I linux/agents/sessions.py > /tmp/herdr.json
python3 -I - <<'PY'
import json, runpy, shlex, pathlib, os
ns = runpy.run_path("linux/byobu/bin/sidebar.py")
import sessions
rows = sessions.happier_sessions()
projects = {p["folder"]: p for p in json.load(open("/tmp/herdr.json"))}
idle = sessions.Scanner().ghq()[0]
assert idle.endswith("/idle project") and projects[idle]["sessions"] == []
exe = str(pathlib.Path.home() / ".local/bin/happier")
assert projects[idle]["launch"] == {"codex": [exe, "codex"], "claude": [exe, "claude"],
                                    "nativeClaude": ["claude", "--remote-control"], "nativeCodex": ["codex"]}
desktop = {s["id"]: s for s in projects["/tmp/a b"]["sessions"]}
assert {r["id"]: dict(r, argv=sessions.resume_command(r, desktop=True)) for r in sessions.live_sessions(rows)} == desktop
assert set(desktop) == {"live123", "wait123"}
assert [r["key"] for r in ns["build"]({"/tmp/a b": rows}, {}, None, set())[0]] == ["/tmp/a b", "live123", "wait123"]
assert [s["status"] for s in rows] == ["idle", "closed", "waiting"]
# One terminal-launched session appears in the native scanner and on the relay.
locks = pathlib.Path.home() / ".happier/tmp/session-runner-locks"
locks.mkdir(parents=True)
pid = os.getpid()
ticks = pathlib.Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[19]
lock = dict(sessionId="live123", pid=pid, processInstanceFingerprint="linux-proc:" + ticks)
(locks / "live123.json").write_text(json.dumps(lock))
native = dict(id="thread", agent="Codex", pid=os.getpid(), title="Named", cwd="/tmp/a b", status="working")
other = dict(native, pid=1, id="other")
extra = sessions.merge_happier([other, native], sessions.happier_sessions())
assert [r["id"] for r in extra] == ["past123", "wait123"] and not other.get("happier")
assert native["title"] == "Named" and native["status"] == "working" and sessions.resume_command(native)[-2:] == ["attach", "live123"]
render = ns["build"]({"/tmp/a b":[native]}, {}, None, set())[0][1]
assert "H · Codex · " in ns["paint"](render["parts"], render["right"], 34, 0)
lock["processInstanceFingerprint"] = "linux-proc:0"
(locks / "live123.json").write_text(json.dumps(lock))
assert sessions.happier_sessions()[0]["runner"] is None
stopped = dict(rows[1], agent="Codex")
thread = dict(id="native", agent="Codex", title="Happier session past123", status="closed", cwd="/tmp/a b")
wrong = dict(thread, cwd="/elsewhere")
partial = dict(thread, title="Happier session past12")
assert not list(sessions.merge_happier([wrong, partial, thread], [stopped]))
assert not wrong.get("happier") and not partial.get("happier")
assert thread["id"] == "past123" and sessions.resume_command(thread)[-2:] == ["resume", "past123"]
assert ns["build"]({"/tmp/a b":[thread]}, {}, None, set(), "past123")[0][1]["obj"]["happier"]
ui = object.__new__(ns["UI"])
calls = []
ui.tab = ui.ssh = lambda *args: calls.append(args)
ui.confirm = ui.input = None
remote = ns["Remote"]("far")
line = sessions.snapshot({idle: [], "/stale": [dict(status="closed", at=0)]}, [idle])
remote.projects = ns["adopt"]("far", line)
assert len(remote.projects) == 1
inventory = {}
far = ns["merge"](inventory, [remote])
project = ns["build"](inventory, {}, None, {"quiet"})[0][-1]
assert far[project["key"]] == ("far", idle)
for key, cmd in [("\r", "happier claude"), ("n", "happier claude"), ("c", "happier codex"),
                 ("N", "claude"), ("C", "codex"), ("\x1b[19~", None)]:
    ui.row = lambda: dict(kind="project", obj=idle, project=idle)
    ui.far = {}
    ui.press(key)
    assert calls.pop() == (idle, cmd)
    ui.row = lambda: project
    ui.far = far
    ui.press(key)
    assert calls.pop() == ("far", ns["there"](idle, cmd))
for s in rows:
    action = "resume" if s["id"] == "past123" else "attach"
    if action == "attach":
        assert desktop[s["id"]]["argv"][-2:] == [action, s["id"]]
    ui.row = lambda: dict(kind="session", obj=s)
    ui.enter()
    folder, cmd = calls.pop()
    assert folder == "/tmp/a b" and shlex.split(cmd) == ["env", "-u", "TMUX", "-u", "TMUX_PANE", "happier", action, s["id"]]
    line = json.dumps(dict(home="/root", projects={"/tmp/a b":[dict(s, argv=["unsafe"])]}))
    s = ns["adopt"]("far", line)["/tmp/a b"][1][0]
    ui.enter()
    assert calls.pop() == ("far", ns["there"](folder, cmd))
# Both clients use the same native records. Only Byobu includes closed native history.
from unittest.mock import patch
home = pathlib.Path.home()
sid = "11111111-1111-4111-8111-111111111111"
cid = "22222222-2222-4222-8222-222222222222"
cwd = idle + "/src"
path = home / ".codex/sessions/rollout-live.jsonl"
path.parent.mkdir(parents=True)
path.write_text(json.dumps(dict(payload=dict(id=sid, cwd=cwd, source="cli"))) + '\n{"type":"task_started"}\n')
claude = dict(sessionId=cid, cwd=cwd, name="Review", status="busy")
source = ({sid: "Build"}, {}, {path: (pid, None, True)})
with patch.object(sessions, "codex_files", return_value=source), patch.object(sessions, "live_claude", return_value=[(claude, pid)]):
    scanner = sessions.Scanner()
    scanner.refresh_at = float("inf")
    local = scanner.projects({pid: "pane"})[idle]
    card = sessions.Scanner().projects()[idle]
    assert {s["id"] for s in local} == {s["id"] for s in card} == {sid, cid}
    assert all(s["status"] == "working" for s in local + card)
    assert all(s["pane"] == "pane" for s in local)
    assert all(sessions.resume_command(s) is None for s in local)
    shared = next(s for s in card if s["id"] == sid)
    assert sessions.resume_command(shared, desktop=True) == ["codex", "resume", "--remote", "unix://", sid]
    source[2].clear()
    assert [s["id"] for s in sessions.Scanner().projects()[idle]] == [cid]
    closed = next(s for s in scanner.projects({})[idle] if s["id"] == sid)
    assert sessions.resume_command(closed) == ["codex", "resume", sid]
    # Live native names publish once per change. Skip Claude prompt previews and Codex placeholders.
    import threading
    claude.update(entrypoint="sdk-cli", nameSource="derived", name="Prompt preview")
    assert not list(scanner.claude(None))
    source[2][path] = (pid, None, False)
    for agent, relay_id in [("Codex", "live123"), ("Claude", "wait123")]:
        scanner.happier = [dict(next(r for r in rows if r["id"] == relay_id), runner=pid)]
        source[0][sid] = "Happier session live123"
        scanner.projects({})
        for title in ("First", "First", "Renamed & quoted"):
            if agent == "Claude":
                claude.update(name=title, nameSource="custom")
            else:
                source[0][sid] = title
            scanner.projects({})
            for t in threading.enumerate():
                if t is not threading.current_thread():
                    t.join()
    assert [json.loads(line) for line in open("/tmp/titles")] == [
        [relay_id, title] for relay_id in ("live123", "wait123") for title in ("First", "Renamed & quoted")]
pathlib.Path("/root/.local/bin/happier").write_text("#!/bin/sh\nexit 1\n")
assert sessions.happier_sessions() == []
PY
