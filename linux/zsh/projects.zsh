# Projects: ghq repos under ~/Software (host/user/repo; older ones like git/<name> count too), with virtualenvwrapper's
# command names. Each project's env comes from its own mise.toml / .envrc; the old virtualenvwrapper venvs in
# $WORKON_HOME still work with workon until migrate-venv moves a project to its own .venv. Sourced by ~/.zshrc.
#   mkproject [-t python|rust|go] <name|user/name|host/user/name>   new repo, then cd into it
#   workon [-w] [query]    cd into a project or a wiki item (no query: fzf picker); also takes an old venv's name.
#                          An item lands in its repo (offering getproject when it isn't cloned), or with -w in its
#                          wiki folder; it exports WORK_ITEM, WORK_WIKI and WORK_ITEM_DIR (a repo clears them)
#   cs [args]              claude, with the current item's wiki attached (--add-dir $WORK_WIKI) when there is one
#   getproject <repo> [name]  clone owner/repo, host/owner/repo or a URL into ~/Software (gh for GitHub), then cd
#                          into it; with a name, into that project made earlier with mkproject (still empty)
#   addproject [dir]       move a repo into ~/Software (ghq migrate when it has a remote, else git/<name>)
#   rmproject [-f] <name>  delete a project's folder, after you confirm; -f even with work not on a remote
#   lsproject, cdproject   list projects; cd to the current repo's root
#   migrate-venv           give the current project its own .venv, from its old venv's packages
# Project wikis: ~/.config/project-wiki/wikis (per machine: each wiki's folder and the repos it takes; the wiki command)
# and/or PROJECT_WIKIS (colon-separated, e.g. in ~/.zshrc.local) list wiki repos. mkproject, getproject and addproject
# add the repo to the wiki its path routes it to, rmproject marks it removed there, and workon syncs in the
# background. Each wiki has an items.tsv it generates: a header, then id, type, title, repo (ghq path or -) and
# path (the item's folder in the wiki), tab-separated, - for an empty field. A query matches, first rule that hits: a
# repo exactly, an item id exactly, an old venv's name, then a substring of repo paths and item ids, titles and repos
# (case ignored). One hit jumps; several ask with fzf.
export GHQ_ROOT=$HOME/Software
export WORKON_HOME=$HOME/Software/.virtualenvs

_wiki() { (( $+commands[wiki] )) && wiki "$@"; return 0; }  # project-wiki's wiki command: never fails the command it follows

_wikis() {  # the wikis: wiki list (~/.config/project-wiki/wikis, then $PROJECT_WIKIS), or $PROJECT_WIKIS without it
  if (( $+commands[wiki] )); then wiki list; else print -rl -- ${(s.:.)PROJECT_WIKIS}; fi
}

_project_items() {  # fzf lines for every item in the wikis: i, wiki, id, title, repo, path, what fzf shows
  local w
  for w in ${(f)"$(_wikis)"}; do
    [[ -r $w/items.tsv ]] || continue
    W=$w N=${w:t} awk -F'\t' -v OFS='\t' 'NR > 1 && NF >= 5 {
      print "i", ENVIRON["W"], $1, $3, $4, $5, $1 "  " $2 "  " $3 "  (" ENVIRON["N"] ")" }' "$w/items.tsv"
  done
}

_project_list() {  # _project_list [-r]: fzf lines for every repo (r, -, -, -, repo, -, repo), then items unless -r
  ghq list | awk -v OFS='\t' '{ print "r", "-", "-", "-", $0, "-", $0 }'
  [[ $1 == -r ]] || _project_items
}

# _project [-r] [query]: sets reply to (path) for a repo, or (path id wiki item-folder repo) for a wiki item, where
# path is the repo's (maybe not cloned yet) or, for an item without a repo, its folder. Several hits, or no query,
# ask with fzf. -r: repos only, never an item (rmproject must never reach a folder through one).
_project() {
  local ro q p line; local -a c f
  [[ $1 == -r ]] && { ro=-r; shift; }
  q=$1 reply=()
  if [[ -z $q ]]; then
    c=(${(f)"$(_project_list $ro)"})
  else
    p=$(ghq list -p -e -- "$q")
    if [[ $p == *$'\n'* ]]; then
      p=$(print -r -- "$p" | fzf --prompt="$q> " --height=40% --reverse)
    elif [[ -z $p ]]; then
      [[ -n $ro ]] || c=(${(f)"$(_project_items | Q=$q awk -F'\t' 'tolower($3) == tolower(ENVIRON["Q"])')"})
      if (( ! $#c )) && [[ -r $WORKON_HOME/$q/.project ]]; then
        p=$(<"$WORKON_HOME/$q/.project")  # an old venv's name (they can differ from the folder's): its project
      elif (( ! $#c )); then
        # a substring of a repo, or of an item's id, title or repo; not its path, which has its parent's folder in it
        c=(${(f)"$(_project_list $ro | Q=$q awk -F'\t' '
          BEGIN { q = tolower(ENVIRON["Q"]) } index(tolower($1 == "r" ? $5 : $3 "\t" $4 "\t" $5), q)')"})
      fi
    fi
  fi
  if (( $#c > 1 )) || [[ -z $q && $#c -gt 0 ]]; then
    line=$(print -rl -- "${c[@]}" | fzf --delimiter=$'\t' --with-nth=7 --prompt="${q:-project}> " ${q:+--query=$q} \
      --height=40% --reverse)
  elif (( $#c )); then
    line=$c[1]
  fi
  if [[ -n $line ]]; then
    f=("${(@ps:\t:)line}")
    if [[ $f[1] == i ]]; then
      reply=("$GHQ_ROOT/$f[5]" "$f[3]" "$f[2]" "$f[2]/$f[6]" "$f[5]")
      [[ $f[5] == - ]] && reply[1]=$f[2]/$f[6]
      return 0
    fi
    p=$GHQ_ROOT/$f[5]
  fi
  [[ -n $p && -d $p ]] || { print -u2 "no project${q:+ $q}"; return 1; }
  reply=("$p")
}

_yes() { local a; read -r "a?$1 [y/N] " && [[ $a == [yY]* ]]; }  # _yes <question>: also answerable from a pipe

_old_venv() {  # _old_venv <project path>: the virtualenvwrapper venv whose .project is it
  local f
  for f in $WORKON_HOME/*/.project(N); do
    [[ $(<"$f") == "$1" ]] && { print -r -- "${f:h}"; return 0; }
  done
  return 1
}

workon() {
  local w p v id wiki dir repo
  [[ $1 == -w ]] && { w=1; shift; }
  [[ -n $w && -z $1 ]] && { print -u2 'usage: workon [-w] [query]'; return 2; }
  (( $+commands[wiki] )) && { wiki sync >/dev/null 2>&1 &! }  # repos cloned some other way: into their wiki
  _project "$1" || return
  p=$reply[1]
  if (( $#reply == 1 )); then
    unset WORK_ITEM WORK_WIKI WORK_ITEM_DIR
  else  # a wiki item: its repo, else (no repo, -w, or not cloned) its folder in the wiki
    id=$reply[2] wiki=$reply[3] dir=$reply[4] repo=$reply[5]
    export WORK_ITEM=$id WORK_WIKI=$wiki WORK_ITEM_DIR=$dir
    if [[ -n $w || $repo == - ]]; then
      p=$dir
    elif [[ ! -d $p ]]; then
      if [[ $repo == git/* ]]; then
        print -u2 "$repo doesn't exist and has no remote to clone from: going to $id's wiki folder"
        p=$dir
      elif _yes "$repo isn't cloned. getproject $repo?"; then
        getproject "$repo" || { print -u2 "going to $id's wiki folder"; p=$dir; }
      else
        print -u2 "$repo not cloned: going to $id's wiki folder"
        p=$dir
      fi
    fi
    print -u2 -r -- "$id → ${p#$GHQ_ROOT/}"
  fi
  [[ -n $VIRTUAL_ENV && $VIRTUAL_ENV == $WORKON_HOME/* ]] && (( $+functions[deactivate] )) && deactivate
  cd -- "$p" || return
  # an old venv, until the project has its own env
  [[ -e .venv || -e mise.toml || -e .envrc ]] && return
  v=$(_old_venv "$p") && [[ -r $v/bin/activate ]] && source "$v/bin/activate"
  return 0
}

mkproject() {
  local t p
  [[ $1 == -t ]] && { t=$2; shift 2; }
  if [[ -z $1 || -n $2 || $t != (|python|rust|go) ]]; then
    print -u2 'usage: mkproject [-t python|rust|go] <name|user/name|host/user/name>'
    return 2
  fi
  p=$(ghq create -- "$1") || return  # git init; prints the path
  cd -- "$p" || return
  _wiki add "$p"
  case $t in
    python)
      uv init -q && uv sync -q || return
      # mise turns .venv on when you cd here (and off when you leave)
      print '[env]\n_.python.venv = { path = ".venv" }' >| mise.toml
      if (( $+commands[mise] )); then mise trust -q; fi
      ;;
    rust) cargo init -q ;;
    go) go mod init "${p#$GHQ_ROOT/}" ;;
  esac
}

_repo() {  # _repo <owner/repo|host/owner/repo|URL>: prints host, path (owner/repo) and clone URL, one per line
  local s=$1 host rp url
  case $s in
    *://*) url=$s; s=${s#*://}; s=${s#*@}; host=${s%%/*}; rp=${s#*/} ;;   # https://, ssh://git@host[:port]/
    *@*:*) url=$s; s=${s#*@}; host=${s%%:*}; rp=${s#*:} ;;              # git@host:owner/repo
    */*/*) host=${s%%/*}; rp=${s#*/} ;;
    */*) host=github.com; rp=$s ;;
  esac
  host=${host%%:*} rp=${${rp%/}%.git}
  [[ -n $host && $rp =~ '^[^/]+(/[^/]+)+$' ]] || { print -u2 "not a repo: $1 (owner/repo, host/owner/repo or a URL)"; return 1; }
  if [[ -z $url ]]; then
    # GitHub as gh is set to clone it (ssh or https)
    if [[ $host == github.com && $(gh config get git_protocol -h github.com 2>/dev/null) == ssh ]]; then
      url=git@github.com:$rp.git
    else url=https://$host/$rp.git; fi
  fi
  print -rl -- "$host" "$rp" "$url"
}

_fill() {  # _fill <empty repo> <url>: origin = url, then check out its default branch
  local d=$1 b
  if git -C "$d" rev-parse -q --verify HEAD >/dev/null; then
    print -u2 "$d already has commits; to bring upstream in: git remote add upstream $2 && git fetch upstream"
    return 1
  fi
  if git -C "$d" remote get-url origin >/dev/null 2>&1; then
    [[ $(git -C "$d" remote get-url origin) == "$2" ]] || { print -u2 "$d already has another origin: $(git -C "$d" remote get-url origin)"; return 1; }
  else
    git -C "$d" remote add origin "$2" || return
  fi
  git -C "$d" fetch -q origin || return
  b=$(git -C "$d" ls-remote --symref origin HEAD | awk '/^ref:/ { sub("refs/heads/", "", $2); print $2 }')
  [[ -n $b ]] || { print "$2 has no commits yet: origin set"; return 0; }
  git -C "$d" remote set-head origin "$b"
  # files the project already has (mkproject -t python's) stop the checkout when upstream has them too: git names them
  git -C "$d" checkout -q -B "$b" --track "origin/$b" || return
}

getproject() {
  local -a r; local host rp url p
  if [[ -z $1 || -n $3 ]]; then
    print -u2 'usage: getproject <owner/repo|host/owner/repo|URL> [project]'
    return 2
  fi
  r=("${(@f)$(_repo "$1")}") && (( ${#r} == 3 )) || return 1
  host=$r[1] rp=$r[2] url=$r[3]
  if [[ -n $2 ]]; then
    _project -r "$2" || return
    p=$reply[1]
    _fill "$p" "$url" || return
  else
    p=$GHQ_ROOT/$host/$rp
    if [[ -d $p/.git ]]; then
      git -C "$p" rev-parse -q --verify HEAD >/dev/null || _fill "$p" "$url" || return
    elif [[ -e $p ]]; then
      print -u2 "$p exists and isn't a git repo"; return 1
    else
      mkdir -p -- "${p:h}" || return
      if [[ $host == github.com ]] && (( $+commands[gh] )) && [[ $1 != *://* && $1 != *@*:* ]]; then
        gh repo clone "$rp" "$p" -- -q || return   # gh's sign-in: private repos too; a fork gets its upstream remote
      else
        git clone -q -- "$url" "$p" || return
      fi
    fi
  fi
  _wiki add "$p"
  cd -- "$p"
}

addproject() {
  local d=${1:-$PWD} p f top
  d=${d:A}
  [[ -d $d ]] || { print -u2 "no such folder: $d"; return 1; }
  # the repo's root when inside one; a folder that isn't a repo yet becomes one (ghq lists repos only)
  if top=$(git -C "$d" rev-parse --show-toplevel 2>/dev/null); then d=$top; else git -C "$d" init -q || return; fi
  if [[ $d == $GHQ_ROOT/* ]]; then
    print "already a project: ${d#$GHQ_ROOT/}"
    return 0
  fi
  if [[ -n $(git -C "$d" remote) ]]; then
    p=$(ghq migrate -y -- "$d") || return
  else
    p=$GHQ_ROOT/git/${d:t}
    [[ -e $p ]] && { print -u2 "$p already exists"; return 1; }
    mkdir -p "${p:h}" && mv -- "$d" "$p" || return
  fi
  # an old venv pointing at the old place follows it
  for f in $WORKON_HOME/*/.project(N); do
    [[ $(<"$f") == "$d" ]] && print -r -- "$p" >| "$f"
  done
  _wiki add "$p"
  cd -- "$p"
}

rmproject() {
  local force p v
  [[ $1 == -f ]] && { force=1; shift; }
  [[ -n $1 ]] || { print -u2 'usage: rmproject [-f] <name>'; return 2; }
  _project -r "$1" || return
  p=$reply[1]
  if [[ -z $force ]]; then
    if [[ -n $(git -C "$p" status --porcelain 2>/dev/null) ]]; then
      print -u2 "$p has uncommitted changes (rmproject -f to delete anyway)"
      return 1
    fi
    if [[ -n $(git -C "$p" log --branches --not --remotes --oneline 2>/dev/null) ]]; then
      print -u2 "$p has commits on no remote (rmproject -f to delete anyway)"
      return 1
    fi
  fi
  _yes "Delete $p?" || return 1
  [[ $PWD == $p || $PWD == $p/* ]] && cd -- "$GHQ_ROOT"
  command rm -rf -- "$p" || return
  _wiki remove "$p"  # its wiki project marked removed (pages kept)
  v=$(_old_venv "$p") && print "its old venv stays: $v"
  return 0
}

lsproject() { ghq list "$@"; }
cs() { claude ${WORK_WIKI:+--add-dir "$WORK_WIKI"} "$@" }  # cs [args]: claude, with the current item's wiki
cdproject() { cd -- "$(git rev-parse --show-toplevel)"; }

migrate-venv() {
  local p v req py
  p=$(git rev-parse --show-toplevel 2>/dev/null) || p=$PWD
  v=$(_old_venv "$p") || { print -u2 "no old venv in $WORKON_HOME for $p"; return 1; }
  [[ -e $p/.venv ]] && { print -u2 "$p/.venv already exists"; return 1; }
  [[ $VIRTUAL_ENV == $v ]] && (( $+functions[deactivate] )) && deactivate
  py=$("$v/bin/python" -c 'import sys; print("%d.%d" % sys.version_info[:2])') || return
  req=$(mktemp)
  uv pip freeze -q --python "$v/bin/python" --exclude-editable >| "$req" || { command rm -f -- "$req"; return 1; }
  (
    cd -- "$p" || exit
    if [[ -f pyproject.toml ]]; then
      uv sync -q --python "$py"  # its own dependencies, not the old venv's list
    else
      uv venv -q --python "$py" && uv pip install -q -r "$req"
    fi
  ) || { command rm -f -- "$req"; return 1; }
  command rm -f -- "$req"
  [[ -e $p/mise.toml ]] || print '[env]\n_.python.venv = { path = ".venv" }' >| "$p/mise.toml"
  if (( $+commands[mise] )); then mise trust -q "$p/mise.toml"; fi
  uv pip freeze -q --python "$v/bin/python" | grep -q '^-e ' &&
    print "editable installs aren't copied: reinstall them (uv pip install -e <path>)"
  print "$p/.venv ready (python $py)"
  _yes "Delete the old venv $v?" && command rm -rf -- "$v"
  return 0
}
