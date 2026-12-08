## The project to-do list

Work that is found and not done now reaches the to-do list — wherever in a session it was found, and whichever of `{{PLN_CMD}}`, `{{PLN_PR_CMD}}` and `{{PLN_SIMPLIFY_CMD}}` found it. A PR body, a PR comment, a review ledger and a commit message are copies: each is a place a follow-up gets *mentioned* on the way past, none is where someone goes to find out what is still outstanding, and putting one there and treating it as filed reads as done because the text is visibly written somewhere. The to-do list is the record; everything else quotes it.

**There is no to-do-list command.** pln grows no fourth skill and no slash command for this. Anything computed — whether an item can be picked up, whether two items collide, which ones look finished — comes from `{{OUTPUT_ROOT}}/bin/pln-todo`, called during a run. Anything read is read by opening the file.

**The layout, relative to the resolved to-do-list root.** The index is `<todo-root>/TO-DO.md`. Each live item has one detail file at `<todo-root>/items/<slug>.md`. A record that reaches a terminal state moves to `<todo-root>/archive/<YYYY-MM>/<slug>.md`, listed in that month's own `index.md`. `pln/` is only the default root's basename — never write a literal `pln/` into one of these paths, because the root is resolved and may sit outside the repository entirely.

**A list written before 1.59.0 carried different file names, and is renamed once, in place, the first time the helper touches it** — index, live directory and archive together. After that only the names above exist, and a pln older than 1.59.0 cannot read that list. The rename comes back as a `NOTE=`, so relay it like any other. A root found holding a complete older list *and* a complete newer one is refused with both named and nothing written: two lists are never merged, and neither is guessed at.

**The helper resolves the root; no phase document does.** `pln-todo` resolves the to-do list's location on every invocation, creates it when nothing is found, and reports whether the location question is still owed. A standalone `{{PLN_PR_CMD}}` run, a `{{PLN_CMD}}` run resumed after a restart, and a plan that predates this release all reach the same to-do list without having run any particular step first.

### The index line

The index is derived from the detail files rather than maintained by hand: `pln-todo list` rebuilds it whole, so a line that disagrees with its detail file is the line that is wrong.

**One line per open item, and nothing between the lines but the group headings.** The line carries five things in this order — how far along the item is, whether it is urgent, whether it can be picked up, what it is, and where the rest of it lives.

```
## Urgent

- [-] ! ready · a cancelled booking never releases its held dates, so the room stays unbookable → `items/cancel-releases-held-dates.md`

## Refunds — money already taken and not yet given back

- [ ] decide · a guest charged twice gets one refund, and nobody has said which charge it clears → `items/double-charge-refund.md`
- [ ] blocked · the refund total on the receipt leaves out the cleaning fee → `items/receipt-refund-total.md`
```

Three vocabularies meet on that line. They are defined here and nowhere else, and the detail file's `state`, `urgent` and `status` fields carry the same values:

- **How far along** — `[ ]` not done, `[-]` partly done, `[x]` fully done. The nested sub-items a `[-]` refers to live in the detail file.
- **Urgent or not** — a single `!` between the completion marker and the status word. Two states on purpose, with no levels, and it is absent rather than negated when the item is not urgent. The line still parses with it optional, because the status word comes from a closed set that `!` is not a member of.
- **Whether it can be picked up** — `ready`, `blocked`, `decide`, `proposed`, `dropped`. There is no `doing` and no `done`: `[x]` covers done, and what a run has in hand is the scope it declared when it started.

The three are orthogonal. Any item at any stage of completion can be urgent, and `[-] ready` and `[-] proposed` are both ordinary.

**`decide` and `proposed` are the seam, and getting it wrong is what makes a to-do list feel like a debt.** They are not two shades of one thing.

- `ready` — work anybody can pick up. Its shape is agreed; what is left is doing it.
- `blocked` — the same, waiting on something the item names.
- `decide` — **a run is stuck.** The work in front of it cannot go on until the user answers, and the answer is not one the run may pick. This is rare, and it is meant to be: pln's interview is the place a decision gets made, one question at a time, while the plan is still cheap to change. An item filed `decide` is a question that escaped it.
- `proposed` — **a run found something and the user has never seen it.** The shape is not agreed, so nobody should go implement it; nothing is blocked on it, so the user owes no answer. Most of what a sweep, a review or a sub-agent turns up is this.
- `dropped` — what a record wears between a decision against it and its archive, never a resting place.

Observed, on the store this vocabulary was written against: nine items filed `decide` and not one of them a run that was stuck. Six were a run's own discoveries — rule-surface sweeps, a simplification map, a plan-review flag, an interview's research step — which are `proposed`. Three were decisions **the user had already made**, to do the thing later or not now, recorded in the same word as an open question. Nothing was broken and nobody had done anything wrong; there was one word for three situations, so every close rendered settled matters and idle ideas back to the user as things they owed. That is what the split is for. `DECIDE_OPEN=` on every `pln-todo list` is how the count stays visible, and it is reported rather than capped: a ceiling would bound proposals, and the number is a symptom, not the disease.

**The claim says what is wrong or what would change, in ordinary words.** Not a title and not an internal name — an identifier, a module, a scenario's name or a term coined in the conversation that filed the item tells a reader who was not there nothing at all. The bar is whether someone who has never seen the item knows what it is about from that one clause.

**The line may not carry detail.** Anything longer than the claim belongs in the detail file. The path is required and relative, so the index and its detail files travel together and an item is found from its line with one file open.

**A held item says who holds it.** Where a record carries a holder the line ends `· held by <run> in <worktree>`, after the path, and an unheld item ends at its path as before. This is the one fact the line carries that is not about the item itself, and it is there because the index is what people actually open: a claim a reader cannot see is a claim that gets taken twice, which is how two runs in two worktrees of one repository came to hold and re-take the same three items. The worktree rides with the run string because `<YYYY-MM-DD>-<slug>` is not unique across trees sharing one to-do list — it is the tree's own directory name, and the record keeps the full path. A record claimed before `claimed_in` existed names its run and no tree rather than inventing one.

**The order.** Required deployment steps render first, in a section of their own (below). Flagged items render in one `## Urgent` section above the group headings; everything else follows under its own heading. Every item appears exactly once, so a flagged item does not appear again beneath its group — `## Urgent` is a bucket derived from the flag, not a group an item belongs to.

The order is the flag, then the group, then date opened, then the items carrying no `opened` date, then `id`. The group orders inside `## Urgent` too, where it renders no heading — two flagged items from one group sit together there, and a flagged item filed later can come first. Nothing in that chain is set by hand and nothing records a rank; the last tiebreak exists only so that two `list` runs over an unchanged set of detail files cannot produce two different files.

### The detail file

One file per item, complete enough that an agent with no memory of the conversation that produced it can pick the item up from this file and the repository alone. The frontmatter carries the machine-readable facts; the body is the packet.

```
---
id: cancel-releases-held-dates
state: "[-]"
urgent: true
status: ready
opened: 2026-08-27
source: the cancellation change's PR review, adversarial reader
group: refunds
depends_on: [receipt-refund-total]
touches: [app/bookings/, app/calendar/availability.rb]
holds: [staging-deploy]
---
```

- `id` — the item's stable name, and what the detail file's path is derived from, so two items cannot land on one file.
- `state`, `urgent`, `status` — the three vocabularies above, unchanged. Quote the completion marker: to a YAML reader a bare `[ ]` is an empty list and `[x]` is a one-element one. `urgent` is false when absent.
- `opened` — the date the item was filed, and the index's first sort key.
- `source` — where the item came from: the run, the review, the person.
- `group` — at most one, rendered as described below.
- `depends_on` — the ids of items this one waits on.
- `touches`, `holds` — the files the item is expected to write, and the non-file resources it consumes for its duration. What counts as an overlap is below.
- `not_now`, `question`, `waits_on` — why a claimed item short of `[x]` was given back: the user's own words, the question they now owe, or what it waits on. Written by `release`, and `not_now` by `mark --not-now`; each write clears the other two, so a record carries only its latest reason. See the outflow rules.

**Four fields have to be filled: `id`, `state`, `status` and `source`.** Every other field may be left empty. The body is not optional: `add` refuses an item whose "What to do" and "How to tell it worked" carry nothing but the placeholder, because an item nobody can act on from its file alone is a note, not work.

**`source` is a field and not a sentence in the body.** The failure this to-do list answers is a follow-up that existed only in a PR body and a review ledger, so an item's provenance has to outlive the run that found it — which a field does and a paragraph anyone may rewrite does not.

**The helper owns the frontmatter.** `mark` sets a field after filing — a `touches` nobody knew at capture time, a status that changed, the urgency flag — so a fast capture is refined rather than refiled, and `claim` records the run holding the item and the worktree it claimed from. Nothing else in the body is the helper's to rewrite.

**The body is a task packet**, in the shape one already needs: what exists and where, what to do, what has to be true first, how to tell it worked, and what it relates to. It is never the index line's claim restated and nothing else — the claim is how the item is recognized, the body is what a stranger needs in order to act on it.

**The nested sub-item checklist lives in the body**, and it is what a `[-]` state refers to. Sub-items use the same three completion markers, one per line, so what is left reads off the file with nothing reconstructed from the run's history:

```
- [x] release the held dates when a booking is cancelled
- [x] free the rooms already stuck behind a cancellation
- [ ] the same when the host cancels rather than the guest
```

Who may check one off, and who may add one, is below.

### Grouping

Related items should read as one thing to decide about rather than as three separate asks. What makes a long to-do list hard is not its length; it is not knowing what to do next, and in what grouping.

**One level, from the `group` field.** The index renders each group as a heading with its member lines beneath it, and the items carrying no group sit last, under `## Everything else`. Groups do not nest: headings inside headings are how a list of work turns into a document nobody reads, and one level is what keeps the index scannable.

**A group heading carries one line saying what its members share, and nothing else** — `## Refunds — money already taken and not yet given back`. The moment that line wants to be a paragraph, the paragraph is an item: give it a detail file and file it.

**Membership is declared on the item.** The `group` field in the detail file is the only record of it, so the index cannot drift from the items it was built out of, and there is no second list to maintain. An item belongs to at most one group.

Urgency does not touch membership. The flag decides where an item's one line renders — `## Urgent` if it is set — and the `group` field decides what the item belongs to, which is why a flagged item is not repeated under its own heading.

### Required deployment steps

A step only a person can take once a PR has merged and deployed — a console command, an infrastructure apply, a config value — is filed with `--kind deploy-step --pr <PR URL>`, and the record carries `kind: deploy-step` and `pr:`. The merge and the deploy themselves are never filed. It is not urgent work and not a follow-up: urgency says how soon, and this says who acts and when it comes due. Who files them, and when, is in the closing rules for the user's own steps.

- **They render first**, under `## Required deployment steps`, one PR after another and each PR's steps in id order, every line ending with its PR's URL. `list` reports `DEPLOY_STEPS_OPEN=`.
- **No run claims one.** `claim` refuses it: the work is a person's, and a run holding it would read as someone doing it.
- **They come due at the merge, and are asked about until they are done.** `pln-todo deploy-steps` asks `gh` for each PR's state and reports `DUE=`, the steps whose PR has merged. The readiness sweep runs it at the start of every invocation and, when any is due, stops before everything else — the same place, and for the same reason, as the question about who wrote a document: the user hears about it as close to the deploy as a run can manage. A step whose PR is open, closed unmerged, or whose state cannot be read — no `gh`, or a host it cannot answer for — is never raised.
- **A step leaves the list when the user says it is done**, archived `resolved-elsewhere` with their words as the evidence, under the same rule as any item they report done.

### `touches` and `holds`

These two fields say what an item occupies while someone is working on it, and they are the only inputs to the question of whether a second agent can take an item now.

**`touches` is repository-relative file paths the item is expected to write.** A directory entry stands for everything beneath it, so `app/bookings/` claims that whole subtree and `app/calendar/availability.rb` claims one file.

**`holds` is the non-file exclusive resources the item consumes for its duration** — an eval whose numbers a concurrent change would invalidate, a shared prompt, a migration slot, a deploy, a provisioner handing out a scarce local resource. They are tokens rather than paths: `staging-deploy` names a thing there is one of, not a file that exists.

**Two items overlap when their `touches` intersect by prefix containment in either direction, or their `holds` share a token.** Either direction, because a directory entry is a claim on a region and not a string to match: `app/bookings/` and `app/bookings/cancellation.rb` collide regardless of which item declared which.

**An overlapping item is refused.** It is not offered as parallel-safe until the first one is done — the same answer pln already gives inside a single plan, where an overlap between two items becomes an ordering rather than a warning. The refusal names the item collided with and the path or resource they share, because "not now" on its own sends the reader to open both files to find out why.

The comparison is pairwise against the set of items a run has declared, never a partition of the whole to-do list. Items nobody has picked up need no lanes computed for them.

**A run is not refused its own path overlaps.** Where the item collided with is already held by this same run, from this same worktree, a `path` overlap is passed over rather than refused, and the claim says which overlap it passed — `EXEMPT <id> path <path>` beside the `COLLISION` lines. Inside one plan a path overlap between two items is already an ordering the scheduler computed before any wave ran, so refusing it a second time only stops a plan from claiming the items it is there to do: no plan whose two items share a file could otherwise mark its own headline item at close. The exemption is per pair and covers `path` alone. A shared `holds` token keeps refusing whoever asks, because the scheduler resolves leases as repository-relative paths and never reads a to-do-list record, so two same-run items holding one deploy slot would go concurrent with no interlock at all; an item declaring no `touches` keeps refusing too, since an unknown write set is not a path overlap and inherits nothing from that argument. A caller-named `--against` set is compared verbatim, with no exemption.

**A run is identified by its run string and the worktree it claimed from, together.** `claim` records both, in `claimed_by` and `claimed_in`, and both must match before an overlap is passed over. The run string is `<YYYY-MM-DD>-<slug>` and carries nothing repository-qualified, while a to-do-list root may be declared as an absolute or `~/`-rooted path that two unrelated repositories share — so on one day, with one slug, two runs would otherwise pass each other's overlaps with no scheduler edge between them. Within one worktree the run string is trusted as it stands. A same-run claim arriving from a different worktree is refused exactly like a foreign run's, and a record claimed before `claimed_in` existed matches no worktree and is exempted from nothing.

**A holder can be gone, and `claimed_in` is what says so.** A claim is the only assertion in this store with no expiry: it says somebody is writing those paths right now, and nothing but the holder giving it back ever ends it. So a run that never reaches its own close — a session closed, a worktree deleted, a machine rebooted — leaves a hold that outlives the work by any amount, and the next run is refused on behalf of a writer that stopped days ago. That is the ordinary case for anyone running several trees at once, not a corner. `claim`, `check` and `release` therefore ask whether the holder's worktree is still there, on the same rule the to-do list's own file lock has always used: act where the evidence says the holder is gone, never on a guess. An absent worktree is evidence — nothing is written from a directory that is not there — and a claim naming one drops out of the compared set, reported as `DEAD_HOLDER <id> <run> <worktree>` so a reader can tell an item nobody claimed from one whose claimant has gone. Everything else stands: a record predating `claimed_in` names no tree and proves nothing either way, and a tree still on disk counts as live whether or not any session is attached to it, because a run between turns and a run that died look identical from outside. A caller-named `--against` set is compared verbatim here too, liveness included — the caller named that set themselves.

**A claim either happens or it does not.** The write set a run declares with `--touches` lands before the collision check, because the check is what it is for — and a refused claim puts back what was there. The check and the record are taken under one lock precisely so a claim has two outcomes and not three; a refusal that permanently rewrote the item's write set is the third, and the run that wrote it has gone. What it leaves behind is a declaration nobody stands behind, and where it is narrower than what the item really writes, every later answer under-declares on its authority. A claim that succeeds keeps its declaration, which is the whole point of declaring at pickup.

**A claim already held is not decided again.** A run re-claiming what it holds, from the worktree that holds it, gets `CHECK=own-hold` and keeps it: `--touches-from-diff` can add a path another holder has, and refusing the holder would leave each run refused on account of the other while both still held. Declaring a different write set, naming `--against`, or holding an item whose write set is empty or `UNKNOWN` still goes through the check.

**The holder is three fields and is never readable as part of one.** `claimed_by`, `claimed_at` and `claimed_in` are written together and cleared together, in a single rewrite of the record. Written one at a time they have windows between them, and a process that dies in one — a kill, a denied turn abandoned mid-flight — leaves a record carrying some of a holder and not the rest, with the to-do list's lock released on the way out and nothing to tell the next reader. Such a record reads as unheld to every tool here and as claimed to a person opening the file, and it names a date or a worktree for a run that does not hold it. `claimed_by` is the holder: a record with `claimed_at` or `claimed_in` and no `claimed_by` is a remnant, `stale` reports it as `holder-record-inconsistent` whatever its dates say, and `release` clears it. One `mark` is likewise one rewrite, for the same reason.

**`release` gives an item back.** It clears `claimed_by`, `claimed_at` and `claimed_in`, leaves everything else exactly as it is but for the reason a claim short of `[x]` must carry (see the outflow rules), and the record reads afterwards like one nobody has taken. A run releases its own claim; a claim whose worktree is gone is released by whoever needs it, on that evidence and with `RELEASE_REASON=holder-gone` saying so. A holder that is still there is never released out from under — that is `claim --steal`, where displacing a live run is a decision somebody makes and the record carries. Releasing something unheld is a quiet no-op, so a close that hands back every id it took does not have to remember which ones it actually got. Without this a claim had two ends only, the run's own close or somebody else's steal, and every other way a run can stop leaked the hold: there was no call that meant "I am not working this", and the one call shaped like it, `archive`, removes the record instead.

**Absent means unknown, and unknown collides with everything.** An item filed with no `touches` is never reported parallel-safe. It is also the commonest kind of item filed mid-run, before anyone has looked at what working it would write, and if an empty field read as "writes nothing", the cheapest capture would be the most permissive thing in the to-do list. `mark` fills the field in later, once someone has looked, so a run that takes an unknown item up says what it will write before it declares its scope.

**A declared write set is a forecast, and the item's last checkpoint replaces it with what landed.** Nothing charges the run that declares a directory: the cost lands on whichever run is refused on it, and the holder never hears. So a run does not narrow its claim by judging how wide is too wide. It marks with `--touches-from-diff <the HEAD it started from>`, which writes the paths its commits actually changed. That also adds a path it wrote and never declared. Observed: a run declared a whole test directory, changed three specs in it, and another run was refused on paths it never wrote. In a run taking several items the diff is the whole run's, which stays bounded by what it wrote.

**A path every change writes is declared once, by the repository.** A version file bumped on every PR would make any two runs that declare it collide, whatever else they do. `pln-shared-paths: VERSION, CHANGELOG.md` on a line of its own in `CLAUDE.md` or `AGENTS.md` passes over an overlap at or beneath those paths everywhere the question is asked: `check` and `claim` print `SHARED` instead of `COLLISION`, a caller-named `--against` set included, and neither `related` nor `add` counts it as a relation. A directory holder still collides with everything else beneath it, and `holds` is untouched. Only the repository's people add the line, since it removes a refusal for everyone working there.

**`UNKNOWN` written into `touches` says exactly that and answers exactly the same.** It is the word `pln-scheduler` already uses for a write set nobody has established, where it means a lease that overlaps everything and keeps an unresolved target serial. Read as a path it would mean the opposite: it carries no separator, so it contains nothing and nothing contains it, and the item would come back parallel-safe against the whole to-do list. That would make writing down that you do not know strictly more permissive than writing nothing at all, which inverts the rule above. The refusal names it as an unknown write set rather than an absent one, because the two are fixed differently — one field to fill in, one placeholder to replace.

**`holds` is a field of its own rather than a reserved prefix inside `touches`.** pln already has a field of that shape — the write leases the scheduler works from — and it resolves every entry there as a real path in the working tree, so a bare resource token routed through the same field is looked for on disk and fails. Keeping the two apart also keeps the two kinds of collision distinguishable, which is what lets a refusal say whether a file or a resource is being waited on.

**Why a non-file resource needs a field at all.** Take a provisioner that hands out port blocks from a shared registry with no lock: two runs read the registry, both see the same block free, and both take it. Nothing was written twice, so no `touches` could have expressed the conflict, and it surfaces long afterwards as two working trees fighting over the same ports rather than as a collision at write time. Database names drawn from a counter, a fixed scratch path, and a single staging deploy all have that shape.

**What the answer covers, and what a second worktree actually shares.** Two trees meet in one to-do list more often than not, so the holder record is doing real work rather than covering a corner. The linked worktrees of one repository resolve their to-do list to the *shared* git directory — `git rev-parse --git-common-dir` is the same path from every one of them — so they see each other's items and each other's holds by default. Instructions naming one root do the same across unrelated repositories. What separates the claimants there is the pair `claimed_by` plus `claimed_in`, which is why the worktree sits beside the run string: a `<date>-<slug>` is not unique on its own. Only a tree whose to-do list resolved somewhere genuinely separate — its own project-root `pln/`, its own declared path — has a to-do list the other cannot see, and then neither to-do list can say anything about the other's work at all. That last case is a stated limit, not something the fields quietly close.

**A claim is a reservation, not a lock.** The list is read only at `claim` and `check`, and nothing compares what a run writes against it. Two runs whose declarations did not overlap can write the same file, and the first anyone hears of it is `git merge`. Finishing first does not stop a run already holding its claim; it only refuses a run that has yet to claim.

### Intake — how work reaches the to-do list

Work enters through four doors, and every one of them ends in the same call: `{{OUTPUT_ROOT}}/bin/pln-todo add`. The helper writes the detail file, rebuilds the index from it, and prints back the `INDEX_LINE` it wrote — so what was filed is something a later step can read rather than something the run remembers doing. Four hand-written appends would be four chances to write the line differently and four chances to skip it.

**Adding never asks.** Filing is the run writing down what it found, not a decision the user has to be present for. No door pauses for permission, and none of them holds an item back for a better moment.

**A remainder is not a follow-up.** What is left of the work this run was asked to do — a line its own change added, a step its acceptance criteria or a claimed item names, a regression it caused — is done in the run or asked, and reaches the to-do list only through one of the remainder test's three exits. The test, its exits and their artifacts are stated once, in the follow-up filing rule every phase with a door carries; run it before any `add`.

**What a live item already covers goes onto it, not beside it.** What is left of an id this run claimed goes in as `pln-todo mark --id <id> --run <run> --add-sub-item "<text>"` — a remainder only after that test's do-or-ask, its exit's artifact quoted in the line — and so does work any live item already covers, held or not. Only otherwise `add`. `add` holds the line itself: under the lock it asks `related`'s question of the item it is about to file, and a `--depends-on` on a live item, a body naming one, or a shared write set refuses it with a `NEAR<TAB><id><TAB><kinds><TAB><claim>` line each. Take one of the two ways the refusal names: the sub-item there, or, for work that is separate, `add` again with `--distinct-from` naming every `NEAR` id, which writes `- Distinct from: <ids>` under `## Related` and makes `related` report the pair as `distinct`. A shared group alone is a `NOTE=`, since groups are area labels.

**A door files a complete item**: an `--id`, a `--status`, a `--source`, a claim, and the task packet's two required sections — `--do "<what to do>"` and `--done-when "<how to tell it worked>"`, or a `--body` that holds both under those headings. Everything else is optional.

**1. The run spinoff — the sweep at either close.** At `{{PLN_CMD}}`'s Step 7 wrap-up and at whichever `{{PLN_PR_CMD}}` close hands the PR to the user, the outstanding sweep already assembles the candidates and the follow-up bar already decides which of them are filed. Each one that clears the bar is filed **before the closing message is drafted**, not after it, so that the message can be written from the to-do list rather than the to-do list from the message.

**2. The explicit user drop.** "File this for a dedicated session", in whatever words, said at any point in a run — mid-interview, mid-review, in the middle of a fix. It is filed in the turn it is said, and it neither pauses the phase it arrived in nor becomes a question. A drop that waits for the close is a drop that survives only in the conversation, which is the state this to-do list replaces.

**3. The mid-implementation discovery.** An item worker that finds work outside its item's scope returns it in its result; the **coordinator** files it at the checkpoint. Workers never write the to-do list themselves — the same rule that keeps them out of `PLAN.md` and the run manifest, and for the same reason: one writer, so two concurrent workers cannot both file the same discovery under two ids.

**4. The recurring cadence.** A `{{PLN_SIMPLIFY_CMD}}` map produces bounded candidates, and the ones this run is not taking — struck at the outline checkpoint, or left behind by a run that stops there — are filed rather than ending with the run. `source` names the map. Its own cadence marker is the precedent: an assessment is only worth repeating if what it found outlives it.

The doors differ only in what triggers them. What each one files and where it lands is the format above.

**A migration accepted at the start of a run is not a fifth door.** What an agent lifts out of a to-do file this project's own instructions named is filed item by item through that same `add`, with `source` naming the file it came from and `--do`/`--done-when` written from what the file says; where it says nothing about how to tell it worked, the agent states it. The file is read and never written — the to-do list starts beside it, not out of it.

### Outflow — what a run may change, and where finished work goes

Intake asks no one once the remainder test and the follow-up bar have cleared the candidate. That does not make filing free: every item is a line someone reads at each close and triages later, which is why both tests come first. Outflow is stricter: every rule below exists so that what the to-do list says was finished is something that actually was.

**A run sees what an item is tied to before it takes it.** `pln-todo related --id <ids>` lists the live items that depend on, are depended on by, name, are named by, share a write set or a group with the ones named, and `{{PLN_CMD}}` shows them before its scope is settled, so one piece of a split task is not taken alone.

**A run declares its scope before it starts, and its write set with it.** It names the to-do items it is taking — one `pln-todo claim --id <id> --run <name> --touches <paths>` each, which records the write set, checks the collision and records the holder under a single lock, so a second run in this tree reads the item as taken rather than taking it too. `--touches` is where the field above actually gets filled: filing is deliberately cheap and files most items with nothing, and the claim is the first moment somebody has read the item and knows what working it will write. Declare it from that reading, `--holds` alongside it where a scarce resource is involved. A claim of an item that still declares nothing is refused and says so, because an unknown write set is what makes every later parallel-safety answer "cannot say". That declared set is the whole set this run may ever check off. An item outside it may be reported on, and never marked; the one write a run makes outside its declared set is the user-confirmed archive below, which checks nothing off. A refused claim is an item to drop from the run, not one to work anyway.

**A run writes only to items it holds.** One that would advance a live item it has not claimed claims it first, and a refused claim leaves the item reported on and untouched. No progress note, evidence section or state mark goes onto an item the run does not hold: the helper cannot see a hand edit to the body, so this rule is the only guard. Appending a `[ ]` sub-item with `mark --add-sub-item` is intake, not progress, and this rule does not cover it: it is the one `mark` the helper lets through on a record another run holds, and it is how what that item already covers reaches it.

**Fully done, or not done.** An item is `[x]` only when every part of it landed. Partial completion is expressed — `[-]`, with the remaining sub-items readable in the detail file — never rounded up, least of all because the run is ending. Half a thing marked done leaves work nobody will look for again.

**A claimed item ends `[x]`, or is given back with its reason on the record — never a silent `[-]`.** At the close, a claimed item short of `[x]` is finished in the run or the user is asked one question: finish it now, or not now. `pln-todo release` refuses a run's own claim on a `[ ]` or `[-]` record, leaving it exactly as it was, unless the call carries the reason, written in the same rewrite that clears the holder: `--not-now "<the user's words>"`, `--ask "<the question>"`, which sets `decide`, or `--blocked "<what it waits on>"`, which sets `blocked`. An `[x]` item and a claim whose holder is gone release as before.

**A claimed item is closed out at the run's own close, and never at the merge.** The ids a run claimed are its own to finish: it declared them before it started, it did the work, and its gauntlet and CI are the evidence. So at whichever close hands that work back to the user, each claimed id is marked from what actually landed, and every one that reached `[x]` is archived `--disposition completed` in the same step — the PR and its green required checks as the evidence where a PR was opened, the commits where the run was implement-only. Marking and archiving are not questions — the one question is finish-or-not-now, above, for an item short of `[x]` — and none of it waits for a merge: merging is the user's action, taken after the session has ended, so a run that holds an item open until it sees one leaves finished work reading as open work indefinitely. Observed: a run whose PR went green on all eighteen checks closed with both of its claimed ids still live, and archived them an hour later only when the user asked whether it was safe to exit — against the merge commit, having waited for it.

**Under a PR-bearing `Ship`, the mark belongs to `{{PLN_CMD}}`'s close and the archive to the `{{PLN_PR_CMD}}` close that follows it.** The work is on the branch when `{{PLN_CMD}}` closes, so the state it reached is knowable and is recorded then; the PR can still go red, and there is no inverse of `archive`. So `{{PLN_CMD}}` marks and hands off, and the PR close archives every `[x]` id once the required checks are green, as above. A PR left red, stuck or blocked archives nothing — its items keep the state they earned and stay live, which is what those states are for. Where no PR is being opened, `{{PLN_CMD}}`'s close is the one that hands the work back and it does both.

**A read of the to-do list never fails, and it is never satisfied by reading the index file by hand.** `pln-todo list` is a read to whoever calls it: only the refresh of the on-disk index needs the write lock, and everything it prints is derived from the detail files at that instant. When another run holds the lock it skips the refresh, says so, and renders the listing live — so a locked to-do list costs a stale index file and nothing else. The index does name its holders, so a caller that gives up on the helper and opens `TO-DO.md` itself still reads a claimed item as claimed — but it reads whatever the last refresh wrote, and a lock is exactly when that file is out of date, so the helper remains the answer to who holds what right now. A refusal says that in as many words, and a `NOTE=` names the holder whenever a lock changed what a call could do.

**A lock left behind by a run that is gone is cleared, once it can be proven gone.** The lock is a directory, so a run killed between taking it and releasing it — a sandbox timeout, an OOM, a hard interrupt — used to leave one that never expired and failed every later call against a holder that no longer existed. The holder now records its pid, host and time inside the lock, and a lock is broken only on evidence: the same host, and a pid that is not running. Another host, or an owner file that cannot be read, is waited on instead and then reported with the `rmdir` that clears it — guessing wrong here means two writers in one to-do list, which is the thing the lock exists to prevent.

**Marking is attributable, so a run that has been displaced cannot record a completion.** `mark` names the run doing it — `--run <name>` — and a record someone else holds refuses the write, naming the holder — every write but a lone `[ ]` sub-item, which is intake. `claim --steal` is the only thing that moves a holder and it does not tell the run it displaced, so without this a run whose item was taken mid-flight could still check it off, and its plan would carry a success the to-do list does not back. A run that really did the work takes the item back with `claim --steal <holder>` and then marks it; that is also how the run that stole it finds out the steal was contested. An unheld record is marked by anyone, as before, and `--run` is only needed where there is a holder to match.

**`[x]` is not a claim a run may make about work it did not verify.** An item checked off carries the commit or the evidence that closed it, in the record that is archived. `pln-todo archive --disposition completed` refuses a record that is not already `[x]`, so the marking and the evidence cannot come apart.

**The parent's marker is derived from its sub-items**, not chosen: any child done and any child not makes the parent `[-]`, all children done makes it `[x]`, none makes it `[ ]`. New sub-items go in with `mark --add-sub-item`, which keeps the checklist's shape uniform; an existing one is checked off in the detail file's body, which the run working the item keeps current, and only once its own work has landed. Filing it as another item, or noting that it moved, does not land it: what is left stays on the item, which stays live. Observed: a run asked whether it had archived its to-dos filed an item's last open sub-item as a new item, ticked the original off as "moved", and archived the item `completed`. The parent's own marker is frontmatter, so it is set with `mark --state`. The helper refuses the one disagreement that loses work: `mark --state "[x]"` and `archive --disposition completed` are refused while a `[ ]` or `[-]` line stands under `## Sub-items`, each named as `OPEN_SUB_ITEM=`, and an open sub-item appended to an `[x]` record makes it `[-]` in the same rewrite.

**A run may add, always, without asking.** New items through the doors above, and new sub-items under an item it is working or one that already covers the work — including work it discovered was needed and then did. Adding is never a question, and there is no bar to clear for a sub-item under an item that already exists.

**Nothing is deleted.** A record that reaches a terminal state is moved, not removed: `pln-todo archive` copies it to `<todo-root>/archive/<YYYY-MM>/<slug>.md`, appends its line to that month's own `index.md`, and only then takes it out of the live to-do list. The month is the one the record became terminal in — completion for an item a run finished, the confirmation for one finished elsewhere or dropped. There is no delete subcommand and no inverse of `archive`: an item that comes back is a new item whose `source` names the archived one, which leaves no archived `[x]` standing for a completion that was later undone.

The archive is partitioned by month because the index is the part that grows; the detail files are one per item and never do. "What did we finish in August" is one file, and "everything ever finished" is a directory listing.

**The archive inherits the to-do-list root and is never asked about separately.** Wherever the to-do list resolved, `archive/` is beneath it — tracked where the to-do list is tracked, outside the working tree where the to-do list is. Excluding a tracked archive is the one case where archiving would be deletion from the repository's record: a tracked detail file moved into an ignored directory shows as a deletion, and the next commit makes it real, under a guarantee that nothing is deleted.

**A decision against an item is a disposition, not a status to park it in.** When the user decides in this run that an item will not be done — their own words, about that item — `pln-todo archive --disposition dropped` runs in the same turn, with those words as the evidence and the record's state left as it was rather than checked off. Their decision is the whole authority the archive needs, so there is nothing to confirm: asking permission to file it re-opens something they just settled. A run that instead sets `status: dropped` and leaves the item in the live list has filed the decision where the next close reads it back as open work, and the user is asked again about a thing they already ruled on — the one outcome the to-do list exists to prevent. Observed: an item the user had killed four days earlier, in the run that filed it, sat live and `dropped` until they were asked whether to archive it. `dropped` is what a record wears between the decision and the archive, and `stale`'s `dropped-not-archived` is a net for the run that died in between, not a resting place.

**"Not now" is an answer, and an answered item never stays `decide`.** The rule above covers the user deciding *against* an item. This is its twin, for the far commoner case: they decide the thing is worth doing and not here — its own session, after the release, once the other work lands. That is a decision, not a deferral of one, and the item leaves `decide` in the same turn it is given: to `ready` when the shape is now agreed, or `blocked` when it waits on something the item then names, with the user's own words as the record's evidence — `mark --not-now "<their words>"`, which writes them to `not_now`. Left at `decide`, it is filed exactly as an open question, and the next close asks them again about a thing they settled — which is the same failure as a live `dropped` record, one category over. Observed: three of the nine items above were this. One carried the user's own words in its `source` field — *asked for it as a dedicated session* — and was still rendered to them as an unanswered decision every close for eight days.

**A record already at `[x]` is done, and the close that finds it archives it.** `pln-todo stale` reports it as `completed-not-archived`: an earlier run marked it and its close never got as far as the archive. When its holder is `-` or `claim-holder-gone`, this close runs `pln-todo archive --disposition completed` on it, with the record's own `source` and the fact that it was found already marked as the evidence, and says nothing about it. It is not a candidate and never reaches the user. `[x]` already needed evidence to be set, and to the user done and archived mean the same thing, so asking whether a done item is done spends their attention on nothing. Observed: two items marked `[x]` by earlier runs were named at close after close as "marked done but never archived" and asked about until the user said the two words mean the same thing. A `[x]` record held by a live run is left to that run's own close.

**Everything else the run found finished some other way is the user's call, every time.** `pln-todo stale` reports and never writes: one an earlier run left `dropped`, an abandoned claim, a claim whose holder's worktree is gone, a record carrying part of a holder, an item that has simply aged. Those are candidates, not findings. Every `STALE` line carries the item's claim after its holder, so the closing message names each candidate in the ordinary words it was filed under and never by its id alone; the user says which are actually finished or dropped, and only then does `archive` run — with their own words as the record's evidence, and with the record keeping the state it had rather than gaining an `[x]` nobody verified. A merged commit that names an item's id proves nothing on its own and archives nothing. A gone holder is the one line there that is a fact rather than a guess, and it still archives nothing: what it establishes is that nobody is working the item, not that the work is done.

**An item the user reports done in this run is not one of those.** When they tell the run that the item is finished — their own words, about that item, whether they did it or had it done elsewhere — and the run has verified it against the system rather than against the record, `pln-todo archive --disposition resolved-elsewhere` runs in the same turn, with their words and that verification as the evidence and the record's state left as it was. It is the completion counterpart of the dropped rule above and rests on the same ground: they settled it, and "say the word and I'll archive it" asks them to authorize what they already reported. Observed: a user who said mid-run *"I had Claude Cowork repair it. It did so, then confirmed that it is working"*, a run that went and verified that down to the audit entry and the whole delivery chain, and a close that offered the item back as a candidate anyway. Nothing else changes — the archive is still the one write a run makes outside its declared set, and the record still gains no `[x]`.

Nothing waits on that answer. The candidates are named in the closing message rather than in a turn of their own, and one nobody answers is named again at the next close — so the live index is bounded by the user's confirmations rather than by a mechanism, which is what "nothing moves without them" costs.

### Mirroring into a ticket tracker

A project whose `CLAUDE.md`/`AGENTS.md` declares `pln-tracker: <tracker>` keeps its to-do list mirrored there, one card per item: filed goes to the backlog, claimed to in progress, archived `completed` to done (the team's "ready to deploy" or its equivalent), and any other archive to closed; urgent maps to whatever the declaration says. The to-do list stays the record. pln never talks to the tracker: each item carries the status its card was last confirmed in, the helper derives where it should be, and the agent makes the move with whatever tool its session has, then records it with `pln-todo tracker --id`. So a failed move, or a session with no tracker tool, leaves the move pending rather than lost. The mapping lives in the declaration so a teammate inherits it from git; credentials stay with the tool. Only items filed after sync is turned on are enrolled — a backfill is the user's call, never the helper's. `pln-todo tracker --guide` is the procedure.

### Reading the to-do list back at a close

A closing message once said "Open follow-ups, all filed:" over six items when two were filed. The other four sat in a PR body and a review ledger for twelve hours, until someone was asked to go and check. Every word of that message was written in good faith by a run that believed it. So a close does not describe what it filed. It reads it back.

**File first, then draft.** The sweep gathers, the bar decides, `pln-todo add` files every candidate that clears it, and only then is the closing message written. The message is drafted from the to-do list; the to-do list is never assembled from the message. Reversed, the list is a statement of intent with nothing behind it to check it against, which is how those four went missing.

**Render the list, do not compose it.** Run `{{OUTPUT_ROOT}}/bin/pln-todo list` before writing the follow-up bullets. Each `add` printed back the exact `INDEX_LINE` it wrote; `list` prints the whole index between `INDEX_BEGIN` and `INDEX_END`. This run's follow-up bullets are the lines it filed, found there — a follow-up whose line is not between those markers cannot appear in the message, because there is nothing to render it from. This is not a check run over a finished draft; it is where the bullets come from.

**A bullet is the line's claim and its locator, and nothing else from the line.** The completion marker, the `!` and the status word are the index's vocabulary, not the reader's: pasted whole, `- [ ] proposed · …` reaches the user as three tokens they were never told the meaning of. Drop all three. Where the status is something the user needs — the item is blocked, or it is waiting on them — say so in ordinary words after the claim; otherwise leave it out. Keep the claim's own words, because they are what the item will be recognized by later.

```
Filed to the to-do list in `~/Documents/bearbnb-plans/pln`:
- a cancelled booking never releases its held dates, so the room stays unbookable → `items/cancel-releases-held-dates.md`
- the refund total on the receipt leaves out the cleaning fee; blocked until the fee rules are settled → `items/receipt-refund-total.md`
```

**Say where they went, and claim nothing the read does not support.** Name the to-do list — `list` prints `TODO_ROOT` in the same output — and let the count be the number of lines read back. "All filed" then stops being the run's account of its own behavior, which is the sentence that was wrong, and becomes a description of a file. A `list` that fails is a failed read and fails the close with it: it prints `ITEM_COUNT` and `STATUS` even for an empty to-do list, so an empty read and a broken one are never the same thing.

**None of this touches the bar.** Filing is not a way around it: a candidate that is not true when checked, that is done, or that nobody will have to act on is not filed and not mentioned. The read-back governs only what becomes of a candidate that already cleared it.

**One exception, and it is a floor rather than a way out.** When nothing could be filed at all — `pln-todo` resolved no to-do-list root anywhere, or the root it resolved cannot be written — the run lists the follow-ups inline in the closing message, says plainly that nothing was filed, and says why. A rule against over-claiming must not become a rule against reporting; losing them silently is the failure being fixed. This is the only way a follow-up reaches the user with no index line behind it. It never covers one that could have been filed and was not, and a run that takes it says so rather than letting the inline list read as a to-do list.
