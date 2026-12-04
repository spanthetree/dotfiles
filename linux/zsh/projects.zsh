# Projects: ghq repos under ~/Software (host/user/repo; older ones like git/<name> count too), with virtualenvwrapper's
# command names. Each project's env comes from its own mise.toml / .envrc; the old virtualenvwrapper venvs in
# $WORKON_HOME still work with workon until migrate-venv moves a project to its own .venv. Sourced by ~/.zshrc.
#   mkproject [-t python|rust|go] <name|user/name|host/user/name>   new repo, then cd into it
#   workon [name]          cd into a project (no name: fzf picker); also takes an old venv's name
#   addproject [dir]       move a repo into ~/Software (ghq migrate when it has a remote, else git/<name>)
#   rmproject [-f] <name>  delete a project's folder, after you confirm; -f even with work not on a remote
#   lsproject, cdproject   list projects; cd to the current repo's root
#   migrate-venv           give the current project its own .venv, from its old venv's packages
export GHQ_ROOT=$HOME/Software
export WORKON_HOME=$HOME/Software/.virtualenvs

_project() {  # _project [name]: a project's path; a name that matches several (or none given) asks with fzf
  local p
  if [[ -z $1 ]]; then
    p=$(ghq list | fzf --prompt='project> ' --height=40% --reverse) && p=$GHQ_ROOT/$p
  else
    p=$(ghq list -p -e -- "$1")
    # an old venv's name (they can differ from the folder's): its project
    [[ -z $p && -r $WORKON_HOME/$1/.project ]] && p=$(<"$WORKON_HOME/$1/.project")
    [[ $p == *$'\n'* ]] && p=$(print -r -- "$p" | fzf --prompt="$1> " --height=40% --reverse)
  fi
  [[ -n $p && -d $p ]] || { print -u2 "no project${1:+ $1}"; return 1; }
  print -r -- "$p"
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
  local p v
  p=$(_project "$1") || return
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
  cd -- "$p"
}

rmproject() {
  local force p v
  [[ $1 == -f ]] && { force=1; shift; }
  [[ -n $1 ]] || { print -u2 'usage: rmproject [-f] <name>'; return 2; }
  p=$(_project "$1") || return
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
  v=$(_old_venv "$p") && print "its old venv stays: $v"
  return 0
}

lsproject() { ghq list "$@"; }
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
