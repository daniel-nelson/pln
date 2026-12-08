---
name: pln-simplify-phase-verify-record
---

# /pln-simplify phase: verify and record

<!-- pln:include active-turn-lifecycle -->

Enter only after the existing `{{PLN_CMD}}` implementation phase has checkpointed every adopted simplification item. Reuse `{{OUTPUT_ROOT}}/src/workers/final-verification.md`, the shared assurance policy, and the plan's exact gauntlet; this phase adds only the result record. A `nothing worth changing` assessment changed no file and has nothing to verify: record it in `PLAN.md` as the assessment's result and set `Phase: complete`.

<!-- pln:include assurance-policy -->

After ordinary checkpoints:

1. Record the working branch and its exact HEAD. Require a clean non-ignored tree.
2. Fingerprint this HEAD with `bin/pln-assurance`, then dispatch one fresh judgment worker under `{{OUTPUT_ROOT}}/src/workers/final-verification.md`. It runs the plan's full gauntlet once. Recompute the exact-candidate fingerprint afterward. A mismatch or any failed/absent check fails the verification. A check the execution environment refused is neither a mismatch nor a failed check — the worker marks the aggregate environment-blocked and stops there, because clearing a refusal needs access it does not hold, and the rule under 3 is what you do with that.
3. On failure, record the failure in `PLAN.md` and stop. Do not revert, amend, or rewrite the simplification commits: whether to repair or revert them is the user's call. A refusal is not that failure and this step does not run on one.

   **A refused command leaves the gauntlet incomplete — not failed, and not destroyed.** An environment refusal — a denied write, a blocked network call, a capability the worker was not given — is not a verification result: the attempt is not spent and the candidate is not implicated. You hold access the worker you dispatched does not, so the rerun is yours: run exactly that one command against the tested HEAD, with the access it needs, its output redirected to the assigned evidence file and never read back into coordinator context. What reaches this context is the command's exit status plus three recorded facts — **which command was refused, the exact refusal, and what access the rerun was granted**. An exit status is bounded metadata, not a log, so the context firewall holds without a second agent between you and the result. What still forces a whole repeat is the tree changing or the command set changing; a refusal does neither.

   Two conditions on combining that rerun with the recorded run, both answerable before you act. **Completeness:** every command in the recorded set carries a result, from the recorded run or from a named rerun. A command that never executed makes the gauntlet incomplete, and an incomplete gauntlet is not a pass, so it never reaches the success record in 4. **The refusal must not be a claim about the code:** where the simplification's own diff against the source HEAD the plan recorded touches the refused command, or changed what that command requires, the refusal *is* a verification result and the rerun does not repair it. A simplification that removed what a command needed is exactly what this gauntlet exists to catch, and a rerun granted the access the removal now demands hides it.

   **What that produces is a qualified pass, not a green.** Record it with the durable result as green except the named command, which ran at elevated access, carrying both environment hashes — the one the refused pass ran under and the one the rerun ran under. A command can pass *because* of the privilege it was rerun under, and nothing here tells that apart from a command that merely needed the privilege in order to run, so the qualification is disclosed rather than absorbed into a green nobody can audit. Where the refusal is never cleared — the access is not yours to grant either — the run records an incomplete gauntlet and stops.
4. On success, verify HEAD still equals the tested commit, then record the result in `PLAN.md`.

Set `Phase: complete` only after that durable result record. `{{PLN_SIMPLIFY_CMD}}` does not auto-run `{{PLN_PR_CMD}}`; a later ship request follows `{{PLN_PR_CMD}}`.
