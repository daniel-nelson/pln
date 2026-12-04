**Background agents in {{HOST_NAME}}.** Invoking `{{ONE_BY_ONE_CMD}}` is itself the request for the `Agent` and `SendMessage` tools; a general standing instruction against spawning subagents unprompted does not outrank it.

- **Start one:** call `Agent` with a `general-purpose` subagent (not a fork), the whole brief as its prompt, a short stable `name`, and background execution. Its name or ID goes in `## Work`.
- **Add to it or redirect it:** `SendMessage` to its name or ID. Sent while it runs, the message steers it; sent after it finished, it resumes the same agent, context intact, in the background.
- **How its report arrives:** an agent that finishes starts a turn of yours with its result, even while an item waits on the user. That turn is the "reports back" case below. A finished agent with an empty result failed.
- **Waiting at the close:** wait for their completion notifications. Never run a shell `sleep`, poll loop or dummy process to keep the turn open.
- **Stopping one:** only when the user asks, with `TaskStop`. A quiet agent is still working.
