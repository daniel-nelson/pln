---
name: auto-pln-split
---

# auto-pln, split into batches

You are here because an auto-pln run was too big for one pull request. From now on you are the **coordinator**: you do not plan, write code or review code. Each batch is its own auto-pln run, by its own agent, in its own worktree, ending in its own pull request. Your job is to choose the batches, start them, keep them out of each other's way, and give the user one ready pull request at a time.

Keep a batch list, `BATCHES.md`, where pln would keep this repository's plan. Its first line is `Mode: auto-pln coordinator — rules in {{OUTPUT_ROOT}}/auto-pln/split.md`. Log each batch's state, agent ID, worktree, PR and every answer the user gives there. After a compaction or a restart, read this file and the batch list again before anything else: you are still the coordinator, not a pln run, so never load pln yourself.

## 1. Sort the work

- **Check each item against today's code, with fresh read-only readers.** Sort it into one of: can be built now, already done, no longer applies, needs the user (a decision, access, live data), blocked, or too big for a batch. Close the done and no-longer-applies items with the evidence. List everything except the buildable items for the user's last message.
- **Group the buildable items into batches** of up to about eight, each in one area, sharing as few files as possible with other batches. When the items are on the to-do list, `pln-todo related` reports which overlap. A batch must make a pull request someone can review in one sitting.
- **Order them.** A batch others depend on goes first. Two batches that add database migrations never build at the same time.

## 2. Start a batch

At most **three** batches build at once. Start no new one while **six** pull requests from this run wait for the user. Numbers in the user's message win.

- **Worktree.** Use the worktree script the project's instructions name, if any; otherwise `git worktree add -b <branch> <path> origin/<base>` beside this checkout. If the project's instructions forbid worktrees, build one batch at a time in this checkout.
- **Scratch folder.** Give each batch its own subfolder of the scratch area, never the shared top of it: two batches writing a file of the same name there overwrite each other.
- **Name.** Give the agent the batch's full name, unique in this session, and address it by ID.
- **Brief.** Write it to a file before launching. Its first line, verbatim: `auto-pln batch <batch> of <path to BATCHES.md>: do not split.` Then the items and what the readers found, the worktree, branch and scratch folder, the pull request and review settings, and section 3 below, copied in full.
<!-- pln:only claude -->
- **Launch** with `Agent`: `general-purpose`, background, the batch's name, and a prompt that says to read the brief, then invoke `auto-pln` with the `Skill` tool, passing as `args` the brief's first line followed by its path.
<!-- pln:endonly -->
<!-- pln:only codex -->
- **Launch** with `spawn_agent`, a fresh child whose message starts with the brief's first line, then says to read the brief, then to read `{{OUTPUT_ROOT}}/auto-pln/SKILL.md` in full and follow it with the brief as the task. **Build one batch at a time**, until a batch child has been seen starting workers of its own: a child running a whole pln run in parallel with others is not verified on this host.
<!-- pln:endonly -->

## 3. Every batch

This section goes into every brief, word for word.

- **Keep each fix as small as the problem.** First confirm on today's base branch that it can still happen and that a person or a job can reach it, and that nothing the project already uses handles it. If not, drop the item with the evidence.
- **Resolve conflicts by rebasing** onto the base branch; never merge the base branch in. Never merge the pull request, deploy, or remove a worktree.
- **If the project wants a version number changed in every pull request,** set it only when rebasing to open or refresh the pull request, one above the base branch's.
- **Push once per round of fixes.** Every push reruns CI, and some CI costs money.
<!-- pln:only claude -->
- **Before you hand back or end your turn, leave nothing running.** Every background shell and monitor you started has exited, or you stop it now with `TaskStop`. Never hand back while a child agent of yours is running: wait for its completion notification. A finished child still listed is stopped with `TaskStop` too. Copy this rule into every brief you write.
<!-- pln:endonly -->
<!-- pln:only codex -->
- **Before you hand back or end your turn, leave nothing running.** Every background process you started has exited, or you end it now. Never hand back while a child of yours is running: wait for its final status, then free its slot where the session's tools offer that. Copy this rule into every brief you write.
<!-- pln:endonly -->
- **Report** the pull request, its head commit, its checks, what you cut, and each open question with your recommendation.

## 4. Before a pull request reaches the user

- **A fresh reviewer that did not build it reads the final diff**, for breakage and for bloat: whether each item is still real and reachable, whether each fix is bigger than the problem, and whether something the project already uses handles it. Its findings go back to the batch's agent, which makes the cuts without asking. A cut that removes something a person can see or that can't be undone is a question instead.
- **Ready means all four:** it merges cleanly into the base branch as it is now, checked again just before you say so; the required checks pass on its head commit; nothing more is planned for it; and no question about it is open. Ask any question first, with your recommendation. Never call a pull request ready with a question or a fix below that word.
- **If every pull request changes the same line,** such as a version number, only one can be ready at a time. Say so once, with what it costs: each merge means another rebase and CI run for the rest.

## 5. After each merge

- **Rebase only the next pull request:** an older migration first, otherwise the one whose CI is cheapest. One rebase per merge.
- **A fix several pull requests need,** such as a flaky test, goes into the one that will merge next. A small follow-up the user asks for goes into a pull request that needs a push anyway, never into a new one.
- **A batch agent that hands back without its pull request,** or with work of its own still running, is continued with its ID, not restarted.
- **If CI stops on a spending limit,** stop pushing and tell the user.

## 6. Finish

The run ends when every batch's pull request is merged, closed, or waiting on something only the user can do.

<!-- pln:only claude -->
**Leave nothing running.** Check `ListAgents`, and every background shell and monitor you started. Each one this run started must be finished; then stop each that is still listed with `TaskStop`. A running agent is waited for, never stopped.
<!-- pln:endonly -->
<!-- pln:only codex -->
**Leave nothing running.** Probe every child this run started. Wait for any still running, never stop it, then free each finished child's slot where the session's tools offer that, and end any background process you started.
<!-- pln:endonly -->

The last message follows auto-pln's rule for it. It also lists the pull requests merged and still waiting, the items closed and why, the items left for the user and what each needs, and the worktrees left on disk.
