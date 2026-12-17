# Zakat in Sure

During the hackathon, my team built a Zakat management experience inside Sure, allowing users to calculate their obligations from their existing financial accounts, track their Zakat years, and record payments.

For the individual round, I started with one question:

**If someone trusted this application with their real financial obligations, where could it let them down?**

I found three areas that needed attention.

- **Trust.** A user could see different amounts on different screens or accidentally record a payment they hadn't reviewed.
- **Clarity.** Users needed to understand how much they owed, why they owed it, and when a calculation was incomplete.
- **Architecture.** Financial calculations were tightly coupled to page requests, making them harder to maintain, test, and scale.

I prioritized these problems based on their impact on users. I deliberately kept the existing feature scope and focused on making the experience more reliable, understandable, and consistent with Sure.

For more details, check [README-UPDATE.md](README-UPDATE.md).

## At a glance

| Area | Before | Now |
|---|---|---|
| Paying | Two buttons: one didn't record the expense, the other could add it twice | One **Record payment** button that saves the payment and its expense together |
| Paying early | Added silently to a normal payment | Only when you choose it |
| The amount | The dashboard, the Zakat page and the payment could disagree | One calculation, used everywhere |
| Missing exchange rate | Counted as zero | Calculation paused, with a clear message |
| Opening the page | Recalculated and saved every time | Only reads; a background job does the work |
| Code | Calculator 791 lines, tracker 513 lines | Calculator 218, tracker 328, split into small classes |
| Tests | Example tests | Example tests plus invariant tests: rules the money must always follow |

## Paying Zakat

**One button, recorded once.** There used to be two buttons: *Mark as paid* never recorded the expense, and *Pay Zakat* did, but a bank import could later add it a second time. Now one **Record payment** button saves the Zakat payment and its expense together, from a bank account or cash. When the bank import arrives, Sure links it to your entry, but only with real evidence (same day, or "Zakat" or the recipient in the description), so a $100 grocery is never mistaken for a $100 Zakat payment.

**What you confirm is what gets recorded.** The payment window could show $250. If you recorded a $100 instalment in another tab and then confirmed the first window, Sure quietly recorded $150, an amount you never saw. Now the window carries a signed token of exactly what you reviewed. On confirm, Sure recalculates under a database lock and compares. If anything changed, nothing is saved and you see the new figures. The amount never comes from the browser, and a double click records only once.

Also:

- **Paying early is a choice:** with $150 due, *Record payment* records $150, and paying $50 early is a separate link.
- **Early payments follow the rules file:** in Hanafi the year stays open and later money joins it; in the other schools each amount keeps its own year.
- **Undo corrects the expense too**, for instalments and Fitr payments.

## The right amount, everywhere

**One number on every screen.** With $250 owed and $100 already paid, the dashboard said $250 while the Zakat page said $150. Now the dashboard, the Zakat page, the payment window and the "what if" tool all use one calculation, so they can't disagree.

**Real money errors I found and fixed:**

- **Calendar rate:** after switching from the Hijri to the Gregorian calendar, someone with $10,000 saw $257.70 expected but $250.00 to pay. Each year now keeps the rate of the calendar it started on, and every screen uses it.
- **A missing exchange rate counted as zero:** a €50,000 account with no rate could make it look as if you were below the nisab. Now Sure shows "Zakat calculation paused", names the currency, and hides the amount and payment button until the rate arrives.
- **Old balances used today's exchange rate:** each past day now uses that day's rate.
- **Edits to past balances could go unnoticed:** Sure compared totals, so +$100, −$200, +$100 looked like no change. It now compares a fingerprint of every balance, in order.

**Every figure is explained.** "How was this calculated?" shows the completed years, the credit used on them and what's due, so every line can be checked with a calculator.

## Speed and background work

**Opening the page never changes anything.** Opening the Zakat page used to recalculate all your Zakat years and save them, and because the page reloads every minute, it wrote to the database every minute while it was open. Now a background job, `Zakat::RefreshJob`, does the work:

- after any of your accounts syncs,
- after you change a Zakat setting,
- once a day, so a year that ends overnight shows as due in the morning.

The page and payment windows only read, and the page says when the figures were last worked out ("Worked out 5 minutes ago"). Recording a payment still recalculates under a lock, so the money is always checked.

**One job per family.** The daily job used to go through every user in one long loop: slower with every user, and a crash halfway meant starting over. Now it starts one job per family, and each runs and retries on its own.

**Smaller refreshes.** The once-a-minute refresh rebuilt the whole page and threw most of it away. Now it rebuilds only the part that changed, about 87% less HTML per refresh in a local test. The page template went from 335 lines to about 60.

## Privacy and "No AI"

Two Zakat features ignored the user's **No AI** choice: web search still sent questions to Google, and rulebook search could send them to an AI model. Both now follow Sure's AI setting. With AI off, nothing leaves Sure.

## Cleaner code

**Small classes, one job each.** `Zakat::Calculator` was 791 lines and did everything: prices, currencies, every kind of wealth, debts, crops, even saving payments. `Zakat::Tracker` was 513 lines. I split them into four folders, and kept the calculator (now 218 lines) and the tracker (now 328) as the entry points, so nothing that used them had to change:

- `valuation/`: what each kind of wealth is worth (cash, investments, gold and silver, debts, livestock, crops)
- `assessment/`: adds it up and sets the nisab
- `hawl/`: keeps the Zakat years
- `payments/`: records and undoes payments

**Patterns where they solve a real problem:**

- **Strategy:** Hanafi keeps one year for all your wealth; the other schools keep a year for each amount received. The tracker asks the strategy instead of checking the school everywhere.
- **State machine:** a Zakat year moves only through `mature!`, `break!`, `lapse!` and `settle!`, so a paid year can never be changed by mistake.
- **Dependency injection:** the calculator takes today's date, prices and exchange rates as inputs, so any day or price can be reproduced in a test.

**Settings in their own table.** Zakat settings moved out of a JSON field on `User` into a `zakat_profiles` table, with a proper column, type and default for each one.

## Tests

Every fix has a test, and most of them fail on the old code and pass with the fix.

I also added **invariant tests**: rules the money must always follow, checked across all four schools, both calendars and 400 days of history. For example:

- you can never use more credit than you paid,
- a paid year never changes,
- every screen gives the same amount,
- refreshing twice changes nothing,
- one person's money never affects another family member's Zakat.

To prove they work, I put the calendar bug back on purpose. The test caught it ($257.70 against $250).

The Zakat tests, RuboCop, ERB lint and Brakeman run on GitHub for every push.

## What I'd still improve

- **A table linking each payment to the years it paid**, so you can see exactly which payment settled which year. It changes how payments are stored, so I left it for later.
- **Web search uses its own Google key** instead of the AI provider the admin chose.
- **A scholar should review the rules.**

## Read more

- [Everything I changed, in detail](README-UPDATE.md)
- [Why the code is built this way](docs/zakat/DECISIONS.md): nine decisions and their trade-offs
- [How the feature works](docs/zakat.md) · [The rules it follows](docs/zakat/ZAKAT_INDIVIDUAL_RULES_EN_v5.md)
- Screenshots: [desktop](docs/screenshots/zakat-overview.png) · [mobile](docs/screenshots/zakat-mobile.png)

**To try it:** run `bin/rails db:migrate`, turn on **Zakat** in **Settings → Preferences**, choose a school, then open **Zakat**.

---

[![Ask DeepWiki](https://img.shields.io/badge/Ask-DeepWiki-blue)](https://deepwiki.com/we-promise/sure)
[![View performance data on Skylight](https://badges.skylight.io/typical/s6PEZSKwcklL.svg)](https://oss.skylight.io/app/applications/s6PEZSKwcklL)
[![Dosu](https://raw.githubusercontent.com/dosu-ai/assets/main/dosu-badge.svg)](https://app.dosu.dev/a72bdcfd-15f5-4edc-bd85-ea0daa6c3adc/ask)
[![Pipelock Security Scan](https://github.com/we-promise/sure/actions/workflows/pipelock.yml/badge.svg)](https://github.com/we-promise/sure/actions/workflows/pipelock.yml)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/we-promise/sure/main/docs/screenshots/dashboard-dark.webp">
  <img alt="The Sure dashboard in two columns (cashflow, net worth, spending and outflows) beside the AI assistant answering a question about savings" src="https://raw.githubusercontent.com/we-promise/sure/main/docs/screenshots/dashboard-light.webp">
</picture>

<p align="center">
  <!-- Keep these links. Translations will automatically update with the README. -->
  <a href="https://readme-i18n.com/de/we-promise/sure">Deutsch</a> | 
  <a href="https://readme-i18n.com/es/we-promise/sure">Español</a> | 
  <a href="https://readme-i18n.com/fr/we-promise/sure">Français</a> | 
  <a href="https://readme-i18n.com/ja/we-promise/sure">日本語</a> | 
  <a href="https://readme-i18n.com/ko/we-promise/sure">한국어</a> | 
  <a href="https://readme-i18n.com/pt/we-promise/sure">Português</a> | 
  <a href="https://readme-i18n.com/ru/we-promise/sure">Русский</a> | 
  <a href="https://readme-i18n.com/zh/we-promise/sure">中文</a>
</p>

# Sure: The personal finance app for everyone

<b>Get
involved: [Discord](https://discord.gg/36ZGBsxYEK) • [Website](https://sure.am) • [Issues](https://github.com/we-promise/sure/issues)</b>

> [!IMPORTANT]
> This repository is a community fork of the now-abandoned Maybe Finance project. <br />
> Learn more in their [final release](https://github.com/maybe-finance/maybe/releases/tag/v0.6.0) doc.

## Backstory

The [Maybe Finance](https://github.com/maybe-finance/maybe) (archived/abandoned repo) team spent most of 2021–2022 building a full-featured personal finance and wealth management app. It even included an “Ask an Advisor” feature that connected users with a real CFP/CFA — all included with your subscription.

The business end of things didn't work out, and so they stopped developing the app in mid-2023.

After spending nearly $1 million on development (employees, contractors, data providers, infra, etc.), the team open-sourced the app. Their goal was to let users self-host it for free — and eventually launch a hosted version for a small fee.

They actually did launch that hosted version … briefly.

That also didn’t work out — at least not as a sustainable B2C business — so now here we are: hosting a community-maintained fork to keep the codebase alive and see where this can go next.

Join us!

## Hosting Sure

Sure is a fully working personal finance app that can be [self hosted with Docker](docs/hosting/docker.md).
Sure can be accessed from a browser, the macOS desktop app, the mobile app, API
clients, and LLM agents. See [Sure Clients](docs/clients.md) for an overview.

## Forking and Attribution

This repo is a community fork of the archived Maybe Finance repo.
You’re free to fork it under the AGPLv3 license — but we’d love it if you stuck around and contributed here instead.

To stay compliant and avoid trademark issues:

- Be sure to include the original [AGPLv3 license](https://github.com/maybe-finance/maybe/blob/main/LICENSE) and clearly state in your README that your fork is based on Maybe Finance but is **not affiliated with or endorsed by** Maybe Finance Inc.
- "Maybe" is a trademark of Maybe Finance Inc. and therefore, use of it is NOT allowed in forked repositories (or the logo)

## Performance Issues

With data-heavy apps, inevitably, there are performance issues. We've set up a public dashboard showing the problematic requests seen on the demo site, along with the stacktraces to help debug them.

[https://www.skylight.io/app/applications/s6PEZSKwcklL/recent/6h/endpoints](https://oss.skylight.io/app/applications/s6PEZSKwcklL/recent/6h/endpoints)

Any contributions that help improve performance are very much welcome.

## Local Development Setup

**If you are trying to _self-host_ the app, [read this guide to get started](docs/hosting/docker.md).**
Download the compose files from the [latest release](https://github.com/we-promise/sure/releases/latest), as the guide does. The `compose.example*.yml` files on `main` follow development and can need a newer image than the `stable` one.

The instructions below are for developers to get started with contributing to the app.

### Requirements

- See `.ruby-version` file for required Ruby version
- PostgreSQL >9.3 (latest stable version recommended)
- Redis > 5.4 (latest stable version recommended)

### Getting Started
```sh
cd sure
cp .env.local.example .env.local
bin/setup
bin/dev

# Optionally, load demo data
rake demo_data:default
```

Visit http://localhost:3000 to view the app.

If you loaded the optional demo data, log in with these credentials:

- Email: `user@example.com`
- Password: `Password1!`

For further instructions, see guides below.

### Setup Guides

- [Mac dev setup](https://github.com/we-promise/sure/wiki/Mac-Dev-Setup-Guide)
- [Linux dev setup](https://github.com/we-promise/sure/wiki/Linux-Dev-Setup-Guide)
- [Windows dev setup](https://github.com/we-promise/sure/wiki/Windows-Dev-Setup-Guide)
- Dev containers - visit [this guide](https://code.visualstudio.com/docs/devcontainers/containers)

### One-click Install

Render expects each button target branch to have a `render.yaml` at the repository root. The branch-ready Blueprint files live in `branches/<branch-name>/render.yaml` in a separate repo and can be copied to each corresponding branch root.

| Option | What it deploys | `latest` | `stable` |
| --- | --- | --- | --- |
| **Sure - No AI** | Sure web, Sidekiq worker, Render Postgres, and Render Key Value. AI tokens are intentionally blank. | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-no-ai-latest) | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-no-ai) |
| **Sure - Simple AI** | Sure with OpenAI-backed AI settings, pgvector-ready Postgres, Sidekiq, and Render Key Value. Render prompts for the OpenAI token. | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-simple-ai-latest) | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-simple-ai) |
| **Sure - External AI** | Sure with external assistant settings plus AlphaClaw, which manages the OpenClaw gateway on Render. | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-external-ai-latest) | [![Deploy to Render](https://render.com/images/deploy-to-render-button.svg)](https://render.com/deploy?repo=https://github.com/we-promise/sure-render-templates/tree/sure-external-ai) |

[![Run on PikaPods](https://www.pikapods.com/static/run-button.svg)](https://www.pikapods.com/pods?run=sure)

[![Deploy on Hostim](https://hostim.dev/img/deploy-button.svg)](https://console.hostim.dev/dashboard?preview=1&modal=1&template=sure)

[![Deploy Sure on Weeny Cloud](https://weeny.cloud/deploy-on-weeny-cloud.svg)](https://weeny.cloud/deploy/sure)

[![Sure on CoreHost: from US$2.30/mo](https://api.corehost.io/public/v1/apps/sure/badge/price?theme=light)](https://corehost.io/p/sure?utm_source=github&utm_medium=readme)

## License and Trademarks

Maybe and Sure are both distributed under
an [AGPLv3 license](https://github.com/we-promise/sure/blob/main/LICENSE).
- "Maybe" is a trademark of Maybe Finance, Inc.
- "Sure" is not, and refers to this community fork.
