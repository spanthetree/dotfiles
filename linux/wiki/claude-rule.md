# Project wikis

Repos under `~/Software` can be tracked in a project wiki (dotfiles' `wiki` command, routes in
`~/.config/dotfiles/wikis`). Hooks tell a session about the wiki item when it starts in a tracked repo, or when a
prompt names one. When neither happened and the work turns to a repo under `~/Software` anyway (you `cd` into one,
or the user points you at its files), run `wiki of <path>`. If it prints an item, do what it says: the wiki's
`start` operation first, the item's pages kept current as you work, and its `handoff` operation when the work is
done or the user wraps up. Several repos in one session: each gets its own handoff.

Every wiki's schema is two files: the shared one, `~/.config/dotfiles/wiki-schema.md` (operations, page kinds,
frontmatter, rules), then the wiki's own `CLAUDE.md`, which wins where they differ. Read both before changing a
wiki's pages. A convention for every wiki goes in the shared file (dotfiles' `linux/wiki/schema.md`); one for a
single wiki goes in its `CLAUDE.md`.

In any wiki:

- No secrets in it: name where a secret lives, never its value.
- Each wiki keeps to its own kind of content (work or personal). Never copy one wiki's content into another, or into
  a public repo such as dotfiles.
- Code lives in its repos, on a branch named after the item's folder, never in the wiki. Record the branch and PRs
  on the item.
- Don't commit or push a wiki unless the user asks.
