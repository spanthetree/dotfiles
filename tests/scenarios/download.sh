# shellcheck shell=bash  # sourced by tests/lib.sh
# packages.py's downloads (fetch): a dropped connection mid-download (errno 104, as a TLS-inspecting proxy did to a
# 62 MB release) is retried and resumed. A local server cuts the first response short with a reset.
step "a server that resets the connection partway through"
cat >/tmp/server.py <<'PY'
import http.server, socket, struct, sys
BODY = bytes(range(256)) * 20000  # ~5 MB
hits = {'resume': 0, 'norange': 0}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        name = self.path.strip('/')
        if name == 'missing':
            self.send_error(404); return
        hits[name] = hits.get(name, 0) + 1
        rng = self.headers.get('Range')
        start = int(rng.split('=')[1].rstrip('-')) if rng and name == 'resume' else 0
        self.send_response(206 if start else 200)
        self.send_header('Content-Length', str(len(BODY) - start))
        self.end_headers()
        if hits[name] == 1:  # first try: 1 MB, then a reset (RST, as a proxy does)
            self.wfile.write(BODY[start:start + 1_000_000]); self.wfile.flush()
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
            self.connection.close(); return
        self.wfile.write(BODY[start:])
http.server.ThreadingHTTPServer(('127.0.0.1', 8765), H).serve_forever()
PY
/usr/bin/python3 -I /tmp/server.py &
sleep 1
fetch() { /usr/bin/python3 -I -c "import sys; sys.path.insert(0, 'linux'); import packages
sys.stdout.buffer.write(packages.fetch('http://127.0.0.1:8765/$1', pause=0.1))"; }
expect=$(/usr/bin/python3 -I -c "import hashlib; print(hashlib.sha256(bytes(range(256)) * 20000).hexdigest())")

step "the reset happens"
no "one try alone fails" eval "/usr/bin/python3 -I -c \"import sys; sys.path.insert(0, 'linux'); import packages; packages.fetch('http://127.0.0.1:8765/single', tries=1)\" 2>/dev/null"

step "resumed where it stopped"
ok "complete and intact" test "$(fetch resume | sha256sum | cut -d' ' -f1)" = "$expect"
step "a server that ignores the range: started over"
ok "complete and intact" test "$(fetch norange | sha256sum | cut -d' ' -f1)" = "$expect"
step "a 404 fails at once"
t0=$SECONDS
no "fails" eval "fetch missing 2>/dev/null"
ok "without retrying" test $((SECONDS - t0)) -lt 3
