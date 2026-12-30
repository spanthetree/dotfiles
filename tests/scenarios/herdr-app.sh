# shellcheck shell=bash  # sourced by tests/lib.sh
# The Herdr app's layout and theme (linux/install.sh configure_herdr_app). Windows' side is a stub: cmd.exe and
# wslpath give a made-up user folder; other variables are unset (cmd.exe then prints them as written).
mkdir -p /tmp/bin /tmp/win
printf '#!/bin/sh\ncase $2 in *USERPROFILE*) echo /tmp/win ;; *) echo "${2#echo }" ;; esac\n' >/tmp/bin/cmd.exe
printf '#!/bin/sh\nfor a; do :; done; echo "$a"\n' >/tmp/bin/wslpath
chmod +x /tmp/bin/*
mkdir -p /mnt/c
export PATH=/tmp/bin:$PATH
app=/tmp/win/.config/herdr-app
# WSL is read from /proc/version, which a container shares with its host: say yes everywhere
sed -i 's|^is_wsl() .*|is_wsl() { true; }|' linux/install.sh

step "no app"
./install.cmd --no-packages --no-fx </dev/null
no "nothing written" test -e "$app"

step "the app is there"
mkdir -p $app/layouts $app/themes
echo '{"zoom": 1.2}' >$app/settings.json
./install.cmd --no-packages --no-fx </dev/null
ok "layout copied" cmp windows/herdr-app/layout.json $app/layouts/dotfiles.json
ok "theme copied" cmp windows/herdr-app/theme.json $app/themes/dotfiles.json
ok "the layout uses that theme" grep -q '"theme": "dotfiles"' $app/layouts/dotfiles.json
ok "settings untouched" test "$(cat $app/settings.json)" = '{"zoom": 1.2}'

step "an edited copy is replaced, and kept"
echo '{"edited": 1}' >$app/layouts/dotfiles.json
./install.cmd --no-packages --no-fx </dev/null
ok "layout back" cmp windows/herdr-app/layout.json $app/layouts/dotfiles.json
ok "the edit backed up" eval 'grep -q edited ~/.dotfiles-backup/*/herdr-app-layout.json'

step "--uninstall"
echo '{}' >$app/layouts/mine.json
./install.cmd --uninstall --yes --no-fx </dev/null
no "layout and theme gone" test -e $app/layouts/dotfiles.json -o -e $app/themes/dotfiles.json
ok "the user's own files stay" test -f $app/layouts/mine.json -a -f $app/settings.json
