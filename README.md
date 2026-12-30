# Asset Tracker

A local-first asset tracker for stocks, funds, gold, deposits, bank wealth products, crypto, property and liabilities. Your ledger stays on your device. The app looks up instrument codes with public market-data providers for names and prices.

**v0.15.0** · [Android APK](https://github.com/squarelimber/asset-tracker/releases/download/v0.15.0/asset-tracker-universal.apk) · [Windows x64 ZIP](https://github.com/squarelimber/asset-tracker/releases/download/v0.15.0/asset_tracker-windows-x64.zip) · [Open the web app](https://squarelimber.github.io/asset-tracker/) · [Release notes](https://github.com/squarelimber/asset-tracker/releases/tag/v0.15.0)

## Why

Asset Tracker combines a database on your device with prices from public market feeds. You can use it without creating an account. To share a ledger across your devices or enable AI portfolio analysis and server-side market quote caching, you can run your own self-hosted server.

## Features

### Tracking

- **13 asset types** — cash, bank deposits, demand & fixed wealth products, bank wealth management (银行理财), stocks, on- & off-exchange funds, gold accumulation, bonds, crypto, futures, property, and liabilities (credit cards & loans)
- **Unified asset view & cross-account instruments** — opens on **账户** by default (native account management with net worth, liability breakdown, and allocation bars; tap any account for a full hero summary, today/cumulative P&L, category bar, quick add/calibrate actions, sortable holdings, and tracking curves), alongside **标的** (merged across accounts with multi-dimensional sorting and category filters) and **流水** (full searchable ledger). Tap any instrument for its unified detail page with per-account breakdown, tracking charts, and transaction history.
- **Add or edit a holding** — modern grouped-card form with automatic product-name lookup for A-shares/ETFs, off-exchange funds (with Eastmoney fallback), HK/US stocks, bonds, gold, FX-linked bank wealth, and crypto. Expand **更多选项** for purchase date, currency, or risk level.
- **Balance calibration & cashflow attribution** — reconcile demand/wealth/cash accounts to real balances in one pass (`余额校准`) and attribute each adjustment as everyday operating cashflow vs. interest/trading friction so daily spending or repayments never distort returns while small brokerage commission rounding still counts accurately.
- **Credit cards & liabilities** — record statement and repayment dates to calculate today's interest-free days, surface upcoming repayment reminders and the best card to spend on in Overview, and log repayments by bill amount with optional post-repayment unbilled balance sync. Debt is tracked separately so it never pollutes asset totals or allocation ratios.
- **Transaction history, linked fees & corrections** — log buys, sells (with bidirectional fee ↔ net amount linkage, automatic diluted buy cost, and 1:1 cash proceeds so realized gains stay on the sold security rather than leaking into brokerage cash), dividends, income, expenses, transfers, card spending/repayments, calibrations, and unit splits. Preview linked-holding impacts before saving corrections, and guard date edits against historical balances.
- **Manual category override** — a gold ETF is a fund by product but gold by exposure; file it where it belongs and every allocation view follows.

### Market data

- **Automatic quotes & unified smart K-lines** — A-shares & exchange funds (Sina / Tencent), fund NAVs (Eastmoney), gold & crude oil (SGE / Eastmoney), FX rates, global major indices (US / HK / Asia-Pacific), and crypto (CoinGecko). Includes a unified modern solid-candle K-line & intraday chart with `MA5/MA10/MA20`, volume, crosshair inspection, automatic local holding recognition with multi-account B/S/T trade markers, dashed holding cost reference line, one-tap price-target alerts, and unadjusted/forward-adjusted (`未复权 / 前复权`) switching.
- **Decoupled live refresh & fallback** — Overview pulls live quotes and updates today's snapshot immediately (with 15s intraday polling for active markets and CORS-friendly web fallbacks), while full history snapshot rebuilds run on demand from Settings or the Review banner.
- **Optional server-side market proxy** — when connected to your self-hosted server, quotes and historical prices are cached server-side with automatic direct fallback.
- **Sanity guard** — rejects non-finite or implausibly jumping quotes instead of corrupting cached valuations.
- **Manual & batch NAV updates** — update multiple manual-NAV bank wealth or custom-priced holdings at once from the `[+]` sheet (**更新净值** tab) or directly from an instrument's header, with stale-NAV reminders on Overview. Historical valuations interpolate smoothly between dated observations.
- **Corporate actions** — dividend cost-basis method (ex-dividend drops don't distort returns), unit splits, and forward-adjusted price history.

### Analysis & Review

- **Overview dashboard** — metallic card-style net-worth hero card, live intraday P&L sparkline during market hours, actionable to-dos (repayments, allocation drift, stale manual NAVs), interactive donut allocation card, and rotating focus highlights.
- **Review hub (复盘)** — unified review scope bar (effective statistics start date & risk-free rate synced with Settings) driving the net-worth & return trend chart (with automatic pruning of redundant long-range pills), portfolio performance metrics (TWR, XIRR, max drawdown, annualized volatility, Sharpe ratio, FX gain attribution), and passive cashflow summary (dividends + non-operating yield calibrations), plus embedded monthly/yearly earnings calendar with inline daily breakdown, account health score with a buy-only / full rebalance calculator, category earnings, and instrument earnings ranking (红黑榜, excluding pure cash by default while keeping yield-bearing cash products with a toggle).
- **Instrument & account tracking curves** — per-instrument cumulative return, value-vs-cost curves, 12-month P&L bars, and unit NAV history, plus per-account net-worth and return curves.
- **Built-in AI investment advisor** — embedded directly in **复盘** (configured alongside sync in **设置 → 服务器与 AI**). Select an account and period, stream a six-section report with charts and evidence links, ask follow-up questions offline-archived on device, and export reports. Metrics and allocation simulations run locally on device. [Server configuration, diagnostics and data coverage](server/PORTFOLIO_ANALYSIS.md)
- **Multi-currency cost basis & CSV export** — record purchase-time FX rates to separate price gains from FX gains, and export holdings, detailed transactions, and snapshots to CSV.

### Display and navigation

- **Four-tab navigation & quick record** — **总览、资产、行情、复盘** as peer root tabs with a centered `[+]` quick-record sheet (trade, transfer/repayment, balance calibration / batch NAV update, add holding) and a persistent top-right **设置** entry. Secondary detail pages hide the phone bottom bar and support step-by-step predictive back navigation.
- **Color themes** — open **设置 → 显示 → 配色方案** to choose 石墨灰 (default), 象牙纸, 深海琥珀, 白瓷鸢尾 or 可可月光. Each device remembers its selection.
- **Privacy mode** — one toggle masks balances, costs, and P&L across Overview, Assets, Markets, and detail views.

### Peace of mind

- **Local-first & private** — SQLite on device (IndexedDB on web). No account, no cloud requirement, no analytics.
- **Optional self-hosted server (Sync + AI + Market Proxy)** — run your own Dart/shelf server (Docker included) configured in **设置 → 服务器与 AI**. Set `ASSET_SYNC_TOKEN` when binding to a network interface. Supports ledger reconciliation, UUIDv7 + HLC incremental event sync, cloud version history with one-click rollback (`forcePullFromRemote`), and server-side quote/history caching.
- **Rule-engine alerts** — concentration risk, allocation drift, daily drawdown, cashflow reminders, and security price-target alerts (above/below target price, configurable directly from K-line charts); fired rules push local notifications once per rule per day.
- **Backup & restore** — JSON export/import preserves record IDs, transfer links, archived holdings, performance settings, and transaction timestamps used to validate historical snapshots.

## Tech Stack

| Layer | Choice |
|-------|--------|
| Framework | Flutter (Dart) |
| State | Riverpod |
| Database | Drift (SQLite; sqlite3.wasm on web) |
| Charts | fl_chart & custom canvas K-line / tracking painters |
| Market data | Sina / Tencent / Eastmoney / SGE / CoinGecko free endpoints (+ optional server proxy) |
| Server | Optional self-hosted Dart (shelf) server for multi-device sync, market proxy & AI analysis (Docker) |
| CI | GitHub Actions (analyze → test → web / Windows / Android builds, Pages deploy) |

## Getting Started

### Run from source

```bash
flutter pub get
flutter run -d windows   # or -d chrome / an Android device
```

Windows desktop builds need Visual Studio 2022 with "Desktop development with C++".

### Build

```bash
flutter build windows
flutter build web --wasm --release --base-href=/asset-tracker/
flutter build apk
```

One-command full verification (analyze + tests + all-platform builds):

```powershell
.\tools\verify_all.ps1              # everything
.\tools\verify_all.ps1 -ChangedOnly # only platforms whose files changed
```

## Project Structure

```
lib/
  app/          # entry, providers, routing, theme
  core/         # constants, symbols, market sessions, formatting, responsive layout
  data/         # drift tables & DAOs (schema v20)
  domain/       # calculators (portfolio, cost basis, earnings, tracking series, smooth history), rule engine
  services/     # market data, AI analysis, alerts, backup, snapshots, history backfill, CSV export
  sync/         # multi-device sync, event sync, wire format, and merge client
  ui/           # design tokens, shell, shared components, pages (overview, assets, markets, review, settings)
server/         # optional self-hosted server (sync, market proxy, AI analysis; Dart/shelf, Docker)
```

## Releases

- Download Android APKs and the Windows x64 ZIP. [Latest GitHub Release](https://github.com/squarelimber/asset-tracker/releases/latest)
- Open the web build deployed by GitHub Actions. [Web app](https://squarelimber.github.io/asset-tracker/)
- Read the changes in each release. [Changelog](CHANGELOG.md)

## Disclaimer

This app provides data aggregation and simple rule-based reminders for reference only. It is **not** investment advice. Market data comes from third-party public endpoints and may be delayed or inaccurate. Investment decisions are your own responsibility.

## License

MIT © 2026 [squarelimber](https://github.com/squarelimber)
