# Second-Source Power BI Desktop Project (PBIP)

This folder contains a Power BI Desktop Project (`SecondSource.pbip`) using the TMDL semantic model format and PBIR report format, connecting directly to Second-Source's local SCO-backed REST endpoints via Power Query M (`Web.Contents` + `Json.Document`).

## Live SCO Data Sources

Start Second-Source locally (`python3 install.py`), then open `bi/powerbi/SecondSource.pbip` in **Power BI Desktop** (Windows, with PBIP/PBIR preview enabled) and click **Refresh**.

| Semantic Model Table | Live Local Endpoint |
| --- | --- |
| `SupplierPerformance` | `http://127.0.0.1:8096/api/bi/suppliers` |
| `BackupRecommendations` | `http://127.0.0.1:8096/api/bi/recommendations` |
| `FefoInventory` | `http://127.0.0.1:8096/api/bi/fefo-inventory` |
| `ProductRevenue` | `http://127.0.0.1:8096/api/bi/product-revenue` |
| `HumidityForecast` | `http://127.0.0.1:8096/api/bi/humidity` |

## Verification Note

- All JSON files (`SecondSource.pbip`, `definition.pbism`, `definition.pbir`, `report.json`, `pages.json`, `page.json`, and `visual.json`) and TMDL table definitions are syntactically validated in CI/automated tests (`tests/test_second_source.py`), and every Power Query M endpoint URL & column name is verified live against the running SCO CE container.
- **Open disclosure:** Power BI Desktop UI rendering was not executed in this Linux verification environment (Power BI Desktop is Windows-only); reviewers on Windows can open `SecondSource.pbip` directly and click Refresh.
