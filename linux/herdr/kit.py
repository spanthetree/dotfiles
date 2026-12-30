#!/usr/bin/python3 -I
"""What Herdr's settings can't do to feel like linux/byobu. Usage: kit.py <command>, run by config.toml and plugin/.

launch   start Herdr in this terminal (from zprofile): draws the status rows below it, translates keys it can't bind
labels   number and name the tabs, mark activity (runs as long as the server)
tabs     Alt-D        log      Ctrl-F7      save     Ctrl-S      hints    F12 F
close    Ctrl-W (confirm: its prompt; "close click": F12 X, the hint in the bottom row)
swap     Ctrl-F3, Ctrl-F4, F12 { }         breakout Alt-F11, F12 !
"""
import base64
import fcntl
import glob
import hashlib
import json
import os
import pty
import re
import select
import shlex
import signal
import socket
import struct
import subprocess
import sys
import termios
import threading
import time
import tty
import unicodedata

BYOBU = os.path.expanduser('~/.config/byobu/bin')  # its status scripts and fzf colours work here as they are
RUN = os.environ.get('XDG_RUNTIME_DIR') or os.path.expanduser('~/.cache')
SESSION = os.environ.get('HERDR_SESSION') or 'default'
KEYS = f'{RUN}/herdr-keys-{SESSION}'  # a pipe per terminal (.<pid>), and a link to the last one that pressed Alt-D
LINE = '󰎣󰎦󰎩󰎬󰎮󰎰󰎵󰎸󰎻󰎾'
AUTO, ACTIVE = '\u00a0', ' ●'  # a no-break space after the number: we named the tab. A plain one: the user did
LABEL = re.compile(f'^[{LINE}]+([{AUTO} ])(.*?)({ACTIVE})?$')
VIM = r'n?vim?|vimdiff|view'


# --- Herdr's socket ---
class ApiError(Exception):
    pass


def rpc(method, **params):
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(10)
        s.connect(os.environ['HERDR_SOCKET_PATH'])
        s.sendall(json.dumps({'id': 'kit', 'method': method, 'params': params}).encode() + b'\n')
        reply = json.loads(s.makefile().readline() or '{"error": "closed"}')
    if 'error' in reply:
        raise ApiError(reply['error'])
    return reply['result']


def snapshot():
    return rpc('session.snapshot')['snapshot']


def program(pane):
    info = rpc('pane.process_info', pane_id=pane)['process_info']
    procs = info['foreground_processes']
    lead = [p for p in procs if p['pid'] == info['foreground_process_group_id']] or procs
    return lead[0]['name'] if lead else ''


def toast(text):
    rpc('notification.show', title=text)


def rows(pane, first=0, last=None):
    """The pane's text, scrollback included (pane.read stops at 1000 lines). Wrapped rows come back joined."""
    sc = rpc('pane.get', pane_id=pane)['pane']['scroll']
    if last is None:
        last = sc['max_offset_from_bottom'] + sc['viewport_rows'] - 1
    if last < first:
        return []
    # The end has to be a real column: the pane's own last one, or if another terminal's size applies, the first that works
    panes = [p for la in snapshot()['layouts'] for p in la['panes']]
    mine = [p['rect']['width'] for p in panes if p['pane_id'] == pane]
    for col in [w - n for w in mine + sorted({p['rect']['width'] for p in panes}, reverse=True) for n in (1, 2, 3) if w > n] + [0]:
        try:
            text = rpc('pane.selection.read', pane_id=pane, anchor={'row': first, 'col': 0},
                       cursor={'row': last, 'col': col})['text']
            return [line.rstrip() for line in text.split('\n')]
        except ApiError:
            continue
    return []


def tabs_of(snap, ws):
    return [t for t in snap['tabs'] if t['workspace_id'] == ws]


def main_pane(snap, tab):
    return next(la['focused_pane_id'] for la in snap['layouts'] if la['tab_id'] == tab)


def box(n):
    return ''.join(LINE[int(d)] for d in str(n))


def cut(text, n=24):
    return text if len(text) <= n else text[:n - 1] + '…'


def split_label(label):
    """(name, named by us?)"""
    m = LABEL.match(label)
    if m:
        return m[2], m[1] == AUTO
    return label, not label.strip() or label.isdigit()  # Herdr's own default is the number


def detach():
    if os.fork():
        sys.exit()
    os.setsid()
    null = os.open(os.devnull, os.O_RDWR)
    for fd in 0, 1, 2:
        os.dup2(null, fd)


# --- launch ---
# Herdr's names for these keys don't exist, so they arrive as keys nobody presses (config.toml binds those)
PAGE = {('5', 4): '15', ('6', 4): '17', ('5', 5): '18', ('6', 5): '19'}
PREV, NEXT, NEW_TAB = b'\x1b[15;8~', b'\x1b[17;8~', b'\x1b[116;6u'
CLICK = {'new': NEW_TAB, 'prev': PREV, 'next': NEXT, 'search': b'\x1bd', 'close': b'\x1b[20;8~'}


def translate(data):
    """Rewrite one read of the keyboard. Returns the pieces to send, one by one: Herdr loses keys sent together."""
    def page(m):
        mods = int(m[2]) - 1 & ~0xC0  # caps and num lock count as modifiers in kitty's protocol
        key = PAGE.get((m[1].decode(), mods))
        return b'\x1b[%s;8%s~' % (key.encode(), m[3] or b'') if key else m[0]
    # shortcut: a sequence split over two reads isn't translated, keep the tail back if that ever shows
    data = re.sub(rb'\x1b\[([56]);(\d+)(:\d)?~', page, data)
    if data == b'\x1b9' or re.fullmatch(rb'\x1b\[57;3(:1)?u', data):
        return [b'\x1b1', PREV]  # Alt-9 is the last tab: the first one, then one back
    m = re.fullmatch(rb'(?:\x1b\[([56]);(\d+)(?::[12])?~)+', data)
    if m and int(m[2]) - 1 & ~0xC0 == 2:
        return [b'\x1b[18~', b'\x1b[%s~' % m[1]]  # Alt-PgUp/PgDn: F7 (copy mode, no change if already there), then the page
    return [data]


def terminals():
    """Pipes of the running launchers of this session."""
    for path in glob.glob(glob.escape(KEYS) + '.*'):
        try:
            os.kill(int(path.rsplit('.', 1)[1]), 0)
            yield path
        except ProcessLookupError:
            os.unlink(path)


def launch(*args):
    """Exit status 0: Herdr ran and was left. Anything else: it didn't work, and zprofile goes on to a plain shell."""
    first = not any(terminals())
    pipe = f'{KEYS}.{os.getpid()}'
    os.mkfifo(pipe, 0o600)
    keys = os.open(pipe, os.O_RDWR | os.O_NONBLOCK)
    began = time.monotonic()
    pid, term = pty.fork()
    if pid == 0:
        os.close(keys)
        try:
            os.execvp('herdr', ['herdr', *args])
        except OSError as e:
            print('herdr:', e.strerror)
            os._exit(127)

    bar = Bar(pipe)

    def resize(*_):
        fcntl.ioctl(term, termios.TIOCSWINSZ, bar.resize(*struct.unpack('4H', fcntl.ioctl(0, termios.TIOCGWINSZ, bytes(8)))))
    signal.signal(signal.SIGWINCH, resize)
    resize()
    old = termios.tcgetattr(0)
    queue, due = [], 0
    threading.Thread(target=bar.follow, daemon=True).start()
    try:
        tty.setraw(0)
        ready = first  # a further terminal opens its own tab, as byobu's do, once Herdr has drawn itself
        while True:
            wait = min([bar.wait()] + [max(0, due - time.monotonic())] * bool(queue))
            got = select.select([0, term, keys], [], [], wait)[0]
            if term in got:
                try:
                    out = os.read(term, 65536)
                except OSError:
                    break
                if not out:
                    break
                write(1, out)
                bar.passed(out)
                if not ready:
                    ready, due = True, time.monotonic() + 0.7
                    queue.append(NEW_TAB)
            if not bar.wait():
                write(1, bar.draw())
            if 0 in got:
                data = os.read(0, 65536)
                if not data:
                    break
                if not data.startswith(b'\x1b[<35;'):  # the mouse only passing over
                    os.utime(pipe)  # the terminal used last: Bar.follow
                data, key = bar.mouse(data)
                if key:
                    queue.append(key)
                    due = max(due, time.monotonic())
                if CLICK['search'] in (data, key) or data == b'\x1b[100;3u':
                    os.symlink(pipe, f'{pipe}.link')
                    os.replace(f'{pipe}.link', KEYS)
                first_piece, *rest = translate(data)
                if rest and rest == queue[-len(rest):]:
                    continue  # a held key repeats faster than Herdr takes them
                write(term, first_piece)
                if rest:
                    queue += rest
                    due = time.monotonic() + 0.1
            if keys in got:
                queue += [bytes.fromhex(k) for k in os.read(keys, 4096).decode().split()]
                due = time.monotonic() + 0.3  # the popup that sent them has to close first
            if queue and time.monotonic() >= due:
                write(term, queue.pop(0))
                due = time.monotonic() + 0.1
    finally:
        termios.tcsetattr(0, termios.TCSADRAIN, old)
        os.unlink(pipe)
        os.close(term)  # hangs Herdr's client up if it's still there
    status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
    if status == 0 and time.monotonic() - began < 1:
        status = 1  # gone at once, whatever it says: don't close the terminal over it
    sys.exit(status if status >= 0 else 1)


def write(fd, data):
    while data:
        data = data[os.write(fd, data):]


# --- tab names ---
def labels():
    detach()
    lock = open(f'{RUN}/herdr-labels-{SESSION}.lock', 'w')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return
    ours, seen, active = {}, {}, set()
    while True:
        try:
            snap = snapshot()
        except (OSError, ValueError):
            return  # the server is gone
        except ApiError:
            time.sleep(1)
            continue
        for ws in snap['workspaces']:
            for n, tab in enumerate(tabs_of(snap, ws['workspace_id']), 1):
                try:
                    name_tab(snap, tab, n, ours, seen, active)
                except (OSError, ApiError, StopIteration):
                    pass  # closed meanwhile
        time.sleep(1)


def name_tab(snap, tab, n, ours, seen, active):
    tid, label = tab['tab_id'], tab['label']
    pane = main_pane(snap, tab['tab_id'])
    name, auto = split_label(label)
    if tid in ours and label != ours[tid] and not label.isdigit():
        auto = False  # F2 starts from our label, so a changed one is the user's even with our space in it
    if auto:
        name = cut(program(pane))
    # shortcut: activity = the screen's text changed. Herdr knows one current tab, not one per terminal
    text = rpc('pane.read', pane_id=pane, source='visible')['read']['text']
    now = hashlib.md5(''.join(text.split()).encode()).digest()
    if tab['focused']:
        active.discard(tid)
    elif seen.get(tid, now) != now:
        active.add(tid)
    seen[tid] = now
    want = box(n) + (AUTO if auto else ' ') + name + (ACTIVE if tid in active else '')
    if want != label:
        rpc('tab.rename', tab_id=tid, label=want)
    ours[tid] = want


# --- status rows ---
KEY, HINT_TEXT = '#[fg=#36f9f6,bold]', '#[fg=#a99bbd,nobold]'  # @key and @hint in byobu's profile.tmux
LEFT = f'#[range=user|new]{KEY} ^⇧T{HINT_TEXT} new #[norange]#[range=user|prev]{KEY} ^PgUp{HINT_TEXT} prev #[norange]'
RIGHT = (f'#[range=user|search]{HINT_TEXT} search {KEY}M-d #[norange]#[range=user|next]{HINT_TEXT} next {KEY}^PgDn #[norange]'
         f'#[range=user|close]{HINT_TEXT} close {KEY}^W #[norange]')
BLANK = (' ', '', '')


def cells(text):
    """tmux-styled text as a list of screen columns: (character, its colours as ANSI, what a click does)."""
    out, look, action = [], {}, ''
    for style, char in re.findall(r'#\[([^]]*)\]|([^\x00-\x1f\x7f-\x9f])', text):
        for part in style.split(','):
            key, _, value = part.partition('=')
            if part == 'default':
                look = {}
            elif part in ('bold', 'nobold'):
                look['bold'] = '1' if part == 'bold' else ''
            elif key in ('fg', 'bg'):
                rgb = ';'.join(str(b) for b in bytes.fromhex(value[1:])) if re.fullmatch('#[0-9a-f]{6}', value) else ''
                look[key] = rgb and f'{38 if key == "fg" else 48};2;{rgb}'
            elif key in ('range', 'norange'):
                action = value.removeprefix('user|')
        if char and unicodedata.combining(char) and out:
            out[-1] = (out[-1][0] + char, *out[-1][1:])
        elif char:
            ansi = ';'.join(filter(None, look.values()))
            out.append((char, ansi, action))
            if unicodedata.east_asian_width(char) in 'WF':
                out.append(('', ansi, action))
    return out


def clip(row, width):
    row, more = row[:max(width, 0)], row[max(width, 0):]
    if more and more[0][0] == '' and row:
        row[-1] = BLANK  # half of a wide character
    return row


def line(width, left, centre, right):
    """One row: centred text gives way to the sides, and is cut last."""
    left = clip(left, width)
    right = clip(right, width - len(left))
    room = width - len(left) - len(right)
    centre = clip(centre, room - 2)
    at = min(max((width - len(centre)) // 2, len(left) + 1), max(width - len(right) - len(centre) - 1, len(left)))
    row = left + [BLANK] * (at - len(left)) + centre
    return row + [BLANK] * (width - len(row) - len(right)) + right


def paint(row):
    out, now = '', None
    for char, ansi, _ in row:
        if ansi != now:
            out, now = f'{out}\033[0;{ansi}m' if ansi else out + '\033[0m', ansi
        out += char
    return out + '\033[0m'


def aws(profile):
    """aws-status, from its last answer: it can wait on the network, and the rows mustn't."""
    f = f'{RUN}/herdr-aws-' + re.sub(r'\W', '_', profile or 'default')
    q = shlex.quote(f)
    script = f'exec 9>{q}.lock; flock -n 9 || exit; "$0" "$@" >{q}.new && mv -f {q}.new {q}'
    subprocess.Popen(['sh', '-c', script, f'{BYOBU}/aws-status', *([profile] if profile else [])],
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)
    try:
        return open(f).read()
    except OSError:
        return ''


def styled(*cmd):
    return subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True).stdout


class Bar:
    """The two rows under Herdr, which is told that the terminal ends above them."""
    def __init__(self, pipe):
        self.pipe, self.width, self.height, self.rows = pipe, 0, 0, 0
        self.name = self.context = self.panes = ''
        self.metrics, self.bottom = [], []
        self.shown, self.held, self.next, self.quiet = False, False, 0, 0

    def resize(self, height, width, xpixel, ypixel):
        """The size to tell Herdr."""
        self.rows = 2 if height >= 10 else 0
        self.width, self.height, self.next = width, height - self.rows, 0
        return struct.pack('4H', self.height, width, xpixel, ypixel * self.height // max(height, 1))

    def passed(self, out):
        """Herdr drew. It keeps to its own rows, except when it clears the screen."""
        for m in re.finditer(rb'\x1b\[(?:\?1049([hl])|[023]?J)', out):
            self.shown = m[1] == b'h' if m[1] else self.shown
            self.next = 0
        # Never draw in the middle of a sequence: only after a whole update, or 30 ms of silence
        self.quiet = 0 if out.endswith(b'\x1b[?2026l') else time.monotonic() + 0.03

    def wait(self):
        """Seconds until the rows are drawn again."""
        return max(0, self.next - time.monotonic(), self.quiet - time.monotonic()) if self.shown and self.rows else 1

    def draw(self):
        self.next = time.monotonic() + 1 - time.time() % 1
        left, right = cells(LEFT), cells(RIGHT)
        for n in range(len(self.metrics) + 1):  # narrow: OS and host go first, then the other metrics
            centre = cells('  '.join(self.metrics[n:] + [time.strftime('#[fg=#fede5d]󰥔 %H:%M:%S')]))
            if len(centre) + 2 <= self.width - len(left) - len(right):
                break
        self.bottom = line(self.width, left, centre, right)
        top = line(self.width, cells(self.name), cells(self.context), cells(self.panes))
        return (f'\033[?2026h\0337\033[{self.height + 1};1H{paint(top)}\033[{self.height + 2};1H{paint(self.bottom)}'
                '\0338\033[?2026l').encode()

    def mouse(self, data):
        """Take the mouse events on our rows out of data. Returns what's left, and the key a click stands for."""
        key = b''

        def event(m):
            nonlocal key
            button, x, y, down = int(m[1]) & ~28, int(m[2]), int(m[3]), m[4] == b'M'  # 28: Shift, Alt, Ctrl
            if self.held and (button in (32, 33, 34) or not down):  # the rest of a click that began here
                self.held = down
                return b''
            if not self.rows or y <= self.height:
                return m[0]
            if down and button < 3:
                self.held = True
                if button == 0:
                    key = CLICK.get(self.bottom[x - 1][2], b'') if y == self.height + 2 and x <= len(self.bottom) else b''
            elif button in (32, 33, 34) or not down:  # a drag from above, or its end: Herdr has to see it
                return b'\x1b[<%s;%s;%d%s' % (m[1], m[2], self.height, m[4])
            return b''
        return re.sub(rb'\x1b\[<(\d+);(\d+);(\d+)([Mm])', event, data), key

    def follow(self):
        """Keep the texts current, in a thread: they take a while. The pane is the one this terminal used last."""
        os.environ.setdefault('HERDR_SOCKET_PATH', os.path.expanduser(
            '~/.config/herdr/' + ('' if SESSION == 'default' else f'sessions/{SESSION}/') + 'herdr.sock'))
        mine, was, again = None, None, 0
        while True:
            try:
                snap = snapshot()
                # shortcut: Herdr tells which pane is current, not where: so only the terminal used last looks
                panes = {p['pane_id']: p for p in snap['panes']}
                if mine not in panes or max(terminals(), key=os.path.getmtime) == self.pipe:
                    mine = snap['focused_pane_id']
                pane = panes[mine]
                tokens = pane.get('tokens', {})
                now = (pane.get('foreground_cwd') or pane['cwd'], tokens.get('venv', ''), tokens.get('aws', ''))
                ws = next(w for w in snap['workspaces'] if w['workspace_id'] == pane['workspace_id'])
                count = sum(p['tab_id'] == pane['tab_id'] for p in snap['panes'])
                self.name = f"#[fg=#111018,bg=#b893ce,bold] {cut(ws['label'])} "
                self.panes = f'#[fg=#36f9f6]{count} panes '
                if now != was or time.monotonic() >= again:
                    self.context = styled(f'{BYOBU}/context-status', *now[:2]) + '#[default]' + aws(now[2])
                    self.metrics = styled(f'{BYOBU}/retrowave-status').split('  ')
                    was, again = now, time.monotonic() + 3
            except (OSError, ValueError, LookupError, StopIteration, ApiError):
                pass  # the server isn't up yet, or something closed meanwhile
            time.sleep(1)


# --- Ctrl-W, Ctrl-S ---
def pass_key(names, key):
    pane = os.environ['HERDR_ACTIVE_PANE_ID']
    if re.fullmatch(names, program(pane)):
        rpc('pane.send_keys', pane_id=pane, keys=[key])
        return True
    return False


def close(click=''):
    if click or not pass_key(VIM, 'ctrl+w'):
        rpc('plugin.pane.open', plugin_id='dotfiles.byobu', entrypoint='close', placement='popup', focus=True,
            env={'KIT_PANE': os.environ['HERDR_ACTIVE_PANE_ID']})


def confirm():
    print('\033[?25l Close pane? \033[38;2;54;249;246m^W\033[0m or \033[38;2;54;249;246my\033[0m', end='', flush=True)
    old = termios.tcgetattr(0)
    tty.setraw(0)
    key = os.read(0, 32)
    termios.tcsetattr(0, termios.TCSADRAIN, old)
    if key in (b'y', b'\x17', b'\x1b[119;5u'):
        rpc('pane.close', pane_id=os.environ['KIT_PANE'])


# --- panes ---
def swap(step):
    """Swap with the next (1) or previous (-1) pane of the tab."""
    pane = os.environ['HERDR_ACTIVE_PANE_ID']
    panes = next(ids for la in snapshot()['layouts'] if pane in (ids := [p['pane_id'] for p in la['panes']]))
    if len(panes) > 1:
        rpc('pane.swap', source_pane_id=pane, target_pane_id=panes[(panes.index(pane) + int(step)) % len(panes)])


def breakout():
    """The pane to its own tab, followed only by the terminal used last: the one that pressed the key."""
    pane, snap = os.environ['HERDR_ACTIVE_PANE_ID'], snapshot()
    info = next(p for p in snap['panes'] if p['pane_id'] == pane)
    if sum(p['tab_id'] == info['tab_id'] for p in snap['panes']) == 1:
        return toast('This tab has only one pane')
    moved = rpc('pane.move', pane_id=pane, destination={'type': 'new_tab', 'workspace_id': info['workspace_id']}, focus=False)
    jump(moved['move_result']['pane']['tab_id'], max(terminals(), key=os.path.getmtime, default=KEYS))


def save():
    if not pass_key(f'{VIM}|nano|claude', 'ctrl+s'):
        toast('Tabs are saved by themselves')


# --- Ctrl-F7 ---
def log():
    pane = os.environ['HERDR_ACTIVE_PANE_ID']
    pidfile = f'{RUN}/herdr-log-{SESSION}-{pane}'
    try:
        with open(pidfile) as f:  # held locked by the logger: a free lock means a stale file
            try:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                os.kill(int(f.read()), signal.SIGTERM)
                return toast('Logging stopped')
    except FileNotFoundError:
        pass
    snap = snapshot()
    info = next(p for p in snap['panes'] if p['pane_id'] == pane)
    ws = next(w for w in snap['workspaces'] if w['workspace_id'] == info['workspace_id'])
    n = [t['tab_id'] for t in tabs_of(snap, ws['workspace_id'])].index(info['tab_id']) + 1
    name = re.sub(r'[^\w.~-]', '_', ws['label'])
    path = os.path.expanduser(f"~/logs/{name}-{n}.{pane.split(':')[-1]}-{time.strftime('%Y%m%d-%H%M%S')}.log")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    toast(f'Logging to {path}')
    detach()
    signal.signal(signal.SIGTERM, lambda *_: sys.exit())
    with open(pidfile, 'a+') as pid, open(path, 'a', buffering=1) as out:
        fcntl.flock(pid, fcntl.LOCK_EX)
        pid.truncate(0)
        print(os.getpid(), file=pid, flush=True)
        try:
            follow(pane, out)
        finally:
            os.unlink(pidfile)


def follow(pane, out):
    """Copy rows once they scroll off the screen, for then they're final; the rest when logging stops or the pane ends.
    shortcut: rows, not the raw output, so full-screen programs leave little, and a pane whose history is full
    (28 MB) stops growing and isn't followed further; read `herdr terminal session observe` if that matters."""
    def tops():
        sc = rpc('pane.get', pane_id=pane)['pane']['scroll']
        return sc['max_offset_from_bottom']
    top = tops()
    done, rest = top + len('\n'.join(rows(pane, top)).rstrip('\n').split('\n')) - 1, []
    try:
        while True:
            time.sleep(0.5)
            new = tops()
            if new < top:
                done = new  # cleared
            if new > done:
                out.writelines(f'{line}\n' for line in rows(pane, done, new - 1))
                done = new
            top, rest = new, rows(pane, done)
    except (OSError, ApiError):
        pass
    finally:
        out.write('\n'.join(rest).rstrip('\n') + '\n')


# --- fzf popups ---
def theme():
    names = 'FZF_THEME FZF_LOOK C_SES C_KEY C_ACT C_DIM C_LINE C_FG C_OFF'.split()
    script = f'. {BYOBU}/fzf-theme; printf "%b\\n" ' + ' '.join(f'"${n}"' for n in names)
    out = subprocess.run(['sh', '-c', script], capture_output=True, text=True).stdout.split('\n')
    return dict(zip(names, out))


def fzf(lines, *opts):
    """(exit status, output lines)"""
    t = theme()
    p = subprocess.run(['fzf', '--ansi', *t['FZF_LOOK'].split(), t['FZF_THEME'], '--delimiter=\t', *opts],
                       input='\n'.join(lines), stdout=subprocess.PIPE, text=True)
    return p.returncode, p.stdout.split('\n')


def header(**keys):
    t = theme()
    return '--header=' + ''.join(f"{t['C_KEY']}{k.replace('_', '-')}{t['C_DIM']} {v}  " for k, v in keys.items())


def wanted(line, terms):
    """As byobu/bin/tab-search: every term in the line itself, capitals count when typed, !term excludes."""
    for term in terms:
        negated, term = term.startswith('!'), term.removeprefix('!').lstrip("'^").removesuffix('$')
        hay = line if term != term.lower() else line.lower()
        if term and (term in hay) == negated:
            return False
    return True


def tab_rows(query=''):
    """Alt-D's list. Fields: tab, pane, kind (T tab, X text line), shown row, raw text."""
    snap, t = snapshot(), theme()
    here = os.environ['HERDR_ACTIVE_WORKSPACE_ID']
    spaces = sorted(snap['workspaces'], key=lambda w: w['workspace_id'] != here)
    home = os.path.expanduser('~')
    found, hits = [], []
    for ws in spaces:
        for n, tab in enumerate(tabs_of(snap, ws['workspace_id']), 1):
            tid, name = tab['tab_id'], cut(split_label(tab['label'])[0] or str(n))
            on = tid == os.environ['HERDR_ACTIVE_TAB_ID']
            panes = [p for p in snap['panes'] if p['tab_id'] == tid]
            main = main_pane(snap, tid)
            path = next(p.get('foreground_cwd') or p['cwd'] for p in panes if p['pane_id'] == main)
            if path == home or path.startswith(home + '/'):
                path = '~' + path[len(home):]
            found.append((ws['label'], n, tid, main, 'T', name, on, path))
            for p in panes if query else []:
                hits += [(ws['label'], n, tid, p['pane_id'], 'X', name, False, line.replace('\t', ' '))
                         for line in rows(p['pane_id']) if line and wanted(line, query.split())]
    found += hits
    wide, long = max(len(f[0]) for f in found), max(len(f[5]) for f in found)
    for label, n, tid, pane, kind, name, on, text in found:
        lead = f"{t['C_SES']}{label:{wide}}{t['C_OFF']}  {t['C_ACT'] if on else t['C_KEY']}{box(n)}{t['C_OFF']}  "
        if kind == 'T':
            show = f"{lead}{t['C_ACT'] if on else t['C_FG']}{name:{long}}{t['C_OFF']}  {t['C_DIM']}{text}{t['C_OFF']}"
        else:
            show = f"{lead}{t['C_DIM']}{name:{long}}{t['C_OFF']} {t['C_LINE']}│{t['C_OFF']} {text}"
        yield '\t'.join([tid, pane, kind, show, text if kind == 'X' else ''])


def preview(pane, kind, *line):
    height = int(os.environ.get('FZF_PREVIEW_LINES', 20))
    if kind == 'T':
        out = rpc('pane.read', pane_id=pane, source='visible', format='ansi', strip_ansi=False)['read']['text']
        print('\n'.join(out.rstrip().split('\n')[-height:]))
        return
    text = [x.replace('\t', ' ') for x in rows(pane)]
    at = max((i for i, x in enumerate(text) if x == line[0]), default=0)
    start = max(0, at - height // 2)
    for i, x in enumerate(text[start:start + height], start):
        print(f'\033[48;2;52;41;79m{x}\033[0m' if i == at else x)


def close_in_list(pane, name):
    """Ctrl-W in the list, printing the prompt: the first press asks, a second within 5 s closes."""
    armed = f'{RUN}/herdr-tab-close'
    try:
        if open(armed).read() == pane and time.time() - os.stat(armed).st_mtime <= 5:
            os.unlink(armed)
            rpc('tab.close', tab_id=name)
            me = shlex.quote(os.path.abspath(__file__))
            subprocess.Popen(['curl', '-s', '-XPOST', f"localhost:{os.environ['FZF_PORT']}", '-d',
                              f'reload({me} rows {{q}})'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return print('  ', end='')
    except FileNotFoundError:
        pass
    with open(armed, 'w') as f:
        f.write(pane)
    print('close it? ctrl-w again  ', end='')


def jump(tab, pipe=KEYS):
    """Go to a tab in one terminal (the one that pressed Alt-D), by typing its keys: Herdr's own tab.focus moves every terminal."""
    snap = snapshot()
    ws = next(t['workspace_id'] for t in snap['tabs'] if t['tab_id'] == tab)
    w = [x['workspace_id'] for x in snap['workspaces']].index(ws) + 1
    n = [t['tab_id'] for t in tabs_of(snap, ws)].index(tab) + 1
    keys = [b'\x1b[%d;7u' % (48 + w), b'\x1b%d' % min(n, 9)] + [NEXT] * (n - 9)
    try:
        if w > 9 or os.path.realpath(pipe) not in terminals():
            raise OSError
        fd = os.open(pipe, os.O_WRONLY | os.O_NONBLOCK)
        os.write(fd, ' '.join(k.hex() for k in keys).encode() + b'\n')
    except OSError:  # started without `kit.py launch`
        rpc('tab.focus', tab_id=tab)


def scroll_to(pane, line):
    """Put the line's last occurrence in the middle of the pane."""
    snap = snapshot()
    info = next(p for p in snap['panes'] if p['pane_id'] == pane)['scroll']
    width = next(p['rect']['width'] for la in snap['layouts'] for p in la['panes'] if p['pane_id'] == pane)
    start = {'row': 0, 'col': 0}
    version = rpc('pane.copy_motion', pane_id=pane, cursor=start, motion='line_end')['content_revision']
    end = info['max_offset_from_bottom'] + info['viewport_rows'] - 1
    found = rpc('pane.copy_search', pane_id=pane, query=line.strip()[:width // 2], direction='backward',
                cursor={'row': end, 'col': 0}, content_revision=version)
    if found['matches'] and found.get('current') is not None:
        row = found['matches'][found['current']]['start']['row']
        up = info['max_offset_from_bottom'] - row + info['viewport_rows'] // 2
        rpc('pane.scroll', pane_id=pane, offset_from_bottom=max(0, min(up, info['max_offset_from_bottom'])))


def tabs():
    me = shlex.quote(os.path.abspath(__file__))
    armed = shlex.quote(f'{RUN}/herdr-tab-close')
    while True:
        _, out = fzf(tab_rows(), '--exact', '--no-sort', '--prompt=  ', '--with-nth=4', '--listen',
                     header(enter='jump', f8='new', f2='rename', alt_m='move', ctrl_w='close', alt_d='exit'),
                     '--preview', f'{me} preview {{2}} {{3}} {{5..}}', '--preview-window', 'down,50%,border-top',
                     '--expect=f8,f2,alt-m', '--bind', 'alt-d:abort',
                     '--bind', f'change:reload({me} rows {{q}})+change-prompt(  )+execute-silent(rm -f {armed})',
                     '--bind', f'ctrl-w:transform-prompt({me} close-in-list {{2}} {{1}})')
        if len(out) < 2 or not out[1]:
            return
        key, (tab, pane, kind, _, line) = out[0], out[1].split('\t', 4)
        snap = snapshot()
        info = next(t for t in snap['tabs'] if t['tab_id'] == tab)
        if key == 'f8':  # right after it, in its folder
            cwd = next(p.get('foreground_cwd') or p['cwd'] for p in snap['panes'] if p['pane_id'] == pane)
            at = [t['tab_id'] for t in tabs_of(snap, info['workspace_id'])].index(tab)
            new = rpc('tab.create', workspace_id=info['workspace_id'], cwd=cwd, focus=False)['tab']['tab_id']
            rpc('tab.move', tab_id=new, insert_index=at + 1)
            return jump(new)
        if key == 'f2':
            ask = ['bash', '-c', 'read -r -e -i "$1" -p "rename tab: " n && printf %s "$n"', '_',
                   split_label(info['label'])[0]]
            new = subprocess.run(ask, stdout=subprocess.PIPE, text=True).stdout
            if new:
                rpc('tab.rename', tab_id=tab, label=new)
            continue
        if key == 'alt-m':
            moved = move(snap, info)
            if moved:
                return jump(moved)
            continue
        jump(tab)
        if main_pane(snap, tab) != pane:
            rpc('pane.focus', pane_id=pane)  # another half of a split: this one does move every terminal
        if kind == 'X':
            scroll_to(pane, line)
        return


def move(snap, tab):
    """Alt-M: to another workspace or a new one. Returns the tab to follow, when its old workspace is gone."""
    t = theme()
    home = tab['workspace_id']
    lines = []
    for ws in snap['workspaces']:
        if ws['workspace_id'] != home:
            names = [split_label(x['label'])[0] for x in tabs_of(snap, ws['workspace_id'])]
            lines.append(f"{ws['workspace_id']}\t{t['C_SES']}{ws['label']}{t['C_OFF']}  "
                         f"{t['C_FG']}{len(names)}{t['C_OFF']}  {t['C_DIM']}{' · '.join(names)}{t['C_OFF']}")
    lines.append(f"+new\t{t['C_KEY']}+ new session{t['C_DIM']}  type a name, or leave blank{t['C_OFF']}")
    status, out = fzf(lines, '--print-query', '--prompt=  ', '--with-nth=2', '--bind=alt-m:abort',
                      header(enter='move', esc='back'))
    if status > 1:
        return None
    query, pick = out[0], out[1].split('\t')[0] if len(out) > 1 else ''
    name, auto = split_label(tab['label'])
    label = {} if auto else {'label': name}
    if pick in ('', '+new'):
        dest = {'type': 'new_workspace', **({'label': query} if query else {}), **{f'tab_{k}': v for k, v in label.items()}}
    else:
        dest = {'type': 'new_tab', 'workspace_id': pick, **label}
    first, *others = [p['pane_id'] for p in snap['panes'] if p['tab_id'] == tab['tab_id']]
    moved = rpc('pane.move', pane_id=first, destination=dest, focus=False)['move_result']['pane']
    for pane in others:  # shortcut: a split tab arrives as columns, layout.export/apply would keep its shape
        rpc('pane.move', pane_id=pane, focus=False,
            destination={'type': 'tab', 'tab_id': moved['tab_id'], 'split': 'right'})
    return moved['tab_id'] if len(tabs_of(snap, home)) == 1 else None


# --- F12 F ---
HINT = re.compile(r'''https?://[^\s"'<>)\]]+ | \b[\w.+-]+@[\w-]+\.[\w.-]+\b | (?<![\w/.~-])(?:~|\.{1,2})?(?:/[\w.@+-]+)+/?
    | (?<![\w/.-])[\w.@+-]+(?:/[\w.@+-]+)+ | \b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b
    | \b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b | \b(?=[a-f]*\d)[0-9a-f]{7,64}\b''', re.X)


def hints():
    text = rpc('pane.read', pane_id=os.environ['HERDR_ACTIVE_PANE_ID'], source='visible')['read']['text']
    found = list(dict.fromkeys(reversed(HINT.findall(text))))
    if not found:
        return toast('Nothing to copy on this screen')
    _, out = fzf(found, '--no-sort', '--prompt=copy  ', '--bind=load:jump-accept', '--jump-labels=asdfghjklqwertyuiopzxcvbnm',
                 header(letter='copies', esc='type to search'))
    if out[0]:
        copy(out[0])


def copy(text):
    with open('/dev/tty', 'w') as t:
        t.write(f'\033]52;c;{base64.b64encode(text.encode()).decode()}\a')
    if os.environ.get('WSL_DISTRO_NAME'):  # the terminal may not take OSC 52
        subprocess.run(['/mnt/c/Windows/System32/clip.exe'], input=text.encode('utf-16'), check=False)
    toast(f'Copied {cut(text, 60)}')


def show_rows(query=''):
    for row in tab_rows(query):
        print(row)


def test():
    assert translate(b'\x1b[5;5~') == [PREV] and translate(b'\x1b[6;5~') == [NEXT]
    assert translate(b'\x1b[6;6~') == [b'\x1b[19;8~'] and translate(b'\x1b[5;134:1~') == [b'\x1b[18;8:1~']
    assert translate(b'\x1b[5~') == [b'\x1b[5~'] and translate(b'\x1b[5;2~') == [b'\x1b[5;2~']
    assert translate(b'\x1b9') == [b'\x1b1', PREV] and translate(b'a\x1b9b') == [b'a\x1b9b']
    assert translate(b'\x1b[5;3~') == translate(b'\x1b[5;131:2~' * 2) == [b'\x1b[18~', b'\x1b[5~']
    assert split_label('3') == ('3', True) and split_label('logs') == ('logs', False)
    assert split_label(box(12) + AUTO + 'zsh' + ACTIVE) == ('zsh', True)
    assert split_label(box(2) + ' my tab') == ('my tab', False)
    assert wanted('Hello world', ['hello', '!foo']) and not wanted('hello', ['Hello']) and not wanted('ab', ['!a'])
    row = line(20, cells('#[range=user|new,bold]ab#[norange]'), cells('#[fg=#0000ff]日本'), cells('#[default]yz'))
    assert ''.join(c for c, _, _ in row) == 'ab      日本      yz' and row[1] == ('b', '1', 'new') and len(row) == 20
    assert '\033[0;38;2;0;0;255m日本\033[0m' in paint(row) and cells('#[fg=#zz]a#[fg=]') == [('a', '', '')]
    for width in range(60):
        assert len(line(width, cells('left'), cells('日本日本'), cells('right'))) == width
    b = Bar('')
    assert struct.unpack('4H', b.resize(30, 120, 1200, 600)) == (28, 120, 1200, 560) and b.draw()
    at = [action for _, _, action in b.bottom].index('close') + 1
    assert b.mouse(b'\x1b[<0;%d;30M' % at) == (b'', CLICK['close']) and b.mouse(b'\x1b[<0;9;5m') == (b'', b'')
    assert b.mouse(b'x\x1b[<0;9;28M') == (b'x\x1b[<0;9;28M', b'') and b.mouse(b'\x1b[<32;9;30M') == (b'\x1b[<32;9;28M', b'')
    assert b.wait() == 1 and not b.passed(b'\x1b[?1049h\x1b[?2026l') and b.wait() == 0
    assert HINT.findall('see https://a.b/c?d=1 or /etc/hosts, 10.0.0.1:80 at 1a2b3c4 in src/x.py') == \
        ['https://a.b/c?d=1', '/etc/hosts', '10.0.0.1:80', '1a2b3c4', 'src/x.py']


COMMANDS = {'launch': launch, 'labels': labels, 'close': close, 'confirm': confirm, 'swap': swap, 'breakout': breakout, 'save': save, 'log': log,
            'tabs': tabs, 'rows': show_rows, 'preview': preview, 'close-in-list': close_in_list, 'hints': hints, 'test': test}
if __name__ == '__main__':
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    COMMANDS[sys.argv[1]](*sys.argv[2:])
