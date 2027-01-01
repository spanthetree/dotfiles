# shellcheck shell=bash
track_fixture
check() { linux/repo-setup upstream dotfiles /d > /tmp/result; }
ok "clean" check
echo local > extra
no "untracked" check
ok "says why" grep -q 'uncommitted' /tmp/result
git add extra
git -c user.name=test -c user.email=t@t commit -qm local
no "ahead" check
ok "exact count" grep -q '1 ahead, 0 behind' /tmp/result
git clone -q /tmp/dotfiles.git /tmp/peer
git -C /tmp/peer -c user.name=test -c user.email=t@t commit -q --allow-empty -m peer
git -C /tmp/peer push -q
no "changed before fetch" check
ok "unknown history" grep -q 'upstream differs' /tmp/result
git fetch -q
no "diverged" check
ok "both counts" grep -q '1 ahead, 1 behind' /tmp/result
git remote set-url origin /tmp/missing.git
no "unreachable" check
ok "not reported as current" grep -q 'upstream unknown' /tmp/result
git switch -q --detach
no "detached" check
ok "detached named" grep -q 'detached' /tmp/result
