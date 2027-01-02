# shellcheck shell=bash  # sourced by tests/lib.sh
# The Herdr app and its layout (linux/install.sh configure_herdr_app, packages.yaml). First on Linux, with the real app.
# Then under WSL with a stub for Windows: its real install and uninstall run in CI's Windows job.
# WSL is read from /proc/version, which a container shares with its host: $wsl decides instead
wsl_is() {
  sed -i "s|^is_wsl() .*|is_wsl() { $1; }|" linux/install.sh
  sed -i "/^def is_wsl/,/^$/c def is_wsl(): return ${1^}\n" linux/packages.py
}
run() { ./install.cmd --no-packages --no-fx </dev/null; }

apt-get install -y -qq jq >/dev/null 2>&1
wsl_is false
app=~/.config/herdr-app
mod=mods/claude-rc
pick herdr-app

step "Linux: no desktop, no app"
env -u XDG_CURRENT_DESKTOP -u DISPLAY -u WAYLAND_DISPLAY /usr/bin/python3 -I linux/packages.py linux
run
no "not installed" test -e ~/.local/bin/herdr-app
no "nothing written" test -e $app

step "Linux desktop: the app, then its layout before its first start"
export XDG_CURRENT_DESKTOP=test
pk
ok "installed" test -x ~/.local/bin/herdr-app
ok "recorded" recorded herdr-app
ok "in the app menu" test -f ~/.local/share/applications/herdr-app.desktop
run
ok "layout copied" cmp linux/herdr-app/layout.json $app/layouts/dotfiles.json
ok "theme copied" cmp linux/herdr-app/theme.json $app/themes/dotfiles.json
ok "mod copied" diff -r -x sessions.py linux/herdr-app/$mod $app/$mod
ok "shared scanner copied" cmp linux/agents/sessions.py $app/$mod/sessions.py
ok "keys copied" cmp linux/herdr-app/keys.json $app/keys.json
ok "theme and gaps set" jq -e '.theme == "dotfiles" and .layouts.main.pane_gaps == "8"' $app/settings.json
ok "layout shown" jq -e '.layout == "dotfiles"' $app/shared.json
ok "the layout uses that theme" grep -q '"theme": "dotfiles"' $app/layouts/dotfiles.json
ok "the layout shows the mod" grep -q '"mod": "claude-rc"' $app/layouts/dotfiles.json

step "an edited copy is replaced, and kept"
echo '{"edited": 1}' >|$app/layouts/dotfiles.json
echo '// edited' >>$app/$mod/main.js
echo '{"global": {}}' >|$app/keys.json
echo '{"zoom": 1.2, "theme": "mine"}' >|$app/settings.json
echo '{"layout": "main", "x": 1}' >|$app/shared.json
run
ok "layout back" cmp linux/herdr-app/layout.json $app/layouts/dotfiles.json
ok "mod back" cmp linux/herdr-app/$mod/main.js $app/$mod/main.js
ok "keys back" cmp linux/herdr-app/keys.json $app/keys.json
ok "zoom and a chosen theme stay" jq -e '.zoom == 1.2 and .theme == "mine"' $app/settings.json
ok "a chosen layout stays" jq -e '.layout == "main" and .x == 1' $app/shared.json
ok "the edits backed up" eval 'grep -q edited ~/.dotfiles-backup/*/herdr-app-layout.json && grep -q edited ~/.dotfiles-backup/*/herdr-app-main.js'

step "Linux: --uninstall"
echo '{}' >|$app/layouts/mine.json
./install.cmd --uninstall --yes --no-fx </dev/null
no "app gone" test -e ~/.local/bin/herdr-app -o -e ~/.local/share/herdr-app -o -e ~/.local/share/applications/herdr-app.desktop
no "layout, theme and mod gone" test -e $app/layouts/dotfiles.json -o -e $app/themes/dotfiles.json -o -e $app/$mod
ok "the user's own files stay" test -f $app/layouts/mine.json
ok "the earlier keys are back" jq -e '.global == {}' $app/keys.json
ok "a chosen theme stays" jq -e '.theme == "mine"' $app/settings.json
ok "herdr-core stays" test -x ~/.local/bin/herdr-core

# Windows' side: cmd.exe knows two folders, and prints other variables as written, as it does unset ones
wsl_is true
mkdir -p /tmp/bin /tmp/win /mnt/c
cat >/tmp/bin/cmd.exe <<'SH'
#!/bin/sh
case $2 in *USERPROFILE*) echo /tmp/win ;; *LOCALAPPDATA*) echo /tmp/win/local ;; *) echo "${2#echo }" ;; esac
SH
cat >/tmp/bin/powershell.exe <<'SH'
#!/bin/sh
d=/tmp/win/local/Programs/herdr-app
case "$*" in
  *app/install.ps1*) mkdir -p $d; touch $d/herdr-app.exe $d/uninstall.ps1 ;;
  *herdr-app*uninstall.ps1\ -Quiet) rm -r $d ;;
esac
SH
printf '#!/bin/sh\nfor a; do :; done; echo "$a"\n' >/tmp/bin/wslpath
chmod +x /tmp/bin/*
export PATH=/tmp/bin:$PATH
app=/tmp/win/.config/herdr-app
pick herdr-app herdr-app-windows

step "WSL: no app"
run
no "nothing written" test -e $app

step "WSL: the Windows app, then its layout"
pk
ok "installed" test -e /tmp/win/local/Programs/herdr-app/herdr-app.exe
ok "recorded" recorded herdr-app-windows
no "not the Linux one" test -e ~/.local/bin/herdr-app
run
ok "layout copied" cmp linux/herdr-app/layout.json $app/layouts/dotfiles.json
ok "theme copied" cmp linux/herdr-app/theme.json $app/themes/dotfiles.json
ok "mod copied" diff -r -x sessions.py linux/herdr-app/$mod $app/$mod
ok "shared scanner copied" cmp linux/agents/sessions.py $app/$mod/sessions.py

ok "keys copied" cmp linux/herdr-app/keys.json $app/keys.json
ok "layout shown" jq -e '.layout == "dotfiles"' $app/shared.json

step "WSL: --uninstall"
\rm -rf ~/.dotfiles-backup  # the Linux half's keys
jq '.zoom = 1.2' $app/settings.json >/tmp/s && cat /tmp/s >|$app/settings.json
./install.cmd --uninstall --yes --no-fx </dev/null
no "app gone" test -e /tmp/win/local/Programs/herdr-app
no "layout, theme and mod gone" test -e $app/layouts/dotfiles.json -o -e $app/themes/dotfiles.json -o -e $app/$mod
ok "settings stay, without ours" jq -e '.zoom == 1.2 and (has("theme") | not) and .layouts.main == {}' $app/settings.json
no "keys gone" test -e $app/keys.json
no "layout no longer chosen" grep -q dotfiles $app/shared.json
