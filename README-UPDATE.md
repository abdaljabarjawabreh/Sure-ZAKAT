# Update: Zakat web search now respects the user's "No AI" choice

## The problem

During onboarding, Sure asks every user **"How would you like to use Sure?"** and offers
**No AI**, **Built-in AI** or **Bring your own AI agent**. Choosing **No AI** turns off the
user's AI switch (`users.ai_enabled`). To the user that means: *don't send my information to an
AI company.*

The Zakat module has an assistant tool, `search_zakat_web`, that sends a Zakat question to
Google's Gemini when the built-in rulebook has no answer. That tool never checked the AI switch.

**Example.** Sara picks **No AI**, then connects her own AI app (for example, Claude Desktop) to
Sure over MCP to look at her accounts. She asks it: *"Is zakat due on my wife's gold
jewelry?"*

1. Her app asks Sure which tools it has. Sure lists the web search tool.
2. The rulebook has no answer, so her app calls the web search.
3. Sure sends Sara's question to Google, even though she chose **No AI**.

The in-app chat was never affected, because chat only exists while the switch is on. The leak
was through **MCP**, which doesn't check the AI switch.

A second, smaller problem: when Gemini failed, the error went back to the chat and nowhere else,
so an admin had no way to see that web search was broken.

## What caused it

The Zakat feature was built at the hackathon on an older version of Sure. Afterwards, upstream
added a central AI layer (`app/models/ai/`) that decides, for every AI feature:

- whether the user has agreed to AI (consent),
- which provider and model the admin chose,
- how usage and cost are recorded.

Zakat's web search was written before that layer existed. It calls Gemini directly, so none of
those checks applied to it. When I merged upstream into my fork, the gap became visible.

## What I changed

| File | Change |
|---|---|
| `app/models/assistant.rb` | The Zakat web search tool is listed only when the user's AI switch is on. One check covers both chat and MCP, because they share the same tool list. The other two Zakat tools stay: they only read the user's own figures and the built-in rulebook, and send nothing outside Sure. |
| `app/models/assistant/function/search_zakat_web.rb` | A failed web search is also written to the app's support log (`DebugLogEntry`, category `zakat`), so an admin can see it. |
| `test/models/assistant_test.rb` | AI switch off: web search not listed, the other Zakat tools still listed. AI switch on: web search listed. |
| `test/controllers/mcp_controller_test.rb` | A user with AI off doesn't see web search over MCP, calling it by name is rejected, and Google is never contacted. |
| `test/models/assistant/function/search_zakat_web_test.rb` | A failed search writes a log entry with the user, family and error. |

I checked that both new access tests **fail on the old code** and pass with the fix, so they
really guard against this bug. All 453 Zakat, assistant and MCP tests pass, and RuboCop and
Brakeman report nothing.

## Why I chose this fix

**The option I didn't take: plugging web search into upstream's AI layer.** It sounds like the
"proper" fix, but that layer only switches a feature on if the server has a model with the
right abilities, and its list of abilities (`tools`, `streaming`, `embedding`, …) has no way to
describe "search Google". Registered there, the web search would have been marked unavailable
for **everyone**. Making it work would mean adding a new ability and a Gemini connection to
upstream's core AI code, which is provider work in code I don't own, and closer to a new
feature than a fix.

**The option I took: check the user's AI switch where the tool list is built.** It:

- fixes the real harm: no question leaves Sure for a user who said No AI;
- uses the same rule the AI layer itself uses for per-user features (`Ai::Consent` checks
  `users.ai_enabled`), so the behaviour matches the rest of the app;
- touches only Zakat lines, which keeps future merges from upstream easy;
- is small enough to review in a few minutes, with tests that prove it.

**What a user notices.** With AI off, the Zakat amount still works, because it's calculated from
fixed rules with no AI. If the rulebook can't answer a question, the user is pointed to a
scholar instead of to Google.

## Known limits

- Web search still uses its own Gemini key rather than the provider the admin chose, and its
  usage isn't recorded with the rest of AI usage. If upstream's AI layer gains a web-search
  ability, the tool should move onto it.
- The check uses the user's own switch. Upstream's household-level consent is for background AI
  features, and web search only runs when a person asks a question, so the user's switch is the
  right level.
