---
name: pln-phase-outline
---

# /pln phase: outline

<!-- pln:include active-turn-lifecycle -->

Read this file in full before the first outline action. It owns pre-flight, plan allocation, skeleton creation, the editable outline checkpoint and the item research it dispatches, and the transition into interview. It does not own any item-level interview question or implementation.

Create `PLAN.md` with `Phase: outline` in its own top-level `## Phase` section before showing the dashboard. If the user edits scope, update the skeleton and keep `Phase: outline`. In normal and auto modes, missing confirmation leaves `Phase: outline`: do not infer confirmation from auto mode or start the interview, review, scheduling, or implementation. After the user accepts the displayed outline—or after delegated mode displays it—finish all outline writes, set `Phase: interview`, then read the mapped interview phase in full before its first action.

**A run `{{AUTO_PLN_CMD}}` started asks none of this phase's questions.** Not an earlier pull request's deployment steps, not who wrote a document, not where the to-do list lives, not a migration or tracker offer, not an unclear verification command. `{{OUTPUT_ROOT}}/auto-pln/SKILL.md` says what it records in place of each answer. Write its `Mode: auto-pln` line under the cursor with the skeleton; a later phase or a restarted session knows the run by that line.

**The active-turn lifecycle's one named exception lives here.** An outline turn that ends on a question — from the to-do-location question through every showing of the outline checkpoint — may end with two kinds of work still running: the pre-flight research worker, and the checkpoint's item research wave. Nothing else qualifies. The question is open, so the lifecycle's hold applies in full: step 2 of its terminal-state audit (consume every completed result) is waived while it stands, and each worker finishes into its own artifacts, unread. A completion that wakes the coordinator while that question is open gets no output at all — no tool call and no text. The user's answer ends the hold: that turn reconciles every handle and consumes whatever has landed before it does anything else.

## The workflow (sequential steps)

Steps 1–8 run in order, top to bottom. The skill has two distinct conversational phases separated by an explicit approval gate:

- **Interview phase** (Step 3) — questions only, no code changes, no commits. Walks every item end-to-end, captures decisions in the master plan.
- **Plan review** (Step 3.5) — a reader who never saw the interview argues with the finished plan before the user is asked to adopt it. Still no code changes; only `PLAN.md` is written to.
- **Master-plan approval gate** (Step 4) — show the complete master plan, get a single yes-to-the-whole. Self-adopted in delegated mode, where that yes was given in advance.
<!-- pln:only claude -->
- **Implementation phase** (Step 5) — a fresh frontier scheduler orders the items and places checkpointed cohorts, and items run one at a time in the working tree the run was launched in. A thin coordinator owns ledgers and integration; blockers continue through durable Agent/handoff state.
<!-- pln:endonly -->
<!-- pln:only codex -->
- **Implementation phase** (Step 5) — a fresh frontier scheduler orders the items and places checkpointed cohorts, and items run one at a time in the working tree the run was launched in. A thin coordinator owns ledgers and integration; blockers continue through durable agent/handoff state.
<!-- pln:endonly -->

Implementation never begins while items still have open per-item questions. If the user redirects mid-interview ("just go do item 1 now"), note gently that the rest of the interview comes first; the point of the two-phase split is to avoid the "answer Q1, implement, then ask Q2" antipattern.

Cross-cutting concerns (mid-item discovery, auto-mode behavior, spinoffs, continuous learning + memory) are described in the next section.

### Step 1. Pre-flight

**Ask about earlier deployment steps only here, and only for a new plan.** While this run has no `PLAN.md` and this conversation has not already asked, first run `{{OUTPUT_ROOT}}/bin/pln-todo deploy-steps --no-create`; on `DUE=` above 0, follow its `GUIDE_BEGIN` block before anything else. A continued plan, a reload after a compaction and `{{PLN_PR_CMD}}` never run it: the steps belong to pull requests that have already merged, and asking there stops work the user has already set going.

Before producing the initial plan:

1. **Bootstrap from root instructions only.** Read `CLAUDE.md` and `AGENTS.md` at the session's project root. Do not follow repository links or inspect nested instructions yet. Auto-invoke any skill those root files mandate; their rules govern the worker assignment. The research worker, not this context, finds nested instructions, persistent TODOs, and repository detail.
2. **Allocate the local run directory before research.** Derive today's short lowercase slug now.
   - **A location the project's own instructions name wins over both defaults below.** Step 1 has just read this project's `CLAUDE.md`/`AGENTS.md`; when they say where plan documents live — "plan docs live outside the repo at `~/Documents/<project>-plans/`" and the like — that is the answer, and the run directory is `<that path>/<YYYY-MM-DD>-<slug>/`. Expand a leading `~`, create the directory if it does not exist, and say in one line where the plan went. Adopt it only when it is a real directory (or can be made one) that is not the repository top level or an ancestor of it; a tracker, a URL, or a file is not a plan location, and neither is a path that cannot be written — in any of those cases say what was found and fall through to the defaults. This leg exists because the defaults below cannot express it: a project that keeps plans outside the repository deliberately, so that a worktree pruned or a branch deleted does not take an interview with it, otherwise reads as "not `./plans/`" and lands in the temporary directory, which is the one place the work is least safe. The project to-do list already resolves this way, which is why a project can end up with its to-do list in the named location and its plan in `/tmp`.
   - In a git worktree, and with no such location named, use `./plans/<YYYY-MM-DD>-<slug>/`. Ensure `plans/` is present in the repository's `.git/info/exclude` (resolve it with `git rev-parse --git-path info/exclude`) before writing the directory. Never add this local artifact to `.gitignore`. Verify with `git check-ignore -v <plan-path>` and inspect `git status --porcelain`; the plan path must be ignored and the exclude operation must not add a tracked change. Preserve every pre-existing worktree change as user-owned.
   - Outside a git worktree, and with no such location named, create an external run directory with `mktemp -d "${TMPDIR:-/tmp}/pln-<YYYY-MM-DD>-<slug>.XXXXXX"`. Do not create a local `plans/` directory. This external directory is the plan directory and its `PLAN.md` is the durable path for the run. This is the last resort rather than the general "outside the repository" answer: it is cleared by the operating system, so a run that lands here says so in the same turn that creates it, naming the path.
   Create `evidence/` and `results/` beneath the plan directory.
   - **A plan directory outside the repository is not writable by a worker, so allocate an artifact directory that is.** A native subagent inherits the coordinator's own write boundary — the repository and temporary space — and neither host lets the coordinator extend it for a child. So when the plan directory sits outside the repository, whether named by the project or allocated as the last resort, also create `<artifacts>` with `mktemp -d "${TMPDIR:-/tmp}/pln-artifacts-<YYYY-MM-DD>-<slug>.XXXXXX"`, record it beside the plan path, and give **that** path to workers for their evidence and result files. The coordinator reads each validated envelope from there and writes the durable record into the plan directory itself, which only it can reach. Nothing durable lives in the artifact directory: it holds one run's worker output, and the plan directory remains the record. Where the plan directory is inside the repository, workers write beneath it as before and no second directory exists. Observed without this: native reviewers on a project whose instructions put plans in `~/Documents/` could read the plan and not write their findings beside it, and the run improvised a temporary location per worker.
3. **When the request itself is in a document, ask who wrote it — before anything reads it.** When the invocation puts the task in a document rather than in the user's own sentence — a named path, or a prompt saying part of the task is written up somewhere — one question goes to the user before anything opens that document: before the research worker below is dispatched, and before this context reads a line of it. Ask it short, in one line: *"Who wrote that — you, or an agent? And is what it proposes settled, or open?"* A feature request written up by another agent is a routine way for a run to start, and in the repository it reads exactly like an authority — a concrete source that already decides a choice — so everything it appears to settle gets settled without anyone being asked. The answer is what stops that; Step 3 is where it is applied.
   - **It reads nothing first. That is the whole point, and it is why the question is fast.** Do not open the file to judge whether the question is warranted: the prompt handing the task to it is the trigger, and whether it did that is visible in the prompt alone. Nothing infers authorship from a document's shape either — "this reads like an agent wrote it" guesses at a fact the user can give in one word.
   - **A link the request cites is not a document the request was handed off to.** What fires this is the task living in the document. Where the user's own sentence *is* the request and the link is what that sentence points at — "we need to fix the bugs appearing in Sentry: `<url>`" — nothing was handed off: the user wrote the request, and the link is evidence the run will go and read. Asking there is asking who wrote a list of crashes, and the observed question — "Should I treat the linked Sentry page as live diagnostic data with no pre-decided fixes, or does it reflect solutions you have already settled on?" — had no answer the user could usefully give. The test is on the prompt's own words, so it still reads nothing: does the prompt say what to do, or does it say the document says what to do?
   - **The trigger, at its edges.** A named path fires it, and so does a prompt saying part of the task is written up in a document without naming one. Several named documents are one question naming them all, not one question each. A URL that holds the write-up is the same case, and it is still not fetched. `PLAN.md` and pln's own control state are not source documents — a continuing invocation resumes and does not ask, and neither does a run whose answer is already recorded in `PLAN.md`. A prompt that already says who wrote the document and whether its solutions are open has answered the question; take it and move on.
   - **Where the to-do-location question below is also owed, this one goes first.** It reads nothing, it costs one turn, and it shapes every row the outline will carry. One question per turn, as always, so the other follows in its own message.
   - **It fires in delegated mode too, and that is deliberate rather than an oversight to fix.** Turn one is the turn immediately after the user's own message, so whatever that message said — including the instruction that hands the run off — the user is present when this question lands. Step 2's "In delegated mode there is nothing to ask" governs the outline checkpoint, which comes later, once they have gone. `{{AUTO_PLN_CMD}}` is the one exception: typing it says there is nobody to ask, so the document is recorded as agent-written with its solutions open. Do not write another.
   - **The answer becomes durable at Step 2**, in the skeleton's Pre-flight findings: who wrote the document, and whether its solutions are settled or open. Until then it lives only in this context, and a run that restarts in that gap asks again — one turn, reading nothing, which is why the question needs no more machinery than this.
4. **Dispatch mandatory pre-flight research as soon as nothing forbids reading.** That is the moment the authorship answer is in, or the first turn when that question is not owed — before the to-do-location question below, so pre-flight runs while that question is open rather than after it. Preflight is judgment work because it synthesizes repository evidence into the plan's scope; never route it to evidence/economy. Spawn a fresh read-only `judgment`-profile worker with `{{SKILL_DIR}}/src/workers/preflight-research.md`, the project root, task, the authorship answer when there is one, future `PLAN.md` path, source `HEAD`/non-git state, and this dispatch's own `evidence/preflight.<seq>.md` and `results/preflight.<seq>.txt` beneath the root workers write to. Give it the 8192-byte ceiling. Record it before it runs, as the item research rules below record an item: a `routing.tsv` row with `--scope preflight`, `--status dispatched` and those paths, `<seq>` one more than the highest earlier pre-flight row carries. Its newest `dispatched` row is its only live dispatch, and one with neither a validated envelope nor a handle this session can reconcile is orphaned and dispatched afresh at the next sequence. Its final message must be only the result pointer; read that file through the context-firewall helper.
   - **When the invocation itself enumerates the items, the item wave goes out with pre-flight.** Each document the invocation names is one item, and so is each entry of a list written in the prompt itself. Then write the Step 2 skeleton from the prompt now, and dispatch the checkpoint's first wave (*Item research at the checkpoint*) in the same turn as pre-flight, so both run under the to-do-location question. That wave is the checkpoint wave: it writes the same `dispatched` rows, and the checkpoint later dispatches only for items the reuse rules say still need one. What the invocation does not enumerate — one document holding a list, a request in general terms — waits for pre-flight before the skeleton is written, so the outline the user confirms is never reshaped by evidence that landed after.
5. **Settle where the project to-do list lives, while the user is still here.** Run `{{OUTPUT_ROOT}}/bin/pln-todo init`. The helper owns the whole resolution — the project's own `pln/`, the shared git directory, a path the project's instructions declare, then create-and-ask — and reports `TODO_ROOT`, `RESOLVED_BY`, `CREATED`, `LOCATION_QUESTION`, `MIGRATION_OFFERED`, `DECLARED_TODO`, and a `NOTE=` line for every candidate it passed over. Read what it reports rather than repeating the search by hand, and relay each `NOTE=`: a `pln` that is a symlink, a submodule mountpoint, or someone else's directory is not adopted, and a fall-through nobody mentions is how a project ends up with two to-do lists.
   - **`LOCATION_QUESTION=answered`** — an earlier run already answered it. Ask nothing.
   - **`LOCATION_QUESTION=in-use`** — no answer is recorded, but the list at `TODO_ROOT` already holds filed items, so its location was chosen by use. Ask nothing and record it with `pln-todo init --answered`. Asking would read as though no list exists, and any answer but the current one moves it.
   - **`RESOLVED_BY=instructions`** — the project's own instructions are the answer, so there is no location question. Record it once with `pln-todo init --answered`, and make the migration offer below.
   - **`RESOLVED_BY=created`, and the project's own instructions name a filesystem path in ordinary prose** — that is the instruction-file leg, and it is the one leg the helper cannot finish alone: it recognizes only the exact `pln-todo: <path>` declaration, while this step's bootstrap has already read this project's `CLAUDE.md`/`AGENTS.md`. A named directory is the root; a named file makes the directory containing it the root, and that file is never touched. Adopt it as below and make the migration offer, rather than asking. It is not adopted — and the question is asked instead, saying what was found — when it is the repository top level or an ancestor of it, when it is not a real directory, or when it holds something other than a to-do list. A tracker, and a location named only in the global instructions file, are not filesystem paths and never become a root: the global one is per-machine, and adopting it would give every repository on the machine one shared to-do list.
   - **Otherwise the question is owed, and this is the turn to ask it**, in a message of its own. Three answers, each with what it costs in one clause, because the differences are not guessable. Outside a git worktree only the third exists — there is no branch to commit to and no shared git directory, so the to-do list is created in the working directory or at a path they give and no question of tracking arises. With `CREATED=0` a list already exists, empty, at `TODO_ROOT`: the question names it and its path, offers keeping it there as the first answer, and describes it by what git does with it — `git check-ignore -v` on it — rather than by which option it resembles:
     - **(a) Committed in the repository** — `pln/` at the project root, tracked. It travels with a clone and reaches every worktree through the branch, and it appears in your diffs.
     - **(b) In the shared git directory** — `$(git rev-parse --path-format=absolute --git-common-dir)/pln/`. Every worktree of this repository reaches the same to-do list, and it is never committed and never in a diff; it does not survive a fresh clone.
     - **(c) Outside the repository** — a path they give. It survives worktrees and fresh clones and is easy to open; it does not travel with the repository, so teammates never see it. Say in the same turn that pln cannot find that path again by itself: it is found only once the user adds a `pln-todo: <path>` line to the project's `CLAUDE.md`/`AGENTS.md`, pln does not write that line, and until it exists the next run creates a second to-do list at the project root while the follow-ups already filed sit invisible.
   - **Applying an answer, or an adopted named location, leaves the to-do list at that root and nothing behind at any other.** For `pln/` at the project root, record it where it already sits: `pln-todo init --answered`. For every other root, `pln-todo init --root <path> --answered`, then move across anything already filed at the project root and remove what is left there — the project-root leg sits above every other, so a leftover shadows the answer on every later run.
   - **Verify (a), and only (a).** `git check-ignore -v <todo-root>` must match nothing; a rule the project already carries would make a committed to-do list silently an ignored one, which is the combination worktrees break. Say so plainly rather than proceeding if it matches. The probe does not apply to (b) or (c) — it exits non-zero for a path inside `.git` and fatals for one outside the repository, so under those answers it reports nothing and the question does not arise.
   - **When nothing can be created or written at whichever leg resolved it** — a regular file or a symlink named `pln`, a read-only or unwritable checkout, an unmounted path — the helper refuses with exit 3 and says what it found. Relay that, ask the question, and apply the answer at a root that works. When none does, say so plainly and carry every follow-up inline in the closing message instead. This is the failure path rather than a question, and an uncaught one is total silent loss of the work the to-do list exists to keep.
   - **When the root came from the project's own instructions**, by either route above, and they named a *file*, offer once, in a message of its own, to migrate what is in that file into the to-do list. The helper's `NOTE=` names that file when it resolved the root itself; under the other route you already read it. That is judgment work rather than parsing — what is one item, and what has gone stale — so it runs as ordinary agent work against the format below, with nothing to parse it and no subcommand that reads it. The file is read and never written: not rewritten in place, not appended to, not moved, whatever the answer and whatever gets migrated out of it. Either answer is recorded with `pln-todo init --migration-offered`; a declined offer is not re-asked. Skip the offer when `MIGRATION_OFFERED` already carries a date, and when the instructions named a directory, where there is nothing to migrate.
   - **`TRACKER_QUESTION=owed`, and this session has tools for a ticket tracker** — ask whether the to-do list should sync to it, in a message of its own after any location question, and follow the setup in `{{OUTPUT_ROOT}}/bin/pln-todo tracker --guide`. With no tracker tools, or in delegated mode, ask nothing and record nothing. `declared` and `answered` ask nothing.
   - **`DECLARED_TODO` names a path and the to-do list resolved somewhere else** — the project's own `pln/` or the shared git directory won, as they always do, and the instruction leg was never reached. The declaration is still an answer to a different question: make the same migration offer, on the same terms, for the file it names. Nothing moves the to-do list — a location answered once is not re-asked, and the offer is about lifting what is in that file into the to-do list where it already sits. Without this, a project that answered "the shared git directory" could never be offered a to-do file it declared afterwards, because the earlier leg resolves on every later call.
6. **Merge pre-flight when it lands.** On the first turn with no question open after its envelope validates, fill Pre-flight findings from it with mandated rules, persistent TODOs, relevant repository shape and current behavior, likely touchpoints, verification commands, git state, and its `PRIOR_FIXES` lines; write its `FACTS:` lines into `## Domain facts`; then append a `--status merged` row for it to `routing.tsv`. The merge amends only those worker-derived fields: the request and source-document lines are the coordinator's, written by Step 2, and are never rewritten by it. Without an enumerated skeleton, await pre-flight and merge it before Step 2. With one, it may still be running at the checkpoint; a pre-flight not merged when the user answers the checkpoint is merged by the interview, not here, so this phase's writes are finished and the transition is not held. If verification remains ambiguous after a merge made here, ask the user once, before the checkpoint, and retain the answer for this repository; after a merge the interview makes, that question is held until the walk ends, as the interview says.

The coordinator does not go exploring in this step: no manifests, memories, documentation trees, git history, nested instruction files, or source code. The exception is the root instruction file that governs the coordinator's own conduct — `CLAUDE.md`, `AGENTS.md`, and whatever they require be read before work begins. A host that injects those has already supplied them; a host that does not leaves the coordinator to read them, and a repository whose `AGENTS.md` says "read `CLAUDE.md` in full before doing any work here" is owed that. Forbidding it outright only produced a rule the model correctly broke. What is out of bounds is reading *further* on the strength of what it found there — that is the worker's job. If pre-flight evidence is incomplete, send a narrow follow-up worker across the same firewall instead of exploring inline.

### Step 2. Write the initial plan skeleton

Write `PLAN.md` at the run path allocated in Step 1: `./plans/<YYYY-MM-DD>-<slug>/PLAN.md` in a git worktree, or the external temporary run directory otherwise. Where Step 1 already wrote it from an invocation that enumerated its items, this step is done, and what follows applies to that skeleton.

This is a skeleton: items are one-line summaries on the dashboard, detail sections are stubs. Open per-item questions go into the dashboard's **Open questions** section so they're visible from the top. The interview phase (Step 3) is what fills in the detail sections.

Plan layout — top-of-file dashboard followed by per-item detail sections:

```markdown
# <Task title> — <YYYY-MM-DD>

## Phase

- outline

## Status

1. <one-line summary> — ⬜ pending
2. <one-line summary> — 🟦 in progress
3. <one-line summary> — ⏸ deferred → ./item-3-<slug>.md
4. <one-line summary> — ✅ done (commit <hash>)
5. <one-line summary> — 🚫 dropped

Status legend: ⬜ pending · 🟦 in progress · ✅ done · ⏸ deferred · 🚫 dropped

## Pre-flight findings

- Mandated rules: <e.g., "required skill invoked per CLAUDE.md">
- Persistent TODOs to surface: <e.g., "tenant-scoping reminder">
- Request: <the invocation's own words, verbatim; written with the skeleton, before any item worker is dispatched>
- Source document: <who wrote it, and whether its solutions are settled or open — the Step 1 answer, when the run started from a document>
- Verification commands: `pnpm build:spec`, `pnpm lint`, `pnpm uspec`, `pnpm fspec`
- Prior fixes to the same code: <pre-flight's `PRIOR_FIXES` lines, or none>

## Open questions

- (none yet)

## Plan review

- (not yet run)

## To-do items

- (not yet declared)

## Ship

- (not yet decided)

## Reversals

- (none)

## Verification

- (not yet run)

## Spinoffs

- (none yet)

## Cross-item notes

- (none yet)

---

## Domain facts

- (filled from pre-flight's `FACTS:` block; grows during the interview)

## Item details

### 1. <item title>

**Status:** pending

(Brief — fuller detail emerges during the per-item loop.)

### 2. <item title>

**Status:** pending

…
```

**One row shape, for all five states**: the number first, as the ordered list's own marker, then the summary, then the status at the end of the line. The number is the address every later step uses — the Step 4 gate's reply-by-number, a subagent's brief, a cross-item note — so it is a Markdown list number a client can reference rather than text nested inside a bullet. At that gate a bare item number reopens the whole item; anything settled without the user hangs under the row and is addressed by the same number plus its own letter (`3a`), so both readings of "by number" hold at once and the two rules never compete for one address.

Rows are never removed and numbers are never reused. An item that is dropped or deferred keeps its row and its number, with its status trailing; deleting it would shift every number after it and stale every reference already written down or already spoken.

Items in the dashboard are one-line summaries. Detail sections are stub-brief at this point; they fill in during the interview and the per-item loop with Decisions, Commit, Open questions, Discoveries, Dead ends, Artifacts as the work unfolds.

**A `foundation` fact does not by itself add a consolidation item.** Keep the ownership search and disagreeing states in `## Domain facts`. Include the smallest prerequisite when the requested behavior cannot be correct without it, naming the failure it prevents and ordering it before the behavior that depends on it. Reading a fact, or finding no shared helper for it, does not require moving every layer onto a new owner. A broader consolidation is a scope choice, included only when the user requests or explicitly chooses it. `## Domain facts` sits below the dashboard because it is for the workers: the checkpoint does not show it, and necessary definition or prerequisite choices reach the user through the interview. A fact that changes an item's premise after the user confirmed the outline is resolved there; the confirmed outline is not silently widened.

**A request that names to-do ids shows what they are tied to before the outline is settled.** Run `{{OUTPUT_ROOT}}/bin/pln-todo related --id <the named ids, comma-separated>`; exit 2 means an id is not a live item, so say which. Write its `RELATED` lines into the dashboard's `## To-do items` section — created above `## Ship` holding `- (not yet declared)` when the plan has none — as one line, `- Related, not taken: <claim> → items/<id>.md; …`, or `- Related, not taken: none`. That line adds no Status rows and is not the set Step 5 claims. In normal and auto mode the checkpoint shows it and the user adds or strikes there. In delegated mode take a related item only when the request explicitly includes it or repository evidence establishes that its work is a necessary prerequisite for the requested correct behavior; record that reason in its outline item. A shared name or dependency link does not add work, nor does `ready` status. An item taken must still be `ready` with holder `-`; broader optional work stays on the line rather than being adopted to claim its ticket. An unavailable prerequisite remains a dependency and follows the existing claim/blocker handling.

This checkpoint is the user's scope-editing surface: a chapter-outline view for understanding the whole shape and removing, adding, renaming, or reordering items while those changes are still cheap, before entering item-level discussion. It is distinct from Step 4's approval of the fully resolved plan before implementation.

In normal and auto modes the checkpoint turn dispatches item research before it asks — see *Item research at the checkpoint* below. Dispatching is not a question, it shows the user nothing, and it does not move the stop.

After writing the skeleton, **stop**. In normal mode, show the user the complete dashboard (not the whole file), ask no item-level interview question in that turn, and perform no implementation. Prompt, verbatim and as the whole question: "Plan written to `<path>`. Ready to start the interview?" Do not explain why the run stopped, name the first interview topic, or reword it into an adopt-or-change question. Only an affirmative answer to the current outline begins the interview phase (Step 3). If the user changes the outline instead, update the skeleton before the interview starts, re-show the complete dashboard, and ask again.

In delegated mode there is nothing to ask: show the dashboard and go straight into Step 3 (see Delegated mode). Auto mode is not advance authorization: it grants neither this checkpoint confirmation nor master-plan adoption, and changes only Step 5 blocker handling after adoption (see Auto-mode behavior).

### Item research at the checkpoint

The user's reading time at the checkpoint is when item research runs, so it is not left for the answer. In normal and auto modes, the turn that shows the dashboard dispatches the first wave before the verbatim prompt: every active item the reuse rules below say needs a dispatch, up to the host's wave width less every worker still in flight, a running pre-flight included. Later waves wait for the interview's walk, as below. Then ask the prompt and end the turn. Nothing is read while the checkpoint stands open (see the lifecycle exception at the top of this file); on the user's answer, reconcile first. Each re-showing after a scope edit dispatches the same way, and the interview settles whatever remains when the user says yes. Delegated mode dispatches nothing here: it does not stop at the checkpoint, so the interview's own dispatch loses nothing.

Classification, the brief, the per-dispatch record, and reuse are the interview's own rules, unchanged:

<!-- pln:include item-research-wave -->

<!-- pln:include research-fanout -->

## Plan file conventions

- Where the project's instructions name a plans location, the directory is `<that path>/<YYYY-MM-DD>-<slug>/`. Otherwise, in a git worktree it is `./plans/<YYYY-MM-DD>-<slug>/`, relative to the session CWD rather than the git root; outside one, the external temporary run directory allocated in Step 1, and no local `plans/` directory.
- Main plan file is always `PLAN.md`.
- Spinoff files use a meaningful slug, e.g., `item-7-first-date-restructure.md`.
- Handoff files (written by a subagent at a blocker) use `<timestamp>-item-<N>-<slug>.md` in the plan dir. They are transient scratch: not committed, and deleted by the resuming subagent once the item completes. The durable record (the decision, the dead ends) folds into `PLAN.md`; the handoff file only bridges one blocked subagent to its replacement.
- `run-manifest.tsv`, `schedule-nodes.tsv`, and `dirty-start.tsv` are local coordinator-owned execution state. Together with `PLAN.md`, a blocked item's partial work in the tree, results, and handoffs, they must recover the run without a surviving agent handle.
<!-- pln:only codex -->
- The orchestrator appends the blocked agent's handle (its thread id on the fallback) to a handoff file when it reads a `BLOCKED:` result. The agent cannot write it, because it doesn't know its own handle. Without it, an orchestrator that is restarted or compacted before the user answers has no way to continue the agent; the partial work stays uncommitted in the working tree.
<!-- pln:endonly -->
- Verification output is **not** persisted; pass/fail summary in the dashboard is enough.

## Tracker contents in `PLAN.md`

Top-of-file dashboard carries:

- **Phase** — the current phase, plus `Skill version: <version>` from the installed `VERSION` recorded at adoption; readiness uses that pin through the adopted endpoint. A run `{{AUTO_PLN_CMD}}` started also carries its `Mode: auto-pln` line.
- **Status** — one numbered row per item: the number, the summary, then the status icon at the end of the line and (if done) the commit hash. Rows are never removed and numbers never reused, so an item's number is permanent (see Step 2).
- **Pre-flight findings** — mandated rules, persistent TODOs, verification commands discovered.
- **Open questions** — questions asked but not yet answered (deferred sub-questions live here so nothing is lost).
- **Plan review** — one line per Step 3.5 round: which items it read, who read them, and what it turned up. The round the user is looking at is the last line, and the count is however many lines there are, so a re-showing gate and a resumed session both know how far the review got without reconstructing it from the conversation.
- **To-do items** — the ids from the project to-do list this run takes, or `none taken`, and the `Related, not taken:` line (Step 2). Written at adoption, so the run has to answer whether it takes any; amended at claim time with each id's claim result, and amended again at the close with each claimed id's outcome. It is the run's own record of what it took, and it never replaces the holder `pln-todo claim` writes into the item's own record, which is what `claim` and `check` read.
- **Ship** — the Step 4 adopt choice: `draft PR after implementation`, `PR after implementation`, or `implement only`, plus `PR base: <branch>` when a stacking override (item 4) applies and `Review: full|broad|none` under either PR-bearing value. Set once, at adoption, and read back by Step 8 rather than trusted from the conversation — a restarted or resumed session still knows what was decided.
- **Reversals** — one line per decision in this plan that overturns something already settled or already built: what it reverses, and where that was decided. `{{PLN_PR_CMD}}` reads it into the PR body, so a reversal reaches the branch's reviewer even when the user adopted the plan without reading it (see Delegated mode).
- **Verification** — pass/fail per command at task end.
- **Spinoffs** — links to any spinoff plan files.
- **Cross-item notes** — one line per fact more than one item turns on: a discovery a completed item makes that a later item needs (a constant to reuse, a field that changed, a trap not to repeat), and an interaction between items (a precedence order, a substitution several items make). An interaction is recorded here, not described inside each item — a subagent reads its own item and the dashboard, so two half-descriptions in two sections never get reconciled by anyone. Only what another item would get wrong without it, not every cross-reference: this is part of the dashboard every subagent already reads in full regardless of plan size, and it stays cheap only while it stays bounded.

Below the dashboard, before the item sections, **Domain facts** carries one line per question about stored data that the task reads, shows, decides, or changes: the question, the owner `file:line` the plan reads it through or `foundation`, the other places that answer it, and a state in which they disagree. Pre-flight fills it and the interview adds to it. Research, plan review, implementation, and `{{PLN_PR_CMD}}`'s broad reviewer read it.

Per-item detail sections carry:

- Status.
- Intent, constraints, and acceptance criteria — what "done" means, not how each line gets written.
- Decisions — each a *what* + *why*, tagged with its authority or its reversibility, and flagged if low-confidence (the flag is what puts it on the Step 4 gate's "worth a look" line). One that adds visible behavior has a quote as its authority — the Request line, a user decision or a repository mandate, under Step 3's check of whether each thing an item builds belongs in it at all — because a codebase pattern settles how, never whether. Recorded as overridable-when-reversible context, never as imperative steps. The ones the user made are marked as theirs — originated where they raised the substance, selected where they picked from options the agent wrote — and written in their words. See "How a decision is recorded" in Step 3.
- Commit hash if any.
- **Review findings** — what the plan-review merge worker corrected in this section, and what it flagged for the user instead.
- Discoveries (mid-item findings worth recording).
- **Dead ends / don't repeat** — approaches tried that failed, and why. A re-run after a blocker, or a later item, reads these so it doesn't retry a known dead end.
- **Artifacts** — files created or changed, with locations.
- Open questions.

Each item section must be self-contained: a blank-context subagent reading only the dashboard plus that one section must have everything it needs to execute the item. This is the same self-containment discipline applied to interview questions, now applied to item sections, because a subagent is exactly that blank-context reader.

<!-- pln:include todo-format -->
