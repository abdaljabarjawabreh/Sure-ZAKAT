# What I changed after the hackathon

This fork adds a Zakat feature to Sure ([how it works](docs/zakat.md)). After the hackathon I
made it easier to find, made the money it records exact, and reorganised the code so each
class has one job. Each section below explains the problem, what I did and why.

## Summary

| # | Change | In short |
|---|---|---|
| 1 | Web search respects "No AI" | Zakat questions go to Google only when the user has AI on |
| 2 | Zakat on the dashboard | Its own box, which can be moved, hidden or collapsed |
| 3 | First version of the tour | Superseded by the optional tour in section 28 |
| 4 | Paying is one step | Paying adds an expense, offers cash, and avoids a double entry |
| 5 | Payment button rules | The button only shows when there is something to pay |
| 6 | Same amount everywhere | The dashboard and the Zakat page agree |
| 7 | Reviewed amount is recorded | The amount you confirm is checked again before saving |
| 8 | Payment breakdown | Shows how the total to pay is made up |
| 9 | Instalments and undo | Instalments add their expenses; undo can correct them too |
| 10 | Settings table | Zakat settings moved off `User` into `zakat_profiles` |
| 11 | Calculator in parts | Cash, debts, livestock and crops in their own classes |
| 12 | Background refresh | Syncs and a daily job work the years out; the page only reads |
| 13 | Smaller fixes | No database lookups in templates, palette colour, translations, error logging |
| 14 | Exact history | Edits, past exchange rates and moved years are all handled |
| 15 | One job per class | Valuation, assessment, Hawl and payment folders; enforced year statuses; calendar fix |
| 16 | One rate for a year everywhere | The forecast, payment, what-if, rate label, "Why" page and assistant use the year's calendar |
| 17 | Opening a page never writes | The page and payment dialogs only read; the background job works the years out and the page says when |
| 18 | Inputs passed in, rules tested as invariants | The calculator takes the day, prices and rates; 9 invariant tests; decisions written down |
| 19 | Gaps from a second review | Missing rates hold the years; rulebook search respects "No AI"; bank imports need evidence; docs fixed |
| 20 | Background refresh per family | The daily run queues one job per family; a refresh during another one waits instead of being dropped |
| 21 | Animal payment dialog only reads | A `HEAD` request no longer works the herd years out; the GitHub check passes again |
| 22 | Paying early, as the rules file says | Hanafi: an early payment is credit and money received joins the year; the other schools: the money paid on keeps its own date |
| 23 | Pause unreliable totals | A missing exchange rate now pauses the dashboard and personal payment summaries |
| 24 | Make early payment a choice | Record payment now defaults to the outstanding amount for completed years |
| 25 | Give the dashboard and overview one forecast | Both screens now show all running years after unused credit |
| 26 | Explain the remaining balance first | The calculation now starts with completed years and the credit actually used |
| 27 | Refresh only the section that changed | Each automatic refresh now renders only the requested section |
| 28 | Let people start the tour when ready | The tour now starts from a visible Show me around button |
| 29 | Make the review easy to follow | The main README now explains the changes with a payment example |
| 30 | Fix the instalment display check | The release check rejected how the decimal point was added to an instalment |
| 31 | Family payments pause too | A missing exchange rate now also pauses a family member's payment |
| 32 | One review for every payment | Own and family payments share one review: what is due by default, the early part only when chosen |
| 33 | The dashboard shows the year end again | The forecast says when the first running year ends |
| 34 | Sections 23–33 written like the rest | Each now has the problem, what I did, the tests and why |
| 35 | Pause incomplete family totals | A missing rate hides the affected amounts and payment actions while other people remain available |
| 36 | Use lowercase Docker image names | Docker can build from a fork with capital letters in its name |

Before running this version, see [Before running this version](#before-running-this-version).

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

## 3. First version of the tour

The first version opened automatically once to make help easier to find. After testing the layout on small screens, I replaced it with the visible tour button described in section 28.

## 4. Paying Zakat is one step, and it shows up in your transactions

### The problem

There were two buttons, **Mark as paid** and **Pay Zakat**. Mark as paid only ticked the year
off, so the money never appeared in your transactions. Pay Zakat added the expense, but if your
bank later sent the same payment, you'd see it twice. You also couldn't say "I paid in cash",
and every payment made you tick an "I intend this as Zakat" box.

### What I did

- **One button: Record payment.** It asks who you paid and from where: a bank account or Cash.
  It saves the Zakat payment and its expense together.
- It works the same for your own Zakat, crops, family members, Fitr and planned instalments.
  Crops, food and other goods only appear in your Zakat records.
- If your bank later sends that payment (same account, same amount, within 7 days), Sure joins
  it to your entry instead of adding a second one.
- Cash goes in a Cash account that Sure creates the first time. If it goes below zero, Zakat
  counts it as zero, so paying in cash doesn't lower next year's Zakat.
- The "I intend this" tick box is gone, and its database columns are removed (new migration,
  not run yet).

### Why this way

Paying and recording the money leaving your account are one event, so they're one action.
For duplicates I reused what Sure already does for bills you enter by hand. The cost: a small
change in Sure's own file `provider_import_adapter.rb`, which could conflict when merging a
future update from Sure.

The repo's rules document still says the intention is required. I didn't edit it, because it's
the source of the rules. I noted the difference in `docs/zakat.md`.

## 5. The payment button only shows when it makes sense

### The problem

The page could show "$0 due" next to a payment button, which made an optional early payment
look required.

### What I did

The button says **Record payment** when a finished year is unpaid and **Record early payment**
when nothing is due yet. If your school doesn't allow paying early yet, the page shows the first
date you can. If you've already paid enough, the button is hidden. The same rules apply to the
buttons for crops, family, Fitr and instalments.

## 6. The dashboard shows the same amount as the Zakat page

### The problem

With $250 of Zakat and $100 already paid, the dashboard said $250 while the Zakat page said
$150. It also rounded to whole dollars.

### What I did

The dashboard now shows what's still left to pay ($150.00), with cents, and takes advance
payments off the estimate for a year that isn't finished.

## 7. The amount you review is the amount you record

### The problem

Someone could open the payment window showing $250, record a $100 instalment in another tab,
and then confirm the first window. Sure worked the amount out again at that moment and recorded
$150, an amount the person never looked at.

### What I did

The payment window now remembers what you reviewed. It carries a signed token that stands for
the payment on screen: the currency, the years being paid (finished or early), their amounts and
the credit already recorded. When you press **Record payment**, Sure works the payment out again
and compares it with that review. If it matches, it is recorded exactly as before. If anything
that matters changed, nothing is recorded: the window reopens with a clear warning, the old and
new amounts, and what you had typed, and you confirm the new figures. If the Zakat has meanwhile
been covered, you are told nothing is left to pay. Changes that don't touch the payment, such as
a new profile picture, don't get in the way.

### Why this way

The amount never comes from the browser. Sure's tracker still does all the Zakat maths, and the
check just makes sure the expense matches what you agreed to. The comparison and the writes happen
under the same lock Sure already takes for Zakat payments, so a double click records one expense,
and no record is held locked while you fill in the form.

## 8. How the payment adds up

I added a breakdown so you can check the total before recording a payment. If you owe $250
for completed years, pay $50 early and have already given $100, Sure shows each amount
and the $200 expense it will record. The breakdown uses the same figures Sure checks
when you confirm.

## 9. Recording and undoing payments

I found that adding an instalment as already paid reduced your Zakat but left the expense
out of Sure. Now, if you split $300 into three payments and give the first one today, Sure
records $100 and leaves the other two planned. If your bank already imported a possible
match, you can choose it instead of adding a second expense. Goods don't create an expense.

I linked instalments and Fitr payments to their expenses. If you made a mistake, you can
correct the expense too. If the money really left your account, you can keep the expense.
For example, if you recorded $50 for five people but only paid for four, undoing one
person can bring the expense down to $40. Sure leaves bank imports and edited expenses
untouched. It never guesses which transaction belongs to an older payment.

Family payments now get the same review check as your own. For Fitr, Sure checks who
you're paying for as well as the amount. If someone pays for one person in another tab,
Sure asks you to review the group again before saving anything.

## 10. Zakat settings have their own table

### The problem

All the Zakat settings lived on the `User` model: about 25 `zakat_*` methods reading and
writing a JSON `preferences` field. The database had no columns, types or defaults for
them, and `User` kept growing with code that had nothing to do with users.

### What I did

I moved the settings into a new `zakat_profiles` table with one `ZakatProfile` row per
user. Each setting now has its own column, type and default, and the model checks the
values. `User` keeps three short methods: `zakat_settings`, `zakat_tracking` and
`zakat_accounts`. The scholar questions moved into the profile too, so nothing calls
`User`'s private preference-locking method anymore.

A user without a row reads the defaults, and the row is created the first time a setting
is saved. Saves lock the row, so two tabs changing different settings don't overwrite each
other. If two requests create the row at the same moment, the second one updates the row
the first one created.

The migration copies every user's existing values into the new table, removes them from
`preferences`, and can be rolled back. I tested it on a copy of the old schema: up, then down.

### Why this way

A family member's Zakat follows the user's settings but has its own tracking.
`ZakatDependant` answers the same two questions: `zakat_settings` returns the user's
profile, and `zakat_tracking` returns the dependant itself. The calculator and tracker work
the same way for both.

## 11. The calculator is split into parts

### The problem

`Zakat::Calculator` was 791 lines. It handled cash, interest, debts, stocks, metals,
crypto, livestock and crops, and its `pay_crop!` method also wrote to the database.

### What I did

Cash (with interest), debts, livestock and crops each got their own class (now under
`Zakat::Valuation::`, see section 15). `Calculator` still adds
everything up, and its public methods are unchanged, so nothing that uses it had to
change. It is now about 600 lines. `line_items` was the most complex method in the code;
it now looks up one small method per line.

Recording a crop as paid is now a command of its own, `Zakat::Payments::Crop`, so working out
the figures and saving a payment are separate.

## 12. The page reads the figures, and a sync works them out

### The problem

Every visit to the Zakat page worked all the years out again and saved them. The page
also reloads itself every 60 seconds, so it was writing to the database every minute
while it was open. The controller's `show` action set more than 20 variables.

### What I did

- `Zakat::Refresh` works out the user's years, their herds' years and the years of the
  people they look after.
- `Zakat::RefreshJob` runs it after any account in the family syncs (a hook in
  `Account::Syncer`), and once a day for everyone with Zakat on, so a year that ends
  overnight shows as due.
- Changing a Zakat setting, or which accounts belong to a family member, works the years
  out again straight away. Saving what a stock is held for queues the job, because no
  sync follows that change.
- The page now only reads. It works the years out itself just once a day, on the first
  visit, in case the daily job hasn't run yet. The 60-second refresh never writes.
- Everything the page shows is built by a new `Zakat::Overview` class, so `show` is now
  four lines.

### Why this way

Payment dialogs still worked the years out before showing an amount; section 17 moved
that into the background job too. Sure already syncs an account after you add or edit a
transaction, so the hook catches manual changes as well as bank imports.

## 13. Smaller fixes

- The holdings page no longer queries the database from the template. The controller
  loads the Zakat purpose of the holding.
- The Zakat expense category takes its colour from Sure's category palette instead of a
  hard-coded hex value.
- The expense name and note ("Zakat: Local committee", "Zakat paid to Local committee")
  are now translatable.
- Failures that Zakat works around now go to Sure's debug log (`DebugLogEntry`) instead
  of disappearing: a gold or silver price that can't be fetched or stored, a loan whose
  instalment can't be read, a failed background refresh, and a failed scholar question
  draft. A price failure that keeps happening is logged at most once every 10 minutes.

Some inline `style` attributes are still in the Zakat views. They set a bar's width or a
chart colour from the data, which a fixed class can't do. Sure's own layout does the same.

## 14. Rebuilding the past is more exact

A code review found three ways the rebuilt history could be wrong. Each has a test that
fails without the fix.

- **A change to past balances could go unnoticed.** Sure decides whether to work the
  past out again by comparing a fingerprint of the daily balances. It used totals, so a
  correction of +$100, −$200, +$100 on three days in a row kept the same fingerprint,
  even though the middle day might fall below the nisab. The fingerprint is now a hash
  of every balance in order, plus the exchange rates used, so any edit is noticed.
- **Past balances in another currency used today's rate.** A euro account was converted
  at today's rate for every past day, which can change the day the nisab was reached.
  Each past day now uses the stored rate of that day, or the last one before it.
  Rebuilding the past never calls the rate provider.
- **A payment could close the wrong year.** When the history moved the start of a paid
  year, the payment closed whichever due year came first. It now closes the year of the
  same kind (due, or running for an early payment) that started nearest, and Sure writes
  that to the debug log so support can check it.

The first time this version works your Zakat out, the new fingerprint won't match the old
one, so your unpaid years are worked out once more. Recorded payments aren't changed.

## 15. Smaller classes, one job each

### The problem

A review measured `Zakat::Calculator` at 791 lines and `Zakat::Tracker` at 513, each with
many reasons to change. The calculator handled prices, currency, the nisab, every kind of
wealth, exemptions and warnings. The tracker held both ways of keeping a year (one year for
all the wealth, or one per receipt) plus the replay of past days. Any status change on a
year was allowed, so a paid year could be set back to running by mistake. And the expected
amount on the dashboard could differ from the payment: after switching from the Hijri to the
Gregorian calendar, a year that began on the Hijri calendar showed $257.70 expected but
$250.00 to pay.

### What I did

I split the code into four folders, keeping `Calculator` and `Tracker` as the entry points
so nothing that calls them changed:

| Folder | Classes | Job |
|---|---|---|
| `valuation/` | `Cash`, `Investments`, `Property`, `PreciousMetals`, `Crypto`, `Receivables`, `Debts`, `Livestock`, `Crops`, `ExchangeRates` | What each kind of wealth is worth |
| `assessment/` | `Wealth`, `Nisab` | Add the wealth up, and set the threshold |
| `hawl/` | `Strategy`, `SingleCycle`, `SeparateReceipts`, `Replay`, `Transitions` | Keep the years |
| `payments/` | `Review`, `Donation`, `Expense`, `Form`, `Reversal`, `Crop` | Record and undo payments |

- The calculator is 218 lines (from 791) and the tracker 328 (from 513). No new class is
  over 125 lines.
- How a school keeps its years is a strategy: `SingleCycle` (Hanafi) or `SeparateReceipts`
  (Maliki, Shafi'i, Hanbali). The tracker asks it what a year is paid on and what it is
  expected to come to, instead of checking the school in several places.
- A year changes status only through `mature!`, `break!`, `lapse!` and `settle!`. A running
  year can fall due, break, lapse or be paid; a due year can be paid; a paid year never
  changes. Rebuilding the past may restart an unpaid year, and nothing else may.
- The expected amount now uses the rate of the calendar the year began on, the same as the
  payment, so the two agree.

### Why this way

Each step moved code without changing what it does, and the 648 Zakat tests checked every
step. The new tests cover the status rules and the calendar fix. A table recording which
payment settled which year was also suggested; it changes how payments are stored, so I
left it for later.

## 16. One rate for a year, everywhere

### The problem

A year keeps the calendar it began on, and the Hijri and Gregorian years have different
rates (2.5% and 2.577%). A review found that after switching from Hijri to Gregorian, a
user with $10,000 saw $257.70 expected but $250.00 to pay. Different screens picked the
rate in different ways: some from the year, some from the current setting.

### What I did

- The tracker now has one rule for the rate: the rate of the open year, which keeps its
  calendar, or the chosen calendar's when no year is open (`Tracker#money_rate`).
- A year's Zakat is always worked out through `Tracker#amount_on`, which uses that year's
  rate. The forecast, the payment and the what-if all go through it.
- The rate shown next to "Zakat on money" on the Zakat page, the share on the "Why" page,
  and the rate the assistant reports now use the same rule.

A test repeats the review's scenario: $10,000, Hanafi, a Hijri year running, then the
calendar changed to Gregorian. The forecast, the payment and the what-if all show $250.

## 17. Opening a page never writes

### The problem

A review pointed out that opening the Zakat page could still work all the years out and
save them. It did so on the first visit of each day, and every payment dialog did it each
time it opened. With many accounts, family members and years of history, that is slow,
and a plain page view should not change financial records.

### What I did

- The Zakat page, the "Why" pages and the calendar download now only read. When the
  stored figures are from before today, they queue `Zakat::RefreshJob` instead of working
  the years out during the request. The figures already reload every minute, so they pick
  up the job's result.
- The payment dialogs (your Zakat, a family member, an instalment, animals) read the
  stored years too. Recording a payment still works the years out again under a lock and
  checks they match what you reviewed, exactly as before.
- When that check finds the figures changed, nothing is recorded and the stored years are
  brought up to date (in that POST request), so the dialog opened again shows the new
  figures and the next check matches.
- The summary card says when the figures were worked out ("Worked out 5 minutes ago"),
  or "Bringing the figures up to date…" while the job is queued. This needs a new
  `evaluated_at` column on `zakat_profiles`.

### Why this way

All the work now happens in one place, the background job, which runs after every account
sync, after a Zakat setting changes, and once a day. Reads stay fast and never take a
lock. Money is still safe because the only writes that matter, recording a payment, keep
their locked recheck.

### Tests

- A page from before today queues the job, writes nothing, and the job then brings the
  years up to date.
- Opening the payment dialog never works the years out.
- The card shows "Worked out about 1 hour ago." after a refresh an hour earlier.

## 18. Inputs passed in, rules tested as invariants, decisions written down

### The problem

The same review rated Dependency Inversion 6/10: the calculator read today's date, live
metal prices and live exchange rates directly, so an edge case on a given day or price was
hard to reproduce. It also showed that passing tests is not proof: the calendar bug
passed every example test, because each one checked a single path. And the reasons behind
the design were spread across commits.

### What I did

- **Inputs passed in.** `Zakat::Calculator.new(user, today:, prices:, exchange_rates:)`.
  Each one defaults to the live source, so nothing that calls it changed. The valuation
  parts, the assessment, the tracker and the wealth history all use `calculator.today`
  instead of reading the clock themselves.
- **Invariant tests.** `test/models/zakat/invariants_test.rb` checks properties across all
  four schools and both calendars, over 400 days of history that start, break, complete
  and restart years:

  | Invariant | What must hold |
  |---|---|
  | Payment conservation | Credit used never exceeds what was paid; paid = settled + unused |
  | Assessment consistency | The forecast, the payment and the what-if agree, at the year's own calendar rate |
  | Simulation consistency | A what-if with no change reproduces the real figures |
  | Replay idempotency | Refreshing again changes nothing |
  | Payment immutability | A recalculation, even after the history and school change, never alters a paid year |
  | Currency consistency | Amounts are added only after conversion; an unpriced currency is left out and reported |
  | Family isolation | One person's wealth never moves another's figures |
  | Historical consistency | Working the years out step by step agrees with one full rebuild |

  A ninth test checks that the given day, prices and rates are the ones used.
- **The invariants can catch real bugs.** I put the calendar bug back on purpose. The
  assessment-consistency test failed ($257.70 against $250), and it passes with the bug
  removed.
- **Decisions written down.** [`docs/zakat/DECISIONS.md`](docs/zakat/DECISIONS.md) records
  nine decisions: what was chosen, what else was considered and what it costs. It covers
  the module inside Sure, the settings table, the calculator parts, the Hawl strategies,
  the status rules, rebuilding the past, the background job, payment matching (and why
  payment allocations are deferred), and this change.

### Why this way

Passing the inputs in, with the live ones as defaults, improves Dependency Inversion without
touching any caller. The invariants test what the money must always do, not one worked
example, so a new path that disagrees with the others fails even if nobody thought of it.

## 19. Closing the gaps a second review found

### The problem

A second review (from ChatGPT's Codex) listed gaps in the code. Most were already fixed by
sections 6 to 18. Four were still open:

| Gap | What could go wrong |
|---|---|
| A missing exchange rate counted as zero | A €50,000 account with no rate counted as nothing, which could break or lapse a year that was really running |
| Rulebook search and "No AI" | Searching the rulebook by meaning would send the question to an embedding model without checking the user's AI switch. That code also called methods Sure had since removed, so it would have crashed if anyone indexed the rulebook |
| Bank imports linking the wrong transaction | A $100 grocery bought two days after a $100 Zakat payment matched it on amount and dates alone. The real bank booking then arrived as a second expense |
| The docs contradicted themselves | `docs/zakat.md` listed Zakat al-Fitr and a minor's money as out of scope, though both are built |

### What I did

- **Missing rate holds the years.** While any account's currency has no exchange rate,
  `Zakat::Tracker#refresh!` leaves the years as they are, and recording a payment is refused
  with "Some balances have no exchange rate yet". The page already warned about the missing
  currency; it now also says the years are on hold until the rate arrives. An empty account
  needs no rate, so it never holds anything.
- **Rulebook search goes through Sure's AI system.** Searching by meaning now embeds the
  question with `Ai::Embeddings`, which applies the user's AI switch and the family's
  embedding route. With AI off, no route, or an error, it searches by keywords, which never
  leave Sure. Building the index (`bin/rails zakat:index_kb FAMILY_ID=...`) uses the same
  route, so both sides use the same model.
- **Bank imports need evidence.** A bank booking claims a recorded Zakat payment only on
  the same day, or when its description says "Zakat" or names the recipient, and only when
  exactly one payment fits. Otherwise it is imported as its own transaction, which the user
  can see and remove. That is safer than silently linking the wrong one.
- **Docs fixed.** The out-of-scope list no longer names Zakat al-Fitr or a minor's money,
  and the known-limitations table has a row for each of the three changes above.

### Tests

- Money in a currency with no rate: the payment is refused, nothing is recorded, and the
  years stay as they were.
- A user with AI off: the rulebook is searched by keywords and no embedding call is made.
  Without a user it also uses keywords.
- A $250 grocery two days after a $250 Zakat payment stays separate, and the real
  "ZAKAT TRANSFER" booking still finds the payment. Two payments that both fit are left
  for the user.

### Why this way

Each fix chooses the visible failure over the silent one. Held years with a warning are
better than years worked out on half the money. A duplicate expense the user can delete is
better than a grocery hidden inside a Zakat payment. Using Sure's own AI routing means one
consent check for every AI call, instead of a separate one for Zakat.

## 20. The background refresh, one family at a time

### The problem

Two weaknesses in `Zakat::RefreshJob`, the job that works out everyone's Zakat years when
nobody has the app open:

- **The daily run was one long loop over every user.** It got slower with every new user,
  and if it crashed halfway, Sidekiq retried the whole loop, everyone again.
- **A refresh could be dropped.** It was set to `lock: :until_executed`, which turns away a
  second copy of the job until the first finishes. A bank sync finishing during a refresh
  would have had its refresh turned away, leaving the figures one sync behind until the
  next day.

### What I found while fixing it

Sure never installs the sidekiq-unique-jobs middleware, not even upstream, so the `lock:`
option on all 16 of its jobs (this one included) currently does nothing. In practice no
refresh was ever dropped. Instead every copy runs, one after another, because each takes
the user's database lock. That is wasted work, not wrong figures.

### What I did

- **One job per family.** The 06:05 daily run now only queues a `Zakat::RefreshJob` for each
  family with Zakat on. Each family runs, fails and retries on its own, and Sidekiq can run
  several at once.
- **A second refresh waits instead of being dropped.** The lock is now
  `:until_and_while_executing` with `server: :reschedule`. A copy still waiting in the queue
  is left out, but one that arrives while a refresh is running waits for it and then runs,
  so the figures always end on the latest sync. This takes effect if Sure ever installs the
  middleware; until then, nothing changes.

### Tests

- The daily run queues exactly one job per family with Zakat on, and running them works
  each family out.
- One family failing is logged and does not stop another family.
- The lock settings are the waiting kind.

### Why this way

Fanning out per family is the pattern `ZakatRemindersJob` already uses per user, so it
matches the codebase. Installing the middleware for all of Sure would change 15 jobs that
are not Zakat's, so I left that as a separate decision and wrote it down in
[`docs/zakat/DECISIONS.md`](docs/zakat/DECISIONS.md) (decision 7).

## 21. The animal payment dialog only reads

### The problem

GitHub's `zakat` check failed on its Brakeman step after section 17. The animal payment
controller skipped working the herd years out only when `request.get?` was true. Rails routes
a `HEAD` request like a `GET`, but `request.get?` is false for it, so a `HEAD` request to the
dialog still recalculated and wrote to the database. Brakeman flags this as HTTP verb
confusion. Locally I had run Brakeman with `-w2`, which hides low-confidence warnings, so it
looked clean while the check, which runs plain `bin/brakeman`, failed.

### What I did

- The controller now works the herd years out only when recording a payment
  (`action_name == "create"`), whatever the request method.
- Local checks now run Brakeman the same way the GitHub workflow does.

### Tests

- Opening the animal payment dialog, by `GET` or `HEAD`, never recalculates the herd years.

### Why this way

Checking the action says what is meant: only recording writes. Listing the read-only request
methods would break again the next time a method behaves like a `GET`.

## 22. Paying early, as the rules file says

### The problem

Paying Zakat early through "Record early payment" did not follow the rules file:

- **Hanafi:** paying early closed the year. Money received after the payment could not join
  it, so it waited for a year of its own and its Zakat came months late. The rules file says
  the opposite: money received during the year joins it, and paying early is paying in
  advance, so the year still ends on its date (sections 4 and 7). The same situation also gave
  two answers depending on the button: "Add payment" kept the year open, "Record early
  payment" closed it.
- **Maliki, Shafi'i, Hanbali:** money paid on early is left out until its year ends. On that
  day it came back as if it had grown, and was added to the newest year, received later. Its
  Zakat then fell due on that year's date, months before its own.

Example: $10,000 from Jan 1 (year ends Dec 31), its $250 paid early, then $20,000 received
later in the year.

| | Before | Now |
|---|---|---|
| Hanafi, due on Dec 31 | $0 (year closed in July) | **$500** ($750 on $30,000, less $250) |
| Other schools, the $10,000's next year | Added to the $20,000's year | **Its own year, from Dec 31** |

### What I did

- **Hanafi** (and no school chosen): "Record early payment" now records the payment as credit
  towards the running year, tied to its expense so undo works as for instalments. The year
  stays open; at its end the Zakat on everything held is worked out and the credit taken off.
  Paying more than the year comes to leaves the rest as credit for the next year: the rules
  file lets the Hanafi school pay ahead for years (section 7), so it is not lost.
- **Maliki, Shafi'i, Hanbali:** when the year of money paid on early ends, that money starts
  its own next year on that day instead of joining a later receipt.
- The payment dialog and the rule shown on the "Why" page now say this for each school.

### Tests

- The three cases in every school: the whole year paid early with no money after it, part
  paid then money received, and the whole year paid then money received. Hanafi owes $550
  and $500 at the year end; the other schools owe $50 and $0, and $500 on the date the new
  money's own year ends, while the money paid on keeps its own date.
- Paying more than the year comes to leaves the rest as credit.
- Through the payment dialog: a Hanafi early payment adds its expense, ties it to the
  payment and leaves the year open; a Shafi'i one still closes the year. The same for a
  family member.
- The invariant that a recalculation never changes what was paid now also covers payment
  records.

### Why this way

The rules file is the reference for every ruling, and it states both rules with its sources
(line 122 for money received, section 7 for paying early). Payments as credit already existed
for instalments, so the Hanafi case reuses that path instead of adding a new one.

## 23. Pause unreliable totals

### The problem

When an account's currency had no exchange rate, the years were already held (section 19),
but the overview and the dashboard still showed the last stored amount and a "Record payment"
button. Following it led to a form the server then refused.

### What I did

While a rate is missing, the overview, the dashboard, the "Why" page and the payment dialog
show "Zakat calculation paused" and name the missing currency. No amount and no payment button
is shown, and an instalment cannot be recorded.

### Tests

- A year that was payable before the rate went missing: the overview, dashboard, "Why" page
  and payment dialog all show the pause, and there is no payment form.

### Why this way

Showing a figure that the server will refuse is worse than showing none. The pause explains
what is missing, so the user knows the fix (wait for the rate) instead of seeing a wrong total.

## 24. Make early payment a choice

### The problem

"Record payment" recorded what was due and, silently, any amount that could also be paid early.
Someone with $150 due could record $200 without choosing to pay $50 early.

### What I did

"Record payment" now records only what is due. When an early amount is also possible, a separate
link says so: "Record $200.00 including $50.00 early". The signed review decides which years
are paid, so adding `include_early` to the submitted form cannot add an early payment.

### Tests

- Recording settles only what is due, even if the submitted form asks for the early part.
- Choosing the early part shows both amounts in the dialog and records the combined expense.

### Why this way

Paying early is a choice the user should make knowingly. Tying the choice to the signed review,
not to a form field, keeps the amount recorded the same as the amount reviewed (section 7).

## 25. Give the dashboard and overview one forecast

### The problem

The dashboard worked out its forecast from the first running year only, while the overview used
all running years, so the two could show different amounts. The overview also showed a large
$0.00 when nothing was due, which said little.

### What I did

- Both screens use one forecast: all running years, less credit not yet used.
- The overview names its state: due, running, covered by credit, below the nisab, or no accounts.
- Early payment is a quieter button when nothing is due, and the two progress rings became the
  year's dates and a thin bar.

### Tests

- The dashboard and the overview show the same forecast for two running years after credit.
- An empty account list explains how to start and offers no payment.

### Why this way

One figure computed in one place cannot drift between screens. Naming the state answers the
question users have ("do I owe anything today?") before showing estimates.

## 26. Explain the remaining balance first

### The problem

"How was this calculated?" subtracted all credit from the completed years. When part of that
credit was for a running year, the arithmetic on screen did not add up.

### What I did

The explanation starts with the completed years, subtracts only the credit used on them, and
shows the amount due. Unused credit, the forecast and today's accounts follow separately.

### Tests

- With $300 of credit against $250 due, the explanation shows $250 applied and $50 unused.

### Why this way

Every line on that page should be checkable with a calculator. Splitting applied and unused
credit makes the sums visible instead of asking the user to trust them.

## 27. Refresh only the section that changed

### The problem

The overview refreshes its figures every minute. Each refresh built the whole page, every
enabled tab included, and the browser threw most of it away.

### What I did

A refresh now returns only the section it asked for. The full page and the refresh share the
same templates, and `show.html.erb` was split from 335 lines into smaller partials. The settings
forms stay outside the refreshed areas so typing is never replaced.

### Tests

- Each refresh returns only its section and never builds the what-if, family or payments tabs.

With all tabs enabled, the two refresh responses fell from 161,236 to 20,556 bytes of
uncompressed HTML in a local test, about 87% less.

### Why this way

Turbo already sends which frame it wants, so answering with that frame alone needs no new
JavaScript and no second set of templates.

## 28. Let people start the tour when ready

### The problem

The tour opened by itself on the first visit (section 3). On small screens its panel covered the
amount, and it could switch a direct link to another tab back to the overview.

### What I did

The tour starts only from a visible "Show me around" button. Help sits below the summary, the
panel fits narrow phones, Escape closes it and focus returns to the button.

### Tests

- The page offers the tour on demand and remembers when it was used.
- Help below the summary follows both assistant switches.

### Why this way

New users still see the button straight away, but nothing hides the figures they came to read.

## 29. Make the review easy to follow

### What I did

`README.md` now opens with a short section on what changed after the hackathon, with a payment
example, a desktop and a mobile preview (test accounts only), and links to the architecture
notes, the tests and this file.

### Why this way

The resubmission asked for a short README section explaining what changed and why. The details
stay here so the main README stays short.

## 30. Fix the instalment display check

### The problem

Sure's JavaScript lint check failed on the instalment preview's formatting.

### What I did

The code was reformatted to Biome's style. The division and rounding are unchanged.

### Tests

- Sure's `lint_js` check passes.

## 31. Family payments pause too

### The problem

Section 23 paused only the user's own Zakat. Recording a family member's Zakat never checked for
a missing exchange rate, so it could be recorded from years that could not be brought up to date.

### What I did

The payment review now knows when the years are held, and refuses to be paid while they are. A
family member's payment dialog shows the pause instead of the form, and submitting an older
dialog is refused with "Nothing was recorded".

### Tests

- A family member is given an account in a currency with no rate: the dialog shows the pause
  and no form, and posting the earlier review records no expense and no payment.

### Why this way

The check lives in the shared review (section 32), so every payment flow gets it rather than each
controller remembering to check.

## 32. One review for every payment

### The problem

Section 24 made the early part a choice for the user's own Zakat only. A family member's
"Record payment" still added the early part without asking, so the two flows behaved
differently.

### What I did

`Zakat::Payments::Review.for_payment` now builds the review for the user's own payments and for
family members' alike: what is due by default, the early part only when chosen, and the pause
from section 31. The family tab offers the same "Record $X including $Y early" link.

### Tests

- A Shafi'i family member with a completed year and a new receipt: "Record payment" records only
  what is due and leaves the new year open; choosing the early part records both.

### Why this way

When two flows decide the same thing in two places, they drift apart, as they had here. One
constructor keeps the rules in one place.

## 33. The dashboard shows the year end again

### The problem

Section 25 replaced the dashboard's "due on" date with a general hint, so it no longer said when
Zakat would next fall due.

### What I did

For a running year, the dashboard says "All running years, after credit · first ends" with the
date the first running year ends.

### Tests

- The dashboard forecast test also checks the first year's end date.

## 34. Sections 23–33 written like the rest

Sections 23–30 were one paragraph each. They now follow the same structure as sections 1–22:
the problem, what I did, the tests and why, so each change can be checked against its tests.

## 35. Pause incomplete family totals

### The problem

The Family tab still showed a total and offered payment for someone whose calculation had paused. Opening the dialog was the first sign that the amount was unreliable.

### What changed and why

The affected row now explains the pause, and an alert replaces the family totals until the rate is available. Treating missing amounts as zero would understate the total. Other people can still record payments, and the warning keeps shared account details private.

### Tests

A two-person regression test checks that both payment choices disappear only for the affected person and that the totals and payment action return when the rate becomes available.

## 36. Use lowercase Docker image names

### The problem

Both Docker builds stopped before compiling the app because the registry rejected the capital letters in Sure-ZAKAT's cache path.

### What changed and why

The workflow converts the owner and repository name to lowercase once. The build, cache, manifest and deployment steps all use that same image name. The GitHub repository name and release tags stay unchanged.

### Tests

A workflow test runs the actual Bash step with a mixed-case owner and repository, then checks that both cache paths and the published image use its output.

## Before running this version

Run the new migrations once. They move your settings into the new table (section 10) and
add the time the figures were last worked out (section 17):

```
bin/rails db:migrate
```
