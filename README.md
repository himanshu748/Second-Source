# Second-Source

**Emergency Backup Procurement & Supplier-Switching Optimizer on InterSystems Supply Chain Orchestrator (SCO CE 2026.1-1.7.3)**

Built for the InterSystems Programming Contest — *Holiday Rush: Supply Chain* (CrunchCo Foods, Harrisburg PA). While primary suppliers stall (Prairie Crunch Snacks at 57.3% on-time, Golden Oven Bakery at 60.1% on-time), 56.7% of on-hand inventory is expired or expires within the 3-week shelf-life floor, and a winter storm pushes warehouse humidity to 91.0%, **Second-Source** turns native SCO data into an executable Monday-morning emergency procurement plan that protects **$50,011.39** in holiday gift-box revenue at **7.48x ROI** under an $8,000 spot-buy cap.

## Contest Tasks Delivered

| Task | Implementation in Second-Source |
| --- | --- |
| **1. Supplier Performance KPI** | Native `SC.Data.PurchaseOrder` / `SC.Data.SupplyShipment` facts (`SecondSource.Data.SupplierReceiptFact`), DeepSee cube `SecondSourceSupplierReliability`, and 5 registered native SCO Business KPIs (`iris/kpi-definitions.json`). |
| **2. Next-Expiring Lot API (FEFO)** | IRIS REST API `GET /secondsource/lots/next-expiring/:item` (proxied at `/api/lots/next-expiring/:item`) querying native `SC.Data.ProductInventory` with configurable `asOf` (`2026-12-11`) and `minShelfDays` (`21`), returning the earliest shippable lot plus skipped too-soon and expired lots. |
| **3. Humidity Alerts** | Interoperability Business Service `SecondSource.Integration.WeatherService` registered in `SC.Core.BP.SCDefaultProduction`; polls Open-Meteo for `LOC-WARE-001` (`40.26407, -76.79541`) with winter-storm fallback (`data/harrisburg_humidity_fallback.json`), writes transient `SecondSource.Data.HumidityReading` rows (12h TTL), rebuilds `SecondSourceHumidityRisk` cube, and raises/updates a native `SC.Data.Issue` (`SS-HUMIDITY-LOC-WARE-001`) with `issueData` safely bounded under SCO's 512-character limit. |
| **4. Warehouse Dashboard + Emergency Procurement Optimizer** | Interactive console (`web/`) backed by Embedded Python `SecondSource.Engine.Optimizer`: computes open sales-order BOM demand vs FEFO-shippable stock, ranks 24 custom backup supplier spot quotes (`data/backup_supplier_offers.csv`) under budget, lead-time, MOQ, capacity, and moisture-safe packaging constraints, and commits approved backup POs into `SecondSource.Data.BackupDecision` + native `SC.Data.Issue` (`status="workflow action triggered"`). |

## Architecture

- **InterSystems SCO CE (`sco` container)**: Official `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3` running in namespace `SC` with an explicit IRIS production-readiness healthcheck (`Ens.Director.IsProductionRunning()`).
  - **Native SCO Tables**: All 17 official CrunchCo CSVs downloaded on install via `fetch_dataset.py` (SHA-256 verified against `isc-chlangle/sc-developer-contest-setup` commit `0d839e1ef5915e6890657341d14586da55e49bfe`) and loaded into `SC_Data.*`.
  - **Custom Dataset**: `data/backup_supplier_offers.csv` (24 emergency spot quotes) loaded into transient `SecondSource.Data.SpotQuote`.
  - **DeepSee Cubes**: `SecondSourceSupplierReliability`, `SecondSourceWarehouseHealth`, `SecondSourceHumidityRisk`.
  - **Native SCO Business KPIs**: `SecondSourceSupplierOnTimePct`, `SecondSourceSupplierAvgLateDays`, `SecondSourceOpenRiskValueUSD`, `SecondSourceProductRevenueUSD`, `SecondSourceHumidityRiskHours`.
  - **Community Idea `DPI-I-393` (Transient Data)**: Reusable `SecondSource.Transient.Persistent` base class with configurable TTL rules (`24h`, `12h`, `1h:10m`, `15s`, etc.), automatic UTC expiration calculation in `%OnBeforeSave`, and `SecondSource.Transient.PurgeTask` scheduled every 15 minutes in `%SYS.Task`.
  - **IRIS REST API**: `/secondsource/*` dispatched by `SecondSource.Api` (`health`, `overview`, `lots/next-expiring/:item`, `optimize`, `decisions`, `weather/refresh`, `transient/*`, and 5 `/bi/*` feeds).
- **Web Console & API Proxy (`desk` container)**: Serves the responsive frontend (`web/index.html`, `web/app.js`, `web/styles.css`) on `http://127.0.0.1:8096`, registers native SCO KPIs on bootstrap, proxies `/api/*` to `/secondsource/*`, and includes an explicit HTTP `/api/health` Docker healthcheck.
- **Power BI Desktop Project (`bi/powerbi/SecondSource.pbip`)**: Native PBIP + TMDL semantic model + PBIR report sourcing the 5 live `/api/bi/*` JSON endpoints via Power Query `Web.Contents`.

## Quick Start (Clean Install)

Prerequisites: Docker with Compose v2, Python 3.10+.

```bash
python3 install.py
```

`install.py` performs a clean end-to-end setup:
1. Downloads and SHA-256 verifies all 17 official CrunchCo CSV files into `dataset/` (gitignored).
2. Generates a local `.env` with credentials if absent and starts `sco` (`containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3`).
3. Loads and compiles all 14 IRIS classes and 3 DeepSee cubes, loads native `SC_Data.*` tables + custom backup quotes, builds cubes, registers `SecondSource Weather Service` in `SC.Core.BP.SCDefaultProduction`, and schedules the `DPI-I-393` purge task.
4. Registers `/secondsource` REST web application and service user, registers the 5 native SCO Business KPIs, and starts `desk` on `http://127.0.0.1:8096`.

### Automated Verification

```bash
python3 -m unittest tests/test_second_source.py -v
```

Verifies `/api/health` and UI, Task 1 supplier KPIs + SCO BI definitions, Task 2 FEFO next-expiring lot logic, Task 3 humidity ingestion + native `SC.Data.Issue` creation, Task 4 Embedded Python optimizer + decision commit, `DPI-I-393` transient TTL creation + expiration purge, and Power BI PBIP JSON schemas + live `/api/bi/*` endpoint column alignment.

## Key API Endpoints

```bash
# Task 1 & 4: Full warehouse overview (suppliers, FEFO health, revenue, humidity, issues, decisions)
curl -s http://127.0.0.1:8096/api/overview | jq '.kpis'

# Task 2: Next-expiring shippable lot (FEFO, 21-day shelf-life floor as of 2026-12-11)
curl -s "http://127.0.0.1:8096/api/lots/next-expiring/PART001?asOf=2026-12-11&minShelfDays=21" | jq

# Task 3: Refresh Harrisburg warehouse humidity forecast & native SC.Data.Issue
curl -s -X POST "http://127.0.0.1:8096/api/weather/refresh?threshold=75&simulateSpike=1" | jq

# Task 4: Run Embedded Python emergency backup procurement optimizer
curl -s "http://127.0.0.1:8096/api/optimize?budget=8000&maxLeadHours=48&moistureSafe=0" | jq '.summary'

# Community Idea DPI-I-393: Inspect transient TTL status, create a short-TTL flash quote, and purge expired rows
curl -s http://127.0.0.1:8096/api/transient/status | jq
curl -s -X POST "http://127.0.0.1:8096/api/transient/demo-quote?rule=15s" | jq
curl -s -X POST http://127.0.0.1:8096/api/transient/purge | jq
```

## Power BI Desktop (`bi/powerbi/SecondSource.pbip`)

Open `bi/powerbi/SecondSource.pbip` in Power BI Desktop on Windows while Second-Source is running on `http://127.0.0.1:8096` and click **Refresh** to load live data from `/api/bi/suppliers`, `/api/bi/recommendations`, `/api/bi/fefo-inventory`, `/api/bi/product-revenue`, and `/api/bi/humidity`.

> **Verification note**: All PBIP/PBISM/PBIR JSON schemas, TMDL table definitions, and live `/api/bi/*` column contracts are validated automatically in `tests/test_second_source.py`. Power BI Desktop GUI rendering was **not** executed on Linux.

## IPM Packaging (`module.xml`)

`module.xml` at repository root defines the `second-source` ZPM/IPM module (`<Packaging>module</Packaging>`, `<SourcesRoot>iris</SourcesRoot>`, `<Resource Name="SecondSource.PKG"/>`, `/secondsource` CSP REST application, and `SecondSource.Transient.PurgeTask.EnsureScheduled` invoke).

## Technology Bonuses

| Bonus Title | Proof | Added |
| --- | --- | --- |
| Build Your Own Dataset | `data/backup_supplier_offers.csv` (24 custom emergency backup supplier spot quotes with unit cost, rush freight, MOQ, capacity, lead time, reliability, moisture-safe packaging, and TTL rules) loaded into `SecondSource.Data.SpotQuote` and used by the optimizer, UI, and Power BI feeds. | Yes |
| Business Intelligence Visualization | `bi/powerbi/SecondSource.pbip` — Power BI Desktop PBIP project with 5 TMDL semantic model tables sourcing live `/api/bi/*` endpoints via Power Query `Web.Contents` plus PBIR report definition. JSON schemas and live endpoint columns verified in `tests/test_second_source.py`; Power BI Desktop rendering unverified on Linux. | Yes |
| Embedded Python | `[ Language = python ]` methods running inside IRIS in `iris/SecondSource/Engine/Optimizer.cls`, `iris/SecondSource/Integration/WeatherService.cls`, `iris/SecondSource/Transient/Persistent.cls`, `iris/SecondSource/Setup.cls`, and `iris/SecondSource/Api.cls`. | Yes |
| Docker Container Usage | `compose.yaml` orchestrating official `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3` (`sco` + `desk`) with explicit IRIS production-readiness and HTTP `/api/health` healthchecks, plus `install.py` clean setup. | Yes |
| IPM Package Deployment | Root `module.xml` (`second-source` v1.0.0, `<SourcesRoot>iris</SourcesRoot>`, `SecondSource.PKG`, `/secondsource` REST CSPApplication, and scheduled purge invoke). | Yes |
| Online Demo | Pending verification of public read-only Monday snapshot URL. | |
| Implement an InterSystems Community Idea | Implements `DPI-I-393` ("Transient data", https://ideas.intersystems.com/ideas/DPI-I-393): reusable `SecondSource.Transient.Persistent` base class with configurable TTL rules (`24h`, `12h`, `1h:10m`, `15s`), automatic `%OnBeforeSave` expiration timestamps, scheduled `SecondSource.Transient.PurgeTask` (every 15 min), and verified expiration/purge test (`test_06_community_idea_dpi_i_393_transient_ttl`). | Yes |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article | | |
| Second Article | | |
| Video | | |
