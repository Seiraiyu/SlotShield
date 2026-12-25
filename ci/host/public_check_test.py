#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""Unit tests for ci/public-check (env 4.B): every GitHub answer comes from a fixture, so nothing
here reaches GitHub. Run on Subaya as the public-check-test job (manual)."""
import contextlib, copy, importlib.machinery, importlib.util, io, json, os, sys, tempfile, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
loader = importlib.machinery.SourceFileLoader("public_check", str(ROOT / "ci/public-check"))
spec = importlib.util.spec_from_loader("public_check", loader)
pc = importlib.util.module_from_spec(spec)
loader.exec_module(pc)

SLUG = "Seiraiyu/SlotShield"
OWN = {"full_name": SLUG}

def base(public=False):
    repo = {"visibility": "public" if public else "private", "allow_forking": public,
            "has_wiki": False, "has_projects": False, "has_discussions": False, "has_issues": True,
            "default_branch": "main", "pull_request_creation_policy": "collaborators_only",
            "security_and_analysis": {
                "secret_scanning": {"status": "enabled" if public else "disabled"},
                "secret_scanning_push_protection": {"status": "enabled" if public else "disabled"}}}
    return {
        "": repo,
        "actions/permissions": {"enabled": False},
        "private-vulnerability-reporting": {"enabled": True},
        "collaborators?affiliation=all&per_page=100": [
            {"login": "stonelyd", "permissions": {"admin": True, "push": True}},
            {"login": "davidstonely", "permissions": {"pull": True}}],
        "teams?per_page=100": [],
        "pulls?state=all&per_page=100": [
            {"number": 1, "head": {"sha": "a" * 40, "repo": OWN}},
            {"number": 48, "head": {"sha": "b" * 40, "repo": {"full_name": "someone/SlotShield"}}},
            {"number": 49, "head": {"sha": "c" * 40, "repo": None}}],
        "commits/" + "b" * 40 + "/check-suites?app_id=3943508": {"total_count": 0},
        "commits/" + "c" * 40 + "/check-suites?app_id=3943508": {"total_count": 0},
        "anon": {"ls_remote": 0, "readme": 200},
    }

def run(fixture, *args, protect="true"):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(fixture, f)
    os.environ["CI_PUBLIC_PROTECT"] = protect
    out = io.StringIO()
    try:
        with contextlib.redirect_stdout(out):
            rc = pc.main(["--fixture", f.name, *args])
    finally:
        os.unlink(f.name)
    return rc, out.getvalue()

class BeforeFlip(unittest.TestCase):
    def test_clean(self):
        rc, out = run(base())
        self.assertEqual(rc, 0, out)
        self.assertIn("2 pull request(s) from forks checked", out)

    def test_wiki_on_is_drift(self):
        f = base(); f[""]["has_wiki"] = True
        rc, out = run(f)
        self.assertEqual(rc, 1, out)
        self.assertIn("DRIFT repo.has_wiki", out)

    def test_actions_on_is_drift(self):
        f = base(); f["actions/permissions"]["enabled"] = True
        self.assertEqual(run(f)[0], 1)

    def test_fork_pr_with_a_suite_fails(self):
        f = base(); f["commits/" + "b" * 40 + "/check-suites?app_id=3943508"]["total_count"] = 1
        rc, out = run(f)
        self.assertEqual(rc, 1, out)
        self.assertIn("DRIFT fork PR #48", out)

    def test_deleted_fork_is_checked(self):
        f = base(); f["commits/" + "c" * 40 + "/check-suites?app_id=3943508"]["total_count"] = 2
        rc, out = run(f)
        self.assertIn("DRIFT fork PR #49", out)

    def test_unlisted_writer_fails(self):
        f = base(); f["collaborators?affiliation=all&per_page=100"].append(
            {"login": "mallory", "permissions": {"push": True}})
        rc, out = run(f)
        self.assertEqual(rc, 1, out)
        self.assertIn("DRIFT write access: mallory", out)

    def test_team_with_write_fails(self):
        f = base(); f["teams?per_page=100"] = [{"slug": "everyone", "permission": "push"}]
        self.assertIn("DRIFT write access: team everyone", run(f)[1])

    def test_ruleset_drift_fails(self):
        rc, out = run(base(), protect="false")
        self.assertEqual(rc, 1, out)
        self.assertIn("DRIFT rulesets match ci/protect", out)

    def test_public_repo_fails_before_flip(self):
        rc, out = run(base(public=True))
        self.assertIn("DRIFT repo.visibility", out)

    def test_missing_answer_is_an_error(self):
        f = base(); del f["teams?per_page=100"]
        self.assertEqual(run(f)[0], 2)

class AfterFlip(unittest.TestCase):
    def test_clean(self):
        rc, out = run(base(public=True), "--public")
        self.assertEqual(rc, 0, out)

    def test_push_protection_off_fails(self):
        f = base(public=True)
        f[""]["security_and_analysis"]["secret_scanning_push_protection"]["status"] = "disabled"
        rc, out = run(f, "--public")
        self.assertIn("DRIFT security_and_analysis.secret_scanning_push_protection", out)

    def test_anonymous_read_fails(self):
        f = base(public=True); f["anon"] = {"ls_remote": 128, "readme": 404}
        rc, out = run(f, "--public")
        self.assertEqual(rc, 1, out)
        self.assertIn("DRIFT anonymous git ls-remote", out)

    def test_private_repo_fails_after_flip(self):
        self.assertIn("DRIFT repo.visibility", run(base(), "--public")[1])

if __name__ == "__main__":
    r = unittest.main(exit=False, verbosity=2).result
    ok = r.wasSuccessful()
    print(f"public-check-test: {r.testsRun} tests")
    # ci/run passes a host check only when its REPO_CHECK line ends in result=pass
    print(f"REPO_CHECK name=public-check-test result={'pass' if ok else 'fail'}")
    sys.exit(0 if ok else 1)
