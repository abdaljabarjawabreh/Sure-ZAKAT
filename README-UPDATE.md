# What I changed after the hackathon

At the hackathon we added Zakat to Sure, an open-source personal finance app. Sure works
out how much Zakat you owe from your real accounts and tracks each Zakat year (the hawl).
It also lets you record what you paid.

After the hackathon I went back over it on my own. I didn't add new features. I focused on
three things:

1. **The amount should be right**, and the same on every screen.
2. **Paying should be safe.** What you confirm is exactly what gets recorded, once.
3. **The code should be easy to work on.** Smaller classes, clear rules, and tests that
   prove the money adds up.

The main `README.md` is Sure's original. Everything I changed is in this file.

| | |
|---|---|
| How the feature works | [docs/zakat.md](docs/zakat.md) |
| Why the code is built this way | [docs/zakat/DECISIONS.md](docs/zakat/DECISIONS.md) |
| The rules it follows | [docs/zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md](docs/zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md) |
| Screenshots | [Desktop](docs/screenshots/zakat-overview.png) · [Mobile](docs/screenshots/zakat-mobile.png) |

**To try it:** run `bin/rails db:migrate` once, turn on **Zakat** in
**Settings → Preferences**, choose a school, then open **Zakat**. The Zakat rules have not
been checked by a scholar yet.

---

## At a glance

| Area | Before | Now |
|---|---|---|
| Paying | Two buttons; one didn't record the expense, the other could add it twice | One **Record payment** button that saves the payment and its expense together |
| Paying early | Added silently to a normal payment | Only when you choose it |
| The amount | The dashboard, the Zakat page and the payment could disagree | One calculation, used everywhere |
| Missing exchange rate | Counted as zero | Calculation paused, with a clear message |
| Opening the page | Recalculated and saved every time | Only reads; a background job does the work |
| Code | Calculator 791 lines, tracker 513 lines | Calculator 218, tracker 328, split into small classes |
| Tests | Example tests | Example tests plus invariant tests: rules the money must always follow |

---

## 1. Paying Zakat

### One button, and it shows up in your transactions

There used to be two buttons. **Mark as paid** ticked the year off, but the money never
appeared in your transactions. **Pay Zakat** added the expense, but if your bank later
imported the same payment, you saw it twice.

Now there's one **Record payment** button. You choose who you paid and where the money came
from: a bank account or cash. Sure saves the Zakat payment and the expense together.

- If your bank later imports that payment, Sure links it to your entry instead of adding a
  second one. It only does this when it's clearly the same payment: same day, or the
  description says "Zakat" or names who you paid, and only one payment fits. A $100 grocery
  two days later is not mistaken for a $100 Zakat payment.
- Cash payments go into a Cash account that Sure creates the first time.
- The "I intend this as Zakat" tick box is gone.
- This works the same for your own Zakat, crops, family members, Zakat al-Fitr and
  instalments.

### What you confirm is what gets recorded

Say the payment window shows $250. In another tab you record a $100 instalment, then come
back and confirm the first window. Before, Sure quietly recorded $150, an amount you never
saw.

Now the window carries a signed token of exactly what you reviewed. When you confirm, Sure
works the amount out again and compares the two. If anything changed, nothing is saved, and
you're shown the old and new amounts to confirm again. The amount never comes from the
browser, and a double click records only one payment.

Your own payments and family members' payments use the same review, so they follow the
same rules.

### Paying early is a choice

With $150 due and $50 more you could pay early, **Record payment** used to record $200
without asking. Now it records the $150, and a separate link says
"Record $200.00 including $50.00 early". The button also only shows when it makes sense:
"Record payment" when a year is due, "Record early payment" when nothing is due yet, and no
button at all if you've already paid enough.

### Paying early follows the rules file

Example: you have $10,000 from Jan 1, pay its $250 early, then receive $20,000 later in the
year.

- **Hanafi:** money received during the year joins it, and paying early is paying in
  advance. So the year stays open, and on Dec 31 you owe **$500** ($750 on $30,000, minus
  the $250). Before, paying early closed the year and the $20,000 waited months for a year
  of its own.
- **Maliki, Shafi'i, Hanbali:** each amount of money keeps its own year. The $10,000 starts
  its next year on Dec 31. Before, it was wrongly added to the $20,000's year.

### Seeing and undoing payments

Before you confirm, a breakdown shows how the total is made up: completed years, the early
part, and what you've already paid. Instalments and Fitr payments are linked to their
expenses, so if you made a mistake and undo a payment, the expense is corrected too. Sure
never touches bank imports or expenses you edited yourself.

---

## 2. The right amount, everywhere

### The same number on every screen

With $250 of Zakat and $100 already paid, the dashboard said $250 and the Zakat page said
$150. Different screens also worked out the year-end estimate in different ways.

Now the dashboard and the Zakat page use one calculation. The dashboard has its own Zakat
box, which you can move, hide or collapse like any other. It shows what's left to pay,
with cents, and when your first running year ends.

### One rate per year

A Zakat year keeps the calendar it started on: 2.5% for a Hijri year, 2.577% for a
Gregorian one. A reviewer found that after switching from Hijri to Gregorian, someone with
$10,000 saw **$257.70** expected but **$250.00** to pay. The forecast, the payment, the
"what if" tool and the assistant now all use the year's own rate, so they all say $250.

### Explaining the amount

"How was this calculated?" now starts with the completed years, takes off only the credit
actually used on them, and shows what's due. Unused credit is shown separately, so every
line can be checked with a calculator.

### Getting the past right

Sure rebuilds your Zakat history from your past balances. Three things could make it wrong:

- **An edit to past balances could go unnoticed.** Sure compared totals, so changing three
  days by +$100, −$200 and +$100 looked like no change, even if the middle day fell below
  the nisab. It now compares a fingerprint of every balance in order.
- **Old balances in another currency used today's exchange rate.** Each past day now uses
  that day's stored rate.
- **A payment could be attached to the wrong year** when the history moved. It now goes to
  the closest matching year, and the choice is logged.

### A missing exchange rate pauses everything

If an account's currency had no exchange rate, its money counted as **zero**. A €50,000
account with no rate could make it look as if you were below the nisab.

Now, while a rate is missing, Sure keeps your years as they are and shows
**"Zakat calculation paused"**, naming the currency, on the Zakat page, the dashboard and
the payment window. No amount and no payment button is shown until the rate arrives. On the
Family tab, only the affected person is paused, and other people can still pay.

---

## 3. Speed and background work

### Opening the page never changes anything

Opening the Zakat page used to recalculate all your years and save them. The page also
reloads itself every minute, so it was writing to the database every minute while it was
open.

Now the work happens in a background job, `Zakat::RefreshJob`. It runs:

- after any of your accounts syncs,
- after you change a Zakat setting,
- once a day for everyone, so a year that ends overnight shows as due in the morning.

The page and payment windows only read. If the figures are old, the page asks the job to
run and says "Bringing the figures up to date…". Otherwise it says when they were worked
out, for example "Worked out 5 minutes ago". Recording a payment still recalculates under a
lock, so the money is always checked.

### One job per family

The daily job used to loop over every user in one go. It got slower with every user, and if
it crashed halfway, it started again from the beginning. Now it starts one job per family,
so each runs and retries on its own.

### Smaller refreshes

The once-a-minute refresh used to rebuild the whole page and throw most of it away. Now it
only rebuilds the part that changed. In a local test, that sent about **87% less HTML** per
refresh. The page template went from 335 lines to about 60.

---

## 4. Privacy and "No AI"

When you sign up for Sure you can choose **No AI**. Two Zakat features ignored that:

- **Web search** sent Zakat questions to Google's Gemini even with AI off. It now only
  appears when AI is on.
- **Rulebook search** could send your question to an AI model to search by meaning. It now
  goes through Sure's own AI system, which checks your setting. With AI off, it searches by
  keyword, and nothing leaves Sure.

---

## 5. Cleaner code

### Small classes, one job each

`Zakat::Calculator` was 791 lines and handled everything: prices, currencies, every kind of
wealth, debts, crops, even saving payments. `Zakat::Tracker` was 513 lines. I split them
into four folders. The calculator and tracker stayed as the entry points, so nothing that
used them had to change.

| Folder | What it does | Examples |
|---|---|---|
| `valuation/` | What each kind of wealth is worth | `Cash`, `Investments`, `PreciousMetals`, `Debts`, `Livestock`, `Crops` |
| `assessment/` | Adds it up and sets the nisab | `Wealth`, `Nisab` |
| `hawl/` | Keeps the Zakat years | `SingleCycle` (Hanafi), `SeparateReceipts` (other schools) |
| `payments/` | Records and undoes payments | `Review`, `Donation`, `Expense`, `Reversal` |

The calculator is now 218 lines and the tracker 328. No new class is over 125 lines.

### Clear rules for a year's status

A Zakat year can be running, due, paid, broken or lapsed. Before, any status could change
to any other, so a paid year could be set back to running by mistake. Now each change has
its own method (`mature!`, `break!`, `lapse!`, `settle!`), and a paid year can never
change.

### Settings in their own table

All Zakat settings were stored in a JSON field on the `User` model, with about 25
`zakat_*` methods. They now have their own `zakat_profiles` table, with a real column,
type and default for each setting. The migration copies everyone's settings across and
can be rolled back.

### Inputs you can pass in

The calculator used to read today's date, live gold prices and live exchange rates by
itself, so a bug on a particular day or price was hard to reproduce. Now you can pass them
in:

```ruby
Zakat::Calculator.new(user, today:, prices:, exchange_rates:)
```

Each one defaults to the live source, so nothing that already uses it changed.

### Smaller fixes

- Errors Zakat works around, like a gold price that can't be fetched, are now logged
  instead of disappearing.
- Expense names are translatable, and the Zakat category uses Sure's colour palette.
- The holdings page no longer queries the database from the template.
- The tour now starts from a **Show me around** button instead of opening by itself and
  covering the amount on small screens.

---

## 6. Tests

Every fix above has a test. Most fail on the old code and pass with the fix.

I also added **invariant tests**: rules the money must always follow, checked across all
four schools, both calendars and 400 days of made-up history.

| Rule | What it means |
|---|---|
| Payments add up | You can never use more credit than you paid |
| Screens agree | The forecast, the payment and "what if" give the same amount |
| "What if" with no change | Gives the real figures |
| Refreshing twice | Changes nothing the second time |
| Paid years are final | Recalculating never changes a paid year |
| Currencies | Amounts are added only after converting them |
| Family | One person's money never changes another person's Zakat |
| History | Working it out step by step gives the same result as one full rebuild |

To check these tests really work, I put the calendar bug back on purpose. The "screens
agree" test failed ($257.70 against $250), and it passes again with the fix.

Before each push, I ran the Zakat tests, RuboCop, ERB lint and Brakeman, the same checks
GitHub runs.

---

## 7. Fixes to make GitHub's checks pass

- Brakeman flagged that a `HEAD` request to the animal payment window could still write to
  the database. That window now only writes when you record a payment.
- The JavaScript for the instalment preview was reformatted to Sure's style.
- Docker builds failed because the fork's name has capital letters (`Sure-ZAKAT`). The
  build now uses a lowercase image name.

---

## What I'd still improve

- **A table linking each payment to the years it paid.** Right now that link lives in
  totals and saved snapshots. A proper table would make it easy to see exactly which
  payment settled which year. It changes how payments are stored, so I left it for later.
- **Web search uses its own Google key** instead of the AI provider the admin chose.
- **Sure's job locks don't do anything yet.** The `lock:` option on Sure's background jobs
  needs a Sidekiq add-on that Sure doesn't install. Turning it on would affect 15 jobs that
  aren't Zakat's, so it needs its own decision.
- **A scholar should review the rules.**

## Before running this version

Run the new migrations once. They move your Zakat settings into their own table and record
when the figures were last worked out:

```
bin/rails db:migrate
```
