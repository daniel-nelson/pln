---
name: pln-simplify
description: Map a codebase's concepts and ownership, identify bounded consolidation or deletion opportunities, execute an adopted simplification through pln's existing lifecycle, and verify the exact candidate. Use when the user invokes `{{PLN_SIMPLIFY_CMD}}` or asks for a deliberate repository simplification, architecture decluttering, duplicate-owner consolidation, obsolete-path retirement, or a recurring lean-codebase assessment. A valid outcome is `nothing worth changing`.
---

# pln-simplify — map, simplify, verify

Run a bounded simplification assessment without turning deletion volume into a goal. Concept reduction outranks line reduction. Preserve behavior, public and compatibility contracts, persisted state, destructive boundaries, and user decisions.

**Resolve pln's install:** find the first directory below whose `bin/pln-assurance` is executable and reuse that absolute path as `PLN_DIR`:

`$HOME/.claude/skills/pln`, `$HOME/.agents/skills/pln`, `.claude/skills/pln`, `.agents/skills/pln`.

If none exists, stop and ask the user to run this skill's parent `setup`. Then read `{{OUTPUT_ROOT}}/SKILL.md` in full. Its readiness sweep, interaction discipline, model routing, context firewall, host-native spawning, active-turn lifecycle, and durable plan rules govern this run.

## Lifecycle ownership

This skill owns only mapping, simplification synthesis, and final verification. Reuse the generated `{{PLN_CMD}}` router and phase documents for plan location, the initial outline checkpoint, one-question-at-a-time interview, plan review, master-plan approval, scheduling, item implementation, blocker recovery, and exact-candidate assurance. Load those documents when the phase reaches them; do not copy or restate their policies.

The coordinator never performs worker judgment inline and never edits implementation itself. `{{PLN_SIMPLIFY_CMD}}` never invokes `{{PLN_PR_CMD}}` automatically and never broadens a bounded candidate into unrelated cleanup.

## Simplification admission gate

Before taking the first phase-routed action, read the installed shared behavior-preservation contract at `{{OUTPUT_ROOT}}/src/workers/behavior-preservation.md`; it is the single owner of the detailed admission policy. Mapping may discover and synthesize candidates, but no simplifying candidate may enter the outline or any later phase unless its complete canonical `Safety disposition` is `admit`, every required conjunct is `pass`, and every required evidence field is specific enough to rerun. Missing, unknown, incomplete, malformed, or non-`admit` proof retains the surface. If no candidate clears that gate, `nothing worth changing` is a successful outcome. Do not turn incomplete proof into a question or manufacture work to make the run look productive.

## Phase router

The ordinary `PLAN.md` dashboard remains the durable coordinator ledger. Its `Phase` is one of `map-synthesize`, `interview`, `review-approval`, `implementation`, `blocker`, `verify-record`, or `complete`.

- `map-synthesize` → `{{OUTPUT_ROOT}}/phases/pln-simplify/map-synthesize.md`
- `interview` → `{{OUTPUT_ROOT}}/phases/pln/interview.md`
- `review-approval` → `{{OUTPUT_ROOT}}/phases/pln/review-approval.md`
- `implementation` → `{{OUTPUT_ROOT}}/phases/pln/implementation.md`
- `blocker` → `{{OUTPUT_ROOT}}/phases/pln/blocker.md`
- `verify-record` → `{{OUTPUT_ROOT}}/phases/pln-simplify/verify-record.md`

Read exactly one mapped phase before its first action. Use the existing phase verbatim except for one adapter seam: when the reused implementation phase would transition to `finish-ship`, write `Phase: verify-record` instead. This prevents a second implementation/blocker/assurance owner while keeping simplification's final verification distinct. Unknown or contradictory state fails closed.

On a new run create the ordinary plan skeleton through `map-synthesize`. The initial outline checkpoint and later master-plan adoption are both mandatory. On resume, reconcile the plan, manifest, worktrees, and handoffs before acting.
