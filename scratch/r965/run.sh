#!/bin/sh
# scratch/r965/run.sh <top>...: run each top on Subaya at HEAD, on .suya/toolchain.lock's RyuSim.
cd "$(git rev-parse --show-toplevel)" || exit 2
export SUBAYA_PROJECT=360
one() {
  t=$1; S=$(mktemp -d); O=scratch/out/$t; mkdir -p "$O"
  F="verif/common scratch/r965/$t.sv"
  case $t in r965_control*) ;; *) F="$F scratch/r965/r965_body.svh scratch/r965/r965_twin_body.svh rtl/poly rtl/keccak rtl/mlkem verif/mlkem/SsMlkemLeakyWrap.sv verif/mlkem/tb/ss_mlkem_wipe_check.sv verif/mlkem/uvm/ss_mlkem_axis_if.sv" ;; esac
  git archive HEAD $F | tar -x -C "$S"
  suya sim run --tool ryusim --cluster runner-home1 --source "$S" --tb scratch/r965/$t.sv --top $t --no-cache --no-trace --json \
    --arg -I/src/verif/common --arg -I/src/scratch/r965 --arg +seed=1 --arg +ryusim_seed=1 > "$O/submit.json" 2> "$O/submit.err"
  id=$(jq -r '.item.id // empty' "$O/submit.json"); rm -rf "$S"
  [ -n "$id" ] || { echo "$t: no run: $(cat "$O/submit.err")"; return; }
  while :; do suya sim report "$id" --json > "$O/report.json"; st=$(jq -r .item.status "$O/report.json")
    case $st in succeeded|failed|errored|error|cancelled|canceled|timeout*) break ;; esac; sleep 5; done
  suya sim fetch "$id" --kind log --out "$O/log.txt" >/dev/null 2>&1
  echo "== $t sim $id $st $(jq -r .item.tool_version "$O/report.json") commit $(git rev-parse --short HEAD) log $(sha256sum < "$O/log.txt" | cut -c1-64)"
  grep -E '^(R965|MISMATCH|TB_RESULT)|CHECK FAILED|WIPE:|error:' "$O/log.txt" | cut -c1-200 | head -45
}
for t in "$@"; do one "$t" > "/tmp/r965.$t" 2>&1 & done; wait
for t in "$@"; do cat "/tmp/r965.$t"; done
