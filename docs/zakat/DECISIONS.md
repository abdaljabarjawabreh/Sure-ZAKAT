# Zakat: architecture decisions

Each entry gives the situation, what was chosen, what else was considered and what it
costs. Newest last. The code layout is in [zakat.md](../zakat.md#how-the-code-is-organised).

## 1. Zakat lives inside Sure, not beside it

**Situation.** Zakat depends on accounts, balances, transactions, currencies and family
members, all of which Sure already has.

**Decision.** A module inside the Rails app (`app/models/zakat/`), with its own tables
(`zakat_profiles`, `zakat_cycles`, `zakat_payments`, …) and as few hooks into Sure's core as
possible: one in `Account::Syncer`, and a payment recorded as an ordinary Sure expense.

**Considered.** A separate service: it would have to copy or call for every balance, so
it would be slower and could drift out of step.

**Cost.** Zakat code must follow Sure's conventions and runs in its test suite.

## 2. Settings in their own table

**Situation.** About 25 settings lived in the user's JSON preferences, with no types or
defaults, and `User` gained a `zakat_*` method for each.

**Decision.** `ZakatProfile`, one row per user, with a column, type and default for
each setting. `User` only has `zakat_settings`.

**Cost.** A migration that copies the old values over and can put them back.

## 3. The calculator is an entry point over small parts

**Situation.** `Zakat::Calculator` was 791 lines with about 18 jobs.

**Decision.** Each kind of wealth is a `Zakat::Valuation` class, and `Zakat::Assessment`
adds them up and sets the nisab. The calculator keeps its public methods as forwarders,
so no caller had to change.

**Considered.** Moving every caller to the parts at once. It is cleaner, but it touches
views and the assistant for no change in behaviour, so it is left for later.

**Cost.** The calculator's interface is still wide (about 70 methods).

## 4. One strategy per way of keeping the year

**Situation.** The Hanafi school keeps one year for all wealth; the others keep one year
per receipt. The tracker chose between them with `if` statements in several places.

**Decision.** `Zakat::Hawl::SingleCycle` and `Zakat::Hawl::SeparateReceipts`, picked once
by `Zakat::Hawl::Strategy.for`. Simple differences (debts, early-payment days) stay as
settings in `Zakat::Rules`.

**Considered.** One class per school. Three of the four would repeat the same algorithm.

## 5. A year's status changes only through named steps

**Situation.** Any code could `update!(status:)` a year, even a paid one.

**Decision.** `mature!`, `break!`, `lapse!` and `settle!` (`Zakat::Hawl::Transitions`), with
the allowed moves in one table. A paid year never changes. Only a rebuild of the past may
restart an unpaid year (`restart!`).

**Cost.** Tests that set a status directly must use `update_columns`, which makes such
shortcuts visible.

## 6. The past is rebuilt from Sure's daily balances

**Situation.** Whether a year started, broke or completed depends on every day's wealth,
not just today's.

**Decision.** `Zakat::WealthHistory` values each past day from the stored balances, at
that day's metal price and exchange rate. A hash of every balance row and rate, in order,
tells when the past changed. When it does, unpaid years are worked out again from the
start and paid years are kept.

**Considered.** Sums of the balances (cheaper, but different histories can give the same
sums) and event sourcing (Sure's balances are not an event log).

**Cost.** One full rebuild whenever any past balance changes.

## 7. The work happens in a background job; pages only read

**Situation.** Opening the page recalculated and saved the years.

**Decision.** `Zakat::RefreshJob` runs after every account sync, after a Zakat setting
changes, and daily. Pages and payment dialogs read what it stored and say when that was.
Recording a payment still recalculates under a lock and checks the figures match what the
user reviewed.

The daily run only queues one job per family, so a slow or failing family neither holds
up the others nor makes them run again on retry. A refresh that arrives while the
family's refresh is running waits for it (`lock: :until_and_while_executing`) instead of
being dropped, so the figures always end on the latest sync.

**Considered.** One daily job looping over every user: simpler, but one failure
retried everyone, and the run grew with the number of users.

**Cost.** For a short time after a change, the page can show figures that are a few
seconds old. Payments are never affected, because of the locked recheck. Sure does not
install the sidekiq-unique-jobs middleware, so today no job is de-duplicated: copies of
a refresh run one after another under the user's lock. That is extra work, not wrong
figures.

## 8. A payment that lost its year goes to the nearest one, for now

**Situation.** When a rebuild moves a year's start date, the payment recorded for it no
longer matches by date.

**Decision.** It settles the nearest year of the same kind (due, or running for an early
payment), and the move is logged for support.

**Considered.** A table recording which payment settled which year (payment allocations).
It is the correct fix, but it changes how payments are stored and needs a data migration,
so it is deferred.

## 9. Outside inputs can be passed in, and the rules are tested as invariants

**Situation.** The calculator read today's date, live metal prices and live exchange
rates directly, so edge cases were hard to reproduce. The calendar bug passed every
example test, because each example checked one path at a time.

**Decision.** `Zakat::Calculator.new(user, today:, prices:, exchange_rates:)` takes them,
defaulting to the live ones. `test/models/zakat/invariants_test.rb` checks properties
across all schools and calendars:

- payments are conserved;
- the forecast, the payment and the what-if agree;
- an unchanged what-if reproduces the real figures;
- refreshing again changes nothing;
- paid years never change;
- amounts are added only after conversion;
- one person's wealth never affects another's;
- working step by step agrees with one full rebuild.

**Cost.** The invariants run real refreshes over 400 days of history, so they take a few
seconds.
