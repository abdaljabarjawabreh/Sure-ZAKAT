# What I changed after the hackathon

## 1. Zakat web search now listens to "No AI"

### The problem

When you sign up for Sure, you can choose **No AI**. But our Zakat web search tool, which sends
questions to Google's Gemini, never checked that choice. So if a user picked No AI and then
connected an outside AI app (like Claude Desktop), their Zakat questions could still be sent to
Google.

### Why it happened

We built Zakat at the hackathon. After that, Sure added a central system that checks every AI
call for user consent. Our web search was older, so it skipped those checks.

### What I did

- The web search now only appears when the user has AI turned on.
- Failed searches are now logged, so an admin can see them.
- I added tests that fail on the old code and pass with the fix.

### Why this way

I first thought about plugging the search into Sure's new AI system, but that system doesn't
support web search, so it would have turned the feature off for everyone. Instead, I check the
same AI setting Sure itself uses. It's a small fix that only touches Zakat code.

Users with AI off still get their Zakat amount, because that part never used AI.

### Still to improve

The web search still uses its own Google key instead of the admin's chosen AI provider.

## 2. Zakat has its own place on the dashboard

### The problem

The amount of Zakat you owe was hidden in the last row of the "Balance sheet" box on the
dashboard. If that box was collapsed or lower down the page, you never saw it. I only noticed
because, while testing, I couldn't find it myself.

### What I did

Zakat is now its own dashboard box, like Cashflow or Net worth. You can move it, hide it,
collapse it or make it wider, the same way as every other box. It only shows for people who
turned Zakat on, and only when there's an amount due or coming up. It appears at the top the
first time, and if you move it, it stays where you put it.

### Why this way

The dashboard already has a system for its boxes, so I used it instead of inventing something
new. The card itself didn't change, only where it lives. The balance sheet is back to exactly
how Sure has it, which also makes future updates from Sure easier to merge.

## 3. The Zakat tour opens by itself on the first visit

### The problem

The Zakat page has a step-by-step tour that explains the figures, but it only started if you
found and clicked the small (?) button in the corner. New users, who need it most, mostly never
saw it.

### What I did

The first time someone opens the Zakat page, the tour starts by itself. After that it never
pops up again, and the (?) button stays so anyone can replay it.

### Why this way

I thought about showing the button only on the first visit, but then anyone who skipped the
tour could never get it back. Opening it once by itself and keeping the button gives new users
the help without getting in the way of everyone else. The app remembers the tour was shown as
soon as it opens, not when it ends, so reloading the page halfway through doesn't start it
again.
