#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""Unit tests for ci/host/public_audit.py (design 1711). Runs on Subaya's host lane as the
manual job public-audit-test. Ends with: REPO_CHECK name=public-audit-test result=pass|fail"""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import public_audit as pa  # noqa: E402


class Ids(unittest.TestCase):
    def test_kinds(self):
        t = "sim 22981 and host run 11807; bench run 303; Libero build 577; sim run 23263"
        self.assertEqual(pa.ids_in(t), {("sim", 22981), ("host", 11807), ("hw", 303),
                                        ("build", 577), ("sim", 23263)})

    def test_lists_and_ranges(self):
        t = "builds 810-815 and sims 11653, 11705; host runs 11590 and 11596"
        want = {("build", n) for n in range(810, 816)}
        want |= {("sim", 11653), ("sim", 11705), ("host", 11590), ("host", 11596)}
        self.assertEqual(pa.ids_in(t), want)

    def test_not_ids(self):
        # A Subaya roadmap stage, a plan ref, a word containing "build", and a date: only the
        # date's year survives, and triage accepts it in audit-accept.txt as "not a build".
        t = "Subaya build 10 (#1097), sim 7.A, rebuild 900, build 2026-12-17"
        self.assertEqual(pa.ids_in(t), {("build", 2026)})

    def test_tree_skips_vendored(self):
        with tempfile.TemporaryDirectory() as d:
            p = pathlib.Path(d)
            (p / "verif/third_party/x").mkdir(parents=True)
            (p / "verif/third_party/x/a.txt").write_text("sim 99999")
            (p / "notes.md").write_text("build 577")
            self.assertEqual(pa.ids_in_tree(d), [("build", 577)])


class Listings(unittest.TestCase):
    def test_apps_from_project_toml(self):
        toml = 'slug = "default"\n[[apps]]\nname = "x"\nslug = "bringup"\n  slug  =  "pcie-regen"\n'
        self.assertEqual(pa.app_slugs(toml), ["bringup", "default", "pcie-regen"])

    def test_ids_from_listings(self):
        builds = [{"data": [{"id": "863", "status": "succeeded"}, {"id": "578", "status": "failed"}]}]
        sims = {"items": [{"id": "23433", "tool": "host", "status": "failed"},
                          {"id": "23434", "tool": "ryusim", "status": "succeeded"},
                          {"id": "23435", "tool": "ryusim", "status": "queued"}]}
        self.assertEqual(pa.ids_from_listings(builds, sims),
                         {("build", 863), ("build", 578), ("host", 23433), ("sim", 23434)})


class Paths(unittest.TestCase):
    def test_classes(self):
        self.assertEqual(pa.path_class("fpga/pcie/component/work/PF_PCIE_C0/x.v"), "generated-ip")
        self.assertEqual(pa.path_class("fpga/x/designer/top/top.job"), "vendor-output")
        self.assertEqual(pa.path_class("docs/contest/SlotShield_Proposal.pdf"), "document")
        self.assertEqual(pa.path_class("fpga/License_silver.txt"), "licence-file")
        self.assertEqual(pa.path_class("site.lic"), "licence-file")
        self.assertIsNone(pa.path_class("verif/third_party/uvm-core/LICENSE.txt"))
        self.assertIsNone(pa.path_class("fpga/pcie/components/PF_PCIE_C0.tcl"))
        self.assertIsNone(pa.path_class("LICENSES/Apache-2.0.txt"))

    def test_history_sees_deleted_files(self):
        with tempfile.TemporaryDirectory() as d:
            def git(*a):
                subprocess.run(["git", "-C", d, "-c", "user.name=t", "-c", "user.email=t@example.com",
                                *a], check=True, capture_output=True)
            git("init", "-q")
            pathlib.Path(d, "a.pdf").write_bytes(b"%PDF-1.4")
            git("add", "a.pdf")
            git("commit", "-qm", "add")
            git("rm", "-q", "a.pdf")
            git("commit", "-qm", "remove")
            self.assertEqual([(c, p) for c, p, _ in pa.path_findings(d)], [("document", "a.pdf")])


def _write(p, gitleaks, paths, errors):
    (p / "gitleaks-tree.json").write_text(json.dumps(gitleaks))
    (p / "paths.txt").write_text(paths)
    (p / "fetch-errors.txt").write_text(errors)


class Verdict(unittest.TestCase):
    LEAKS = [
        {"RuleID": "flexlm-hostid", "File": "x.tcl", "StartLine": 3, "Commit": "",
         "Fingerprint": "x.tcl:flexlm-hostid:3", "Tags": []},
        {"RuleID": "audit-ipv4", "File": "y.md", "StartLine": 1, "Commit": "",
         "Fingerprint": "y.md:audit-ipv4:1", "Tags": ["report-only"]},
    ]

    def test_blocking_and_accept(self):
        with tempfile.TemporaryDirectory() as d:
            p = pathlib.Path(d)
            _write(p, self.LEAKS, "document\tdocs/a.pdf\tabc\ndocument\tdocs/b.pdf\tdef\n",
                   "build\t2026\tnot found\n")
            acc = p / "accept.txt"
            acc.write_text("document docs/a.pdf   # ours\nid build 2026  # a date, not a build\n")
            self.assertEqual(pa.verdict(d, str(acc)), 3)
            rep = json.loads((p / "audit-report.json").read_text())
            blocking = sorted((r["class"], r.get("rule") or r.get("path"))
                              for r in rep["rows"] if r["blocking"])
            self.assertEqual(blocking, [("document", "docs/b.pdf"), ("secret", "flexlm-hostid")])
            self.assertEqual(rep["counts"]["report-only"], 1)
            self.assertEqual(rep["blocking"], 2)

    def test_clean(self):
        with tempfile.TemporaryDirectory() as d:
            p = pathlib.Path(d)
            _write(p, [self.LEAKS[1]], "document\tdocs/a.pdf\tabc\n", "")
            acc = p / "accept.txt"
            acc.write_text("document docs/a.pdf\n")
            self.assertEqual(pa.verdict(d, str(acc)), 0)


if __name__ == "__main__":
    result = unittest.main(exit=False, verbosity=2).result
    ok = result.wasSuccessful()
    print(f"REPO_CHECK name=public-audit-test result={'pass' if ok else 'fail'}")
    sys.exit(0 if ok else 1)
