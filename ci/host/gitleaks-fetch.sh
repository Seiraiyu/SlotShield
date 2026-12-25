# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/gitleaks-fetch.sh: sourced by secrets.sh (secret-scan) and public-audit.sh, so
# both scans run one gitleaks, pinned by version and sha256 (designs 1597 and 1711).
# fetch_gitleaks DIR: download the pinned linux x64 release into DIR, check its sha256,
# unpack it and set GITLEAKS to the binary. On failure: return 1 with the reason in WHY.
GITLEAKS_V=8.30.1
GITLEAKS_SHA=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb

fetch_gitleaks() {
  _d=$1
  _tgz=gitleaks_${GITLEAKS_V}_linux_x64.tar.gz
  _url=https://github.com/gitleaks/gitleaks/releases/download/v$GITLEAKS_V/$_tgz
  mkdir -p "$_d" || { WHY="mkdir $_d failed"; return 1; }
  curl -sfL --proto '=https' -o "$_d/$_tgz" "$_url" || { WHY="download failed: $_url"; return 1; }
  _got=$(sha256sum "$_d/$_tgz" | awk '{print $1}')
  [ "$_got" = "$GITLEAKS_SHA" ] || { WHY="sha256 mismatch for $_tgz: expected $GITLEAKS_SHA, got $_got"; return 1; }
  tar -xzf "$_d/$_tgz" -C "$_d" gitleaks || { WHY="unpacking $_tgz failed"; return 1; }
  GITLEAKS=$_d/gitleaks
}
