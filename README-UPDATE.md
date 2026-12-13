# What I changed: Zakat web search now listens to "No AI"

## The problem

When you sign up for Sure, you can choose **No AI**. But our Zakat web search tool, which sends
questions to Google's Gemini, never checked that choice. So if a user picked No AI and then
connected an outside AI app (like Claude Desktop), their Zakat questions could still be sent to
Google.

## Why it happened

We built Zakat at the hackathon. After that, Sure added a central system that checks every AI
call for user consent. Our web search was older, so it skipped those checks.

## What I did

- The web search now only appears when the user has AI turned on.
- Failed searches are now logged, so an admin can see them.
- I added tests that fail on the old code and pass with the fix.

## Why this way

I first thought about plugging the search into Sure's new AI system, but that system doesn't
support web search, so it would have turned the feature off for everyone. Instead, I check the
same AI setting Sure itself uses. It's a small fix that only touches Zakat code.

Users with AI off still get their Zakat amount, because that part never used AI.

## Still to improve

The web search still uses its own Google key instead of the admin's chosen AI provider.
