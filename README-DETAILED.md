# What I changed after the hackathon

My team built Zakat inside Sure during the hackathon. For the individual round, I focused on two risks in the payment flow. The amount could be wrong when the user opened the page, or it could change after they reviewed it.

[Project summary](README.md#zakat-in-sure) · [Payment example](#what-you-confirm-is-what-gets-recorded) · [Tests](#6-tests) · [Remaining work](#what-id-still-improve)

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

## How I prioritized the work

I ranked problems by what would happen if a user acted on the information Sure showed them.

| Priority | Risk | Decision |
|---|---|---|
| First | A missing rate could hide an entire account. A second tab could change the amount being recorded. | Pause incomplete calculations and check the reviewed amount again before saving. |
| Next | Users could mistake a future estimate for an amount due today. | Show the balance after credit first and make early payment a separate choice. |
| Then | Opening a page repeatedly rebuilt financial history. Changing one calculation meant working across several screens. | Move refreshes into background jobs and share calculation logic across views. |

## Product and user experience

A useful test case was a person who owed $250, had already paid $100 and could pay another $50 early. Could they tell what to record today without doing the arithmetic themselves?

| User question | What changed |
|---|---|
| How much is due today? | The dashboard and overview show **$150** remaining. The overview also shows the $100 already paid. |
| Where did that number come from? | **How was this calculated?** shows completed years and the credit applied to them. Unused credit appears separately. |
| Will this include the future estimate? | **Record payment** covers $150. A separate link explicitly offers $200 including $50 early. Sure records an expense without transferring money. |
| What if a rate is missing? | The Family tab hides incomplete totals, identifies the affected person and keeps other people's payment actions available. |
| How recent are these figures? | The page shows when the calculation ran or tells the user a refresh is underway. |
| Can I check the amount quickly on my phone? | The tour opens on request so it no longer covers the amount on first visit. |


### Clear Zakat fields on asset forms

When you add gold, animals, crops, money owed to you, a property, a vehicle or stocks, Sure asks a
few extra questions for Zakat. These were hard to spot and hard to read. On a property, the Zakat
question sat among the normal fields as "Purpose - Zakat", and "Rental income" looked like an
ordinary property field, so someone could enter their yearly rent there and count it twice.

Now every one of these forms has one group headed **Zakat**, with one line explaining it: "Only
used to work out your Zakat. Leave it as it is if it does not apply to you." It is one shared
partial, so the forms all look the same. I also rewrote the labels and hints as plain questions:

- "Purpose - Zakat" is now **What is it used for?**, and each choice says what it means:
  *Personal use (no Zakat)*, *Rented out (Zakat on the rent you have kept)*,
  *For sale (Zakat on its value)*.
- "The debtor" is now **Can they pay you back?**, and "Zakat type" is now
  **What kind of asset is it?**
- Long hints, such as three sentences on gold prices, are now one or two short ones.

A new test opens each form and checks the Zakat group and its heading, and that it is hidden
while Zakat is off.

---

## 1. Paying Zakat

### One button, and it shows up in your transactions

There used to be two buttons. **Mark as paid** ticked the year off, but the money never
appeared in your transactions. **Pay Zakat** added the expense, but if your bank later
imported the same payment, you saw it twice.

Now there's one **Record payment** button. You choose who you paid and where the money came
from: a bank account or cash. Sure saves the Zakat payment and the expense together.

- The [bank import matcher](app/models/account/provider_import_adapter.rb) looks for a single eligible Zakat entry in the same account with the same amount and currency within a date window. It checks for a matching day or relevant words in the description. This reduces duplicates, but an unrelated purchase for the same amount on the same day can still match.
- Cash payments go into a Cash account that Sure creates the first time.
- The "I intend this as Zakat" tick box is gone.
- This works the same for your own Zakat, crops, family members, Zakat al-Fitr and
  instalments.

### What you confirm is what gets recorded

Say the payment window shows $250. In another tab you record a $100 instalment, then come
back and confirm the first window. Before, Sure quietly recorded $150, an amount you never
saw.

The server signs the reviewed figures. At confirmation it recalculates under a database lock and compares the result with the signed review. In this example, Sure shows the change from $250 to $150 and asks for confirmation again before recording anything. The [payment review tests](test/controllers/zakat_payment_review_test.rb) cover both increases and decreases.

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
Gregorian one. I found that after switching from Hijri to Gregorian, someone with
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

### When an exchange rate is missing

If an account's currency had no exchange rate, its money counted as **zero**. A €50,000
account with no rate could make it look as if you were below the nisab.

Now, while a rate is missing, Sure keeps your years as they are and shows
**"Zakat calculation paused"**, naming the currency, on the Zakat page, the dashboard and
the payment window. No amount and no payment button is shown until the rate arrives. On the
Family tab, only the affected person is paused, and other people can still pay.

---

## 3. Speed and background work

### How Zakat stays current when nobody opens Sure

A Zakat year can end while someone is away. Previously, opening the page rebuilt and saved
the user's Zakat history, repeating that work every minute while the page stayed open.
I moved that work into Sure's existing background processing system. Redis holds the queue,
and Sidekiq workers run [Zakat::RefreshJob](app/jobs/zakat/refresh_job.rb) on the server.
The user can close the browser and the workers can still update the stored figures.

- **Every day at 06:05 UTC**, [Sidekiq Cron](config/schedule.yml) schedules a refresh before
  reminders run. The job queues one task per family with active users who have Zakat enabled.
  Each task uses the family's time zone to check which years have become due.
- **After an account sync**, [Sure's syncer](app/models/account/syncer.rb) queues a refresh
  for that family so new balances can be reflected before the next daily run.
- **When a user changes Zakat settings**, Sure [recalculates immediately](app/controllers/settings/preferences_controller.rb)
  so the user can see the effect of the change.

### What happens if a refresh falls behind?

Background work depends on Redis and the Sidekiq workers being available. If the last
calculation predates today or has never run, opening the page [requests a refresh](app/models/zakat/refresh.rb)
and shows “Bringing the figures up to date…”. Otherwise, the page shows when the figures
were calculated. At payment confirmation, Sure recalculates under a database lock and
checks the result against what the user reviewed.

### One job per family

The daily refresh used to process everyone in a single loop. Separate family jobs let
workers process families independently. If one user's calculation fails, the job logs
the error and continues with the other users.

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
  keyword locally without sending the question to an AI provider.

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

For example, a change to how cash is valued belongs in `valuation/`. A change to how a payment is reviewed belongs in `payments/`.

### Clear rules for a year's status

A Zakat year can be running, due, paid, broken or lapsed. Before, any status could change
to any other, so a paid year could be set back to running by mistake. Now each change has
its own method (`mature!`, `break!`, `lapse!`, `settle!`), and recalculation preserves paid years.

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

The [payment review tests](test/controllers/zakat_payment_review_test.rb) simulate an instalment recorded in another tab. The [concurrency tests](test/models/zakat/payments/donation_concurrency_test.rb) exercise simultaneous requests. These cover different risks even when the user sees the same payment form.

The [invariant tests](test/models/zakat/invariants_test.rb) check financial relationships across four schools, both calendars and 400 days of simulated history.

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

The [Zakat workflow](.github/workflows/zakat.yml) runs tests, RuboCop and Brakeman. [View the check results on GitHub](https://github.com/abdaljabarjawabreh/Sure-ZAKAT/actions/workflows/zakat.yml).

---

## 7. Fixes to make GitHub's checks pass

- Brakeman flagged that a `HEAD` request to the animal payment window could still write to
  the database. That window now only writes when you record a payment.
- The JavaScript for the instalment preview was reformatted to Sure's style.
- Docker builds failed because the fork's name has capital letters (`Sure-ZAKAT`). The
  build now uses a lowercase image name.

---

## What I'd still improve

- **Link payments to individual years.** Totals and saved snapshots make it hard to trace exactly which payment settled each year. A dedicated table would make that history easier to audit. I deferred this because migrating existing payments would require deciding how to handle ambiguous historical matches and checking that balances survive the migration.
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
