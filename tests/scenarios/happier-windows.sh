# shellcheck shell=bash
# Upgrades must still honor the uninstall command recorded by the old manifest.
no "no desktop packages" grep -Eq '^  - name: happier-app' packages.yaml
yaml <<'YAML'
linux: []
YAML
mkdir -p /tmp/bin /tmp/win/Happier /mnt/c "$STATE"
touch /tmp/win/Happier/{happier-desktop,uninstall}.exe
printf '#!/bin/sh\necho /tmp/win\n' >/tmp/bin/cmd.exe
printf '#!/bin/sh\necho "$1"\n' >/tmp/bin/wslpath
cat >/tmp/bin/powershell.exe <<'SH'
#!/bin/sh
d=/tmp/win/Happier
case "$*" in
  *CurrentVersion*Run*uninstall.exe*) rm -r "$d" ;;
  *) exit 1 ;;
esac
SH
chmod +x /tmp/bin/*
export PATH=/tmp/bin:$PATH
pk --yes
ok "unmanaged Windows copy stays" test -f /tmp/win/Happier/happier-desktop.exe
cat > "$STATE/linux.json" <<'JSON'
{"happier-app-windows":{"kind":"script","uninstall":"\"$DOT/linux/happier-windows-app\" uninstall"}}
JSON
pk --yes
no "previously managed copy removed" test -e /tmp/win/Happier
no "old record removed" recorded happier-app-windows
