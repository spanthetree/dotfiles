# shellcheck shell=bash
# Use a local dummy package for the upgrade path, without downloading the desktop app.
yaml <<'YAML'
linux: []
YAML
mkdir -p /tmp/old/DEBIAN "$STATE"
printf 'Package: happier\nVersion: 0.0.1\nArchitecture: amd64\nMaintainer: test\nDescription: test\n' >/tmp/old/DEBIAN/control
dpkg-deb -b /tmp/old /tmp/old.deb >/dev/null
dpkg -i /tmp/old.deb >/dev/null
pk --yes
ok "unmanaged Linux copy stays" apt_has happier

linux/apt-deps own happier
cat > "$STATE/linux.json" <<'JSON'
{"happier-app":{"kind":"script","uninstall":"\"$DOT/linux/apt-deps\" remove happier"}}
JSON
pk --yes
no "previously managed copy removed" apt_has happier
no "old record removed" recorded happier-app
