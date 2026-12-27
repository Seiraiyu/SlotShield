# The flip: making Seiraiyu/SlotShield public (env 4.C)

Design 1711, "The flip". A member drives this runbook. The steps marked **David** are his alone:
they use his credentials, or they can't be undone. No agent changes the repository's visibility.

**Read this first.** Going public can't be taken back. Forks, clones and caches outlive a switch
back to private. If something is found after the flip, it's fixed forward: rotate the credential,
then remove it. Getting it out of GitHub's caches needs GitHub Support. Switching back to private
is David's call, and it doesn't undo the exposure.

**Standing rules** (CONTRIBUTING, "Never run a fork's commit"):

- never run `ci/run`, `suya ci run --ref` or any other Subaya command on a commit that came from
  a fork;
- never push a fork's branch into this repo without review.

## Steps

1. **Merged and closed.** env 4.A and 4.B are merged, and every row of `docs/public/audit.md`
   "Findings" has a decision.

2. **A clean audit on `main`.** On a checkout of `origin/main`:

       ci/run public-audit; echo "exit $?"

   It must pass, or fail only on rows already accepted. Post the host run id to the coxswain.

3. **Settings, rulesets and gates.**

       ci/protect --check; echo "exit $?"        # 0
       ci/public-check; echo "exit $?"           # 0
       for i in 1158 1159 1160 1168; do gh issue view $i -R Seiraiyu/subaya-platform --json number,state --jq '"\(.number) \(.state)"'; done
       gh pr view 1180 -R Seiraiyu/subaya-platform --json state,mergeCommit --jq '{state, merge: .mergeCommit.oid}'

   Go on only if every gating row of `docs/public/audit.md` "Gates before the flip" is met.
   #1158 may stay open, since the standing rules above cover it. #1159 must be fixed: #1180 (which
   carries ci 15.A and supersedes #1165) merged and deployed. Ask the coxswain to confirm the deploy
   with Subaya. #1168 doesn't gate the flip (audit.md row 9).

4. **David: revoke the two audit tokens** at their source:
   - GitHub, Settings → Developer settings → Personal access tokens → Fine-grained tokens: the
     SlotShield audit token → Delete.
   - Subaya: the read-only API key minted for `SS_AUDIT_SUYA` → Revoke.

   On his go, a member deletes the org secret entries:

       suya org secret rm SS_AUDIT_GH && suya org secret rm SS_AUDIT_SUYA && suya org secret list

5. **David: change the visibility.** GitHub, the repository's Settings → General → Danger Zone →
   Change visibility → Make public.

6. **On David's go, given with step 5:** a member turns on secret scanning, push protection and
   private vulnerability reporting. These are reversible settings, not part of the flip itself.

       gh api -X PATCH repos/Seiraiyu/SlotShield --input - <<'EOF'
       {"security_and_analysis": {"secret_scanning": {"status": "enabled"},
                                  "secret_scanning_push_protection": {"status": "enabled"}}}
       EOF
       gh api -X PUT repos/Seiraiyu/SlotShield/private-vulnerability-reporting

7. **Check the public state.**

       ci/public-check --public; echo "exit $?"  # 0

   This checks:
   - the repo is public;
   - anonymous `git ls-remote` and an anonymous README download work;
   - secret scanning, push protection and private vulnerability reporting are on;
   - Actions are off and both rulesets match;
   - only the listed writers have write access;
   - no pull request from a fork has a `subaya-connector` check suite.

8. **Record.** A small PR adds the run ids and the step 7 output to `docs/public/audit.md`
   "After the flip". It also records the token-less read of the public check-run output (row 12).
   The coxswain updates CLAUDE.md's "the repo is private" line and its fork-PR *TBD*.

If step 7 fails, fix it forward and run it again.

## Later

When outside contributions open after the submission tag (CONTRIBUTING), set
`pull_request_creation_policy` back to `all` in `docs/public/settings.toml` and on GitHub, in one PR.
