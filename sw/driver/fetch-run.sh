# SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# fetch-run.sh: a Subaya bench run's bootstrap for run-driver.sh (plan 6.C). `suya hw run
# --script-source repo` runs scripts at the build's own commit, and the kit's image (build 932)
# predates the driver's scripts, so a run passes this file as its script text followed by one line,
#   ss_fetch_run <seconds> <mode> <commit> [poll] [debug]
# which fetches that commit of the repository into a fresh directory and runs its
# sw/driver/run-driver.sh there, with captures in the run's own out/. kit_run (sw/bench/kit-run.sh,
# from the same commit) is around it: it won't start with the driver loaded, ends the run after
# <seconds>, and reads the kernel log from before the load until after the unload. Its KIT_RESULT is
# the last line. The guard's text isn't sent, because a step may have at most 4096 characters.
# The module itself is built only by the root helper's drv-load, from a commit it checks for itself.
ss_fetch_run() {
  lim=$1
  shift
  case $lim in
    '' | *[!0-9]*)
      echo "SSDRV_RESULT mode=$lim result=fail detail=no_limit"
      exit 1
      ;;
    *[1-9]*) ;;
    *) # 0: timeout would take it as no limit
      echo "SSDRV_RESULT mode=$1 result=fail detail=no_limit"
      exit 1
      ;;
  esac
  w=$PWD
  mkdir -p "$w/out"
  s=$(mktemp -d "${TMPDIR:-/tmp}/ss-drv-run.XXXXXX") || {
    echo "SSDRV_RESULT mode=$1 result=fail detail=mktemp"
    exit 1
  }
  if ! git -C "$s" init -q || ! git -C "$s" fetch -q --depth 1 \
       "${SSDRV_REPO:-https://github.com/Seiraiyu/SlotShield}" "$2" ||
     ! git -C "$s" -c advice.detachedHead=false checkout -q FETCH_HEAD ||
     [ "$(git -C "$s" rev-parse HEAD)" != "$2" ]; then
    rm -rf "$s"
    echo "SSDRV_RESULT mode=$1 result=fail detail=fetch_$2"
    exit 1
  fi
  rc=0
  (
    export SSDRV_OUT="$w/out"
    case ${SUBAYA_INPUTS:-_inputs} in /*) ;; *) export SUBAYA_INPUTS="$w/${SUBAYA_INPUTS:-_inputs}" ;; esac # we leave $w
    . "$s/sw/bench/kit-run.sh"
    kit_run "$1" "$lim" sh -c 'cd "$0" && exec sh sw/driver/run-driver.sh "$@"' "$s" "$@"
  ) || rc=$?
  rm -rf "$s"
  exit "$rc"
}
