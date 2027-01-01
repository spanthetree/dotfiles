#!/usr/bin/env bash
# tests/run.sh [-i image]... [-j n] [-v] [scenario]...: installer tests, each scenario in a fresh container (needs docker).
#   default images: ubuntu:24.04 ubuntu:26.04; default scenarios: all of them; -v: full output
#   -j: how many at once (default: half the processors). Results print as they finish
# Exit 1 if any fails. CI runs it too (.github/workflows/checks.yml). Scenarios: see tests/lib.sh for the helpers.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
images=() names=() verbose=0 max=$(($(nproc) / 2))
while (($#)); do
  case $1 in
    -i|--image) images+=("$2"); shift 2 ;;
    -j|--jobs) max=${2:-}; shift; shift ;;
    -v|--verbose) verbose=1; shift ;;
    -h|--help) sed -n '2,5s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) names+=("${1%.sh}"); shift ;;
  esac
done
[[ $max =~ ^[0-9]+$ ]] || { echo "-j needs a number" >&2; exit 2; }
((max)) || max=1
((${#images[@]})) || images=(ubuntu:24.04 ubuntu:26.04)
if ((${#names[@]} == 0)); then
  for f in tests/scenarios/*.sh; do names+=("$(basename "$f" .sh)"); done
fi
for n in "${names[@]}"; do [[ -f tests/scenarios/$n.sh ]] || { echo "no such scenario: $n" >&2; exit 2; }; done

tmp=$(mktemp -d)
cleanup() {  # after Ctrl-C: the containers still running go too
  local c pids; pids=$(jobs -rp)
  # shellcheck disable=SC2086  # one word per process
  [[ -z $pids ]] || kill $pids 2>/dev/null
  for c in "$tmp"/*.cid; do if [[ -s $c ]]; then docker kill "$(<"$c")" >/dev/null 2>&1; fi; done
  command rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

run_one() {  # run_one <image> <scenario> <number>: its result in one write, so parallel ones don't mix
  local img=$1 n=$2 out=$tmp/$3.out t0=$SECONDS res=ok
  docker run --rm --cidfile "$tmp/$3.cid" -v "$PWD:/repo:ro" "$img" bash /repo/tests/lib.sh "$n" >"$out" 2>&1 || res=FAIL
  command rm -f "$tmp/$3.cid"
  [[ $res == ok ]] || echo "$img $n" >"$tmp/$3.failed"
  printf '%s\n' "$(
    printf '%-5s %-14s %-18s %3ss\n' "$res" "$img" "$n" $((SECONDS - t0))
    if ((verbose)); then sed 's/^/    /' "$out"; elif [[ $res == FAIL ]]; then tail -n 40 "$out" | sed 's/^/    /'; fi)"
}
i=0
for img in "${images[@]}"; do
  docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img" >/dev/null || exit 2
  for n in "${names[@]}"; do
    while (($(jobs -rp | wc -l) >= max)); do wait -n; done
    i=$((i + 1)); run_one "$img" "$n" "$i" &
  done
done
wait
if compgen -G "$tmp/*.failed" >/dev/null; then
  printf '\n%s failed:\n' "$(cat "$tmp"/*.failed | wc -l)"; cat "$tmp"/*.failed | sed 's/^/  /'; exit 1
fi
echo "all passed"
