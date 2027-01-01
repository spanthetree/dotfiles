# shellcheck shell=bash  # sourced by tests/lib.sh
# Happier's CLI (packages.yaml), the real one. Its desktop app: happier-app.sh
rc=(~/.zshrc ~/.zprofile ~/.bashrc ~/.profile)
touch "${rc[@]}"; before=$(cat "${rc[@]}" | sha256sum)
pick happier

step "install"
pk
ok "runs" happier --version
ok "recorded" recorded happier
ok "shell files untouched" test "$(cat "${rc[@]}" | sha256sum)" = "$before"
no "no daemon service" compgen -G "$HOME/.config/systemd/user/happier*"

step "uninstall"
echo mine >~/.happier/mine
pk --purge --yes
no "gone" test -e ~/.local/bin/happier -o -e ~/.happier/cli
ok "what it keeps in ~/.happier stays" test -f ~/.happier/mine
ok "shell files untouched" test "$(cat "${rc[@]}" | sha256sum)" = "$before"
