# Development

## Versioning

Semantic versions as git tags (`vMAJOR.MINOR.PATCH`), each listed in [CHANGELOG.md](../CHANGELOG.md). New feature: minor. Fix: patch. Change that needs manual steps on existing machines: major.

Current version: `git -C ~/dotfiles describe --tags`

## Checks

CI runs all of these on every pull request and on `main` ([`.github/workflows/checks.yml`](../.github/workflows/checks.yml)).

- `tests/lint.sh`: the quick ones, in seconds: syntax of every script, shellcheck, `packages.yaml`, the Windows Terminal merge test, PowerShell parsing (with `pwsh`).
- `tests/run.sh`: the installer scenarios in [`tests/scenarios`](../tests/scenarios), each in a fresh `ubuntu:24.04` and `ubuntu:26.04` container (Docker). `tests/run.sh hook` runs one; `-i ubuntu:26.04` one image; `-j 2` two at a time (default: half the processors); `-v` shows everything. Covered: where the clone lives (ghq's tree or `~/dotfiles`) and `workon` finding it, the package lifecycle (apt, GitHub, script, tools, `--check`, removal, `--purge`), the apt removal rules and `apt-deps`, `private:` apps, record migrations, the whole installer (links, backups, `--check`, `--uninstall`), the project commands (`mkproject`, `workon` with project wikis and project-wiki's `wiki`, `getproject`, `rmproject`, `migrate-venv`, `cs`), the SSH defaults and `tun` (against a real sshd), the SecureCRT import and `ssh-open` (sample sessions with fake hosts), ssh passwords from 1Password (a stub `op`, password and keyboard-interactive logins), trusting a TLS-inspecting network's certificates in WSL (against a local server), downloads resuming after a dropped connection, the pre-commit hook, and the two repos of their own (`split`: the move from 8.x, ghq and fallback checkouts, pulls that never touch local work, uninstall; it clones them from GitHub). A new installer feature gets a scenario: see [`tests/lib.sh`](../tests/lib.sh) for the helpers.
- Windows installer helpers: `powershell -ExecutionPolicy Bypass -File windows\test_install.ps1`.
- Secrets: CI runs gitleaks over the whole history.

Edit [the shared scanner](../linux/agents/sessions.py) for session behavior. Byobu handles keys and tmux actions in `linux/byobu/bin/sidebar.py`. Herdr renders the scanner’s JSON in `linux/herdr-app/mods/claude-rc/main.js`. Open a fresh terminal for Byobu changes. Rerun the installer to refresh Herdr’s copy after changing either the scanner or its view.

For changes to project discovery or launch keys, run `tests/run.sh sidebar happier-sessions herdr-app`. The fixtures exercise SSH, idle repositories, native launch keys and relay results. The real CLI install and uninstall use `tests/run.sh happier`. Use `tests/run.sh happier-app happier-windows` for migration from managed desktop installs and `tests/run.sh upstream` for tracking-branch comparisons. Desktop clicks and phone control require separate manual checks.

## Privacy check before commits

The repo is public. `.githooks/pre-commit` (turned on by the installer: `core.hooksPath` in this clone) stops a commit that adds a secret gitleaks recognises, an email address (other than noreply and example ones), or a line matching one of your own patterns in `~/.config/dotfiles/private-patterns`: one extended regex per line, case-insensitive, `#` for comments. Put your name, email, hostnames, employer, internal domains and home IPs there. That file is never in the repo: it stays on your machine, or is a link to your private wiki's `dotfiles/private-patterns` ([`--env`](install.md#one-wiki-per-machine---env)). The same hook runs in the project-wiki and agents-dotfiles checkouts, which are public too; a checkout with hooks of its own is left alone. A checked false alarm: `git commit --no-verify`.
