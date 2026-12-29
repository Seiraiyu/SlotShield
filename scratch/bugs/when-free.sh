#!/bin/sh
# when-free.sh <tag> <options> <job>...: run each job by itself, and only when the cluster has had a free slot
# (at most 3 RyuSim runs, none queued) for 80 s, so the gate's next job is never displaced.
cd "$(git rev-parse --show-toplevel)"; export SUBAYA_PROJECT=360; tag=$1 opts=$2; shift 2
for j in "$@"; do
  n=0
  while [ $n -lt 5 ]; do
    s=$(suya sim list --json 2>/dev/null | jq -r '[.items[]|select(.tool=="ryusim").status]|"\(map(select(.=="running"))|length) \(map(select(.=="queued"))|length)"')
    case $s in "0 0"|"1 0"|"2 0"|"3 0") n=$((n+1)) ;; *) n=0 ;; esac
    sleep 20
  done
  echo "FREE $(date -u +%T) $j"; python3 scratch/bugs/a4s.py "$tag" "$opts" "$j"
done
echo WHEN-FREE-END
