#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""ci/host/public_audit.py: the parts of the public-audit job (design 1711) that aren't gitleaks.

  ids ROOT...                 print every Subaya id the files under ROOTs cite, "<kind> <id>" per line
  paths MIRROR                print "<class>\t<path>\t<blob>" for every blob, on every ref, whose path
                              is a third-party document, generated vendor IP, vendor output or a licence
  gather-github OUT MIRROR NOTES
                              write issue, PR, review and comment text, and the output of every check
                              run on every commit in MIRROR, into OUT (needs SS_AUDIT_GH). If the token
                              can't read check runs (HTTP 403), say so in NOTES and go on: the Subaya
                              logs the check output is built from are the stand-in (subaya-ids)
  subaya-ids SUYA PROJECT_TOML
                              print "<kind> <id>" for every build of every App in PROJECT_TOML and the
                              200 most recent finished sim and host runs (suya's listing limit)
  verdict OUT ACCEPT          judge OUT/gitleaks-*.json, OUT/paths.txt and OUT/fetch-errors.txt against
                              ACCEPT; write OUT/audit-report.json; exit 0 clean, 3 with blocking rows

Stdlib only (the subaya/host image's Python 3.11). It reads the token from the environment and never
prints it.
"""
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.error
import urllib.request

REPO = "Seiraiyu/SlotShield"
API = "https://api.github.com"

# How the repo, PRs and commit messages cite Subaya ids ("sim 22981", "builds 810-815",
# "host runs 11590 and 11596", "bench run 303"). Order matters only for readability.
_LIST = r"(\d{1,6}(?:\s*(?:,|and|/|-|–|to)\s*\d{1,6})*)"
ID_RES = [
    ("host", re.compile(r"\bhost runs?\s+" + _LIST, re.I)),
    ("hw", re.compile(r"\bbench runs?\s+" + _LIST, re.I)),
    ("sim", re.compile(r"\bsim(?:s|\s+runs?)?\s+" + _LIST, re.I)),
    ("build", re.compile(r"\bbuilds?\s+" + _LIST, re.I)),
]
# Smaller numbers are stage refs ("Subaya build 10") or plan refs ("sim 7.A"), not ids.
MIN_ID = {"host": 100, "hw": 1, "sim": 100, "build": 100}
MAX_RANGE = 50
# The tests are full of example ids ("sim 99999"); they aren't citations.
SKIP_PREFIXES = (".git/", "verif/third_party/", "verif/kat/vectors/", "ci/out/", "ci/host/public_audit_test.py")
SKIP_SUFFIXES = (".pdf", ".fst", ".gz", ".job")

# First match wins. Paths are repo-relative, as git rev-list --objects prints them.
PATH_RULES = [
    ("generated-ip", re.compile(r"(^|/)component/work/|_C0\.(v|vhd)$|\.cxf$")),
    ("vendor-output", re.compile(r"(^|/)(designer|synthesis)/|\.prjx$|\.job$|\.stp$")),
    ("licence-file", re.compile(r"\.lic$|(^|/)fpga/.*\.dat$|(^|/)fpga/(.*/)?License[^/]*\.txt$|^License[^/]*\.txt$", re.I)),
    ("document", re.compile(r"\.pdf$", re.I)),
]


def ids_in(text):
    found = set()
    for kind, rx in ID_RES:
        for m in rx.finditer(text):
            for tok in re.finditer(r"(\d+)(?:\s*[-–]\s*(\d+))?", m.group(1)):
                a = int(tok.group(1))
                b = int(tok.group(2)) if tok.group(2) else None
                if b is not None and a < b <= a + MAX_RANGE:
                    nums = range(a, b + 1)
                else:
                    nums = [a] if b is None else [a, b]
                found.update((kind, n) for n in nums if n >= MIN_ID[kind])
    return found


def ids_in_tree(*roots):
    found = set()
    for root in roots:
        root = pathlib.Path(root)
        for f in root.rglob("*"):
            rel = f.relative_to(root).as_posix()
            if rel.startswith(SKIP_PREFIXES) or not f.is_file() or rel.lower().endswith(SKIP_SUFFIXES):
                continue
            found |= ids_in(f.read_text(encoding="utf-8", errors="ignore"))
    return sorted(found)


def path_class(path):
    for cls, rx in PATH_RULES:
        if rx.search(path):
            return cls
    return None


def path_findings(repo):
    out = subprocess.run(["git", "-C", repo, "rev-list", "--objects", "--all"],
                         check=True, capture_output=True, text=True).stdout
    rows = set()
    for line in out.splitlines():
        sha, _, path = line.partition(" ")
        cls = path_class(path) if path else None
        if cls:
            rows.add((cls, path, sha))
    return sorted(rows)


def gh(path, token):
    url = path if path.startswith("https://") else API + path
    items = []
    while url:
        req = urllib.request.Request(url, headers={
            "Authorization": "Bearer " + token,
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "slotshield-public-audit",
        })
        with urllib.request.urlopen(req, timeout=60) as r:
            data = json.load(r)
            link = r.headers.get("Link", "")
        if isinstance(data, dict) and "check_runs" in data:
            data = data["check_runs"]
        if not isinstance(data, list):
            return data
        items.extend(data)
        m = re.search(r'<([^>]+)>;\s*rel="next"', link)
        url = m.group(1) if m else None
    return items


def app_slugs(project_toml_text):
    return sorted(set(re.findall(r'^\s*slug\s*=\s*"([^"]+)"', project_toml_text, re.M)))


FINISHED = {"succeeded", "failed", "cancelled", "timeout", "error"}


def ids_from_listings(build_lists, sim_list):
    found = set()
    for bl in build_lists:
        for b in bl.get("data") or []:
            found.add(("build", int(b["id"])))
    for r in sim_list.get("items") or []:
        if r.get("status") in FINISHED:
            found.add(("host" if r.get("tool") == "host" else "sim", int(r["id"])))
    return found


def subaya_ids(suya, project_toml):
    def run(*a):
        return json.loads(subprocess.run([suya, *a], check=True, capture_output=True, text=True).stdout)
    proj = os.environ["SUBAYA_PROJECT"]
    slugs = app_slugs(pathlib.Path(project_toml).read_text(encoding="utf-8"))
    builds = [run("build", "list", s, "--project", proj) for s in slugs]
    sims = run("sim", "list", "--project", proj, "--limit", "200", "--json")
    return sorted(ids_from_listings(builds, sims))


def gather_github(out, mirror, notes):
    token = os.environ["SS_AUDIT_GH"]
    out = pathlib.Path(out)
    out.mkdir(parents=True, exist_ok=True)
    n = 0

    def w(name, *parts):
        nonlocal n
        (out / name).write_text("\n\n".join(str(p) for p in parts if p), encoding="utf-8")
        n += 1

    # /issues lists pull requests too, so this covers every PR's title and body.
    for it in gh(f"/repos/{REPO}/issues?state=all&per_page=100", token):
        w(f"issue-{it['number']}.md", it.get("title"), it.get("body"))
    for c in gh(f"/repos/{REPO}/issues/comments?per_page=100", token):
        w(f"issue-comment-{c['id']}.md", c.get("body"))
    for c in gh(f"/repos/{REPO}/pulls/comments?per_page=100", token):
        w(f"review-comment-{c['id']}.md", c.get("path"), c.get("diff_hunk"), c.get("body"))
    for p in gh(f"/repos/{REPO}/pulls?state=all&per_page=100", token):
        for rv in gh(f"/repos/{REPO}/pulls/{p['number']}/reviews?per_page=100", token):
            w(f"review-{rv['id']}.md", rv.get("body"))
    shas = subprocess.run(["git", "-C", mirror, "rev-list", "--all"],
                          check=True, capture_output=True, text=True).stdout.split()
    try:
        gh(f"/repos/{REPO}/commits/{shas[0]}/check-runs?per_page=1", token)
    except urllib.error.HTTPError as e:
        if e.code != 403:
            raise
        # A fine-grained token has no "Checks" permission (David, 2026-12-24). Check-run output is
        # built by subaya-connector from the Subaya job logs, which subaya-ids fetches instead.
        msg = (f"check-runs: unavailable to SS_AUDIT_GH (HTTP 403); stand-in: the Subaya logs the "
               f"check output is built from (every App build, recent runs, cited runs)")
        pathlib.Path(notes).write_text(msg + "\n", encoding="utf-8")
        print(msg)
        shas = []
    for sha in shas:
        for cr in gh(f"/repos/{REPO}/commits/{sha}/check-runs?per_page=100", token):
            o = cr.get("output") or {}
            parts = [cr.get("name"), (cr.get("app") or {}).get("slug"), o.get("title"),
                     o.get("summary"), o.get("text")]
            if o.get("annotations_count"):
                for a in gh(f"/repos/{REPO}/check-runs/{cr['id']}/annotations?per_page=100", token):
                    parts += [a.get("path"), a.get("message"), a.get("raw_details")]
            w(f"check-{sha[:12]}-{cr['id']}.txt", *parts)
    print(f"gather-github: {n} texts; check runs read for {len(shas)} commits")


def load_accept(path):
    keys = set()
    p = pathlib.Path(path)
    if p.exists():
        for line in p.read_text(encoding="utf-8").splitlines():
            line = line.split("#", 1)[0].strip()
            if line:
                keys.add(" ".join(line.split()))
    return keys


def _rows(rd, name, fields):
    f = rd / name
    if not f.exists():
        return []
    return [line.split("\t", fields - 1) for line in f.read_text(encoding="utf-8").splitlines() if line.strip()]


def verdict(out, accept_path):
    rd = pathlib.Path(out)
    accept = load_accept(accept_path)
    rows = []
    for f in sorted(rd.glob("gitleaks-*.json")):
        surface = f.stem[len("gitleaks-"):]
        for x in json.loads(f.read_text(encoding="utf-8") or "[]"):
            ro = "report-only" in (x.get("Tags") or [])
            rows.append({"surface": surface, "class": "report-only" if ro else "secret",
                         "rule": x.get("RuleID"), "path": x.get("File"), "line": x.get("StartLine"),
                         "commit": x.get("Commit") or None, "fingerprint": x.get("Fingerprint"),
                         "blocking": not ro})
    for cls, path, blob in _rows(rd, "paths.txt", 3):
        ok = f"{cls} {path}" in accept
        rows.append({"surface": "history-paths", "class": cls, "path": path, "blob": blob,
                     "accepted": ok, "blocking": not ok})
    for kind, ident, why in _rows(rd, "fetch-errors.txt", 3):
        ok = f"id {kind} {ident}" in accept
        rows.append({"surface": "subaya-ids", "class": "unfetched-id", "kind": kind, "id": ident,
                     "why": why, "accepted": ok, "blocking": not ok})
    counts = {}
    for r in rows:
        counts[r["class"]] = counts.get(r["class"], 0) + 1
    blocking = [r for r in rows if r["blocking"]]
    (rd / "audit-report.json").write_text(
        json.dumps({"counts": counts, "blocking": len(blocking), "rows": rows}, indent=1), encoding="utf-8")
    print(f"public-audit: {len(rows)} findings, {len(blocking)} blocking; by class {json.dumps(counts, sort_keys=True)}")
    for r in blocking:
        print("BLOCKING", r["surface"], r["class"], r.get("rule") or r.get("kind") or "-",
              r.get("path") or r.get("id") or "-", r.get("line") or "-", r.get("commit") or r.get("blob") or "-")
    return 3 if blocking else 0


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    cmd, args = argv[1], argv[2:]
    if cmd == "ids":
        for kind, n in ids_in_tree(*args):
            print(kind, n)
    elif cmd == "paths":
        for cls, path, blob in path_findings(args[0]):
            print(f"{cls}\t{path}\t{blob}")
    elif cmd == "gather-github":
        gather_github(args[0], args[1], args[2])
    elif cmd == "subaya-ids":
        for kind, n in subaya_ids(args[0], args[1]):
            print(kind, n)
    elif cmd == "verdict":
        return verdict(args[0], args[1])
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
