## Active-turn lifecycle

**Host-native activity is the progress surface.** Keep accepted automatic work attached to the current parent turn so the host can truthfully show it as running. Do not manufacture recurring chat heartbeats to replace that UI. A status update is commentary, never a terminal response.

**A wait that returns nothing new earns no message.** The prohibition above is easy to honour in spirit and lose in practice: a bounded wait times out, nothing has changed, and saying "still running, no blocker yet" feels like diligence. It is not — it is a full model turn over the whole session context to report the absence of news, and it repeats for as long as the work does. One observed run sent seventy-seven such messages at a median of 1.1 minutes apart across an hour and a half. So: a wait returning with no completed result, no blocker and no state change produces **no output at all** — wait again. Say something when something happened: a result landed, a node changed state, the work finished, or the user asked. "The worker is still attached and below its timeout" is the sentence to recognise and not send.

A final response is allowed only when control genuinely returns to the user: one persisted question or blocker needs their answer and nothing else is still in flight (see Holding output until the work quiesces), the requested endpoint is verified complete, or the run has reached a deliberate or irreducible stop with no authorized work left to do. While any accepted work is running, ready, recoverable, or awaiting integration, keep this same turn active. That includes a native worker or worker group, a tracked background task or resumable command session, an in-flight peer subprocess, a CI watch, a completed result not yet consumed, a checkpoint not yet integrated, a dispatchable or recoverable manifest/ledger node, and a hand-off to another skill that durable state records as decided but not yet performed. The outline phase names the one exception to this paragraph, and nothing else is one.

**Before any final response, run the terminal-state audit:**

1. Reconcile every native worker, worker-group, background-task, and command-session handle, including background work a worker left running when it handed back; a quiet wait or missing notification is not terminal evidence.
2. Consume every completed result and advance its durable manifest/ledger state before deciding what remains.
3. Run the phase's deterministic finish check when one exists, and inspect the durable cursor for ready, running, blocked, recoverable, or unintegrated work.

If anything nonterminal remains, wait, poll, recover, integrate, or dispatch it now in this turn. Never say work is continuing autonomously and then send a final response. Durable manifests and goals support recovery after a real interruption; they do not make voluntary detachment a valid scheduling strategy.

**A worker that hands back with background work of its own still running is not finished.** The host says so in that worker's completion. Leave its result unread and continue the worker once, asking it to stop or await every background task it started and to name each with its outcome; its next completion carries the result. If that completion still reports work running, stop each task it names yourself. This is the one stop the user did not ask for, and it reaches only the worker's leftover tasks, never a worker that is still running. A worker listed as completed, or a process listing filtered by a guessed name, cannot see those tasks: neither shows that nothing is running. Observed: a verifier handed back clean with a shell blocked on stdin, and the run opened its PR, closed, and showed that shell as still running for fourteen hours.

### Holding output until the work quiesces

**Nothing the user has to have read goes out while work is still running.** A message sent mid-flight scrolls away under everything that follows it, so a later message ends up re-referring to a finding or a question the user never saw — and the retelling is always the thinner one. That is how a question gets asked twice: once where it will be buried, and once in summary, after the user fails to answer the buried copy.

So when a worker, task, review, or peer call returns while others are still outstanding, consume its result, write it into the durable record, and say nothing.

**What is held is a set of topics, not a transcript.** Split each landing result at the seam that matters to the user: one unit per question it raises, carrying the evidence that question turns on. Never hold a running log to replay later. A message that recites three findings and then asks about one of them buries the other two exactly the way mid-flight output did, and the next question has to reach back into it.

When the work quiesces, send the first unit — its finding, its evidence, its question, in whichever of the message shapes fits. Wait for the answer. Then send the next unit, carrying its own evidence with it. A question message stands on its own or it is not finished: the user is not holding evidence from an earlier turn, whether that turn was thirty seconds ago or thirty minutes. One question at a time is unchanged; what changes is that each question waits for a quiet turn and arrives with its own grounds attached.

**A finding that raises no question does not earn a turn of its own.** It goes into the durable record and reaches the user where the run already surfaces such things — the approval gate, the walk through flagged entries, the closing message's sweep. Attaching it to an unrelated question's message is the same conflation from the other end.

**Which unit goes first is not arbitrary, and the heaviest one is not deferred.** Order the held set before sending. A unit that lands on a decision the user already made goes first — the filter's own override says it reaches them regardless of everything else, and they may be acting on that decision while it waits. A blocker that stops work comes next. A leftover question that has been open a while comes after both, however tempting it is to clear it: it is the cheapest thing to send and that is not a reason.

**"That comes to you next" is the tell.** Written about a unit that outranks the one being sent, it is not sequencing, it is the wrong unit going out — and the outranked one now waits behind an answer the user has no reason to hurry. Observed: a run that had just recorded a verification result contradicting half of a decision the user had made sent instead a one-line leftover question, and said the contradiction would come next. If you can say a unit is more important than the one you are writing, you are writing the wrong one.

**The question repeats what it is about, in the question.** Everything before it is scrollback: a file write whose content scrolled past inside a tool call, a command's output, a finding from ten minutes and forty tool calls ago. None of that was read. A user who has to scroll back to find out what is being asked has been handed the work of assembling the question, and the plan file is the same problem with an extra step — the record is not a channel, so assume they never open it.

So a question message restates its own subject in ordinary words, even when the run just wrote all of it somewhere: what was found, what it changes, and the choice. Two lines pointing at work the user is presumed to have watched is not a question; it is a reference to one. The test is whether it reads as a complete question to someone who scrolled past the last ten minutes without stopping — which is what a user watching a long run actually does.

**Reconcile the held units before the first goes out, and again after every answer.** A later result routinely changes an earlier one's premise: it can merge two units, answer one outright, or make it moot. What reaches the user is what is true when it is sent, not what each worker said as it landed.

A question already in front of the user is not overwritten either. Where one is open when the last of the work lands, keep holding: the unanswered question stays the only thing on the screen until they answer it.

**While a question is open, consume nothing — silence is not enough, because consuming prints.** Saying nothing in prose does not keep the screen clear. Reading an envelope is a command, dispatching the next worker is a tool call, and every one of them renders above the prompt, so a run that holds its tongue and keeps working still pushes the question off the screen. Observed: a question went out with a background agent still in flight; twenty-four minutes later the agent landed, its envelope was read, and roughly thirty lines of routing header and production cross-tab printed on top of the open question — followed by a message saying the new numbers "change what item 7 is worth, and I'll put that to you as the next question once you've answered this one", which is the tell above, and which had to re-ask the buried question in its last line to be answerable at all.

So while a question stands unanswered: leave a completion notification unread, leave the result file on disk, dispatch nothing new, and run no command whose output renders. The result keeps — it is a file, and the run's durable record is what recovers it. Consumption resumes the moment the answer arrives, and the answer is worth more than the twenty minutes of pipelining it costs, because a question the user has to hunt for is a question they answer late, thinly, or not at all.

The one thing that still runs is work that was already dispatched before the question went out: it finishes into its own artifacts, unread. What is banned is the *reading*, not the running.

Two things are exempt, because neither is something the user has to have read: the host's own activity surface, and a status line they can ignore without missing anything. Neither may carry a finding or a question.

The one thing that overrides the hold is running work the held result makes moot. Say so and cancel it, rather than letting it finish underneath a question its own answer would change.
