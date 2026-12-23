#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# core-probe (libero-cmd lane, design 1537): for each core in cores.txt, which
# versions does the Libero vault on the build runner hold, and what ports does
# Libero generate for the newest with default parameters? Output: out/probe.txt
# (the artifact) and the build log. Component Tcl is written from this, never from
# memory or a GUI. Nothing here is committed output of Microchip's generators.
set -eu
mkdir -p out
OUTF=out/probe.txt
: > "$OUTF"
log() { printf '%s\n' "$*" | tee -a "$OUTF"; }
log "core-probe: $(date -u +%Y-%m-%dT%H:%M:%SZ), libero at $(command -v libero || echo 'NOT ON PATH')"
# The build's view of the repo: core-probe runs in src/fpga/core-probe (2.A, build 789).
log "siblings of the App directory: $(ls -1 .. | tr '\n' ' ')"
# Where Libero vaults live: the shared box vault (subaya-platform #1083's fix puts it at
# /usr/local/microchip/common/vault), the install, and the runner's home.
ROOTS="/usr/local/microchip $HOME /opt/microchip"
fail=0
for core in $(grep -v '^#' cores.txt | sed '/^ *$/d'); do
  # The vault keeps <vendor>/<library>/<core>/<version>/.
  dirs=$(find $ROOTS -type d -name "$core" 2>/dev/null | sort || true)
  ver= vlnv= vdir=
  for d in $dirs; do
    vs=$(ls -1 "$d" 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+)+$' | sort -V | tr '\n' ' ')
    [ -n "$vs" ] || continue
    lib=$(basename "$(dirname "$d")"); ven=$(basename "$(dirname "$(dirname "$d")")")
    log "$core: $d holds versions: $vs"
    v=$(printf '%s\n' $vs | tail -n 1)
    if [ -z "$ver" ] || [ "$(printf '%s\n%s\n' "$ver" "$v" | sort -V | tail -n 1)" = "$v" ]; then
      ver=$v vlnv="$ven:$lib:$core:$v" vdir=$d
    fi
  done
  if [ -z "$vlnv" ]; then
    log "$core: NOT FOUND as <vendor>/<library>/$core/<version>/ under $ROOTS"
    # Say where it might be instead: any file or directory named after the core, and
    # the vault-looking directories, so the next step is a fact, not a guess.
    log "$core: anything named *$core* (first 40):"
    find $ROOTS -iname "*$core*" 2>/dev/null | head -n 40 | tee -a "$OUTF" || true
    log "vault-looking directories (first 20):"
    for v in $(find $ROOTS -maxdepth 6 -type d -iname '*vault*' 2>/dev/null | head -n 20); do
      log "vault $v (to depth 4, first 60):"
      find "$v" -maxdepth 4 2>/dev/null | head -n 60 | tee -a "$OUTF" || true
    done
    # VLNVs any installed Tcl names for this core: a lead for which version to fetch, not a fact about the vault.
    log "$core: VLNVs named by installed Tcl (first 10):"
    find $ROOTS -name '*.tcl' 2>/dev/null | xargs grep -ho "[A-Za-z]*:[A-Za-z]*:$core:[0-9.]*" 2>/dev/null | sort -u | head -n 10 | tee -a "$OUTF" || true
    fail=1; continue
  fi
  log "$core: newest VLNV $vlnv"
  rm -rf "prj_$core"
  cat > "probe_$core.tcl" <<EOF
new_project -location {./prj_$core} -name {probe_$core} -hdl {VERILOG} -family {PolarFire} -die {MPF300T} -package {FCG484} -speed {-1} -die_voltage {1.0} -part_range {EXT}
create_and_configure_core -core_vlnv {$vlnv} -component_name {${core}_C0}
if {[catch {export_component_to_tcl -component {${core}_C0} -file {./out/${core}_C0.export.tcl}} err]} {
  puts "core-probe: export_component_to_tcl ${core}_C0 failed: \$err"
}
save_project
EOF
  if libero "SCRIPT:probe_$core.tcl" "LOGFILE:out/libero_$core.log"; then
    v=$(find "prj_$core" -name "${core}_C0.v" | head -n 1)
    if [ -n "$v" ]; then
      log "$core: ports of ${core}_C0 with default parameters ($v):"
      grep -E '^[[:space:]]*(input|output|inout)[[:space:]]' "$v" | tee -a "$OUTF"
      # The configuration, from more than one source: the files Libero wrote, any
      # manifest, .cxf or .sdc among them, the exported Tcl, and the vault's copy.
      d=$(dirname "$v")
      log "$core: files Libero wrote for ${core}_C0 ($d):"
      find "$d" -maxdepth 2 -type f | sort | tee -a "$OUTF"
      for f in $(find "$d" -maxdepth 2 -type f \( -name '*manifest*' -o -name '*.cxf' -o -name '*.sdc' \) | sort); do
        log "---- $core: $f"; head -n 300 "$f" | tee -a "$OUTF"
      done
      if [ -s "out/${core}_C0.export.tcl" ]; then
        log "$core: export: out/${core}_C0.export.tcl (the configuration Libero records for the defaults):"
        sed 's/^/export: /' "out/${core}_C0.export.tcl" | tee -a "$OUTF"
      else
        log "$core: export: none (see out/libero_$core.log for export_component_to_tcl)"
      fi
      log "$core: vault files for $ver ($vdir/$ver, depth 2):"
      find "$vdir/$ver" -maxdepth 2 2>/dev/null | sort | head -n 60 | tee -a "$OUTF" || true
    else
      log "$core: Libero ran but wrote no ${core}_C0.v"; fail=1
    fi
  else
    log "$core: Libero failed; the last lines of out/libero_$core.log:"
    tail -n 40 "out/libero_$core.log" 2>/dev/null | tee -a "$OUTF" || true
    fail=1
  fi
done
# Components check (env 2.B): source each App's committed component Tcl into one
# fresh project and export what Libero configured, so a parameter that didn't take
# shows here before a 20-minute build. components.txt: one App components dir per line.
if [ -f components.txt ]; then
  for cdir in $(grep -v '^#' components.txt | sed '/^ *$/d'); do
    tcls=$(ls -1 "$cdir"/*.tcl 2>/dev/null | sort)
    if [ -z "$tcls" ]; then log "components: none in $cdir"; fail=1; continue; fi
    tag=$(printf '%s' "$cdir" | tr -c 'A-Za-z0-9' '_')
    rm -rf "prj_comp_$tag"
    {
      echo "new_project -location {./prj_comp_$tag} -name {comp_$tag} -hdl {VERILOG} -family {PolarFire} -die {MPF300T} -package {FCG484} -speed {-1} -die_voltage {1.0} -part_range {EXT}"
      for t in $tcls; do echo "source {$t}"; done
      for t in $tcls; do
        c=$(basename "$t" .tcl)
        echo "if {[catch {export_component_to_tcl -component {$c} -file {./out/comp_$c.export.tcl}} err]} { puts \"core-probe: export $c failed: \$err\" }"
      done
      echo "save_project"
    } > "comp_$tag.tcl"
    if libero "SCRIPT:comp_$tag.tcl" "LOGFILE:out/libero_comp_$tag.log"; then
      for t in $tcls; do
        c=$(basename "$t" .tcl)
        if [ -s "out/comp_$c.export.tcl" ]; then
          log "components: $c configured as:"; sed 's/^/configured: /' "out/comp_$c.export.tcl" | tee -a "$OUTF"
          cv=$(find "prj_comp_$tag" -name "$c.v" | head -n 1)
          if [ -n "$cv" ]; then
            log "components: $c ports as configured ($cv):"
            grep -E '^[[:space:]]*(input|output|inout)[[:space:]]' "$cv" | sed 's/^/port: /' | tee -a "$OUTF"
          else
            log "components: $c: no $c.v"; fail=1
          fi
        else
          log "components: $c: no export (see out/libero_comp_$tag.log)"; fail=1
        fi
      done
    else
      log "components: Libero failed on $cdir; the last lines of out/libero_comp_$tag.log:"
      tail -n 40 "out/libero_comp_$tag.log" 2>/dev/null | tee -a "$OUTF" || true
      # A generator's reason is often only in its own log under the project (build 802).
      log "components: error, warning and info lines in out/libero_comp_$tag.log (first 120):"
      grep -n -i -E 'error|warn|info' "out/libero_comp_$tag.log" 2>/dev/null | head -n 120 | tee -a "$OUTF" || true
      for g in $(find "prj_comp_$tag" -name '*.log' -o -name '*.rpt' 2>/dev/null | sort); do
        log "---- components: $g (last 60 lines)"; tail -n 60 "$g" | tee -a "$OUTF"
      done
      fail=1
    fi
  done
fi
# Core definitions (env 2.B): the vault's own description of each core named in
# coredefs.txt -- parameter choices and port conditions -- so a value we set or a
# port we connect is read from the vault, not guessed. Lines: <core> <regex>. The
# vault keeps them in zips nested in zips (pkg/*.zip, build 799): unpack the newest
# version's to a scratch directory (never into out/), then grep every file.
if [ -f coredefs.txt ]; then
  grep -v '^#' coredefs.txt | sed '/^ *$/d' | while read -r core re; do
    vd=$(find $ROOTS -type d -path "*/$core/*" -name pkg 2>/dev/null | sort -V | tail -n 1)
    if [ -z "$vd" ]; then log "coredef: $core: no pkg directory in the vault"; continue; fi
    x="coredef_$core"; rm -rf "$x"; mkdir -p "$x"
    cp "$vd"/*.zip "$x"/ 2>/dev/null || true
    for pass in 1 2 3; do
      for z in $(find "$x" -name '*.zip' | sort); do
        unzip -qo "$z" -d "${z%.zip}.d" >/dev/null 2>&1 || true; rm -f "$z"
      done
    done
    log "coredef: $core: unpacked from $vd (first 80 files):"
    find "$x" -type f | sort | head -n 80 | tee -a "$OUTF"
    log "coredef: $core: lines matching /$re/ (first 400, long lines cut at 400 chars):"
    grep -rn -E "$re" "$x" 2>/dev/null | cut -c1-400 | head -n 400 | sed 's/^/coredef: /' | tee -a "$OUTF" || true
  done
fi
# Install search (env 2.B): Libero's own examples and help for a constraint form, so
# a PDC or SDC command is taken from Microchip's documentation, never guessed.
# installgrep.txt lines: <find -name glob> <extended regex>.
if [ -f installgrep.txt ]; then
  LIB=$(dirname "$(dirname "$(dirname "$(command -v libero)")")")
  grep -v '^#' installgrep.txt | sed '/^ *$/d' | while read -r glob re; do
    log "installgrep: files named $glob under $LIB matching /$re/ (first 40 files, up to ${IG_LINES:-400} lines each):"
    # Device data for the MPF300T die is under Designer/data/aPA5M/PA5M300 (build 810).
    log "installgrep: $LIB/Designer/data/aPA5M/PA5M300 holds:"
    find "$LIB/Designer/data/aPA5M/PA5M300" -maxdepth 2 2>/dev/null | sort | head -n 80 | tee -a "$OUTF" || true
    # A glob written lib:<glob> searches all of Libero's install, not only the die's data.
    root="$LIB/Designer/data/aPA5M/PA5M300"
    case $glob in lib:*) root=$LIB; glob=${glob#lib:} ;; esac
    find "$root" -name "$glob" -type f 2>/dev/null | xargs grep -I -l -E "$re" 2>/dev/null | head -n 40 | while read -r f; do
      log "---- installgrep: $f"
      grep -n -E "$re" "$f" | head -n "${IG_LINES:-400}" | cut -c1-300 | tee -a "$OUTF"
    done
  done
fi
exit "$fail"
