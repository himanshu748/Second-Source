# Second-Source

## TL;DR

CrunchCo is **1,090 units** short of candy canes, gingerbread cookies and dark chocolate Santas. The usual suppliers will not make it in time. Give **Second-Source** a budget and a deadline and it tells Sam who to buy from instead, how much to order and what it costs.

With $8,000 and 48 hours it covers **all 1,090 units**. The full plan costs **$6,487.10** with rush freight, including 103 gingerbread house kits to top up safety stock. When Sam approves an order, Second-Source saves the decision in IRIS, opens a native SCO issue for it and replans around what is already committed.

It runs on InterSystems Supply Chain Orchestrator CE 2026.1-1.7.3 with the official December 11 CrunchCo data and covers all four contest tasks. The 24 backup supplier quotes are simulated and no real purchase order is sent.

- **Open the live app (no login, no install):** [second-source.developer.iris-cloud.app](https://second-source.developer.iris-cloud.app/), the full SCO CE container on InterSystems Developer Cloud
- **Try the read-only replay:** [himanshu748.github.io/Second-Source](https://himanshu748.github.io/Second-Source/) ([data notice](https://himanshu748.github.io/Second-Source/CONTEST_DATASET_NOTICE.txt))
- **Watch the 3-minute captioned demo:** [docs/second-source-demo.mp4](docs/second-source-demo.mp4), or the [65-second walkthrough](https://himanshu748.github.io/Second-Source/second-source-monday-walkthrough.mp4)
- **Install it locally:** `python3 -m install` (see [Quick Start](#quick-start-clean-install-via-ipm)), then open <http://127.0.0.1:8096>

![Second-Source console: emergency backup optimizer on the Dec 11 snapshot](docs/console.png)

**What is interesting technically:** the optimizer is Embedded Python running inside IRIS. It ranks quotes by landed cost and supplier reliability, respects minimum orders and capacity. It also trims one order when that lets a second supplier meet its minimum. Expired quotes are purged automatically through a reusable base class that implements community idea DPI-I-393.

## Sam's Monday morning in two minutes

1. **Read the six tiles.** 81.7% of primary supplier orders arrived on time, 56.7% of stock is expired or inside the 21-day no-ship window and 343 of 400 open store orders are late. The humidity tile follows the live forecast, so it changes from day to day.
2. **Run the plan.** The **Emergency Backup Optimizer** tab opens with $8,000 and 48 hours. It recommends six backup orders, including candy canes split across two suppliers (367 + 100 packs) so both purchase minimums are met.
3. **Change the limits.** Pick **24 hours** in *Max Lead Time* and press **Re-Optimize Plan**: coverage drops to 1,023 of 1,090 units, 67 candy canes short. Move the budget slider down and watch which part goes uncovered first.
4. **Commit a decision.** Press **Log Decision** on a row. Second-Source stores the decision in IRIS, opens a native `SC.Data.Issue` audit record and takes the committed units, quote capacity and budget out of the next plan. No real purchase order is sent. The live app is shared, so a logged decision stays in the plan for the next visitor. If the numbers there differ from this page, the [read-only replay](https://himanshu748.github.io/Second-Source/) always shows the original plan.
5. **Check the four contest tasks** in the other tabs: supplier on-time KPIs (Task 1), the FEFO next-lot API (Task 2), the humidity forecast and its SCO issue (Task 3) and revenue with the native SCO KPIs (Task 4).
6. **Open the native SCO dashboard** (link below). The same backup plan sits at the top, next to supplier deliveries, expiring stock, late order lines, humidity and revenue by basket.

![Native SCO dashboard SecondSource/Monday Sourcing](docs/sco-dashboard.png)

Second-Source uses the Docker edition for live Open-Meteo weather and decision logging in SCO. The [live app](https://second-source.developer.iris-cloud.app/) runs that same container on InterSystems Developer Cloud, built from this repository's `Dockerfile` (see [devcloud/](devcloud/)). The GitHub Pages demo replays an export of the same screens.

## Contest Tasks Delivered

| Task | Implementation in Second-Source |
| --- | --- |
| **1. Supplier Performance KPI** | Native `SC.Data.PurchaseOrder` / `SC.Data.SupplyShipment` facts (`SecondSource.Data.SupplierReceiptFact`), DeepSee cube `SecondSourceSupplierReliability`, and 5 registered native SCO Business KPIs (`iris/kpi-definitions.json`). |
| **2. Next-Expiring Lot API (FEFO)** | IRIS REST API `GET /secondsource/lots/next-expiring/:item` (proxied at `/api/lots/next-expiring/:item`) querying native `SC.Data.ProductInventory` with configurable `asOf` (`2026-12-11`) and `minShelfDays` (`21`), returning the earliest shippable lot plus skipped too-soon and expired lots. |
| **3. Humidity Alerts** | Interoperability Business Service `SecondSource.Integration.WeatherService` registered in `SC.Core.BP.SCDefaultProduction` (`CallInterval=3600`s to respect Open-Meteo's free quota); polls Open-Meteo for `LOC-WARE-001` (`40.26407, -76.79541`) from the current UTC hour forward with a **replay-only** winter-storm fallback (`data/harrisburg_humidity_fallback.json`, 86% peak), writes transient `SecondSource.Data.HumidityReading` rows (12h TTL), rebuilds `SecondSourceHumidityRisk`, and opens/updates/closes native `SC.Data.Issue` (`SS-HUMIDITY-LOC-WARE-001`) with `issueData` bounded under SCO's 512-character limit. |
| **4. Warehouse Dashboard + Emergency Backup Optimizer** | Native IRIS BI dashboard **SecondSource/Monday Sourcing** in the SCO user portal (`iris/SecondSource/BI/Dashboard.cls`): the backup orders to place (the `SecondSourceBackupPlan` KPI runs the Embedded Python optimizer), supplier deliveries and open value at risk, inventory by expiration status, order lines by status, humidity and revenue by basket. Plus the interactive console (`web/`) backed by Embedded Python `SecondSource.Engine.Optimizer`: computes open sales-order BOM demand vs FEFO-shippable stock plus already-committed decisions, runs a greedy heuristic over 24 simulated backup spot quotes (`data/backup_supplier_offers.csv`) with guarded split-order MOQ trimming, cumulative quote capacity enforcement, and committed-budget deduction, and logs approved decisions into `SecondSource.Data.BackupDecision` + native `SC.Data.Issue` (`status="workflow action triggered"`). |

## Optimizer Methodology & Assumptions

- **Greedy heuristic (default 48h selected limit, $8,000 cap)**: Shortages are ordered with critical acute shortfalls first, then by exposure proxy. For each short part, active (unexpired) spot quotes matching the selected lead-time limit (`48h` default) and moisture-safe packaging constraints are ranked by reliability-adjusted landed unit cost `(unitPriceUSD + rushFreightUSD / estQty) / (reliabilityPct / 100)` and allocated greedily within remaining budget (deducting already-committed spend), MOQ, and remaining cumulative quote capacity.
- **Guarded split-order MOQ trimming**: When a second quote's MOQ would exceed the remaining gap, the prior line for the same part is trimmed to hit the exact shortfall (`367 + 100 = 467` on `PART001`) **only** when the prior line stays `>=` its own MOQ and `remaining_budget + trim_savings >= next_moq_cost` (so tight budgets like `$1,500 / 36h` keep the full 400-pack `$1,385` order).
- **Simulated backup dataset**: `data/backup_supplier_offers.csv` contains 24 synthetic emergency spot quotes created for this contest entry.
- **Exposure proxy (non-additive)**: `affectedOrderExposureProxyUSD` multiplies useful covered units by the maximum gift-basket unit price containing that part. Because multiple short components can appear in the same gift basket, this figure is an upper-bound **proxy** (may double-count across parts), not additive protected revenue or realized ROI (set to `summarizeBy: none` in Power BI). Primary operational metrics foregrounded in the UI and Power BI model are **acute shortfall units covered**, **total emergency spend / cost premium**, and **lead-time hours**.
- **No external PO issued**: Clicking **Log Decision** (`POST /api/decisions`) persists an internal `SecondSource.Data.BackupDecision` and native `SC.Data.Issue` audit record in IRIS and deducts committed units, quote capacity, and budget from future plans; no real external supplier purchase order is transmitted.

The Developer Cloud rehearsal reissues only missing simulated CSV offers after the scheduled TTL purge, keeping the demo available during voting without extending real quotes or changing the generic TTL mechanism. Committed decisions continue to count against their original quote IDs and budget.

The budget covers both committed and proposed orders. Each replan credits approved quantities as inbound stock. The deadline and packaging filters apply to new quotes. Check earlier commitments separately if the shipping requirements change.

## Architecture

- **InterSystems SCO CE (`sco` container)**: Official `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3` in namespace `SC` with an explicit IRIS production-readiness healthcheck (`Ens.Director.IsProductionRunning()`).
  - **IPM Packaging (`module.xml`)**: Root `module.xml` (`second-source` v1.0.0, `<SourcesRoot>iris</SourcesRoot>`, `<Resource Name="SecondSource.PKG"/>`, `<WebApplication Url="/secondsource" .../>`, `<Invoke Class="SecondSource.Transient.PurgeTask" Method="EnsureScheduled"/>`).
  - **Native SCO Tables**: All 17 official CrunchCo CSVs downloaded on install via `fetch_dataset.py` (SHA-256 verified against `isc-chlangle/sc-developer-contest-setup` commit `0d839e1ef5915e6890657341d14586da55e49bfe`) and loaded into `SC_Data.*`.
  - **DeepSee Cubes**: `SecondSourceSupplierReliability`, `SecondSourceWarehouseHealth`, `SecondSourceHumidityRisk`.
  - **Native SCO Business KPIs**: `SecondSourceSupplierOnTimePct`, `SecondSourceSupplierAvgLateDays`, `SecondSourceOpenRiskValueUSD`, `SecondSourceProductRevenueUSD`, `SecondSourceHumidityRiskHours`.
  - **Community Idea `DPI-I-393` (Transient Data)**: Reusable `SecondSource.Transient.Persistent` base class with configurable TTL rules (`24h`, `12h`, `1h:10m`, `15s`), automatic `%OnBeforeSave` UTC expiration calculation, and `SecondSource.Transient.PurgeTask` scheduled every 15 minutes in `%SYS.Task`.
- **Web Console & API Proxy (`desk` container)**: Serves `web/` on `http://127.0.0.1:8096`, registers native SCO Business KPIs on bootstrap, proxies `/api/*` to `/secondsource/*`, and exposes an explicit HTTP `/api/health` Docker healthcheck.
- **Power BI Desktop Project (`bi/powerbi/SecondSource.pbip`)**: Native PBIP + TMDL semantic model (5 tables) + PBIR report (`layoutOptimization: "None"`, 3 visuals including `backupSpendChart` click-to-filter on `backupPlanTable`) sourcing the 5 live `/api/bi/*` endpoints via Power Query `Web.Contents`.

## Quick Start (Clean Install via IPM)

Prerequisites: Git, Docker with Compose v2, Python 3.10+.

```bash
git clone https://github.com/himanshu748/Second-Source.git
cd Second-Source
python3 -m install
```

`install.py` performs a clean end-to-end setup:
1. Downloads and SHA-256 verifies all 17 official CrunchCo CSVs into `dataset/` (gitignored).
2. Generates local `.env` credentials if absent and starts `sco` (`containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3`).
3. Downloads the pinned IPM 0.10.11 installer on the host (SHA-256 verified), copies it into the container and installs it in `%SYS` if absent and maps it globally (`zpm "enable -map -globally"`).
4. Loads and activates `second-source` in namespace `SC` via `zpm "load /secondsource -v"` and verifies `zpm "list"`.
5. Runs `SecondSource.Setup.Install()` to load native `SC_Data.*` tables + custom backup quotes, build all 3 DeepSee cubes, configure `SecondSource Weather Service` (`CallInterval=3600`), and schedule the `DPI-I-393` purge task.
6. Builds the native IRIS BI dashboard, registers the 5 native SCO Business KPIs and launches `desk` at `http://127.0.0.1:8096`.

When it finishes, the installer prints these links:

- **Console (start here, no login):** <http://127.0.0.1:8096>
- **Native SCO dashboard:** <http://127.0.0.1:52775/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=SecondSource/Monday%20Sourcing.dashboard>
- **Management portal:** <http://127.0.0.1:52775/csp/sys/%25CSP.Portal.Home.zen?$NAMESPACE=SC>

The dashboard and the portal ask for an IRIS login. Use the `SS_USER` and `SS_KEY` values that the installer wrote to `.env` (`cat .env`).

### IPM Verification Steps

**From the public IPM registry.** `second-source` 1.0.0 is published on the InterSystems package registry ([pm.community.intersystems.com/packages/second-source](https://pm.community.intersystems.com/packages/second-source), linked from [Open Exchange](https://openexchange.intersystems.com/package/Second-Source)). On any SCO instance with IPM and internet access, in the SC namespace:

```
SC> zpm "install second-source"
SC> zpm "list"
```

Installation succeeded when the output shows `Activate SUCCESS` and `zpm "list"` lists `second-source 1.0.0`. The registry archive was checked on Dec 14, 2026: loaded on a fresh SCO CE `2026.1-1.7.3` container with IPM 0.10.11, it reached `Activate SUCCESS` and `zpm "list"` showed `second-source 1.0.0`.

Verify the installed module in `SC`:
```bash
docker compose exec -T sco iris session IRIS -U SC <<'EOF'
zpm "list"
halt
EOF
```
Expected output includes `second-source 1.0.0`.

Package and load from a `.tgz` archive locally (downloadable archive at [second-source-1.0.0.tgz](https://himanshu748.github.io/Second-Source/second-source-1.0.0.tgz); public Open Exchange registry submission is separate):
```bash
docker compose exec -T sco iris session IRIS -U SC <<'EOF'
zpm "package second-source -path /tmp/second-source-1.0.0"
zpm "load /tmp/second-source-1.0.0.tgz"
zpm "list"
halt
EOF
```

### Automated Verification

Run the tests from the checkout used for installation, before logging your own decisions. The suite replays the humidity fixture and creates a short-lived test quote. It removes its test purchase and linked issue through Docker Compose so you can repeat the checks.

```bash
python3 -m unittest tests/test_second_source.py -v
```

Verifies `/api/health` and UI, Task 1 supplier KPIs + SCO BI definitions, Task 2 FEFO next-expiring lot logic, Task 3 humidity ingestion + native `SC.Data.Issue`, Task 4 Embedded Python optimizer + exact split-order trimming + tight-budget (`$1,500 / 36h`) regression + decision commit + cumulative quote capacity enforcement, `DPI-I-393` transient TTL creation + expiration purge, Power BI PBIP/PBIR `$schema` presence, TMDL text, and live `/api/bi/*` column alignment, and the native SCO dashboard (all 6 pivots run, the plan KPI matches `/api/optimize`).

## Key API Endpoints

```bash
curl -s http://127.0.0.1:8096/api/overview | jq '.kpis'
curl -s "http://127.0.0.1:8096/api/lots/next-expiring/PART004?asOf=2026-12-11&minShelfDays=21" | jq
curl -s -X POST "http://127.0.0.1:8096/api/weather/refresh?threshold=75&simulateSpike=1" | jq
curl -s "http://127.0.0.1:8096/api/optimize?budget=8000&maxLeadHours=48&requireMoistureSafe=0" | jq '.summary'
curl -s http://127.0.0.1:8096/api/transient/status | jq
```

## Power BI Desktop (`bi/powerbi/SecondSource.pbip`)

Open `bi/powerbi/SecondSource.pbip` in Power BI Desktop on Windows while Second-Source is running on `http://127.0.0.1:8096` and click **Refresh** to load live data from `/api/bi/suppliers`, `/api/bi/recommendations`, `/api/bi/fefo-inventory`, `/api/bi/product-revenue`, and `/api/bi/humidity`.

- **Click-to-filter**: Select any backup supplier bar in `backupSpendChart` (top-right, `x=656`) to cross-filter `backupPlanTable` below to that supplier's recommended lines. `affectedOrderExposureProxyUSD` uses `summarizeBy: none` to prevent summing overlapping basket proxies.
- **Windows verification** — Power BI Desktop 2.160.1233.0 refreshed all five tables and rendered all three visuals using responses captured from SCO on Linux and replayed locally on Windows. Total emergency spend was $6,487.10. Selecting Susquehanna Artisanal Bakes narrowed six orders to two totaling $2,883.70.

## Bonus Table

| Bonus Title | Proof | Added |
| --- | --- | --- |
| Build Your Own Dataset | `data/backup_supplier_offers.csv` (24 simulated emergency backup supplier spot quotes with unit cost, rush freight, MOQ, capacity, lead time, reliability, moisture-safe packaging, and TTL rules) loaded into `SecondSource.Data.SpotQuote` and consumed by the optimizer, UI, and Power BI feeds. | + |
| Business Intelligence Visualization | [Power BI project](bi/powerbi/SecondSource.pbip) with five SCO feeds, supplier performance and backup spend charts, and an interactive order table. [Desktop verification](bi/powerbi/README.md#verification-note) covers refresh, rendering and supplier filtering on Windows using captured SCO responses. | + |
| Embedded Python | `[ Language = python ]` methods executing inside IRIS in `iris/SecondSource/Engine/Optimizer.cls`, `iris/SecondSource/Integration/WeatherService.cls`, `iris/SecondSource/Transient/Persistent.cls`, `iris/SecondSource/Setup.cls`, and `iris/SecondSource/Api.cls`. | + |
| Docker Container Usage | `compose.yaml` orchestrating official `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3` (`sco` + `desk`) with explicit IRIS production-readiness and HTTP `/api/health` healthchecks, plus `install.py` clean setup. | + |
| IPM Package Deployment | Published on the public IPM registry as [`second-source` 1.0.0](https://pm.community.intersystems.com/packages/second-source): `zpm "install second-source"` then `zpm "list"` ([install and verify](#ipm-verification-steps)). Registry archive checked on a fresh SCO CE instance (`Activate SUCCESS`). Offline copy: [second-source-1.0.0.tgz](https://himanshu748.github.io/Second-Source/second-source-1.0.0.tgz). | + |
| Online Demo | [Live app on InterSystems Developer Cloud](https://second-source.developer.iris-cloud.app/): the full SCO CE container with live weather, deployed from this repository's `Dockerfile` ([devcloud/](devcloud/)). Also a read-only interactive Monday rehearsal snapshot on GitHub Pages: [https://himanshu748.github.io/Second-Source/](https://himanshu748.github.io/Second-Source/) (real frontend + exported SCO CE `snapshot.json`, interactive optimizer/FEFO/KPIs, explicit replay-only labels and [CONTEST_DATASET_NOTICE.txt](https://himanshu748.github.io/Second-Source/CONTEST_DATASET_NOTICE.txt)). | + |
| Implement an InterSystems Community Idea | Implements `DPI-I-393` ("Transient data", https://ideas.intersystems.com/ideas/DPI-I-393): reusable `SecondSource.Transient.Persistent` base class with configurable TTL rules (`24h`, `12h`, `1h:10m`, `15s`), automatic `%OnBeforeSave` UTC expiration timestamps, scheduled `SecondSource.Transient.PurgeTask` (every 15 min), and verified expiration/purge test (`test_06_community_idea_dpi_i_393_transient_ttl`). | + |
| Find a Bug in Supply Chain Orchestrator | First bug: [#70](https://github.com/intersystems-community/sco-bug-reports/issues/70) foreign key failures answer HTTP 500. Second bug: [#71](https://github.com/intersystems-community/sco-bug-reports/issues/71) a filter on an unknown attribute returns every record. Both reproduced on a fresh SCO CE `2026.1-1.7.3` container. | + |
| Complete the Survey | Submitted the SCO contest participant questionnaire on Dec 14, 2026 with this app's Open Exchange link. | + |
| First Article | Published Dec 14, 2026: https://community.intersystems.com/post/8000-and-48-hours-emergency-backup-sourcing-intersystems-supply-chain-orchestrator | + |
| Second Article | Published Dec 14, 2026: https://community.intersystems.com/post/data-should-expire-ttl-base-class-intersystems-iris-ideas-portal-dpi-i-393 | + |
| Video | [Sam's Monday with Second-Source](docs/second-source-demo.mp4) · 3 min 11 sec, captioned: the emergency buy plan, supplier on-time, FEFO picks, the humidity issue, transient quotes (DPI-I-393) and the native SCO dashboard ([source](video/)). Also a 65-second walkthrough of all 6 tabs on SCO CE: [second-source-monday-walkthrough.mp4](https://himanshu748.github.io/Second-Source/second-source-monday-walkthrough.mp4) ([SHA256SUMS.txt](https://himanshu748.github.io/Second-Source/SHA256SUMS.txt)). | + |
