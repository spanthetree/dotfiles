# shellcheck shell=bash  # sourced by tests/lib.sh
# Happier's desktop app (packages.yaml), the real one. On Windows: happier-windows.sh
sed -i "/^def is_wsl/,/^$/c def is_wsl(): return False\n" linux/packages.py   # a container shares /proc/version with its host
pick happier-app

step "no desktop: no app"
env -u XDG_CURRENT_DESKTOP -u DISPLAY -u WAYLAND_DISPLAY /usr/bin/python3 -I linux/packages.py linux
no "not installed" apt_has happier

step "desktop: the app"
export XDG_CURRENT_DESKTOP=test
pk
ok "installed" apt_has happier
ok "recorded" recorded happier-app
ok "in the app menu" test -f /usr/share/applications/Happier.desktop
ok "no library missing" eval '! ldd /usr/bin/happier-desktop | grep "not found"'

step "an older one is updated"
v=$(dpkg-query -W -f='${Version}' happier)
mkdir -p /tmp/old/DEBIAN
printf 'Package: happier\nVersion: 0.0.1\nArchitecture: amd64\nMaintainer: test\nDescription: test\n' >/tmp/old/DEBIAN/control
dpkg-deb -b /tmp/old /tmp/old.deb >/dev/null
dpkg --force-downgrade -i /tmp/old.deb >/dev/null 2>&1
pk
ok "back to $v" test "$(dpkg-query -W -f='${Version}' happier)" = "$v"

step "uninstall"
pk --purge --yes
no "gone" apt_has happier
