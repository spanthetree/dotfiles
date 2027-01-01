# shellcheck shell=bash  # sourced by tests/lib.sh
# Happier's Windows app from WSL (linux/happier-windows-app), with stand-ins for Windows: its real install and uninstall
# run in CI's Windows job
sed -i "/^def is_wsl/,/^$/c def is_wsl(): return True\n" linux/packages.py
mkdir -p /tmp/bin /tmp/win/Temp /mnt/c
printf '#!/bin/sh\necho /tmp/win\n' >/tmp/bin/cmd.exe
printf '#!/bin/sh\necho "$1"\n' >/tmp/bin/wslpath
cat >/tmp/bin/powershell.exe <<'SH'
#!/bin/sh
d=/tmp/win/Happier
case "$*" in
  *'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'*) touch /tmp/run-key ;;
  *uninstall.exe*) test -f /tmp/run-key || exit 1; rm -r $d ;;
  *happier-ui-desktop-windows*) mkdir -p $d; touch $d/happier-desktop.exe $d/uninstall.exe ;;
esac
SH
chmod +x /tmp/bin/*
export PATH=/tmp/bin:$PATH
pick happier-app happier-app-windows

step "WSL: the Windows app"
pk
ok "installed" test -e /tmp/win/Happier/happier-desktop.exe
ok "recorded" recorded happier-app-windows
no "not the Linux one" apt_has happier
no "no download left" compgen -G '/tmp/win/Temp/*'

step "uninstall"
pk --purge --yes
no "gone" test -e /tmp/win/Happier
