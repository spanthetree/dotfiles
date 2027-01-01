// ghq projects and agent sessions, here and on each connected machine.
// The data comes from sessions.py, which runs in WSL when the app is on Windows, and is sent to other machines.
import { View, div, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { appHome, checking, exec, machines, notify, readTextFile, run, spaces, theme, window } from "herdr";

const icon = (name, size) => svg(name.includes("/") ? name : `mods/workspace-chrome/${name}.svg`).size(size).flex_none();
const EXTERNAL = "mods/claude-rc/external.svg";
const machineKey = name => `machine:${name ?? ""}`;

export default class ClaudeRc extends View {
  init(_props, cx) {
    this.found = new Map(); // machine (null: this one) -> { projects, error, busy }
    // Project or machine key -> open (true) or folded (false), where the person chose one.
    try { this.open = JSON.parse(localStorage.getItem("open") ?? "{}") ?? {}; } catch { this.open = {}; }
    this.refresh(cx);
    if (!checking()) cx.timer.every(10000, cx => { if (window()?.visible) this.refresh(cx); });
  }

  refresh(cx) {
    for (const m of machines()) if (!m.name || m.layout === "ready") this.ask(m.name, cx);
  }

  ask(machine, cx) {
    const found = this.found.get(machine) ?? {};
    if (found.busy) return;
    found.busy = true;
    this.found.set(machine, found);
    cx.spawn(async cx => {
      try {
        const script = `${appHome()}/mods/claude-rc/sessions.py`;
        const r = machine
          ? await exec("python3", ["-I", "-c", await readTextFile(script)], { on: machine })
          : await exec("sh", ["-c", 'exec python3 -I "$(wslpath -u "$1" 2>/dev/null || printf %s "$1")"', "sh", script]);
        if (r.code !== 0) throw new Error(r.stderr.trim().split("\n").pop() || `exit code ${r.code}`);
        // Folders, terminals and sessions are only unique on their own machine
        const at = machine ? `${machine}/` : "";
        found.projects = JSON.parse(r.stdout).map(p => ({ ...p, machine, key: at + p.folder,
          sessions: p.sessions.map(s => ({ ...s, key: at + (s.happier ? "happier:" : "") + s.id, terminal: s.terminal && at + s.terminal })) }));
        found.error = null;
      } catch (e) {
        found.error = String(e?.message ?? e);
      } finally {
        found.busy = false;
        cx.notify();
      }
    });
  }

  openTab(project, argv, folder = project.folder) {
    const space = spaces().find(s => (s.machine || null) === project.machine && s.folder === project.folder);
    if (space) run("tab.new", { space: space.id, folder, argv });
    else run("space.new", { name: project.name, folder, argv, machine: project.machine ?? "" });
  }

  // Only the session itself can archive its Remote Control side. Resuming it here while that
  // is still running would make a second copy, so the person runs the move from inside it.
  continueInHerdr(session, cx) {
    cx.write_to_clipboard("/herdr-teleport");
    cx.open_url(session.url);
    notify({ title: "Paste /herdr-teleport into the session",
      body: "It's copied. Send it on claude.ai and approve the archive: the session then opens here.", timeout: 12000 });
  }

  isOpen(project) {
    return this.open[project.key] ?? project.sessions.some(s => !s.blank && s.status !== "closed");
  }

  setOpen(keys, open, cx) {
    for (const key of keys) this.open[key] = open;
    localStorage.setItem("open", JSON.stringify(this.open));
    cx.notify();
  }

  hover(id) {
    return (over, cx) => {
      if (over) this.hovered = id;
      else if (this.hovered === id) this.hovered = null;
      cx.notify();
    };
  }

  button(t, id, glyph, label, action) {
    return h_flex().id(id).size(20).flex_none().items_center().justify_center().rounded(5).text_color(t.dim)
      .hover(s => s.bg(t.selected).text_color(t.foreground)).cursor_pointer().tooltip(label)
      .on_click((_e, cx) => { cx.stop_propagation(); action(cx); }).child(icon(glyph, 13));
  }

  mark(t, session) {
    if (session.status === "waiting") return h_flex().h(18).px(6).flex_none().items_center().rounded(5)
      .bg(t.blocked + "26").text_color(t.blocked).text_size(10.5).font_semibold().child("Needs you");
    const slot = h_flex().w(14).flex_none().items_center().justify_center();
    if (session.status === "closed") return slot.text_color(t.dim).child("↻");
    if (session.status === "busy") return slot.child(icon("spinner", 12).text_color(t.working).spin(900));
    return slot.child(div().size(7).rounded_full().border(1.5).border_color(t.idle ?? t.dim));
  }

  session(t, s, inset, p) {
    const id = `rc-session-${s.key}`;
    const over = this.hovered === id;
    const action = s.happier ? (s.status === "closed" ? "Resume in Happier" : "Attach with Happier") : "Continue in Herdr";
    const resume = s.happier && !s.terminal ? () => this.openTab(p, s.argv, s.cwd) : s.codex && s.shared && !s.terminal
      ? () => this.openTab(p, ["codex", "resume", "--remote", "unix://", s.id], s.cwd) : null;
    const go = s.terminal ? () => run("pane.focus", { terminal: s.terminal }) : s.url ? cx => cx.open_url(s.url) : resume;
    const where = s.terminal ? "In Herdr: click to show it" : s.url ? "Click to open on claude.ai" : resume ? action : "In another terminal";
    return h_flex().id(id).h(28).pl(26 + inset).pr(8).gap(4).rounded(7).flex_none().items_center()
      .hover(el => el.bg(t.hover)).on_hover(this.hover(id))
      .tooltip([s.happier ? "Happier" : "Native", s.agent, s.title, s.waiting, where].filter(Boolean).join(" · "))
      .when(Boolean(go), el => el.cursor_pointer().on_click((_e, cx) => go(cx)))
      .child(div().flex_1().min_w(0).truncate().text_color(s.blank || s.status === "closed" ? t.dim : s.status === "idle" ? t.muted : t.foreground)
        .child(`${s.happier ? "H · " : ""}${s.agent} · ${s.blank ? "Ready, nothing said yet" : s.title}`))
      .when(over && Boolean(resume), el => el.child(
        this.button(t, `${id}-continue`, "terminal", action, resume)))
      .when(over && s.remote && !s.blank && s.status === "idle" && Boolean(s.url), el => el.child(
        this.button(t, `${id}-continue`, "terminal", "Continue in Herdr", cx => this.continueInHerdr(s, cx))))
      .when(over && Boolean(s.url), el => el.child(
        this.button(t, `${id}-open`, EXTERNAL, "Open on claude.ai", cx => cx.open_url(s.url))))
      .child(this.mark(t, s));
  }

  project(t, p, inset) {
    const id = `rc-project-${p.key}`;
    const real = p.sessions.filter(s => !s.blank);
    const open = this.isOpen(p);
    const needs = real.some(s => s.status === "waiting");
    const count = real.length ? String(real.length) : p.sessions.length ? "ready" : "";
    return [
      h_flex().id(id).h(28).pl(8 + inset).pr(8).gap(6).rounded(7).flex_none().items_center().cursor_pointer()
        .hover(el => el.bg(t.hover)).on_hover(this.hover(id)).tooltip(p.folder)
        .on_click((_e, cx) => this.setOpen([p.key], !open, cx))
        .child(icon(`chevron-${open ? "down" : "right"}`, 12).text_color(t.dim))
        .child(div().flex_1().min_w(0).truncate().text_color(real.length ? t.foreground : t.muted).child(p.name))
        .when(this.hovered === id, el => el.child(
          this.button(t, `${id}-codex`, "terminal", "New Happier Codex session", () => this.openTab(p, [p.happierExe, "codex"]))))
        .child(this.hovered === id
          ? this.button(t, `${id}-new`, "plus", "New Happier Claude session", () => this.openTab(p, [p.happierExe, "claude"]))
          : div().flex_none().text_size(11.5).text_color(needs && !open ? t.blocked : t.dim)
            .child(needs && !open ? "Needs you" : count)),
      ...(open ? [
        ...p.sessions.map(s => this.session(t, s, inset, p)),
        h_flex().h(26).pl(26 + inset).gap(6).items_center().text_color(t.dim).text_size(11.5).child("Native")
          .child(this.button(t, `${id}-native-codex`, "terminal", "New native Codex session", () => this.openTab(p, ["codex"])))
          .child(this.button(t, `${id}-native-claude`, "plus", "New native Claude session", () => this.openTab(p, ["claude", "--remote-control"]))),
      ] : []),
    ];
  }

  machine(t, { name, layout }, titled) {
    const { projects, error } = this.found.get(name) ?? {};
    const offline = Boolean(name) && layout === "unavailable";
    const has = p => p.sessions.some(s => !s.blank && s.status !== "closed");
    const list = offline ? [] : [...(projects ?? [])].sort((a, b) => has(b) - has(a) || a.name.localeCompare(b.name));
    const note = offline ? "Not connected" : error ? `Can't read the sessions: ${error}`
      : !projects ? "Loading" : list.length ? null : "No sessions";
    const key = machineKey(name);
    const inset = titled ? 18 : 0; // under the machine's name
    const open = !titled || (this.open[key] ?? true);
    const needs = list.some(p => p.sessions.some(s => !s.blank && s.status === "waiting"));
    return [
      ...(titled ? [h_flex().id(key).h(26).px(8).gap(6).rounded(7).flex_none().items_center().cursor_pointer()
        .text_size(11.5).text_color(t.dim).hover(el => el.bg(t.hover)).tooltip(open ? "Collapse" : "Expand")
        .on_click((_e, cx) => this.setOpen([key], !open, cx))
        .child(icon(`chevron-${open ? "down" : "right"}`, 12))
        .child(div().flex_1().min_w(0).truncate().child(name ?? "This computer"))
        .when(!open, el => el.child(div().flex_none().text_color(needs ? t.blocked : t.dim)
          .child(needs ? "Needs you" : offline ? "Not connected" : String(list.length))))] : []),
      ...(!open ? [] : note ? [div().pl(8 + inset).pr(8).pb(6).flex_none().text_size(12).text_color(error && !offline ? t.blocked : t.dim).child(note)] : []),
      ...(open ? list.flatMap(p => this.project(t, p, inset)) : []),
    ];
  }

  render() {
    const t = theme();
    const all = machines();
    const listed = all.flatMap(m => this.found.get(m.name)?.projects ?? []);
    const titled = all.length > 1;
    const anyOpen = listed.some(p => (!titled || (this.open[machineKey(p.machine)] ?? true)) && this.isOpen(p));
    // Collapsing leaves the machines open, so their projects stay in view; expanding opens both
    const keys = [...listed.map(p => p.key), ...(anyOpen ? [] : all.map(m => machineKey(m.name)))];
    return v_flex().size_full().min_h(0).text_size(13)
      .child(h_flex().h(30).mt(1).mx(8).px(8).gap(6).flex_none().items_center()
        .text_size(11.5).font_medium().text_color(t.dim).child("Projects")
        .when(listed.length > 0, el => el.child(div().opacity(0.8).child(String(listed.length)))
          .child(div().flex_1())
          .child(this.button(t, "rc-fold-all", `chevron-${anyOpen ? "down" : "right"}`, anyOpen ? "Collapse all" : "Expand all",
            cx => this.setOpen(keys, !anyOpen, cx)))))
      .child(v_flex().id("rc-projects").flex_1().min_h(0).px(8).pb(6).overflow_y_scrollbar().mode("hover")
        .children(all.flatMap(m => this.machine(t, m, titled))));
  }
}
