# shellcheck shell=sh
# Sourced by zshenv (every zsh) and linux/install.sh. On a network that re-signs HTTPS, the installer adds the
# certificates Windows trusts to the system store (dotfiles-windows-*.crt). Tools with their own built-in list
# (uv, Node, the AWS CLI, pip, Python builds) don't read that store: point them at it. Elsewhere this does nothing.
for _tls_crt in /usr/local/share/ca-certificates/dotfiles-windows-*.crt; do
  [ -e "$_tls_crt" ] || break
  export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt  # OpenSSL, Python, Ruby, and Rust tools (mise, rustup)
  export REQUESTS_CA_BUNDLE="$SSL_CERT_FILE" PIP_CERT="$SSL_CERT_FILE" AWS_CA_BUNDLE="$SSL_CERT_FILE"
  export NODE_EXTRA_CA_CERTS="$SSL_CERT_FILE" UV_SYSTEM_CERTS=1 UV_NATIVE_TLS=1  # uv: the new name, then the old
  break
done
unset _tls_crt
