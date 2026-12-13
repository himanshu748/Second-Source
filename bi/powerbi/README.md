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

## Interactive Report Visuals

- **Left chart (`supplierOnTimeChart`)**: Primary CrunchCo supplier weighted on-time % (`SupplierPerformance`).
- **Right chart (`backupSpendChart`)**: Emergency spend by backup supplier (`BackupRecommendations.backupSupplierName` vs `BackupRecommendations.Total Emergency Spend`). **Click any backup supplier bar to cross-filter the `backupPlanTable` below** to that supplier's recommended lines.
- **Bottom table (`backupPlanTable`)**: Recommended split backup orders showing `productId`, `backupSupplierName`, `orderQuantity`, `totalCostUSD`, and `leadTimeHours`. `affectedOrderExposureProxyUSD` is configured with `summarizeBy: none` so Power BI never sums overlapping basket-level proxies.

## Verification Note

- `tests/test_second_source.py` checks JSON syntax, `$schema` field presence across PBIP/PBIR files, TMDL file text (`Web.Contents` URLs and column declarations), and live API column alignment against the running SCO CE container.
- Independent validation with Microsoft official Fabric PBIP/PBIR JSON schemas and Microsoft Analysis Services TOM (`TmdlSerializer`) was run separately by the author on the TMDL semantic model (5 tables) and PBIR report files.
- **Open disclosure:** Power BI Desktop UI rendering was not executed in this Linux verification environment (Power BI Desktop is Windows-only); reviewers on Windows can open `SecondSource.pbip` directly and click Refresh.
