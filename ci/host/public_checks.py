#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""ci/host/public_checks.py (env 4.C, design 1711; docs/public/audit.md row 12): read, with no
token, the check runs GitHub shows anyone for Seiraiyu/SlotShield, on main's last 20 commits and
the heads of the 20 newest pull requests (42 requests: the anonymous limit is 60 an hour).
  public_checks.py fetch TEXTDIR SUMMARY.json      one text file per check run, for gitleaks
       exit 0 read; 3 refused (HTTP 401/403/404: private, or the anonymous limit); 2 other error
  public_checks.py verdict SUMMARY.json GITLEAKS.json
       exit 0 pass, 1 fail: a subaya-connector check that shows log text, a blocking gitleaks
       finding, or no subaya-connector check read at all
Since Subaya ci 15.A (#1159, shipped in #1180) a public repo's check carries pass/fail, the lane, the run id
and links only, so any of the markers below means a log tail reached the public page."""
import json, os, sys, urllib.error, urllib.request

REPO = "Seiraiyu/SlotShield"
APP = "subaya-connector"
API = "https://api.github.com"
N_MAIN = 20
N_PRS = 20
# Lines our jobs print and a log tail would carry; none belongs in a verdict-and-links check.
MARKERS = ["TB_RESULT", "REPO_CHECK", "UVM_ERROR", "UVM_FATAL", "[libero]", "[runner]", "[bench]",
           "Error:", "License", "licen"]


class Refused(Exception):
    pass


def get(path):
    req = urllib.request.Request(API + path, headers={
        "Accept": "application/vnd.github+json", "User-Agent": "slotshield-public-checks"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        if e.code in (401, 403, 404):
            raise Refused(f"GET {path}: HTTP {e.code}")
        raise


def log_markers(text):
    return [m for m in MARKERS if m in text]


def fetch(textdir, summary):
    os.makedirs(textdir, exist_ok=True)
    heads = [(f"main~{i}", c["sha"])
             for i, c in enumerate(get(f"/repos/{REPO}/commits?sha=main&per_page={N_MAIN}"))]
    for pr in get(f"/repos/{REPO}/pulls?state=all&sort=created&direction=desc&per_page={N_PRS}"):
        heads.append((f"PR #{pr['number']}", pr["head"]["sha"]))
    runs = []
    for where, sha in heads:
        for cr in get(f"/repos/{REPO}/commits/{sha}/check-runs?per_page=100").get("check_runs", []):
            o = cr.get("output") or {}
            body = "\n".join(str(o.get(k) or "") for k in ("title", "summary", "text"))
            with open(os.path.join(textdir, f"{sha[:12]}-{cr['id']}.txt"), "w") as f:
                f.write(f"{cr.get('name')}\n{body}\n")
            runs.append({"where": where, "sha": sha, "id": cr["id"], "name": cr.get("name"),
                         "app": (cr.get("app") or {}).get("slug"), "log_markers": log_markers(body)})
    with open(summary, "w") as f:
        json.dump({"commits": len(heads), "check_runs": runs}, f, indent=1)
    print(f"public-checks: {len(heads)} commits, {len(runs)} check runs read with no token")


def verdict(summary, report):
    s = json.load(open(summary))
    findings = json.load(open(report)) or []
    ours = [r for r in s["check_runs"] if r.get("app") == APP]
    shown = [r for r in ours if r.get("log_markers")]
    blocking = [f for f in findings if "report-only" not in (f.get("Tags") or [])]
    for r in shown[:20]:
        print(f"public-checks: {r['where']} {r['name']} (check run {r['id']}) shows log text: "
              f"{', '.join(r['log_markers'])}")
    for f in blocking[:20]:
        print(f"public-checks: gitleaks {f.get('RuleID')} in {f.get('File')}")
    if not ours:
        print("public-checks: no subaya-connector check runs read: nothing was checked")
    print(f"public-checks: {len(ours)} subaya-connector check runs, {len(shown)} showing log text, "
          f"{len(blocking)} blocking gitleaks findings")
    return 0 if ours and not shown and not blocking else 1


if __name__ == "__main__":
    try:
        if sys.argv[1] == "fetch":
            fetch(sys.argv[2], sys.argv[3])
            sys.exit(0)
        if sys.argv[1] == "verdict":
            sys.exit(verdict(sys.argv[2], sys.argv[3]))
    except Refused as e:
        print(f"public-checks: anonymous read refused: {e}")
        sys.exit(3)
    except (IndexError, OSError, ValueError, KeyError) as e:
        print(f"public-checks: error: {e!r}")
        sys.exit(2)
    print("usage: public_checks.py fetch TEXTDIR SUMMARY.json | verdict SUMMARY.json GITLEAKS.json")
    sys.exit(2)
