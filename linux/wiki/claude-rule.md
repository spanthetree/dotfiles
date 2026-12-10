# Project wikis

Repos under `~/Software` can be tracked in a project wiki (dotfiles' `wiki` command, routes in
`~/.config/dotfiles/wikis`). Hooks tell a session about the wiki item when it starts in a tracked repo, or when a
prompt names one. When neither happened and the work turns to a repo under `~/Software` anyway (you `cd` into one,
or the user points you at its files), run `wiki of <path>`. If it prints an item, do what it says: the wiki's
`start` operation first, the item's pages kept current as you work, and its `handoff` operation when the work is
done or the user wraps up. Several repos in one session: each gets its own handoff.

Don't commit or push a wiki unless the user asks.
