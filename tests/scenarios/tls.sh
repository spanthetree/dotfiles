# shellcheck shell=bash  # sourced by tests/lib.sh
# TLS inspection (linux/install.sh trust_windows_root): a local "github.com" whose certificate comes from a made-up
# root through an intermediate, sending only its own certificate (as some proxies do). Windows' side (powershell.exe
# running windows/tls-root.ps1) is a stub that prints the intermediate and the root.
step "a network that re-signs HTTPS"
apt-get install -y -qq openssl zsh >/dev/null 2>&1
# uv (its own certificate list, as reported on a real inspected network), installed before github.com is faked
curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh >/dev/null 2>&1
# tealdeer's release binary (its pages come from github.com), with and without the repo's config
mkdir -p ~/.local/bin
curl -fsSL -o ~/.local/bin/tldr "https://github.com/tealdeer-rs/tealdeer/releases/latest/download/tealdeer-linux-$(uname -m)-musl"
chmod +x ~/.local/bin/tldr
tldr_tls() { TEALDEER_CONFIG_DIR=$1 TEALDEER_CACHE_DIR=/tmp/tldr-cache ~/.local/bin/tldr --update 2>&1 || true; }
uv_tls() { echo nothing-here | ~/.local/bin/uv pip compile - --no-cache --python /usr/bin/python3 --index-url https://github.com/simple/ 2>&1 || true; }
mkdir -p /tmp/tls && cd /tmp/tls || exit 1
ca='basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n'
openssl req -x509 -newkey rsa:2048 -nodes -keyout root.key -out root.pem -days 2 -subj '/CN=Test Inspection Root' \
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout int.key -out int.csr -subj '/CN=Test Inspection Intermediate' 2>/dev/null
openssl x509 -req -in int.csr -CA root.pem -CAkey root.key -CAcreateserial -out int.pem -days 2 \
  -extfile <(printf "$ca") 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr -subj '/CN=github.com' 2>/dev/null
openssl x509 -req -in leaf.csr -CA int.pem -CAkey int.key -CAcreateserial -out leaf.pem -days 2 \
  -extfile <(printf 'subjectAltName=DNS:github.com\nextendedKeyUsage=serverAuth\n') 2>/dev/null
echo '127.0.0.1 github.com' >>/etc/hosts
openssl s_server -quiet -accept 443 -cert leaf.pem -key leaf.key -www >/dev/null 2>&1 &
sleep 1
cd /d || exit 1
rc=0; curl -sS -o /dev/null https://github.com 2>/dev/null || rc=$?
ok "github.com not verified before (curl exit 60)" test "$rc" = 60

step "the installer trusts what Windows trusts"
# shellcheck disable=SC2034  # used by the installer's code below
DOT=/d PKG_FLAGS=(--yes)
eval "$(sed -n '/^TLS_DIR=/,/^}/p' linux/install.sh)"   # TLS_DIR, TLS_SPLIT, trust_windows_root
is_wsl() { true; }
have() { [[ $1 == powershell.exe ]] || command -v "$1" >/dev/null; }
wslpath() { echo 'C:\dotfiles\windows\tls-root.ps1'; }
powershell.exe() { cat /tmp/tls/int.pem /tmp/tls/root.pem | sed 's/$/\r/'; }  # as Windows prints it: CRLF
log() { echo "  › $*"; }
warn() { echo "  ▲ $*"; }
out=$(trust_windows_root 2>&1); echo "$out"
ok "showed what it trusts" grep -q 'Test Inspection Root' <<<"$out"
ok "one file per certificate" test -f "$TLS_DIR/dotfiles-windows-1.crt" -a -f "$TLS_DIR/dotfiles-windows-2.crt"
no "no CRs in them" grep -q $'\r' "$TLS_DIR"/dotfiles-windows-*.crt
ok "github.com verified now" curl -sS -o /dev/null https://github.com
out=$(trust_windows_root 2>&1)
ok "a second run does nothing" test -z "$out"

step "tools with their own certificate list (linux/tls-env.sh)"
env -u SSL_CERT_FILE -u UV_SYSTEM_CERTS -u UV_NATIVE_TLS bash -c "$(declare -f uv_tls); uv_tls" >/tmp/uv-before
cat /tmp/uv-before
ok "uv alone: certificate error" grep -qi 'certificate' /tmp/uv-before
ln -sf /d/linux/zsh/zshenv ~/.zshenv
ok "zsh sets them (zshenv)" test "$(zsh -c 'echo $UV_SYSTEM_CERTS $SSL_CERT_FILE')" = '1 /etc/ssl/certs/ca-certificates.crt'
. linux/tls-env.sh
uv_tls >/tmp/uv-after; cat /tmp/uv-after
no "uv with them: past TLS" grep -qi 'certificate' /tmp/uv-after
mkdir -p /tmp/tldr-default && tldr_tls /tmp/tldr-default >/tmp/tldr-before; cat /tmp/tldr-before
ok "tealdeer's own certificate list: certificate error" grep -qE 'InvalidCertificate|UnknownIssuer' /tmp/tldr-before
tldr_tls /d/linux/tealdeer >/tmp/tldr-after; cat /tmp/tldr-after
no "tealdeer with the repo's config (system certificates): past TLS" grep -qE 'InvalidCertificate|UnknownIssuer' /tmp/tldr-after
# the installer's own step (packages.yaml), as on a first install: ~/.config/tealdeer not linked yet
post=$(/usr/bin/python3 -I -c "import yaml; print(next(p['post'] for p in yaml.safe_load(open('/repo/packages.yaml'))['linux'] if isinstance(p, dict) and p.get('name') == 'tldr'))")
DOT=/d bash -c "$post" >/tmp/tldr-post 2>&1 || true; cat /tmp/tldr-post
no "packages.yaml's tldr step: past TLS before the config is linked" grep -qE 'InvalidCertificate|UnknownIssuer' /tmp/tldr-post

step "--uninstall removes them"
eval "$(sed -n '/^  if compgen -G "\$TLS_DIR/,/^  fi$/p' linux/install.sh)"
no "files gone" compgen -G "$TLS_DIR/dotfiles-windows-*.crt"
rc=0; curl -sS -o /dev/null https://github.com 2>/dev/null || rc=$?
ok "github.com not verified again" test "$rc" = 60
ok "zsh no longer sets them" test -z "$(env -u UV_SYSTEM_CERTS zsh -c 'echo ${UV_SYSTEM_CERTS-}')"
