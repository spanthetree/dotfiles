# Project wiki schema (shared)

The schema every project wiki shares, linked to `~/.config/dotfiles/wiki-schema.md` by the installer. A wiki's own
`CLAUDE.md` builds on it: read both, this one first. That file says what's particular to the wiki: its id format and
item types, where status comes from and its `sync` operation, its kinds of raw source, and any rules of its own.
Where the two disagree, the wiki's `CLAUDE.md` wins.

A wiki follows Andrej Karpathy's [LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f)
pattern: the owner curates sources and asks questions, Claude writes and maintains every wiki page, and the wiki
compounds instead of being re-derived on each question. Read the wiki's `index.md` first, then the pages it points to.

The schema co-evolves with the wikis: when a convention changes or a new one proves itself, update it in the same
change and log it in the wiki where it came up. A convention for every wiki goes here (in dotfiles); one for a single
wiki goes in its `CLAUDE.md`.

## The three layers

1. **Raw sources (`raw/`):** documents as received: session summaries, tracker snapshots, design docs, captures, chat
   threads, notes, images. Immutable: read them, never edit them after filing. They are the source of truth for what
   was said. A repo is a source too, but it isn't copied: its source page names the repo and the tag or commit read.
2. **The wiki:** markdown written and kept current by Claude. The owner reads it and rarely writes it.
3. **The schema:** this file and the wiki's `CLAUDE.md`.

## Page kinds

| Kind | Where | What |
|---|---|---|
| index | `index.md` | the catalog of every page, one line each, by kind; the projects and items section is generated |
| log | `log.md` | append-only timeline of ingests, syncs, queries, decisions, handoffs and lint passes |
| overview | `overview.md` | the synthesis across projects: the threads, how they connect, what's next |
| source | `sources/<raw-file-stem>.md` | one per raw source (or repo read): what it is, key takeaways, the pages it feeds |
| entity | `entities/<kebab-name>.md` | a person, tool, system, service, machine or account; `repos/<repo>.md` is the entity kind for code repos |
| concept | `concepts/<kebab-name>.md` | an idea, pattern or technique that spans pages |
| project | `projects/<folder>/<id>.md` | a project; `board.md` (generated), optional `hazards.md`, `decisions/` |
| item | `projects/<…>/items/<folder>/<id>.md` | a unit of work, with `handoff.md` and `notes.md` |
| decision | `projects/<…>/decisions/YYYY-MM-DD-<slug>.md` | ADR style: context, options, decision, consequences |

```
index.md  log.md  overview.md  items.tsv (generated)  tools/gen.py  docs/
raw/<project-id>/<kind>/<dated-name>        kinds: docs, captures, chat, assets, plus the wiki's tracker snapshots
sources/  entities/  concepts/  repos/
projects/<folder>/  <id>.md  board.md  hazards.md  decisions/  items/<folder>/{<id>.md,handoff.md,notes.md}
```

A folder is the id, or `<id>-<slug>`, as the wiki's `CLAUDE.md` says. Images from a source go in
`raw/<project-id>/assets/`.

## Frontmatter (every project and item page)

```yaml
---
id: <id>                 # unique across all wikis
type: <type>             # the wiki's CLAUDE.md lists them
title: "…"               # quoted
parent: <id>             # omit on top-level projects
phase: 0                 # optional, project-specific; board.md groups items by it
status: open             # open | in-progress | done | dropped | removed (repo gone: kept, out of items.tsv); a tracker's state wins when there is one
repo: <host>/<owner>/<repo>   # ghq path under ~/Software; omit when unknown or the work is in the wiki
other_repos: []          # optional: more repos the item changes (same branch name)
branch:                  # optional
prs: []                  # optional, URLs
depends_on: []           # ids
blocks: []               # ids
concepts: []             # concept page names
entities: []             # entity page names
updated: YYYY-MM-DD
---
```

A wiki adds its own fields (a tracker URL, say). Keep it flat: `key: value` and `[a, b]` lists only. `tools/gen.py`
reads it without a YAML library.

## Operations

The pattern's three operations, then the ones for tracking work.

- **ingest <source>:** one source at a time, with the owner involved.
  1. File it under `raw/<project-id>/<kind>/` with a dated name. Never edit it afterwards. (A repo: don't copy it;
     note the tag or commit read.)
  2. Read it, and tell the owner the key takeaways before writing anything; agree on what matters.
  3. Write its page in `sources/`. A source that came from a claude.ai artifact gives its link
     (`https://claude.ai/artifact/…`) and the version filed.
  4. Update every page it touches (often many): projects, items, decisions, hazards, entities, concepts, the
     overview. Where it contradicts an existing claim, say so on both pages and tell the owner; don't silently
     overwrite.
  5. Add new pages to `index.md` (run `python3 -I tools/gen.py` for projects and items), and append a log entry.
- **query <question>:** read `index.md` first, then the pages it points to; answer with links to the pages used.
  The answer can be a page, a comparison table, a mermaid or animated SVG diagram, or an artifact snapshot. If it's
  worth keeping, file it back as a concept, decision or overview change, add it to the index, and log it, so
  explorations compound. An artifact snapshot is always filed, like any other artifact (see Rules: artifacts).
- **lint:** a health check, run periodically or on request. Run `python3 -I tools/gen.py` first (it lists pages
  missing from the index). Then look for:
  - contradictions between pages, and claims a newer source (a newer release, say) has superseded;
  - orphans (no inbound links) and broken links;
  - artifacts filed in `raw/` whose source page lacks the claude.ai link to the original, and claude.ai artifact
    links anywhere in the wiki (the log included) with no raw copy, source page or index line;
  - concepts, entities or systems mentioned on several pages without a page of their own, and missing
    cross-references;
  - items whose status or `updated` is stale against their tracker or the repo, and repos in `ghq list` the wiki
    takes without a `repos/` page;
  - gaps a sync, a repo read or a web search could fill.

  Report, fix what's safe, suggest questions to investigate and sources to look for, and log the pass.
- **sync <project-id>:** defined by the wiki's `CLAUDE.md` (its tracker). Whatever the tracker: file the result as
  `raw/<project-id>/<kind>/<date>-sync.md` with a source page, update frontmatter and add new items, run
  `python3 -I tools/gen.py`, and log what changed. Read-only on the tracker unless the owner asks for a write in that
  message.
- **start <id>:** read the item, its `handoff.md`, its parent's page, its concepts and entities. Summarise where
  things stand and the next step.
- **handoff <id>:** rewrite `handoff.md`: state, what changed, next step, open questions, and the branch/PR. Append
  a log entry.

## Rules

- Ids are unique across all wikis (`workon` reads them all); the main file is `<id>.md`.
- `items.tsv`, `board.md` and the catalog in `index.md` are generated by `tools/gen.py`: never edit them by hand.
  `items.tsv` is the contract with dotfiles' `workon` (header `id	type	title	repo	path`, tab-separated, `-` for
  empty fields, no tabs or newlines in fields, sorted by path, `removed` items left out); don't change its format
  without changing dotfiles too. When wikis share the same `gen.py`, change them together.
- Every page is in `index.md`, and every source in `raw/` has a page in `sources/`.
- Relative markdown links only, no `[[wikilinks]]`. Diagrams are ```` ```mermaid ```` blocks by default. When the
  motion is the point (a flow, a sequence), draw a self-contained animated `.svg` beside the page instead (CSS or SMIL
  animation, its own background and colours, no scripts, `prefers-reduced-motion` respected) and embed it with
  `![what it shows](name.svg)` plus a one-line caption; never inline `<svg>` (GitHub strips it). The wiki's own pages
  are Markdown, never HTML. An optional MkDocs site builds to the ignored `site/`.
- **Artifacts:** every claude.ai artifact the wiki holds, received or made (a snapshot made on request too), is
  filed like any other source, in the same change that publishes or cites it, so it can be found by `rg`, from
  the index and in the artifacts UI like any other document:
  1. its HTML as published, byte for byte, under `raw/<project-id>/assets/<date>-<name>/`, with its media beside it
     (its `<title>` is the name the artifacts UI lists it by);
  2. a source page, `sources/<date>-<name>.md`, whose `# ` heading names it, that links its raw copy, and whose first
     claude.ai link is its own: the UI shows it as "open on claude.ai" on both the source page and the raw copy. A
     page that files several artifacts links their raw copies in the same order as their claude.ai links. It gives
     the version filed, who it was made for and who it is shared with, and the pages it feeds;
  3. a line in the index's Sources, with the link;
  4. the claude.ai link beside every mention of it on other pages (first mention per page), so a reader can always
     open the live one; the log entry for the publish links the source page too.

  When an artifact is republished, file the new version beside the old one (a new dated folder) or, for a small
  edit, note the new version on its source page. Never leave an artifact reachable only from the log or the foot of
  a page. Check it the way the owner looks for it: its name typed in the artifacts UI's filter, with the wiki
  picked, lists the raw copy and its source page.
- log.md is append-only, newest at the bottom, one entry per event:
  `## [YYYY-MM-DD] <ingest|sync|query|decision|handoff|lint> | <title>`. The prefix keeps it greppable:
  `grep '^## \[' log.md | tail -5` shows the last five.
- A repo's own docs are the source of truth for how it works (its README, `docs/`, CLAUDE.md, CHANGELOG). Pages
  summarise and link to them, and hold what the repo doesn't: why, what's next, history. A tracker, when the wiki
  has one, is the source of truth for status.
- Leave an item's `repo` out until the owner confirms where the code lives. Code lives on branches in the repos it
  belongs to, never in the wiki: one branch per item, named after the item's folder, in each repo the item touches.
  `repo` is the one `workon` lands in; list any others in `other_repos`. Record the branch in `branch` and PR URLs
  in `prs` once they exist, and link them from the item page.
- Each wiki keeps to its own kind of content (work or personal, as its `CLAUDE.md` says); never copy one wiki's
  content into another, or into a public repo such as dotfiles.
- No secrets in the wiki or in `raw/`: name where a secret lives, never its value.
- Commit or push only when the owner says so.
