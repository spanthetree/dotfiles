# shellcheck shell=bash
step "same relay, two machines and two pages"
mkdir -p ~/.local/bin ~/.happier
echo '{"activeServerId":"test","machineIdByServerId":{"test":"here"}}' > ~/.happier/settings.json
cat > ~/.local/bin/happier <<'PY'
#!/usr/bin/python3 -I
import json, sys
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
python3 -I linux/herdr-app/mods/claude-rc/sessions.py > /tmp/herdr.json
python3 -I - <<'PY'
import json, runpy, shlex, pathlib, os
ns = runpy.run_path("linux/byobu/bin/sidebar.py")
rows = ns["happier_sessions"]()
projects = {p["folder"]: p for p in json.load(open("/tmp/herdr.json"))}
idle = ns["Data"]().ghq()[0]
assert idle.endswith("/idle project") and projects[idle]["sessions"] == []
assert projects[idle]["happierExe"] == str(pathlib.Path.home() / ".local/bin/happier")
assert sorted(rows, key=lambda s: s["id"]) == sorted(projects["/tmp/a b"]["sessions"], key=lambda s: s["id"])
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
extra = ns["merge_happier"]([other, native], ns["happier_sessions"]())
assert [r["id"] for r in extra] == ["past123", "wait123"] and not other.get("happier")
assert native["title"] == "Named" and native["status"] == "working" and native["argv"][-2:] == ["attach", "live123"]
render = ns["build"]({"/tmp/a b":[native]}, {}, None, set())[0][1]
assert "H · Codex · " in ns["paint"](render["parts"], render["right"], 34, 0)
lock["processInstanceFingerprint"] = "linux-proc:0"
(locks / "live123.json").write_text(json.dumps(lock))
assert ns["happier_sessions"]()[0]["runner"] is None
stopped = dict(rows[1], agent="Codex")
thread = dict(id="native", agent="Codex", title="Happier session past123", status="closed", cwd="/tmp/a b")
wrong = dict(thread, cwd="/elsewhere")
partial = dict(thread, title="Happier session past12")
assert not list(ns["merge_happier"]([wrong, partial, thread], [stopped]))
assert not wrong.get("happier") and not partial.get("happier")
assert thread["id"] == "past123" and thread["argv"][-2:] == ["resume", "past123"]
assert ns["build"]({"/tmp/a b":[thread]}, {}, None, set(), "past123")[0][1]["obj"]["happier"]
ui = object.__new__(ns["UI"])
calls = []
ui.tab = ui.ssh = lambda *args: calls.append(args)
ui.confirm = ui.input = None
remote = ns["Remote"]("far")
line = ns["snapshot"]({idle: [], "/stale": [dict(status="closed", at=0)]}, [idle])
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
    assert s["argv"][-2:] == [action, s["id"]]
    ui.row = lambda: dict(kind="session", obj=s)
    ui.enter()
    folder, cmd = calls.pop()
    assert folder == "/tmp/a b" and shlex.split(cmd) == ["env", "-u", "TMUX", "-u", "TMUX_PANE", "happier", action, s["id"]]
    line = json.dumps(dict(home="/root", projects={"/tmp/a b":[dict(s, argv=["unsafe"])]}))
    s = ns["adopt"]("far", line)["/tmp/a b"][1][0]
    ui.enter()
    assert calls.pop() == ("far", ns["there"](folder, cmd))
pathlib.Path("/root/.local/bin/happier").write_text("#!/bin/sh\nexit 1\n")
assert ns["happier_sessions"]() == []
PY
