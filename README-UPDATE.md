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
