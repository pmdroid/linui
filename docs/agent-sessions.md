# Linear agent sessions (PAS-3087)

LinUI Agents shows the agent sessions of a workspace: agents such as Paws, Cursor or Codex working on an issue someone delegated to them or mentioned them on. This page records what Linear's public API offers for that, as of the schema `Scripts/codegen.sh` pins (`linear/linear` at `31f4dd9`), and what LinUI does with it.

## Reading

| Need | API | LinUI |
| --- | --- | --- |
| List sessions | `agentSessions(first/last, orderBy)`. No filter argument. | `LinearAgentSessionQuery.sessionsDocument`, newest 50 by `updatedAt` |
| Sessions of an issue | None: `Issue` has `delegate` but no `agentSessions` | filtered on the client (`LinearAgentSessionFilter`) |
| One session's timeline | `agentSession(id:) { activities }` | `LinearAgentSessionQuery.sessionDocument`, newest 100 activities |

Linear documents no default direction for a connection, and pmdroid/finear returns oldest first. Each document therefore asks for the same connection twice, as `head: …(first: n)` and `tail: …(last: n)`. Whichever direction the server uses, one of the two pages holds the newest rows, and the decoder merges and de-duplicates them. Both documents are well under Linear's complexity limit (`LinearAgentSessionClientTests`).

Fields used: `status`, `appUser` (the agent, shown by `name`), `creator` (the person; Mine compares it with the viewer), `issue`, `comment { id parent { id } }` (the session thread), `plan`, `externalLinks` (not the deprecated `externalUrls` / `externalLink`), `url`, `summary`, `dismissedAt`, `startedAt` / `endedAt`, and the timestamps. Activity content is the `AgentActivityContent` union: thought, action (`action`, `parameter`, `result`), response, error, elicitation and prompt, plus `ephemeral` and `signal`. An ephemeral activity is dropped from the timeline once a later activity exists.

`plan` is a `JSONObject` scalar. Agents send an array of `{content, status}` steps (`pending`, `inProgress`, `completed`, `canceled`); the decoder also reads an object with `entries`, and either form sent as a JSON string, which is what finear returns.

A status this build doesn't know reads as `stale`, so it is shown but never counted as running. Running means `active` or `awaitingInput`, and not dismissed.

## Live updates

LinUI Agents polls every 5 seconds while its window is open and a session runs, and every 20 seconds while the window is open otherwise. The active LinUI app also polls every 20 seconds to keep the title-bar count current. In the background with the overview closed, polling runs every minute if a session is running and every five minutes otherwise. A rate limit waits for `Retry-After`. Opening the LinUI Agents window or selecting a session refreshes at once.

Linear's schema has `agentSessionCreated` / `Updated` and `agentActivityCreated` / `Updated` / `Archived` subscriptions. LinUI hasn't confirmed that subscription events reach a user OAuth token (see [realtime-subscriptions.md](realtime-subscriptions.md)), so they aren't used. AgentSessionEvent webhooks go only to the agent's own app.

The session list, not the activities, is cached per workspace in `Caches/<bundle id>/AgentSessions/<workspace>.json`, so the overview has rows before the first refresh after launch. Sign-out deletes it with the rest of the account's local data.

## Replying

`agentActivityCreate` accepts only agent output and only from the agent's app, so LinUI can't post a prompt activity. The reply box sends `commentCreate` with `parentId` set to the session thread's top-level comment, the way a reply in Linear's web app does, and Linear creates the prompt activity from the comment. That needs the `write` scope LinUI already asks for. A session without a thread has the reply box off.

## Stopping

No public mutation lets a user stop or dismiss a session: `agentActivityCreate` can't send a `stop` signal for a person, and there is no `agentSessionDismiss`. Removing the delegate (`issueUpdate` with `delegateId: null`) may stop the agent, but it changes the issue for everyone, and LinUI exposes that action separately on the issue. In LinUI Agents, **Stop in Linear** opens the session on the web.

## Testing with finear

pmdroid/finear serves `agentSessions`, `agentSession` and `agentActivities`, and an installed agent app can post activities and update the plan and links. `FinearAgentSessionsTests` (on when `LINUI_FINEAR_URL` is set) installs finear's confidential fixture agent, delegates a new issue to it, lets it work, then lists, reads and replies as the person with LinUI's own client and store. The recorded responses in `Tests/LinearAPITests/Fixtures/agent-session*-finear.json` come from the same flow.

Two differences from Linear:

- finear doesn't turn a comment in the session thread into a prompt activity. Its `/__test/agents/prompt` control call does; with `LINUI_FINEAR_CONTROL_TOKEN` set, the test prompts that way and checks the timeline.
- finear returns `plan` as a JSON string.
