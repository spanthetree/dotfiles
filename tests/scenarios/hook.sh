# shellcheck shell=bash  # sourced by tests/lib.sh
# The repo's pre-commit hook (.githooks/pre-commit): blocks personal patterns, emails and secrets; lets the rest
# through. The test data is put together at run time, so this file trips neither the hook nor gitleaks.
step "gitleaks, as packages.yaml installs it"
mkdir -p ~/.local/bin
pick gitleaks
pk
ok "gitleaks installed" command -v gitleaks

cd /d || exit 1
git config --local core.hooksPath .githooks
git config user.name test && git config user.email "test@users.noreply.github.com"
try() { git add -A && git commit -q -m test; }   # try: commit what's staged
reset() { git reset -q --hard HEAD; }
git add -A && git commit -q --no-verify -m baseline   # the copy may carry uncommitted work: start from a clean tree

step "a clean change goes through"
echo "plain line" >> docs/faq.md
ok "committed" try

step "an email is stopped"
echo "contact: someone@""corp.test" >> docs/faq.md
no "blocked" try; reset
echo "Commits use spanthetree <spanthetree@users.noreply.github.com>" >> docs/faq.md
ok "noreply addresses pass" try

step "your own patterns are stopped"
mkdir -p ~/.config/dotfiles
printf '# my things\nmegacorp\\.internal\nbuild-host-[0-9]+\n' >| ~/.config/dotfiles/private-patterns
echo "ssh build-host-42" >> docs/faq.md
no "blocked (hostname pattern)" try; reset
echo "see wiki.MegaCorp.internal" >> docs/faq.md
no "blocked (case-insensitive)" try; reset

step "a secret is stopped (gitleaks)"
tok=ghp_$(head -c 400 /dev/urandom | tr -dc 'A-Za-z0-9' | head -c 36)
echo "token = \"$tok\"" >> docs/faq.md
no "blocked" try; reset

step "--no-verify still works (for a checked false alarm)"
echo "contact: someone@""corp.test" >> docs/faq.md
git add -A
ok "committed with --no-verify" git commit -q --no-verify -m test

step "reserved addresses pass"
echo "t@""example.invalid, me@""host.example" >> docs/faq.md
ok "committed" try

step "other public repos: repo-setup turns the same check on, and off"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t
w=$(mktemp -d); git init -q -b main "$w"; printf '#!/bin/sh\n' >"$w/install.sh"; chmod +x "$w/install.sh"
git -C "$w" add -A; git -C "$w" commit -qm x
mkdir -p /srv/tester; git clone -q --bare "$w" /srv/tester/pub.git
git config --global url./srv/tester/.insteadOf https://github.com/tester/
mkdir -p ~/Software/github.com/tester; P=~/Software/github.com/tester/pub
git clone -q https://github.com/tester/pub.git $P
rs() { linux/repo-setup "$1" tester/pub; }
no "off at first, and reported" rs hooked
rs install
ok "on" rs hooked
echo "ssh build-host-42" >$P/a; git -C $P add a
no "a private pattern is stopped there" git -C $P commit -qm a
echo "fine" >$P/a; git -C $P add a
ok "a clean change goes through" git -C $P commit -qm a
rs uninstall
no "off again" git -C $P config --local --get-regexp 'hookspath'
git -C $P config core.hooksPath mine; rs install; rs uninstall
ok "hooks of its own: left alone" test "$(git -C $P config core.hooksPath)" = mine
git -C $P config --unset core.hooksPath; printf '#!/bin/sh\n' >$P/.git/hooks/pre-commit
rs install
no "  a hook file too" git -C $P config core.hooksPath
ok "  and not reported" rs hooked
