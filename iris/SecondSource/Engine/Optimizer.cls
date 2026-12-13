/// Embedded Python decision engine for Second-Source:
///  - Task 1: Supplier on-time performance & open late exposure
///  - Task 2: Next-expiring shippable FEFO lot lookup (skipping expired & <= 21-day lots)
///  - Task 4: Warehouse KPIs (% expiring inventory, # late sales orders, revenue by product)
///  - Core Differentiator: Multi-constraint Emergency Backup Supplier Procurement Optimizer
Class SecondSource.Engine.Optimizer Extends %RegisteredObject
{

/// Task 2: Return the next-expiring shippable FEFO lot for a product, skipping expired lots
/// and lots expiring within minShelfDays (default 21 days = 3 weeks).
ClassMethod NextExpiringLot(productId As %String, asOf As %String = "2026-12-11", minShelfDays As %Integer = 21) As %String [ Language = python ]
{
    import json
    from datetime import datetime, timedelta
    import iris

    pid = (productId or "").strip().upper()
    if not pid:
        return json.dumps({"error": "Missing item/productId parameter"})

    as_of_dt = datetime.strptime((asOf or "2026-12-11")[:10], "%Y-%m-%d")
    min_days = int(minShelfDays if minShelfDays is not None else 21)
    cutoff_dt = as_of_dt + timedelta(days=min_days)

    prod_name = pid
    prod_cat = ""
    prs = iris.sql.exec(
        "SELECT name, productCategory FROM SC_Data.Product WHERE uid = ?", pid
    )
    for row in prs:
        prod_name = row[0] or pid
        prod_cat = row[1] or ""

    rs = iris.sql.exec(
        "SELECT uid, siteLocationId, quantity, quantityUom, expirationDate "
        "FROM SC_Data.ProductInventory "
        "WHERE productId = ? AND quantity > 0 "
        "ORDER BY expirationDate ASC",
        pid,
    )

    shippable = []
    skipped_too_soon = []
    skipped_expired = []

    for row in rs:
        lot_id = row[0]
        loc_id = row[1]
        qty = float(row[2] or 0)
        uom = row[3] or "Each"
        exp_raw = str(row[4] or "")
        if not exp_raw:
            continue
        exp_date_str = exp_raw[:10]
        try:
            exp_dt = datetime.strptime(exp_date_str, "%Y-%m-%d")
        except ValueError:
            continue
        days_left = (exp_dt - as_of_dt).days
        entry = {
            "lotId": lot_id,
            "locationId": loc_id,
            "productId": pid,
            "productName": prod_name,
            "quantity": round(qty, 2),
            "uom": uom,
            "expirationDate": exp_date_str,
            "daysUntilExpiration": days_left,
        }
        if exp_dt <= as_of_dt:
            entry["status"] = "expired"
            skipped_expired.append(entry)
        elif exp_dt <= cutoff_dt:
            entry["status"] = "expiring_too_soon"
            skipped_too_soon.append(entry)
        else:
            entry["status"] = "shippable"
            shippable.append(entry)

    shippable.sort(key=lambda x: x["expirationDate"])
    next_lot = shippable[0] if shippable else None

    return json.dumps(
        {
            "productId": pid,
            "productName": prod_name,
            "category": prod_cat,
            "asOf": as_of_dt.strftime("%Y-%m-%d"),
            "minShelfDays": min_days,
            "cutoffDate": cutoff_dt.strftime("%Y-%m-%d"),
            "nextExpiringShippableLot": next_lot,
            "shippableLotCount": len(shippable),
            "shippableQuantity": round(sum(x["quantity"] for x in shippable), 2),
            "skippedTooSoonCount": len(skipped_too_soon),
            "skippedTooSoonQuantity": round(sum(x["quantity"] for x in skipped_too_soon), 2),
            "skippedExpiredCount": len(skipped_expired),
            "skippedExpiredQuantity": round(sum(x["quantity"] for x in skipped_expired), 2),
            "shippableLots": shippable,
            "skippedTooSoonLots": skipped_too_soon,
            "skippedExpiredLots": skipped_expired,
        }
    )
}

/// Core Embedded Python Emergency Backup Supplier Procurement Optimizer.
/// Combines native SCO inventory, open sales-order BOM demand, primary supplier reliability,
/// humidity alerts, and active DPI-I-393 transient SpotQuotes to recommend optimal split backup POs.
ClassMethod Optimize(budgetCapUSD As %Numeric = 8000, maxLeadHours As %Integer = 48, requireMoistureSafe As %Boolean = 0, asOf As %String = "2026-12-11") As %String [ Language = python ]
{
    import json
    from collections import defaultdict
    from datetime import datetime, timedelta, timezone
    import iris

    budget_cap = float(budgetCapUSD if budgetCapUSD is not None else 8000)
    max_lead = int(maxLeadHours if maxLeadHours is not None else 48)
    moisture_req = bool(int(requireMoistureSafe or 0))
    as_of_dt = datetime.strptime((asOf or "2026-12-11")[:10], "%Y-%m-%d")
    cutoff_dt = as_of_dt + timedelta(days=21)
    now_utc = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")

    # 1. Product catalog
    products = {}
    for row in iris.sql.exec("SELECT uid, name, type, productCategory, productFamily FROM SC_Data.Product"):
        products[row[0]] = {
            "id": row[0],
            "name": row[1] or row[0],
            "type": row[2] or "",
            "category": row[3] or "",
            "family": row[4] or "",
        }

    # 2. Primary supplier reliability from SupplierReceiptFact
    sup_otd = {}
    for row in iris.sql.exec(
        "SELECT SupplierId, SupplierName, SUM(IsDelivered), SUM(IsOnTime), SUM(IsLate), "
        "SUM(IsOpenPastDue), SUM(DelayDays), SUM(OpenRiskValueUSD) "
        "FROM SecondSource_Data.SupplierReceiptFact GROUP BY SupplierId, SupplierName"
    ):
        deliv = int(row[2] or 0)
        ontime = int(row[3] or 0)
        late = int(row[4] or 0)
        sup_otd[row[0]] = {
            "supplierId": row[0],
            "supplierName": row[1] or row[0],
            "delivered": deliv,
            "onTime": ontime,
            "late": late,
            "onTimePct": round(100.0 * ontime / deliv, 1) if deliv else 0.0,
            "avgLateDays": round(float(row[6] or 0) / late, 1) if late else 0.0,
            "openPastDue": int(row[5] or 0),
            "openRiskUSD": round(float(row[7] or 0), 2),
        }

    # 3. FEFO shippable stock per part
    shippable_qty = defaultdict(float)
    expiring_qty = defaultdict(float)
    expired_qty = defaultdict(float)
    for row in iris.sql.exec("SELECT productId, quantity, expirationDate FROM SC_Data.ProductInventory WHERE quantity > 0"):
        pid = row[0]
        qty = float(row[1] or 0)
        exp_raw = str(row[2] or "")[:10]
        if not exp_raw:
            continue
        exp_dt = datetime.strptime(exp_raw, "%Y-%m-%d")
        if exp_dt <= as_of_dt:
            expired_qty[pid] += qty
        elif exp_dt <= cutoff_dt:
            expiring_qty[pid] += qty
        else:
            shippable_qty[pid] += qty

    # 4. Open sales order demand & unit basket revenue
    open_basket_qty = defaultdict(float)
    open_basket_rev = defaultdict(float)
    for row in iris.sql.exec(
        "SELECT ProductId, SUM(Quantity), SUM(LineRevenueUSD) "
        "FROM SecondSource_Data.WarehouseOrderFact "
        "WHERE OrderStatus = 'Open' GROUP BY ProductId"
    ):
        open_basket_qty[row[0]] = float(row[1] or 0)
        open_basket_rev[row[0]] = float(row[2] or 0)

    # 5. BOM mapping: primary components -> baskets & revenue per component unit
    bom_part_demand = defaultdict(float)
    part_baskets = defaultdict(list)
    part_rev_per_unit = defaultdict(float)
    for row in iris.sql.exec(
        "SELECT productId, itemId, quantity, isAlternate FROM SC_Data.BOM"
    ):
        basket_id, part_id, bqty, is_alt = row[0], row[1], float(row[2] or 0), str(row[3] or "")
        if is_alt.upper() in ("YES", "TRUE", "1") or bqty <= 0:
            continue
        b_open = open_basket_qty.get(basket_id, 0.0)
        if b_open <= 0:
            continue
        need = b_open * bqty
        bom_part_demand[part_id] += need
        unit_basket_price = open_basket_rev[basket_id] / b_open if b_open else 0.0
        rev_per_part = unit_basket_price / bqty
        part_rev_per_unit[part_id] = max(part_rev_per_unit[part_id], rev_per_part)
        part_baskets[part_id].append(
            {
                "basketId": basket_id,
                "basketName": products.get(basket_id, {}).get("name", basket_id),
                "openBaskets": int(round(b_open)),
                "qtyPerBasket": bqty,
                "basketUnitRevUSD": round(unit_basket_price, 2),
            }
        )

    # 6. Inventory lower thresholds (safety buffer)
    lower_thresh = {}
    for row in iris.sql.exec("SELECT productId, quantityLowerThreshold FROM SC_Data.InventoryThreshold"):
        lower_thresh[row[0]] = float(row[1] or 0)

    # 7. Primary PO unit prices & open past-due PO qty per part
    primary_unit_cost = {}
    for row in iris.sql.exec(
        "SELECT productId, AVG(value / NULLIF(quantity, 0)) FROM SC_Data.PurchaseOrderLine GROUP BY productId"
    ):
        if row[1] is not None:
            primary_unit_cost[row[0]] = round(float(row[1]), 2)

    # 8. Active non-expired transient backup quotes (DPI-I-393)
    quotes_by_part = defaultdict(list)
    qrs = iris.sql.exec(
        "SELECT QuoteId, BackupSupplierId, BackupSupplierName, Region, ProductId, ProductName, "
        "UnitPriceUSD, RushFreightUSD, MoqUnits, MaxCapacityUnits, LeadTimeHours, ReliabilityPct, "
        "MoistureSafePack, TransientRule, ExpiresAtUTC, ContactChannel "
        "FROM SecondSource_Data.SpotQuote "
        "WHERE ExpiresAtUTC IS NULL OR ExpiresAtUTC > ?",
        now_utc,
    )
    total_active_quotes = 0
    for row in qrs:
        total_active_quotes += 1
        q = {
            "quoteId": row[0],
            "backupSupplierId": row[1],
            "backupSupplierName": row[2],
            "region": row[3],
            "productId": row[4],
            "productName": row[5],
            "unitPriceUSD": float(row[6] or 0),
            "rushFreightUSD": float(row[7] or 0),
            "moqUnits": int(row[8] or 0),
            "maxCapacityUnits": int(row[9] or 0),
            "leadTimeHours": int(row[10] or 0),
            "reliabilityPct": float(row[11] or 0),
            "moistureSafePack": bool(row[12]),
            "transientRule": row[13] or "24h",
            "expiresAtUTC": str(row[14] or ""),
            "contactChannel": row[15] or "",
        }
        quotes_by_part[q["productId"]].append(q)

    # 8b. Subtract already-committed backup decisions (shortfalls, cumulative quote capacity, and budget spent)
    committed_by_part = defaultdict(float)
    committed_by_quote = defaultdict(int)
    committed_spend = 0.0
    for row in iris.sql.exec(
        "SELECT ProductId, QuoteId, SUM(OrderQuantity), SUM(TotalCostUSD) FROM SecondSource_Data.BackupDecision "
        "WHERE Status = 'Committed' GROUP BY ProductId, QuoteId"
    ):
        qty_c = float(row[2] or 0)
        committed_by_part[row[0]] += qty_c
        committed_by_quote[row[1]] += int(round(qty_c))
        committed_spend = round(committed_spend + float(row[3] or 0), 2)

    for part_id, qlist in quotes_by_part.items():
        for q in qlist:
            q["remainingCapacityUnits"] = max(0, q["maxCapacityUnits"] - committed_by_quote.get(q["quoteId"], 0))

    # Moisture-sensitive families (soft goods / cookies / candy canes)
    moisture_sensitive_families = {"Cookies", "Peppermint", "Baked"}

    # 9. Compute component shortages (greedy heuristic: rank active quotes by reliability-adjusted unit cost)
    shortages = []
    for part_id, demand in sorted(bom_part_demand.items()):
        ship = shippable_qty.get(part_id, 0.0)
        committed = committed_by_part.get(part_id, 0.0)
        effective_supply = ship + committed
        acute_gap = max(0.0, demand - effective_supply)
        thresh = lower_thresh.get(part_id, 0.0)
        buffer_gap = max(0.0, thresh - effective_supply)
        target_gap = int(round(acute_gap))
        severity = "critical" if acute_gap > 0 else ("buffer" if buffer_gap > 0 else "healthy")
        if acute_gap <= 0 and buffer_gap <= 0:
            continue
        if acute_gap <= 0:
            target_gap = int(round(min(buffer_gap, max(demand * 0.5, 50))))
        pinfo = products.get(part_id, {"name": part_id, "family": "", "category": ""})
        is_moisture_sensitive = (
            pinfo.get("family", "") in moisture_sensitive_families
            or pinfo.get("category", "") in {"Cookies", "Candy"}
        )
        shortages.append(
            {
                "productId": part_id,
                "productName": pinfo.get("name", part_id),
                "category": pinfo.get("category", ""),
                "moistureSensitive": is_moisture_sensitive,
                "severity": severity,
                "openOrderDemand": int(round(demand)),
                "fefoShippable": int(round(ship)),
                "committedBackupUnits": int(round(committed)),
                "expiringTooSoon": int(round(expiring_qty.get(part_id, 0.0))),
                "alreadyExpired": int(round(expired_qty.get(part_id, 0.0))),
                "lowerThreshold": int(round(thresh)),
                "acuteShortfallUnits": int(round(acute_gap)),
                "targetOrderUnits": target_gap,
                "primaryUnitCostUSD": primary_unit_cost.get(part_id, 0.0),
                "maxBasketPriceProxyUSD": round(part_rev_per_unit.get(part_id, 0.0), 2),
                "impactedBaskets": part_baskets.get(part_id, []),
            }
        )

    # Sort critical acute shortfalls first, then by non-additive exposure proxy
    shortages.sort(
        key=lambda s: (0 if s["severity"] == "critical" else 1, -s["maxBasketPriceProxyUSD"] * s["targetOrderUnits"])
    )

    # 10. Greedy split-order allocation under remaining budget, lead-time, and moisture constraints
    remaining_budget = round(max(0.0, budget_cap - committed_spend), 2)
    recommendations = []
    total_spend = 0.0
    total_premium = 0.0
    total_rev_protected = 0.0
    total_units_ordered = 0
    total_acute_shortfall = sum(s["acuteShortfallUnits"] for s in shortages)
    acute_covered = 0

    for sh in shortages:
        need = sh["targetOrderUnits"]
        if need <= 0 or remaining_budget <= 0:
            sh["coveredUnits"] = 0
            sh["uncoveredUnits"] = need
            continue

        candidates = []
        for q in quotes_by_part.get(sh["productId"], []):
            if q["leadTimeHours"] > max_lead:
                continue
            if moisture_req and sh["moistureSensitive"] and not q["moistureSafePack"]:
                continue
            rem_cap = q.get("remainingCapacityUnits", q["maxCapacityUnits"])
            if rem_cap < q["moqUnits"]:
                continue
            # Effective landed unit cost at expected order size
            est_qty = min(need, rem_cap)
            if est_qty < q["moqUnits"]:
                est_qty = q["moqUnits"]
            eff_cost = q["unitPriceUSD"] + (q["rushFreightUSD"] / max(est_qty, 1))
            # Prefer reliable, fast, cost-effective backup vendors
            score = eff_cost / max(q["reliabilityPct"] / 100.0, 0.5)
            candidates.append((score, eff_cost, q))

        candidates.sort(key=lambda x: x[0])
        covered = 0
        part_recs = []

        for _, _, q in candidates:
            still_needed = need - covered
            if still_needed <= 0:
                break
            rem_cap = q.get("remainingCapacityUnits", q["maxCapacityUnits"])
            if rem_cap < q["moqUnits"]:
                continue

            # Avoid split-order MOQ overbuy: if still_needed < q.moqUnits, trim prior quote for this part
            # ONLY if it stays >= its own MOQ AND remaining budget + trim savings can afford this quote's MOQ.
            if still_needed < q["moqUnits"] and part_recs:
                trim = q["moqUnits"] - still_needed
                prev_rec, prev_q = part_recs[-1]
                if prev_rec["orderQuantity"] - trim >= prev_q["moqUnits"]:
                    new_prev_qty = prev_rec["orderQuantity"] - trim
                    new_prev_cost = round(new_prev_qty * prev_q["unitPriceUSD"] + prev_q["rushFreightUSD"], 2)
                    cost_diff = round(prev_rec["totalCostUSD"] - new_prev_cost, 2)
                    next_moq_cost = round(q["moqUnits"] * q["unitPriceUSD"] + q["rushFreightUSD"], 2)
                    if round(remaining_budget + cost_diff, 2) >= next_moq_cost:
                        new_prev_base = round(new_prev_qty * sh["primaryUnitCostUSD"], 2)
                        new_prev_prem = round(max(0.0, new_prev_cost - new_prev_base), 2)
                        new_prev_proxy = round(new_prev_qty * sh["maxBasketPriceProxyUSD"], 2)

                        prem_diff = round(prev_rec["emergencyPremiumUSD"] - new_prev_prem, 2)
                        proxy_diff = round(prev_rec["affectedOrderExposureProxyUSD"] - new_prev_proxy, 2)

                        remaining_budget = round(remaining_budget + cost_diff, 2)
                        total_spend = round(total_spend - cost_diff, 2)
                        total_premium = round(total_premium - prem_diff, 2)
                        total_rev_protected = round(total_rev_protected - proxy_diff, 2)
                        total_units_ordered -= trim
                        covered -= trim

                        prev_rec["orderQuantity"] = new_prev_qty
                        prev_rec["usefulUnitsCovered"] = new_prev_qty
                        prev_rec["totalCostUSD"] = new_prev_cost
                        prev_rec["emergencyPremiumUSD"] = new_prev_prem
                        prev_rec["affectedOrderExposureProxyUSD"] = new_prev_proxy
                        still_needed = need - covered

            rem_cents = int(round((remaining_budget - q["rushFreightUSD"]) * 100))
            unit_cents = int(round(q["unitPriceUSD"] * 100))
            max_affordable = (rem_cents // unit_cents) if (rem_cents >= 0 and unit_cents > 0) else 0
            if max_affordable < q["moqUnits"]:
                continue
            desired = min(still_needed, rem_cap)
            if desired < q["moqUnits"]:
                desired = min(q["moqUnits"], rem_cap)
            qty = min(desired, max_affordable)
            if qty < q["moqUnits"]:
                continue

            line_cost = round(qty * q["unitPriceUSD"] + q["rushFreightUSD"], 2)
            base_cost = round(qty * sh["primaryUnitCostUSD"], 2)
            premium = round(max(0.0, line_cost - base_cost), 2)
            effective_useful = min(qty, still_needed)
            exposure_proxy = round(effective_useful * sh["maxBasketPriceProxyUSD"], 2)

            remaining_budget = round(remaining_budget - line_cost, 2)
            total_spend = round(total_spend + line_cost, 2)
            total_premium = round(total_premium + premium, 2)
            total_rev_protected = round(total_rev_protected + exposure_proxy, 2)
            total_units_ordered += qty
            covered += effective_useful

            rec_obj = {
                "quoteId": q["quoteId"],
                "productId": sh["productId"],
                "productName": sh["productName"],
                "severity": sh["severity"],
                "backupSupplierId": q["backupSupplierId"],
                "backupSupplierName": q["backupSupplierName"],
                "region": q["region"],
                "orderQuantity": qty,
                "usefulUnitsCovered": effective_useful,
                "unitPriceUSD": q["unitPriceUSD"],
                "primaryUnitCostUSD": sh["primaryUnitCostUSD"],
                "rushFreightUSD": q["rushFreightUSD"],
                "totalCostUSD": line_cost,
                "emergencyPremiumUSD": premium,
                "affectedOrderExposureProxyUSD": exposure_proxy,
                "leadTimeHours": q["leadTimeHours"],
                "reliabilityPct": q["reliabilityPct"],
                "moistureSafePack": q["moistureSafePack"],
                "quoteExpiresAtUTC": q["expiresAtUTC"],
                "contactChannel": q["contactChannel"],
            }
            recommendations.append(rec_obj)
            part_recs.append((rec_obj, q))

        sh["coveredUnits"] = covered
        sh["uncoveredUnits"] = max(0, need - covered)
        if sh["severity"] == "critical":
            acute_covered += min(covered, sh["acuteShortfallUnits"])

    coverage_pct = (
        round(100.0 * acute_covered / total_acute_shortfall, 1)
        if total_acute_shortfall > 0
        else 100.0
    )
    max_selected_lead = max((r["leadTimeHours"] for r in recommendations), default=0)
    avg_selected_lead = (
        round(sum(r["leadTimeHours"] for r in recommendations) / len(recommendations), 1)
        if recommendations
        else 0.0
    )

    return json.dumps(
        {
            "parameters": {
                "budgetCapUSD": budget_cap,
                "maxLeadHours": max_lead,
                "requireMoistureSafe": moisture_req,
                "asOf": as_of_dt.strftime("%Y-%m-%d"),
            },
            "summary": {
                "activeQuotesEvaluated": total_active_quotes,
                "recommendationsCount": len(recommendations),
                "totalUnitsOrdered": total_units_ordered,
                "totalEmergencySpendUSD": total_spend,
                "committedSpendUSD": committed_spend,
                "remainingBudgetUSD": round(remaining_budget, 2),
                "emergencyPremiumUSD": total_premium,
                "maxSelectedLeadHours": max_selected_lead,
                "avgSelectedLeadHours": avg_selected_lead,
                "affectedOrderExposureProxyUSD": total_rev_protected,
                "acuteShortfallUnits": total_acute_shortfall,
                "acuteShortfallCoveredUnits": acute_covered,
                "acuteCoveragePct": coverage_pct,
                "methodologyNote": (
                    "Greedy heuristic ranking active simulated spot quotes (data/backup_supplier_offers.csv) "
                    "by reliability-adjusted landed unit cost under budget, lead-time, MOQ, capacity, and "
                    "moisture-safe constraints. Affected order exposure is a non-additive max-basket-price "
                    "proxy per short part (may overlap across multi-part baskets), not realized revenue or ROI. "
                    "Committing logs an internal BackupDecision and native SC.Data.Issue; no external supplier PO is issued."
                ),
            },
            "shortages": shortages,
            "recommendations": recommendations,
        }
    )
}

/// Commit a recommended backup purchase order into IRIS (SecondSource.Data.BackupDecision)
/// and optionally log a native SC.Data.Issue procurement action trail.
ClassMethod CommitDecision(payloadJson As %String) As %String [ Language = python ]
{
    import json
    from datetime import datetime, timezone
    import uuid
    import iris

    data = json.loads(payloadJson or "{}")
    quote_id = str(data.get("quoteId") or "").strip()
    qty = int(data.get("orderQuantity") or 0)
    if not quote_id or qty <= 0:
        return json.dumps({"error": "quoteId and positive orderQuantity are required"})

    q_id = None
    st_q = iris.sql.prepare("SELECT ID FROM SecondSource_Data.SpotQuote WHERE QuoteId = ?")
    for row in st_q.execute(quote_id):
        q_id = row[0]
        break
    q = iris.cls("SecondSource.Data.SpotQuote")._OpenId(q_id) if q_id else None
    if q is None:
        return json.dumps({"error": f"Active SpotQuote {quote_id} not found (may have expired)"})

    now_str = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    if q.ExpiresAtUTC and str(q.ExpiresAtUTC) <= now_str:
        return json.dumps({"error": f"SpotQuote {quote_id} expired at {q.ExpiresAtUTC}"})

    # Enforce MOQ and cumulative quote capacity across multiple approvals
    if qty < int(q.MoqUnits):
        return json.dumps({"error": f"Order quantity {qty} is below quote MOQ ({int(q.MoqUnits)})"})
    already_committed = 0
    st_cap = iris.sql.prepare(
        "SELECT COALESCE(SUM(OrderQuantity), 0) FROM SecondSource_Data.BackupDecision "
        "WHERE QuoteId = ? AND Status = 'Committed'"
    )
    for row in st_cap.execute(quote_id):
        already_committed = int(float(row[0] or 0))
    remaining_cap = int(q.MaxCapacityUnits) - already_committed
    if qty > remaining_cap:
        return json.dumps(
            {
                "error": (
                    f"Quote {quote_id} has only {max(0, remaining_cap)} remaining capacity "
                    f"(max {int(q.MaxCapacityUnits)}, already committed {already_committed})"
                )
            }
        )

    total_cost = round(qty * float(q.UnitPriceUSD) + float(q.RushFreightUSD), 2)
    rev_protected = round(
        float(data.get("affectedOrderExposureProxyUSD") or data.get("revenueProtectedUSD") or 0), 2
    )
    dec_id = "SS-PO-" + uuid.uuid4().hex[:8].upper()

    # Log native SC.Data.Issue tracking the expedited backup PO
    issue_uid = f"SS-BACKUP-{dec_id}"
    issue = iris.cls("SC.Data.Issue")._New()
    issue.uid = issue_uid
    issue.description = (
        f"Emergency backup PO {dec_id}: {qty} x {q.ProductId} from {q.BackupSupplierName} "
        f"(${total_cost:,.2f}, ETA {int(q.LeadTimeHours)}h)"
    )
    issue.issueCategory = "EmergencyProcurement"
    issue.impactedObjectType = "Product"
    issue.impactedObjectId = q.ProductId
    issue.source = "SecondSource.Engine.Optimizer"
    issue.severity = 2
    issue.status = "workflow action triggered"
    compact = json.dumps(
        {
            "dec": dec_id,
            "q": quote_id,
            "sup": q.BackupSupplierId,
            "prod": q.ProductId,
            "qty": qty,
            "cost": total_cost,
            "rev": rev_protected,
        },
        separators=(",", ":"),
    )
    issue.issueData = compact[:500]
    sc_i = issue._Save()
    if iris.system.Status.IsError(sc_i):
        raise RuntimeError(iris.system.Status.GetErrorText(sc_i))

    dec = iris.cls("SecondSource.Data.BackupDecision")._New()
    dec.DecisionId = dec_id
    dec.CreatedAtUTC = now_str
    dec.QuoteId = quote_id
    dec.BackupSupplierId = q.BackupSupplierId
    dec.BackupSupplierName = q.BackupSupplierName
    dec.ProductId = q.ProductId
    dec.ProductName = q.ProductName
    dec.OrderQuantity = qty
    dec.TotalCostUSD = total_cost
    dec.RevenueProtectedUSD = rev_protected
    dec.LeadTimeHours = int(q.LeadTimeHours)
    dec.MoistureSafePack = 1 if q.MoistureSafePack else 0
    dec.LinkedIssueId = issue_uid
    dec.Status = "Committed"
    dec.Notes = str(data.get("notes") or "Approved via Second-Source Monday morning console")[:390]
    sc_d = dec._Save()
    if iris.system.Status.IsError(sc_d):
        raise RuntimeError(iris.system.Status.GetErrorText(sc_d))

    return json.dumps(
        {
            "decisionId": dec_id,
            "createdAtUTC": now_str,
            "quoteId": quote_id,
            "backupSupplierId": q.BackupSupplierId,
            "backupSupplierName": q.BackupSupplierName,
            "productId": q.ProductId,
            "productName": q.ProductName,
            "orderQuantity": qty,
            "totalCostUSD": total_cost,
            "revenueProtectedUSD": rev_protected,
            "leadTimeHours": int(q.LeadTimeHours),
            "moistureSafePack": bool(q.MoistureSafePack),
            "linkedIssueId": issue_uid,
            "status": "Committed",
        }
    )
}

/// Task 4 & Task 1: Aggregate warehouse dashboard overview directly from native SCO tables,
/// analytical facts, transient humidity readings, and SCO issues.
ClassMethod WarehouseOverview(asOf As %String = "2026-12-11") As %String [ Language = python ]
{
    import json
    from datetime import datetime, timedelta, timezone
    import iris

    as_of_dt = datetime.strptime((asOf or "2026-12-11")[:10], "%Y-%m-%d")
    cutoff_dt = as_of_dt + timedelta(days=21)
    now_utc = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")

    # 1. Inventory expiration metrics (% expiring or already expired)
    total_units = 0.0
    expiring_units = 0.0
    expired_units = 0.0
    shippable_units = 0.0
    inv_by_part = {}
    prod_names = {}
    for row in iris.sql.exec("SELECT uid, name, productCategory FROM SC_Data.Product"):
        prod_names[row[0]] = (row[1] or row[0], row[2] or "")

    for row in iris.sql.exec("SELECT productId, quantity, expirationDate FROM SC_Data.ProductInventory WHERE quantity > 0"):
        pid = row[0]
        qty = float(row[1] or 0)
        exp_str = str(row[2] or "")[:10]
        if not exp_str:
            continue
        exp_dt = datetime.strptime(exp_str, "%Y-%m-%d")
        total_units += qty
        entry = inv_by_part.setdefault(
            pid,
            {
                "productId": pid,
                "productName": prod_names.get(pid, (pid, ""))[0],
                "category": prod_names.get(pid, (pid, ""))[1],
                "shippableUnits": 0.0,
                "tooSoonUnits": 0.0,
                "expiredUnits": 0.0,
                "nextShippableExpDate": None,
            },
        )
        if exp_dt <= as_of_dt:
            expired_units += qty
            entry["expiredUnits"] += qty
        elif exp_dt <= cutoff_dt:
            expiring_units += qty
            entry["tooSoonUnits"] += qty
        else:
            shippable_units += qty
            entry["shippableUnits"] += qty
            if entry["nextShippableExpDate"] is None or exp_str < entry["nextShippableExpDate"]:
                entry["nextShippableExpDate"] = exp_str

    expiring_pct = round(100.0 * (expiring_units + expired_units) / total_units, 1) if total_units else 0.0

    # 2. Late sales orders (open orders where committedDeliveryDate > requestedDeliveryDate)
    late_sales_orders = 0
    open_sales_orders = 0
    total_sales_orders = 0
    for row in iris.sql.exec(
        "SELECT orderStatus, requestedDeliveryDate, committedDeliveryDate FROM SC_Data.SalesOrder"
    ):
        total_sales_orders += 1
        status = str(row[0] or "")
        req = str(row[1] or "")[:10]
        com = str(row[2] or "")[:10]
        if status == "Open":
            open_sales_orders += 1
            if req and com and com > req:
                late_sales_orders += 1

    # 3. Revenue by product (all orders + open orders)
    revenue_by_product = []
    total_revenue = 0.0
    for row in iris.sql.exec(
        "SELECT ProductId, ProductName, ProductFamily, "
        "SUM(LineRevenueUSD), SUM(Quantity), "
        "SUM(CASE WHEN OrderStatus = 'Open' THEN LineRevenueUSD ELSE 0 END), "
        "SUM(CASE WHEN OrderStatus = 'Open' THEN Quantity ELSE 0 END), "
        "SUM(IsLateSalesOrder) "
        "FROM SecondSource_Data.WarehouseOrderFact "
        "GROUP BY ProductId, ProductName, ProductFamily "
        "ORDER BY SUM(LineRevenueUSD) DESC"
    ):
        rev = round(float(row[3] or 0), 2)
        total_revenue = round(total_revenue + rev, 2)
        revenue_by_product.append(
            {
                "productId": row[0],
                "productName": row[1],
                "family": row[2],
                "totalRevenueUSD": rev,
                "totalUnits": int(round(float(row[4] or 0))),
                "openRevenueUSD": round(float(row[5] or 0), 2),
                "openUnits": int(round(float(row[6] or 0))),
                "lateOrderLines": int(row[7] or 0),
            }
        )

    # 4. Supplier performance summary
    suppliers = []
    tot_deliv = 0
    tot_ontime = 0
    for row in iris.sql.exec(
        "SELECT SupplierId, SupplierName, SupplierType, COUNT(*), SUM(IsDelivered), "
        "SUM(IsOnTime), SUM(IsLate), SUM(IsOpenPastDue), SUM(DelayDays), SUM(OpenRiskValueUSD) "
        "FROM SecondSource_Data.SupplierReceiptFact "
        "GROUP BY SupplierId, SupplierName, SupplierType "
        "ORDER BY SupplierId ASC"
    ):
        deliv = int(row[4] or 0)
        ontime = int(row[5] or 0)
        late = int(row[6] or 0)
        tot_deliv += deliv
        tot_ontime += ontime
        suppliers.append(
            {
                "supplierId": row[0],
                "supplierName": row[1],
                "supplierType": row[2],
                "totalPOs": int(row[3] or 0),
                "deliveredPOs": deliv,
                "onTimePOs": ontime,
                "latePOs": late,
                "onTimePct": round(100.0 * ontime / deliv, 1) if deliv else 0.0,
                "avgLateDays": round(float(row[8] or 0) / late, 1) if late else 0.0,
                "openPastDuePOs": int(row[7] or 0),
                "openRiskValueUSD": round(float(row[9] or 0), 2),
            }
        )
    overall_otd = round(100.0 * tot_ontime / tot_deliv, 1) if tot_deliv else 0.0

    # 5. Humidity readings & SCO Issues
    humidity_rows = []
    high_risk_hours = 0
    peak_rh = 0.0
    weather_source = ""
    for row in iris.sql.exec(
        "SELECT LocationId, ForecastHourUTC, RelativeHumidityPct, TemperatureC, IsHighRisk, DataSource, ExpiresAtUTC "
        "FROM SecondSource_Data.HumidityReading ORDER BY ForecastHourUTC ASC"
    ):
        rh = float(row[2] or 0)
        is_hr = bool(row[4])
        if is_hr:
            high_risk_hours += 1
        if rh > peak_rh:
            peak_rh = rh
        weather_source = row[5] or weather_source
        humidity_rows.append(
            {
                "locationId": row[0],
                "forecastHourUTC": row[1],
                "relativeHumidityPct": round(rh, 1),
                "temperatureC": round(float(row[3] or 0), 1),
                "isHighRisk": is_hr,
                "source": row[5],
                "expiresAtUTC": str(row[6] or ""),
            }
        )

    issues = []
    for row in iris.sql.exec(
        "SELECT uid, description, issueCategory, impactedObjectType, impactedObjectId, severity, status, source, issueData "
        "FROM SC_Data.Issue ORDER BY ID DESC"
    ):
        issues.append(
            {
                "uid": row[0],
                "description": row[1],
                "category": row[2],
                "impactedObjectType": row[3],
                "impactedObjectId": row[4],
                "severity": int(row[5] or 0),
                "status": row[6],
                "source": row[7],
                "issueData": row[8],
            }
        )

    # 6. Committed backup PO decisions
    decisions = []
    for row in iris.sql.exec(
        "SELECT DecisionId, CreatedAtUTC, QuoteId, BackupSupplierId, BackupSupplierName, "
        "ProductId, ProductName, OrderQuantity, TotalCostUSD, RevenueProtectedUSD, "
        "LeadTimeHours, MoistureSafePack, LinkedIssueId, Status, Notes "
        "FROM SecondSource_Data.BackupDecision ORDER BY ID DESC"
    ):
        decisions.append(
            {
                "decisionId": row[0],
                "createdAtUTC": str(row[1] or ""),
                "quoteId": row[2],
                "backupSupplierId": row[3],
                "backupSupplierName": row[4],
                "productId": row[5],
                "productName": row[6],
                "orderQuantity": int(row[7] or 0),
                "totalCostUSD": round(float(row[8] or 0), 2),
                "revenueProtectedUSD": round(float(row[9] or 0), 2),
                "leadTimeHours": int(row[10] or 0),
                "moistureSafePack": bool(row[11]),
                "linkedIssueId": row[12],
                "status": row[13],
                "notes": row[14],
            }
        )

    # 7. Transient TTL stats (DPI-I-393)
    active_quotes = 0
    expired_quotes = 0
    for row in iris.sql.exec("SELECT ExpiresAtUTC FROM SecondSource_Data.SpotQuote"):
        if row[0] and str(row[0]) <= now_utc:
            expired_quotes += 1
        else:
            active_quotes += 1

    return json.dumps(
        {
            "asOf": as_of_dt.strftime("%Y-%m-%d"),
            "kpis": {
                "overallSupplierOnTimePct": overall_otd,
                "expiringInventoryPct": expiring_pct,
                "expiringOrExpiredUnits": int(round(expiring_units + expired_units)),
                "shippableUnits": int(round(shippable_units)),
                "totalInventoryUnits": int(round(total_units)),
                "lateSalesOrders": late_sales_orders,
                "openSalesOrders": open_sales_orders,
                "totalSalesOrders": total_sales_orders,
                "totalRevenueUSD": total_revenue,
                "humidityHighRiskHours": high_risk_hours,
                "peakHumidityPct": round(peak_rh, 1),
                "openIssuesCount": len([i for i in issues if i["status"] != "closed"]),
                "committedBackupOrders": len(decisions),
                "activeTransientQuotes": active_quotes,
                "expiredTransientQuotesPendingPurge": expired_quotes,
            },
            "suppliers": suppliers,
            "revenueByProduct": revenue_by_product,
            "inventoryHealth": sorted(inv_by_part.values(), key=lambda x: x["productId"]),
            "humidity": {
                "locationId": "LOC-WARE-001",
                "locationName": "CrunchCo Distribution Center (Harrisburg, PA)",
                "source": weather_source,
                "highRiskHours": high_risk_hours,
                "peakHumidityPct": round(peak_rh, 1),
                "readings": humidity_rows,
            },
            "issues": issues,
            "decisions": decisions,
        }
    )
}

}
