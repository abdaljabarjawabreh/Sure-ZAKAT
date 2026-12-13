# What I changed: Zakat web search now listens to "No AI"

## The problem

When you sign up for Sure, it asks how you want to use AI. One of the answers is **No AI**.
Most people read that as "don't send my stuff to an AI company", and that's what it should mean.

Our Zakat feature has a tool that searches the web with Google's Gemini when the built-in
rulebook can't answer a question. I found out that this tool never checked the user's choice.

Here's how it played out. Sara picks **No AI**. Later she connects her own AI app (like Claude
Desktop) to Sure so it can read her accounts. She asks it whether zakat is due on her wife's
gold. The rulebook has no answer, so the app uses the web search, and Sure sends her question
to Google. She said no to AI, and it went out anyway.

The chat inside Sure was fine, since chat only shows up when AI is on. The leak only happened
through outside apps (connected through MCP), because that path doesn't check the AI setting.

There was also a smaller issue: if the Google search failed, nobody except the user ever knew.
Nothing was logged.

## Why it happened

We built Zakat during the hackathon, on an older version of Sure. After that, the Sure team
added a central place that every AI call is supposed to go through. It checks whether the user
agreed, which AI provider to use, and records the usage. Our web search was written before
that existed, so it just called Google directly and skipped all of it. I noticed when I merged
the latest Sure code into my fork.

## What I did

- The web search tool now only appears when the user has AI turned on. This one check covers
  both the in-app chat and outside apps, because they use the same list of tools.
- The other Zakat tools still work for everyone. They only use the user's own numbers and the
  built-in rulebook, so nothing leaves Sure.
- When a web search fails, it now gets written to the app's support log, so an admin can see it.
- I added tests that prove a user with AI off can't reach the web search, even by asking for it
  by name. I also checked that these tests fail on the old code, so they actually catch the bug.

All the Zakat, assistant and MCP tests pass.

## Why I did it this way

My first idea was to plug the web search into Sure's new central AI system, since that's the
"proper" place for it. When I looked closer, that system only knows about things like chat and
text search. It has no idea what "search Google" is, so it would have just switched the feature
off for everyone. Making it understand Google search would mean changing Sure's core AI code,
which isn't my code and felt more like building a new feature than fixing a bug.

So I went with something smaller: check the user's AI setting before offering the tool. It's
the same setting Sure's own AI system checks, so it behaves like the rest of the app. It fixes
the actual problem (no question leaves Sure if you said No AI), it only touches Zakat code, and
it's easy to review.

For someone with AI off, nothing important breaks. Their Zakat amount is still calculated,
because that part never used AI. If the rulebook can't answer something, they're told to ask a
scholar instead.

## What's still not perfect

The web search still uses its own Google key instead of the AI provider the admin picked, and
its usage isn't counted with the rest of the app's AI usage. If Sure's AI system ever learns
about web search, this tool should move over to it.
