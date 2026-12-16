# Zakat for individuals

**This is not a fatwa. No scholar has reviewed these rules.** The figures are an aid for the user, who should confirm them with a scholar.

Rules source: the team's research file "Zakat rules for individuals, by the four madhhabs", v5 (2026-12-05), kept in [docs/zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md](zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md). v3 (2026-12-04) is its history: v4 and v5 only add rules (livestock, crops, honey, buried treasure, charity) and change no v3 figure. The file tags each rule by how well it is sourced and says itself that it was not reviewed by a scholar.

## Using it

Zakat is off by default. Turn it on in **Settings > Preferences** and choose a madhhab. One school's rules are applied as a whole. The Zakat page shows the nisab, the year (Hawl), what is due, what is expected, and past payments.

Only accounts the user **owns** are counted, not accounts shared with them. Amounts are converted to the family currency. If a required exchange rate is missing, the dashboard and personal summary pause and the Zakat page identifies the currency. The last calculated years stay in place until the rate becomes available. Amounts due round down to the currency unit.

## Feature switches

Each part below has its own switch in **Settings > Preferences > Zakat experimental features**. All are off by default.

| Switch | Turns on | While off |
| --- | --- | --- |
| Family | Dependants, family view, Zakat al-Fitr | Dependants' accounts stay out of the user's own figures |
| Livestock | Animals tab, herd years | Herd years are left as they were |
| Crops | Harvest dues and payments | Crops are not shown |
| Planning | Instalments, what-if, calendar | Money already paid still counts as credit |
| Assistant | The AI assistant's Zakat tools | The assistant gets no Zakat data |
| Reminders | Reminder emails | Nothing is sent |

## What is counted

| Account or asset | Treatment |
| --- | --- |
| Depository | Full balance, minus excluded interest |
| Investment | Cash part in full. Holdings marked short-term (trading) in full: 2.5% of their market value. Long-term holdings: the owner says whether the company pays Zakat for them; if it does they are left out, if not Zakat is owed on the **dividends paid to the owner** (amount entered), at 2.5%. A long-term holding with no dividends entered is listed under "Left out" and not counted. An account with no holdings is judged by its own purpose and answers |
| Vehicle, property: for sale | Full value |
| Vehicle, property: rental | The rental income entered: rent held outside the listed accounts (rent already paid into an account counts there). Counted from the day it was entered |
| Vehicle, property: personal | Not counted |
| Gold, silver | Weight × live price (gold × karat / 24) when a weight is given, otherwise the balance. Counted from the day it was entered |
| Worn jewellery | Counted at its balance in the Hanafi school only; otherwise listed as exempt |
| Money owed to you | By debtor status, origin and school (below) |
| Crypto | Listed but not counted, unless the user chooses to include it at market value |
| Interest earned in the last year | Left out unless the user includes it. Found by the whole words "interest", فائدة, فوائد or ربا (with or without ال) in a transaction name or category, or the "Interest" trade label. The page lists what was matched |
| Camels, sheep, cows | Counted by head, all accounts of one kind together, owed in animals. Each kind has its own year (see "Animals" below) |
| Crops | Owed in kind per harvest (account and harvest date, both required): 10% rain-fed, 7.5% mixed, 5% irrigated at a cost. Threshold 612 kg (the page warns below 744 kg, where the readings differ), except Hanafi, where Abu Hanifa set none. Marked as paid once per harvest date. When the user owes money, Hanafi, Hanbali and no school chosen show "needs a scholar" beside the amount with nothing taken off; Maliki and Shafi'i do not deduct the debt |
| Liabilities | Deducted by school and debt setting (below) |

## Madhhab rules

| | Hanafi | Maliki | Shafi'i | Hanbali | None chosen |
| --- | --- | --- | --- | --- | --- |
| Nisab, gold / silver (g) | 87.48 / 612.36 | 85 / 595 | 85 / 595 | 85 / 595 | 85 / 595 |
| A dip below the nisab | Ignored; only losing everything breaks the year | Breaks the year; trade goods judged at year end | Breaks the year; trade goods judged at year end | Breaks the year | Breaks the year |
| Money received | Joins the running year | Its own year | Its own year | Its own year | Joins |
| Debts | Reduce all wealth | Reduce cash only | Not deducted | Reduce all wealth | Reduce all wealth |
| Early payment | Any time | Last 30 days | Up to 365 days early | Up to 730 days early | Any time |
| Worn jewellery | Counted | Exempt | Exempt | Exempt | Exempt |
| Gold with silver | By value | By parts | Not combined | By parts | By value |

## Nisab and Hawl

- Every fetched gold and silver price is kept by day (`zakat_metal_prices`). A past day is judged at its own price, else the nearest earlier one, else today's, and the "why" window says "price estimated".
- The nisab is the value of the gold or silver grams at the live price, or at a price the user types. Basis: the lower of the two (default), gold, or silver. Outside the Hanafi school, 92 g of gold can be chosen.
- A year starts on the first day net wealth reaches the nisab. The first evaluation looks one year back.
- Hijri year (default): the same Hijri date one year on, by the tabular calendar; real sightings can differ by a day. Gregorian year: 365 days, offered as a labelled option.
- A completed year with the nisab still held is **due** and stays due until paid. The next year starts the day it ended, so unpaid years add up and are listed by year. A running year is shown only as **expected**.
- Where debts reduce Zakat (Hanafi, Maliki, Hanbali, none chosen), Zakat still owed for earlier years of the same money comes off the later year. Shafi'i does not deduct it.
- While a year is unpaid, the year that follows it is not offered for early payment.
- Years are counted from the first day tracked, which is at most one year before the feature was first opened.
- A year keeps the calendar it began on.
- A replay keeps the record of an unpaid year that starts on the same day again and updates it in place, so its id stays; years not found again are removed. A recorded payment still closes the year with its own start date, else the oldest due one.
- When past daily balances, the settings, gold or silver items, rent, stock purposes, exchange rates, animals or crops change, every unpaid year is worked out again. Paid years are kept. Changing the calendar or typing a metal price does not trigger this.
- The year of a lot ends with that day's spending already taken off: a withdrawal on the day a year ends lowers what that year is paid on.
- Paying records what contributed. Paying a completed year leaves nothing out. A year opened by today's payment cannot be paid the same day.
- Paying **early** follows the rules file (sections 4 and 7):
  - Hanafi (and no school chosen): the payment is credit towards the running year, which stays open and still ends on its date. Money received meanwhile joins it, and at the year end the Zakat on all the money held is worked out and the credit taken off. Paying more than the year comes to leaves the rest as credit for the next year.
  - Maliki, Shafi'i, Hanbali: the payment closes the lot. Its money is left out until the lot's end date, and only while it is still held: the amount left out is the smaller of what was paid on and the lowest wealth since the payment. On that date the money starts its own next year; it is not added to a lot received later.

## Animals

- Each kind (camels, cows, sheep and goats) has its own nisab and its own year, kept in `ZakatHerdYear` by `Zakat::HerdTracker` and shown on its own card in the Animals tab.
- The year starts the day the animals held make up the nisab, from the "held since" date of each entry, or the day it was entered when there is none.
- A completed year is due until the animals are given. They can be given in parts, and early within the same limits as money.
- Their value in money can be given instead once the user turns that on and types the price of each animal. It is off by default and warns outside the Hanafi school, since the other schools ask for the animal itself.
- Where more than one set of animals pays the same herd (200 camels: 4 hiqqa or 5 bint labun; some counts of cattle), all are shown and the owner chooses when giving. The choice is what the payment records.
- There is no daily record of head counts: a herd is judged by the count entered when the page is opened, and only the last complete year before tracking began can be due.
- Falling below the nisab breaks the running year, except in the Hanafi school, where only losing every animal does.

## Payments, instalments and paying ahead

- A payment (`ZakatPayment`) is planned or already given, in money or goods, with an optional recipient. Instalments are monthly payments of equal parts.
- Payments given are a credit. Completed years are closed with it, oldest first, once it covers one in full. What is left over counts towards the next year end.
- Paying more than is due follows the school's limit on early payment, and needs the nisab to be owned.
- **Record payment** defaults to the remaining amount for completed years. When both completed and running years are payable, a separate action includes the optional early amount. If only an early payment is possible, the action says **Record early payment**.
- In this [desktop example](screenshots/zakat-overview.png) and [mobile example](screenshots/zakat-mobile.png), the completed year totals $250. After $100 in credit, $150 remains due. Choosing to include $50 early brings the expense to $200. Both screenshots use test accounts with optional tabs enabled.
- A payment that already closed a year cannot be removed.
- Crops, family members, Fitr and planned instalments use the same "Record payment" dialog. Where there is an amount of money, the expense is added too; crops and food Fitr are paid in kind, so only logged.
- The user enters a recipient and chooses an account or Cash. Sure verifies the signed review under a user lock and records the expense and payment in one transaction. A Hanafi advance stays linked to its expense and leaves the year open. Sure transfers no money.
- Cash is recorded in a Cash account, created the first time. Cash in hand cannot be below zero, so a Cash account that went negative counts as nothing in the Zakat figures instead of lowering them.
- Sure can link a later bank booking to the recorded expense when a single payment matches. See [known limitations](#known-limitations) for the matching conditions.
- Nothing asks the owner to tick a confirmation of the intention (niyyah), and none is stored. The rules file (`docs/zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md`, sections 12.5 and 15.2) still lists the intention as a condition of Zakat and recommends a required field.

## What if

`Zakat::Scenario` works the figures out again with money spent or received, or something sold. Nothing is saved. It says when a change breaks or starts a year, and that getting rid of wealth to escape Zakat is not allowed.

## Family

- A dependant (`ZakatDependant`) has no login. The user gives them accounts, which are then judged as theirs, with their own nisab and year, by the user's school. Wealth of two people is never added up to one nisab; only what each owes is.
- In the Hanafi school a person marked as under age owes nothing on money.
- Animals and crops always stay with the user.
- A person with recorded years or payments is archived, not deleted, so the history stays.
- A family member with a login appears only after turning on "Show my Zakat to my family", with totals and no accounts.

## Zakat al-Fitr

Per person, for the user and each dependant included: Hanafi 1.625 kg of wheat or raisins, 3.25 kg of the rest; other schools 3 kg. Its value in money is shown in the Hanafi school only, at the price the user types. The Eid date is calculated and can differ by a day.

## Dates and reminders

`Zakat::Schedule` lists the year ends, planned payments and Eid. The calendar file (`/zakat/calendar`) has an alert 30 and 7 days before each date and no amounts. `ZakatRemindersJob` runs daily and emails at the same distances, once each, only after the user turns reminders on. Without a mail server the job does nothing. Email needs Sidekiq and SMTP to be running.

## Explanations

Each line of the page opens its rule, the wording of the chosen school and the sources (`Zakat::Explanation`, text under `zakat.why`). The wording follows `docs/zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md`; change both together.

## Formulas

- Net wealth = counted wealth − deductible debts − money paid on early and still held.
- Money Zakat = net wealth × 2.5% (Hijri year) or × 2.577% (Gregorian year), when due.
- Gold value = weight × karat / 24 × price of one gram of 24k gold.
- By parts: gold value / gold nisab value + silver value / silver nisab value + other money / nisab ≥ 1. When it holds, the net wealth is judged against the metals held plus what is still missing of one nisab, so the Zakat is due even if the total is under the nisab in use (for example the gold nisab).
- Short-term stock: Zakat = market value × 2.5%. Long-term stock: Zakat = dividends paid to the owner × 2.5%, or nothing if the company pays Zakat. Dividends are added only when the owner ticks that they are held outside the listed accounts; otherwise they are already in a cash balance. Dividends of 1,000 on a stock worth 100,000 owe 25 (once the wealth reaches the nisab).
- Debts, default setting: a loan counts its next 12 instalments; cards and other debts count in full. Other settings: all debts, or none. Sellable assets that carry no Zakat are set against debts first (Maliki: only if owned a year; personal property counts only when marked as land, agricultural land, commercial, investment property or second home).

## Money owed to you

| School | Treatment |
| --- | --- |
| Hanafi | Loans and trade sales: on collection, for the years owed. Dowry and similar: none. Denied without proof: none. Denied with proof, or sale of non-trade goods: left to a scholar |
| Maliki | On collection, one year. Dowry and similar: none |
| Shafi'i | Solvent debtor and due now: counted every year. Otherwise on collection |
| Hanbali | On collection, for the years owed. Denied without proof: left to a scholar |
| None chosen | Counted every year |

Money from a gift or inheritance not yet received carries no Zakat in any school.

## Assumptions we made

These are our own readings and need a scholar or the team to confirm them.

1. When gold and silver combine by parts, other money and goods enter the ratio as a share of the nisab.
2. Jewellery with no metal stated is taken as gold.
3. With no metal price available, metal items are counted.
4. The dividends of a long-term stock are one amount entered by the owner. They count from the day the stock was entered, and the lunar year from receipt of each dividend is not tracked.
5. A shared account counts wholly for its owner; ownership shares are not supported.
6. Livestock amounts follow section 5.20 of the rules file; test vectors 35 to 37 check them.

## Out of scope

Businesses, joint ownership shares, collecting a Hanafi debt in blocks, Zakat on the estate of someone who died, wealth lost after the Hawl, checking recipients, and the authority profiles (ZATCA, Dar al-Ifta Egypt).

A child's or ward's money and Zakat al-Fitr are covered: see Family and Zakat al-Fitr above.

## Known limitations

| Limitation | Planned fix |
| --- | --- |
| A replay matches a recorded payment to the year with the same start date; if the history moved that date, it closes the year of the same kind (due, or running for an early payment) that started nearest, and logs it for support | Record which year each payment settled (payment allocations) |
| Past balances in another currency use the stored rate of that day, or the last one before it; a day before any stored rate uses today's rate | Fetch missing past rates in the background |
| The page and payment dialogs show the years as `Zakat::RefreshJob` last worked them out (after an account sync, a stock's purpose being saved, a setting changed, and once a day); figures from before today show "Bringing the figures up to date" until the queued job finishes | None; recording a payment always checks the figures again under a lock |
| A metal price that changes during the day is used from the next refresh | Queue the refresh when a new price is stored |
| While an account's currency has no exchange rate, the years are held as they are and no payment can be recorded; the page says which currency is missing | None; the years move on once the rate arrives |
| A bank booking is linked to a recorded Zakat payment only on the same day, or when its description names Zakat or the recipient, and only when one payment fits; otherwise it is imported as its own transaction | The user removes the extra transaction |
| Searching the rulebook by meaning needs the user's AI switch on and an embedding route; otherwise it searches by keywords | None |
| A debt against a harvest is not measured: any debt owed raises "needs a scholar" | Ask which debts relate to the harvest |
| Crops entered before the harvest date was asked for take the day they were entered | The user corrects the date |
| Animals entered before grazing was asked are not counted until the user answers (the card says "needs a scholar") | The user answers once per entry |
| Months of grazing are not asked; "most of the year" is the user's own answer | Ask the months, as v5 suggests |
| Animals held for trade and a jointly owned flock are not told apart from other herds | Enter trade animals as goods for sale; joint flocks need a scholar |
| Past days use stored prices only from the first day the app fetched one | None; marked "price estimated" |
| Zakat owed for years before tracking began is not counted | Let the user enter earlier unpaid years |
| Money paid on early that is spent and replaced on the same day is still treated as held | Follow transactions rather than daily balances |
| Maliki: a property with no type is taken to be the home | Ask for the type |
| Interest is recognised by a fixed word list; other wordings are missed, and a match cannot be overruled one by one | Let the user mark transactions |
| A recalculation that lowers a due amount without removing the year is not announced | Show what changed |
| Rules not reviewed by a scholar | Scholar review of the rules and the assumptions above |

## How the code is organised

`Zakat::Calculator` and `Zakat::Tracker` are the entry points; callers ask them.

- `Zakat::Valuation::*` values one kind of wealth each: cash, investments, property, gold and silver, crypto, money owed, debts, livestock, crops, and exchange rates (past days use the stored rate of that day).
- `Zakat::Assessment::Wealth` adds the wealth up and leaves out what was already paid on; `Zakat::Assessment::Nisab` sets the threshold.
- `Zakat::Hawl::SingleCycle` (Hanafi) and `Zakat::Hawl::SeparateReceipts` (Maliki, Shafi'i, Hanbali) keep the years; `Zakat::Hawl::Replay` walks the days with them; `Zakat::Hawl::Transitions` allows only the status changes a year can make.
- `Zakat::Payments::*` reviews, records and undoes payments and their expenses.
- `Zakat::Calculator.new(user, today:, prices:, exchange_rates:)` takes the day, metal prices and exchange rates as inputs, and uses the live ones when they are left out.

Why it is built this way, and what was considered instead: [decisions](zakat/DECISIONS.md).

### From an account update to a payment

1. After an account sync or daily refresh, [Refresh](../app/models/zakat/refresh.rb) updates the stored years for each eligible user. [Tracker](../app/models/zakat/tracker.rb) keeps the calculation separate from the payment record.
2. The dashboard and Zakat page read [Overview](../app/models/zakat/overview.rb). The forecast includes eligible running years and deducts only the credit left after completed years. Automatic requests render just the summary or the detailed figures.
3. [Review](../app/models/zakat/payments/review.rb) signs the selected years, amounts, currency and credit. [Donation](../app/models/zakat/payments/donation.rb) checks the review again under a lock. A changed amount or allocation requires a fresh review.

### Where to verify a decision

Section numbers refer to the [team research document](zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md). The tests verify the implementation against those assumptions.

| Decision | Research section | Code | Tests |
| --- | --- | --- | --- |
| Which threshold applies? | 3 | [Nisab](../app/models/zakat/assessment/nisab.rb) | [Worked examples](../test/models/zakat/rules_vectors_test.rb) |
| When does a year start or reset? | 4 | [Replay](../app/models/zakat/hawl/replay.rb) | [Year tracking](../test/models/zakat/tracker_test.rb) |
| How are currencies and credit handled? | 5.18 and 7 | [Tracker](../app/models/zakat/tracker.rb) | [Invariants](../test/models/zakat/invariants_test.rb) |
| What does the user agree to record? | 7 and the payment review design | [Payment review](../app/models/zakat/payments/review.rb) | [User journey](../test/controllers/zakat_controller_test.rb) and [concurrent submissions](../test/models/zakat/payments/donation_concurrency_test.rb) |

## Running the tests

On a fresh clone the test database and the stylesheet must exist first (page tests fail without it):

```bash
RAILS_ENV=test bin/rails db:setup
bin/rails tailwindcss:build
bin/rails test test/models/zakat test/controllers/zakat_*_test.rb test/controllers/pages_controller_test.rb
```

`test/models/zakat/invariants_test.rb` checks properties that must hold for every school and calendar (see decision 9). `test/models/zakat/rules_vectors_test.rb` holds the worked examples of the rules file (28 and 29 are in `rules_test.rb`). Skipped or absent examples are the out-of-scope ones. `.github/workflows/zakat.yml` runs the tests, rubocop and Brakeman on push.

## Assistant

Off unless "Zakat assistant" is switched on in Settings. Every answer that used a Zakat tool ends with the rule excerpts it was given, web pages labelled "web", and "Not a fatwa. Ask a qualified scholar." The app adds this, not the model.

Environment variables (none is stored in the repository):

- `GEMINI_API_KEY`: web search fallback. Without it (or `EMBEDDING_ACCESS_TOKEN`) the web search says it is not set up.
- `ZAKAT_WEB_MODEL`: optional, defaults to `gemini-2.5-flash`.
- The chat itself uses the app's usual AI provider settings.
- The rulebook is searched by meaning once indexed with `bin/rails zakat:index_kb FAMILY_ID=...`, on that family's embedding route and only for users with AI on; otherwise by keywords.
