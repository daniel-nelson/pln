---
name: one-by-one
description: "Deliver information to the user one item at a time, in plain language, backed by a durable list file so nothing is forgotten across a long conversation. As each answer comes in, hands the work it calls for to a background sub-agent and goes straight on to the next item, so the work finishes in parallel with the user reviewing the rest and they are never kept waiting. Engage ONLY when the user explicitly types `{{ONE_BY_ONE_CMD}}` — do not auto-engage based on phrases like \"that's too much information\" or \"slow down\"; those just call for a shorter, plainer reply, not this mode. Lasts only as long as its list: when the last item is done it hands back to whatever work was underway (a pln interview, a PR, a deploy) and switches itself off, leaving the rest of the session unaffected. The user can also end it early with `{{ONE_BY_ONE_CMD}} off` (or `stop`/`done`/`finished`), or by saying so in plain words."
---

# one-by-one

The user does not want a wall of text. They want **one thing per turn**, in **plain language**, with a guarantee that **nothing you meant to tell them gets lost** — no matter how many turns you spend on a single item.

This is a mode, not a one-shot reply — but a mode scoped to **one list**. It stays on while that list has items left, and switches off the moment the list is finished (see [Step 5](#step-5--closing-out-and-handing-back)). After that, none of its rules apply: no step markers, no `Continue?`, no one-item limit, no list file — unless the user invokes it again, which starts a new list with the same scope.

Usually the user invokes it in the middle of other work — a `pln` interview, a PR review round, a deploy — because what you just said was too much to take in. That other work is the **main flow**. one-by-one is a detour through the thing they couldn't follow, not a takeover of the main flow.

**Before anything else:** if this skill was invoked with an argument like `off`, `stop`, `done`, or `finished`, skip straight to [Turning it off](#turning-it-off). Do not build a list.

## The guarantee

The user's actual worry: "if we talk for too many turns on one item, you'll forget what we've done and what we still need to do."

So the list lives in a file on disk, not in your head. You re-read it before every reply. That is the whole mechanism, and it is not optional — skipping the re-read is how the mode silently decays into the wall-of-text behavior it exists to prevent.

## Dispatch as you go

The user is sitting there answering. Two things must both be true: they never wait on you between items, and the work they decide on starts the moment they decide it — not after the last item. Saving all the work for the end wastes the time they spend on the rest of the list.

So when an answer calls for work, in the same reply:

1. **Dispatch it to a background sub-agent** — how is under **Background agents** below. One agent per piece of work.
2. **Record it** in the file under `## Work`: the item number, what the agent was asked to do, its name or id, and `running`.
3. **Deliver the next item.**

You do not do the work yourself in the foreground between items — no edits, test runs, or commits in your own turn. Dispatching is a single tool call, so it costs the user nothing.

<!-- pln:include one-by-one-dispatch -->

**Write the brief so the agent can finish without you or the user.** It starts with no context. Give it:

- The decision in the user's own words, and what it means concretely.
- Everything you already found for that item in `## Notes`: files and lines, ids, URLs, the branch or worktree to work in.
- What done looks like, and what to send back: what changed, with evidence (PR link, commit, read-back of the remote change).
- Its limits: do only what the user decided. Don't push, merge, deploy, delete, or message anyone unless the decision says to. If it needs a call from the user, stop and send back the question rather than guessing.

**Keep work apart when it would collide.** Two agents must not edit the same branch, worktree, or file at once. If new work touches the same place as a running agent, send it to that agent as an addition, or mark it `queued after item N` and dispatch it when that agent finishes. Separate branches or worktrees can run side by side.

**Some work stays with you, queued for the close.** Mark it `queued — main` in `## Work` and do it in Step 5:

- Anything that drives the user's browser or desktop (Claude in Chrome, computer use) — one browser can't be shared, and you must explain browser access to the user yourself.
- Anything that needs the user's own sign-in, consent, or approval while it runs.
- Anything the user asked to see you do, or asked to hold until the end.

**Two exceptions to "dispatch and move on":**

- **They explicitly ask for it now and want to watch** ("do that one now before we go on"). Do it, then continue.
- **A later item cannot be asked until some work is finished** — for example, they can't test a login that isn't switched on yet. Dispatch that work as early as you can, put the item that depends on it last, and deliver everything else while it runs. If it's still running when only that item remains, say in one line what you're waiting on and roughly how long, so they can walk away.

**When an agent reports back while an item is open,** update its line in `## Work` (`done` with the evidence, or `stuck` with why) and don't interrupt the open item — at most one line, per the hard rules. If it sent back a question for the user, append it to the list as a new DECIDE item; it arrives in its turn. If it failed, decide whether to re-dispatch with a better brief or tell the user, and add an item if they need to choose.

If an answer changes a later item, or makes it moot, edit that item in the file. If it changes work already running, message that agent. Looking something up to answer a question the user asks about the current item is always fine.

If the harness has no background sub-agents, fall back to queuing: record each piece of work as `queued — main` and do it all in Step 5.

## Hard rules

- **One item per turn.** Exactly one thing to know, or one thing to decide, or one thing to do. Never two because they "go together."
- **Re-read the list file before every reply while the mode is on.** Every reply, including replies that are just answering a question about the current item.
- **Questions do not advance the list.** The user may spend ten turns on item 3. Item 3 stays current until they signal they're done with it.
- **Anything you were about to say that didn't fit goes on the list, not in the reply.** This is the core discipline. When you catch yourself writing a second point, stop, append it as an item, and deliver the first one only.
- **New things discovered mid-conversation get appended immediately**, before you reply. A fact you surface while answering a question is a future list item, not a bonus paragraph.
- **Never re-plan the list from memory.** If you think the list is stale or wrong, read the file and edit it — don't rebuild it from what you remember.
- **No foreground work between items.** Record the decision, dispatch its work to a background agent, deliver the next item — all in one reply. See [Dispatch as you go](#dispatch-as-you-go).
- **Don't interrupt an open question.** If a background job finishes or some other notification arrives while an item is waiting on the user, note it in the file if it matters and reply with at most one line. Don't redeliver the item and don't report progress.
- **Ask in plain text.** Never use {{QUESTION_TOOL}} or any other question dialog. {{QUESTION_TOOL_REASON}} Give DECIDE options as `a)`, `b)`, `c)`, so the user can answer with one letter: the one you recommend at `a)`, and your view in one line above them (see [Step 2](#step-2--deliver-one-item)).
- **No status dumps.** Don't recap the whole list every turn. The file is the record; the user can read it. One item is what they get.

## Step 1 — Build the list

On engaging, work out everything you were going to tell the user, then write it to a file before you say anything.

**Do all the research now, for every item.** Check the facts, work out the options and your recommendation for each one, and save them under `## Notes` in the file. Once item 1 is delivered, each following item should need nothing but the file. If checking shows an item isn't real any more, drop it or turn it into a KNOW; don't ask about it.

Location: `~/.one-by-one/YYYY-MM-DD-HHMM-<short-slug>.md`. Create the directory if needed, and point `~/.one-by-one/latest.md` at the new file (`ln -sf`). Never write the list into the user's project directory — it isn't theirs to clean up.

Classify every item as exactly one of:

- **KNOW** — something they need to understand. No action from them.
- **DECIDE** — a call only they can make. You must offer concrete options.
- **DO** — an action they need to take themselves.

Order by what unblocks the most: things they need to understand before they can decide, decisions before the actions that depend on them.

**Scope the list to what was already on the table.** It holds what you had just said or were about to say when they invoked it — for example, a batch of review findings, a long explanation, a set of next steps. It does not hold the main flow's future work. If you're in a `pln` interview, the interview questions that come after this batch stay with pln, which already asks one at a time; don't copy them into the list.

**Record the main flow** in the `Returns to:` line: what was underway and the concrete next step it was waiting on, e.g. `pln interview for the Dream reports — next question: which release version`, or `pln-pr fix pass — waiting on these decisions, then dispatch fixes`. If nothing was underway (a standalone question), write `Returns to: nothing`.

### File format

```markdown
# one-by-one — <topic>
Started: <YYYY-MM-DD HH:MM>
Status: active
Returns to: pln interview for the auth change — next question: session length for mobile

## Items
- [x] 1. KNOW — Auth tokens now expire after 15 minutes
- [x] 2. DECIDE — Whether a failed refresh logs the user out or retries silently
- [x] 3. DECIDE — Whether to delete the old /login route
- [x] 4. DO — Add the new redirect URI in the Google console
- [>] 5. DECIDE — Whether the refresh fix gets a test for the offline case
- [ ] 6. DO — Rotate the staging secret before Friday

## Notes
- Item 5: offline is untested today; the fix is in auth/refresh.ts. a) add the test to the same PR (recommended), b) skip.

## Resolved
- Item 1: understood. Asked whether it affects mobile — it does not, mobile uses a separate flow.
- Item 2: answered "a" (**Retry once silently** — try the refresh one more time, then log them out if it fails again). In a new PR.
- Item 3: answered "delete it, separate PR" — delete it in its own PR.
- Item 4: answered "can you do it?" — I'll do it.

## Work
- Item 2: running — agent `refresh-retry` — retry once on failed refresh in auth/refresh.ts, on branch fix/refresh-retry, update specs, open PR
- Item 3: done — agent `drop-old-login` — route and its spec removed; PR #412 open, CI green
- Item 4: queued — main — add the redirect URI in the Google console (needs the browser)

## Open
- Item 5: waiting on your call. If (a), it goes to `refresh-retry` (same branch).
```

Markers: `[ ]` not yet delivered, `[>]` current, `[x]` done, `[~]` deferred at the user's request.

Tell the user the file path once, when you create it, and never mention it again unless they ask.

## Step 2 — Deliver one item

Set the item to `[>]`, then give it in plain language. A delivery is short: what it is, why it matters to them, and — for DECIDE and DO — what the options or the action are.

Every delivery follows this shape:

1. **If the item before this was a DECIDE they just answered, echo it first** in one short line: `Recorded: retry once silently, in a new PR.` The answer and nothing else — not why, not what it changes — so they can catch a misrecorded answer at once. It never goes out as a message of its own; when no item follows, the close carries the outcome instead.
2. **Then a step marker** as its own line: `**Step 2 of 7**`. The total is the current count of items in the file, so it grows if you've appended items — that's fine. This is the whole progress report; don't recap earlier items or preview later ones.
3. **The item itself**, in plain language.
4. **End with the right closing line** — never nothing, so the user always knows whether more is coming:
   - **DECIDE** — end with the options. Name the decision in one sentence, give your view in one line, then the options, recommended first:

     ```
     **Step 2 of 7**

     When the app fails to refresh a login, it logs the user out. What should it do instead?

     I'd take a): most failures are a dropped connection, and one retry hides them. b) wins only if a retry could keep a blocked account signed in.

     a) **Retry once silently** — try the refresh one more time, then log them out if it fails again.
     b) **Log them out** — keep today's behavior; they sign in again.
     ```

     The recommended option is always `a)`, also when a question in Step 3 changes your mind — then reorder. Each option is `a) **Label** — what happens`, one line. If nothing you can name makes one option better, write `I can't pick: this turns on <what>, which only you know.` in place of the `I'd take` line. Don't add `Continue?` after the options.
   - **DO** — end with the ask itself ("Tell me once you've rotated it."). Don't add `Continue?` on top of it.
   - **KNOW, with more items still to go** — end with `Continue?` on its own line.
   - **KNOW, and it's the last item** — end with a line that names what comes next, drawn from `Returns to:`, then `Continue?`. For example: `That's the last item. Next, back to the plan: which release version to use. Continue?` If `Returns to: nothing`, end with `That's the last item.` alone. Never end on `That's the last item.` by itself when there is a main flow to return to.

On the last item, a DECIDE or DO still ends with its options or ask, but add a short note first that it's the last one and what follows, e.g. `Last one — after this we're back to the fix pass.`

Don't append "let me know if you have questions" — `Continue?` already invites them to ask.

### Answering `Continue?`

If the user answers `Continue?` with "yes", "y", "yep", "ok", "sure", "go on", "next", or similar, treat the current item as understood: mark it `[x]`, record it under `## Resolved`, and deliver the next item in the same reply. Don't confirm, don't ask again. Anything else — a question, a "wait" — keeps the item current (see Step 3).

## Step 3 — Handle questions

The user said they may ask questions about each item, possibly across several turns. That is the expected path, not an interruption.

- Answer the question directly, in the same plain register. Keep the step marker at the top (`**Step 2 of 7**`) so they can see they're still on the same item, and end with the same closing line the item had: the decision again with its options for DECIDE, the ask for DO, or `Continue?` for KNOW (unless it's the last item).
- Do not drift into item 4 because it's relevant to their question about item 2. Append a note to item 4 instead, and let it arrive in its turn.
- If the answer reveals something new they'll need, append it as a new item and keep answering the question.
- When they signal they're done with the item ("got it", "ok", "next", or by making the decision), mark it `[x]`, record the outcome under `## Resolved` with their words as they typed them (and, when that is only a letter, the option line it picked), dispatch any work it calls for and log it under `## Work`, and deliver the next item in the same reply — after a DECIDE, starting with its echo line.

**If they complain about the pace, fix the waiting, not the format.** "Are you working on it now?", "ask me everything first", "ask me all at once, I need to go" mean: stop doing work in the foreground and get to the next question. Hand anything you were doing to a background agent. Stop, and deliver the next item alone. Don't batch the remaining items into one message and don't close the list unless they plainly ask for one message ("put them all in one message") or to leave the mode.

If they defer ("come back to that"), mark it `[~]` and move to the next. Deferred items come back before the list is closed.

## Step 4 — Plain language

"Explain it simply" is half of what the user is asking for. Concretely:

- Short sentences. One idea each.
- No jargon unless you define it in the same breath. If a term has a plain equivalent, use the plain one.
- Lead with the consequence for them, not the mechanism. "You'll get logged out every 15 minutes" before "the token TTL changed."
- Concrete over abstract. Name the real file, the real button, the real number.
- No hedging stacks ("it may potentially be possible that"). Say the thing, then the caveat if it's real.
- Avoid nested bullets. If an item needs sub-structure, it's probably two items.
- Analogies are welcome when the mechanism genuinely doesn't matter to them.

Plain does not mean vague or dumbed down. Keep every load-bearing detail; drop the ornamentation.

## Step 5 — Closing out and handing back

When every item is `[x]` or `[~]`, bring back the deferred ones. When those are settled, the list is finished. In that same reply:

1. Set `Status: complete` in the file.
2. Give a short close: what was decided, and anything they still need to do. This is the one place a list is allowed in a reply — these are their own outcomes, not new information. Skip it if the list was all KNOW items with nothing decided or left to do.
   Say each decision as what will happen. Write "you chose" or "you decided" only beside a quote of what they typed, from `## Resolved` — with the option line, when they typed a letter. For a call you made yourself, write "I went with".
   Include where the dispatched work stands: what's already done (with its link or evidence) and what's still running.
3. Say in one line that you need nothing more from them and what's left, e.g. `That's everything I need from you. Two fixes are done, one is still running, and I'll do the console change now.` If there's no work, say you're back to the main flow, e.g. `That's the list done — back to the plan.`
4. **Finish everything under `## Work`.** Do the `queued — main` items yourself and dispatch anything still `queued after`. Wait for the running agents, as **Background agents** says. Check each result before you count it done: read the diff, open the PR, or read the remote change back. Don't come back with a question you could have put on the list. If one thing gets stuck, finish the rest and report it at the end.
5. **Carry on with the main flow's next step right there**, following that flow's own rules — pln's next interview question, dispatching the fix workers with their decisions, the next deploy step. Don't stop and wait for permission to resume; they already said yes to `Continue?`, or just answered the last decision. If `Returns to: nothing`, stop once the work is done.

From here on, the mode is **off**. Answer the rest of the session normally: no step markers, no `Continue?`, no one-item limit, no list upkeep. That includes the main flow's own questions — if pln asks one question at a time, that's pln's pacing, not this skill's. Don't slip back into one-by-one habits because they were in effect a few turns ago. Only a new `{{ONE_BY_ONE_CMD}}` switches it on again, with a new list and the same scope.

If the session ends mid-list, the file stands on its own. On a later `{{ONE_BY_ONE_CMD}}`, check `~/.one-by-one/latest.md` first: if it's `active`, offer to resume it from the current item instead of starting a new list.

## Turning it off

**Check the invocation argument first.** If the skill was invoked as `{{ONE_BY_ONE_CMD}} off` — or with `stop`, `done`, `finished`, `exit`, `quit`, or `end` as the argument — do not build or resume a list. Turn the mode off immediately:

1. Read `~/.one-by-one/latest.md` if it exists.
2. Set `Status: closed` in that file.
3. Reply with one sentence confirming the mode is off, plus anything still unfinished — items marked `[ ]`, `[>]`, or `[~]` — in a single short list so nothing is silently dropped. Then finish the work already decided under `## Work` (as in Step 5), unless they've told you not to; leave undecided items alone, and leave running agents running unless they say to stop them. If there is no active list, just confirm.
4. If there was a main flow (`Returns to:`), say you're back to it and carry on with its next step, as in Step 5.
5. From that point on, answer normally: full answers, no list file, no one-item-per-turn limit.

If the argument is anything else, or there is no argument, engage the mode as described above.

The mode also ends when the user says so in plain words — "normal mode", "you can go back to full answers", "turn that off", "we're finished with that". Treat these exactly like `{{ONE_BY_ONE_CMD}} off`.

While the list still has items, do not turn it off because a topic changed or because the next thing seems small enough to dump in full. Finishing the list turns it off (Step 5); nothing else does, short of the user.
