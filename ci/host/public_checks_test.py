#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""Unit tests for ci/host/public_checks.py's verdict (env 4.C). No network. Run on Subaya as the
public-checks-test job (manual)."""
import io, contextlib, importlib.util, json, sys, tempfile, unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("public_checks", HERE / "public_checks.py")
pc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pc)

def run(runs, findings):
    d = Path(tempfile.mkdtemp())
    (d / "s.json").write_text(json.dumps({"commits": 2, "check_runs": runs}))
    (d / "g.json").write_text(json.dumps(findings))
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        rc = pc.verdict(str(d / "s.json"), str(d / "g.json"))
    return rc, out.getvalue()

CLEAN = {"where": "main~0", "sha": "a" * 40, "id": 1, "name": "plain-smoke",
         "app": "subaya-connector", "log_markers": []}

class Verdict(unittest.TestCase):
    def test_clean(self):
        self.assertEqual(run([CLEAN], [])[0], 0)

    def test_a_log_line_fails(self):
        bad = dict(CLEAN, log_markers=["TB_RESULT"])
        rc, out = run([bad], [])
        self.assertEqual(rc, 1)
        self.assertIn("plain-smoke (check run 1) shows log text: TB_RESULT", out)

    def test_another_apps_log_line_is_not_ours(self):
        other = dict(CLEAN, app="some-other-app", log_markers=["Error"])
        self.assertEqual(run([CLEAN, other], [])[0], 0)

    def test_a_blocking_gitleaks_finding_fails(self):
        rc, out = run([CLEAN], [{"RuleID": "flexlm-license-path", "File": "text/x.txt", "Tags": []}])
        self.assertEqual(rc, 1)
        self.assertIn("gitleaks flexlm-license-path in text/x.txt", out)

    def test_a_report_only_finding_passes(self):
        rc, _ = run([CLEAN], [{"RuleID": "audit-ipv4", "File": "text/x.txt", "Tags": ["report-only"]}])
        self.assertEqual(rc, 0)

    def test_nothing_read_fails(self):
        rc, out = run([], [])
        self.assertEqual(rc, 1)
        self.assertIn("no subaya-connector check runs read", out)

    def test_markers(self):
        self.assertEqual(pc.log_markers("pass\nlane sim, run 23675\nhttps://example.invalid/x"), [])
        self.assertEqual(pc.log_markers("TB_RESULT tb=x\n[libero] timing=met"), ["TB_RESULT", "[libero]"])

if __name__ == "__main__":
    r = unittest.main(exit=False, verbosity=2).result
    print(f"public-checks-test: {r.testsRun} tests")
    print(f"REPO_CHECK name=public-checks-test result={'pass' if r.wasSuccessful() else 'fail'}")
    sys.exit(0 if r.wasSuccessful() else 1)
