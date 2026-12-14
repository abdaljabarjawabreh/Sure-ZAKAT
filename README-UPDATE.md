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

## 4. Paying Zakat is one step, and it shows up in your transactions

### The problem

There were two ways to pay: **Mark as paid**, which only ticked the year off, and **Pay Zakat**,
which also added an expense. Someone who marked it as paid and then really paid from their bank
had no record of it in their transactions. Someone who used Pay Zakat and later got the same
payment from their bank (Sure syncs bank transactions) would end up with it twice, and the
spending totals would be wrong. There was also no way to say "I paid in cash", and every payment
asked you to tick "I intend this as Zakat" before it would go through.

### What I did

- One button, **Pay Zakat**. You say who it's for and where you paid from: one of your bank
  accounts, or **Cash**. Either way it adds an expense under a "Zakat" category and marks the
  year as paid. Both happen together or not at all.
- Cash is recorded in a Cash account that Sure creates the first time you use it. It doesn't
  matter whether you really paid. It's what you told Sure.
- When the bank later reports the same payment (same account, same amount, within 7 days), Sure
  joins it to the entry you already have instead of adding a second one. It keeps your Zakat
  name and category.
- A Cash account can't go below zero in real life, so if it does, the Zakat calculation treats it
  as zero. Otherwise paying Zakat in cash would quietly lower next year's Zakat.
- The "I intend this as Zakat" tick box is gone everywhere, and the database columns that
  stored it are removed (new migration, I haven't run it).

### Why this way

Recording a payment and recording the money leaving your account are the same event, so they
should be one action. Two buttons meant someone could do one and forget the other.

For duplicates I reused what Sure already does for bank imports (it already links a bank
transaction to a bill you entered by hand), so a Zakat payment is treated like one of those.
That means a small change in one of Sure's own files (`provider_import_adapter.rb`). The
trade-off is that a future update from Sure could conflict there. I kept the change to one
small method and one line, with tests, so it's easy to re-apply.

The tick box: you asked for it removed, so I did. Note that the Zakat rules document in the
repo lists the intention as a condition and suggests a required field. I didn't edit that
document, because it's the source of the rules. I did change `docs/zakat.md` to say the app no
longer asks.

### Not done

The other "Mark as paid" buttons (crops, family members, Fitr, planned instalments) still only
record the Zakat and don't add an expense. They just lost the tick box. I left them because
each one has its own amount and rules, and I'd want to look at them one by one before changing
how they touch someone's accounts.
