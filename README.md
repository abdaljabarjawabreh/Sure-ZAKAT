# Zakat in Sure

During the hackathon, my team built a Zakat management experience inside Sure, allowing users to calculate their obligations from their existing financial accounts, track their Zakat years, and record payments.

For the individual round, I started with one question:

**If someone trusted this application with their real financial obligations, where could it let them down?**

I found three areas that needed attention.

- **Trust.** A user could see different amounts on different screens or accidentally record a payment they hadn't reviewed.
- **Clarity.** Users needed to understand how much they owed, why they owed it, and when a calculation was incomplete.
- **Architecture.** Financial calculations were tightly coupled to page requests, making them harder to maintain, test, and scale.

I prioritized these problems based on their impact on users. I deliberately kept the existing feature scope and focused on making the experience more reliable, understandable, and consistent with Sure.

[What I changed and why](README-DETAILED.md) · [Architecture decisions](docs/zakat/DECISIONS.md) · [How to try Zakat](README-DETAILED.md#what-i-changed-after-the-hackathon)

## What changed for users

| Before | Now |
|---|---|
| After a $100 instalment on $250, the dashboard still showed $250. | The dashboard and Zakat overview both show **$150 due**. |
| A normal payment could include another $50 early. | **Record payment** covers $150. A separate link offers $200 including the $50 advance. |
| A missing exchange rate could make an account look empty. | Sure explains the pause and hides incomplete totals. Other family members with current figures can still record payments. |
| Zakat questions on asset forms were mixed in with the account's fields, labelled "Purpose - Zakat". | Every asset form groups them under one **Zakat** heading, as plain questions such as "What is it used for?" |

## Three engineering decisions

1. **Keep Zakat inside Sure.** I reused Sure's accounts, daily balances and transactions. A separate service would have needed to keep a second copy of that data in sync or request it for each calculation.
2. **Keep Zakat current while users are away.** I used Sure's Redis-backed Sidekiq queue to refresh each family's figures after account syncs and [every day at 06:05 UTC](README-DETAILED.md#how-zakat-stays-current-when-nobody-opens-sure). A year can become due without anyone opening Sure. The page shows when the figures were calculated, and settings changes trigger an immediate recalculation.
3. **Check what the user reviewed.** If a second tab records $100 while a $250 confirmation is open, the user hasn't approved $150. Sure compares the signed review with a fresh calculation under a database lock and asks for confirmation again.

## Desktop and mobile

Both views use the same demo account. The amount due comes first, with the future estimate and early payment option shown separately.

<a href="docs/screenshots/zakat-overview.png"><img src="docs/screenshots/zakat-overview.png" width="74%" align="top" alt="Desktop overview showing $150 due after a $100 payment and a separate $50 estimate"></a>
<a href="docs/screenshots/zakat-mobile.png"><img src="docs/screenshots/zakat-mobile.png" width="24%" align="top" alt="Mobile overview showing $150 due above the payment options and year details"></a>

## How I checked the changes

[Payment review tests](test/controllers/zakat_payment_review_test.rb) cover the two-tab example. [Concurrency tests](test/models/zakat/payments/donation_concurrency_test.rb) check that two simultaneous submissions of one review create a single expense. [Calculation tests](test/models/zakat/invariants_test.rb) check that recalculation preserves paid years and that credit used stays within the amount paid.

The calculation rules still need review by a qualified scholar. [Remaining limitations](README-DETAILED.md#what-id-still-improve) · [GitHub checks](https://github.com/abdaljabarjawabreh/Sure-ZAKAT/actions/workflows/zakat.yml)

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
