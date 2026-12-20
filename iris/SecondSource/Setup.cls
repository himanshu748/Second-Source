/// Clean installer & Embedded Python data loader for Second-Source on SCO CE 2026.1-1.7.3.
/// Loads the 17 official CrunchCo CSVs into native SC.Data.* tables, loads the custom
/// backup_supplier_offers.csv dataset into DPI-I-393 transient SpotQuotes, builds all
/// DeepSee Analytics cubes, registers the WeatherService in SCDefaultProduction, and
/// schedules the DPI-I-393 PurgeTask.
Class SecondSource.Setup Extends %RegisteredObject
{

ClassMethod LoadData() [ Language = python ]
{
    import csv
    from collections import defaultdict
    from datetime import datetime
    from pathlib import Path
    import iris

    dataset_dir = Path("/secondsource/dataset")
    custom_dir = Path("/secondsource/data")
    if not (dataset_dir / "products.csv").exists():
        raise FileNotFoundError(
            f"Official CrunchCo dataset not found in {dataset_dir}. Run fetch_dataset.py first."
        )

    def read_csv(path):
        with path.open(encoding="utf-8-sig", newline="") as f:
            return list(csv.DictReader(f))

    def norm_date(val):
        s = (val or "").strip()
        if not s:
            return ""
        if len(s) >= 19:
            return s[:19]
        if len(s) == 10:
            return s + " 00:00:00"
        return s

    def fnum(val):
        s = (val or "").strip()
        return float(s) if s else 0.0

    # Clear existing CrunchCo & Second-Source fact data for clean idempotent load
    for tbl in [
        "SC_Data.SupplyShipmentLine",
        "SC_Data.SupplyShipment",
        "SC_Data.SalesShipmentLine",
        "SC_Data.SalesShipment",
        "SC_Data.PurchaseOrderLine",
        "SC_Data.PurchaseOrder",
        "SC_Data.SalesOrderLine",
        "SC_Data.SalesOrder",
        "SC_Data.ProductInventory",
        "SC_Data.InventoryThreshold",
        "SC_Data.DemandPlan",
        "SC_Data.BOM",
        "SC_Data.Product",
        "SC_Data.Supplier",
        "SC_Data.Customer",
        "SC_Data.Carrier",
        "SC_Data.Location",
        "SecondSource_Data.SupplierReceiptFact",
        "SecondSource_Data.WarehouseOrderFact",
        "SecondSource_Data.SpotQuote",
    ]:
        try:
            iris.sql.exec(f"DELETE FROM {tbl}")
        except Exception:
            pass

    # 1. Locations
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.Location (uid, name, type, status, street, city, stateProvince, country, postalCode, coordinates) "
        "VALUES (?,?,?,?,?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "locations.csv"):
        st.execute(
            r["ID"], r["Name"], r["Type"], r["Status"], r["Street"],
            r["City"], r["State"], r["Country"], r["Zip"], r["Coordinates"]
        )

    # 2. Carriers
    st = iris.sql.prepare("INSERT INTO SC_Data.Carrier (uid, name, type, status) VALUES (?,?,?,?)")
    for r in read_csv(dataset_dir / "carriers.csv"):
        st.execute(r["ID"], r["Name"], r["Type"], r["Status"])

    # 3. Customers
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.Customer (uid, name, type, status, primaryLocationId) VALUES (?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "customers.csv"):
        st.execute(r["ID"], r["Name"], r["Type"], r["Status"], r["PrimaryLocation"])

    # 4. Suppliers
    suppliers = {}
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.Supplier (uid, name, type, status, primaryLocationId) VALUES (?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "suppliers.csv"):
        suppliers[r["ID"]] = (r["Name"], r["Type"])
        st.execute(r["ID"], r["Name"], r["Type"], r["Status"], r["PrimaryLocation"])

    # 5. Products
    products = {}
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.Product (uid, name, type, productBrand, productCategory, productFamily) "
        "VALUES (?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "products.csv"):
        products[r["ID"]] = (r["Name"], r["Family"])
        st.execute(r["ID"], r["Name"], r["Type"], r["Brand"], r["Category"], r["Family"])

    # 6. BOM
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.BOM (uid, productId, itemId, parentItemId, quantity, unitOfMeasure, isAlternate, substituteFor) "
        "VALUES (?,?,?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "BOM.csv"):
        is_alt = 1 if (r["Is Alternate"] or "").strip().upper() in ("YES", "TRUE", "1") else 0
        st.execute(
            r["bomid"], r["ProductId"], r["ItemId"], r["Parent Item Id"],
            fnum(r["Quantity"]), r["Unit of Measure"], is_alt, r["SubstituteFor"]
        )

    # 7. DemandPlan
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.DemandPlan (uid, productId, locationId, startDate, timeFrameDays, quantity, quantityUom) "
        "VALUES (?,?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "demandPlan.csv"):
        st.execute(
            r["ID"], r["Product"], r["Location"], norm_date(r["StartDate"]),
            int(fnum(r["PeriodLength"])), fnum(r["Quantity"]), r["QuantityUOM"]
        )

    # 8. InventoryThreshold
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.InventoryThreshold (uid, siteLocationId, productId, quantityUpperThreshold, quantityLowerThreshold) "
        "VALUES (?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "inventoryThresholds.csv"):
        st.execute(
            r["id"], r["LocationId"], r["ProductId"], fnum(r["UpperThreshold"]), fnum(r["LowerThreshold"])
        )

    # 9. ProductInventory
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.ProductInventory (uid, siteLocationId, productId, quantity, quantityUom, expirationDate) "
        "VALUES (?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "productInventory.csv"):
        st.execute(
            r["id"], r["LocationId"], r["ProductId"], fnum(r["Quantity"]), r["UoM"], norm_date(r["ExpirationDate"])
        )

    # 10. PurchaseOrders & Lines
    po_rows = read_csv(dataset_dir / "purchaseOrders.csv")
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.PurchaseOrder (uid, supplierId, orderStatus, orderPlacedDate, shipToLocationId, "
        "orderValue, orderCurrency, requestedShipDate, requestedDeliveryDate) VALUES (?,?,?,?,?,?,?,?,?)"
    )
    for r in po_rows:
        st.execute(
            r["ID"], r["SupplierId"], r["Status"], norm_date(r["PlacedDate"]), r["ShipTo"],
            fnum(r["OrderValue"]), r["ValueCurrency"], norm_date(r["RequestShipDate"]), norm_date(r["RequestedDeliveryDate"])
        )

    st = iris.sql.prepare(
        "INSERT INTO SC_Data.PurchaseOrderLine (uid, purchaseOrderId, lineNumber, productId, quantity, unitOfMeasure, status, value, valueCurrency) "
        "VALUES (?,?,?,?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "purchaseOrderLines.csv"):
        st.execute(
            r["ID"], r["OrderId"], int(fnum(r["lineNumber"])), r["ProductId"],
            fnum(r["Quantity"]), r["UoM"], r["Status"], fnum(r["Value"]), r["Currency"]
        )

    # 11. SupplyShipments & Lines
    ship_rows = read_csv(dataset_dir / "supplyShipments.csv")
    ships_by_id = {}
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.SupplyShipment (uid, supplierId, status, carrierId, originLocationId, destinationLocationId, "
        "actualShipDate, estimatedTimeOfArrival, actualTimeOfArrival, requestedTimeOfArrival, committedTimeOfArrival, transportMode, latestCoordinate) "
        "VALUES (?,?,?,?,?,?,NULLIF(?,''),NULLIF(?,''),NULLIF(?,''),NULLIF(?,''),NULLIF(?,''),?,?)"
    )
    for r in ship_rows:
        ships_by_id[r["ID"]] = r
        st.execute(
            r["ID"], r["SupplierId"], r["Status"], r["CarrierID"], r["OriginId"], r["DestinationId"],
            norm_date(r["ShipDate"]), norm_date(r["ETA"]), norm_date(r["DeliveryDate"]),
            norm_date(r["RequestedDeliveryDate"]), norm_date(r["CommittedDeliveryDate"]),
            r["TransportMode"], r["LatestCoordinate"]
        )

    ship_by_po = defaultdict(list)
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.SupplyShipmentLine (uid, supplyShipmentId, lineNumber, purchaseOrderLineId, purchaseOrderId, "
        "purchaseOrderLineNumber, productId, quantityShipped, unitOfMeasure) VALUES (?,?,?,?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "supplyShipmentLines.csv"):
        if r["ShipmentId"] in ships_by_id:
            ship_by_po[r["OrderId"]].append(ships_by_id[r["ShipmentId"]])
        st.execute(
            r["ID"], r["ShipmentId"], int(fnum(r["lineNumber"])), r["OrderLineId"],
            r["OrderId"], int(fnum(r["OrderLineNumber"])), r["ProductId"], fnum(r["Quantity"]), r["UoM"]
        )

    # 12. SalesOrders & Lines
    so_rows = read_csv(dataset_dir / "salesOrders.csv")
    so_meta = {}
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.SalesOrder (uid, customerId, orderStatus, orderPlacedDate, shipToLocationId, "
        "orderValue, orderCurrency, requestedShipDate, requestedDeliveryDate, committedShipDate, committedDeliveryDate) "
        "VALUES (?,?,?,NULLIF(?,''),?,?,?,NULLIF(?,''),NULLIF(?,''),NULLIF(?,''),NULLIF(?,''))"
    )
    for r in so_rows:
        req = (r["RequestedDeliveryDate"] or "")[:10]
        com = (r["CommittedDeliveryDate"] or "")[:10]
        is_late = 1 if (r["Status"] == "Open" and req and com and com > req) else 0
        so_meta[r["ID"]] = (r["CustomerId"], r["Status"], is_late)
        st.execute(
            r["ID"], r["CustomerId"], r["Status"], norm_date(r["PlacedDate"]), r["ShipTo"],
            fnum(r["OrderValue"]), r["ValueCurrency"], norm_date(r["RequestShipDate"]),
            norm_date(r["RequestedDeliveryDate"]), norm_date(r["CommittedShipDate"]), norm_date(r["CommittedDeliveryDate"])
        )

    sol_rows = read_csv(dataset_dir / "salesOrderLines.csv")
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.SalesOrderLine (uid, salesOrderId, lineNumber, productId, quantity, unitOfMeasure, status, value, valueCurrency) "
        "VALUES (?,?,?,?,?,?,?,?,?)"
    )
    for r in sol_rows:
        st.execute(
            r["ID"], r["OrderId"], int(fnum(r["lineNumber"])), r["ProductId"],
            fnum(r["Quantity"]), r["UoM"], r["Status"], fnum(r["Value"]), r["Currency"]
        )

    # 13. SalesShipments & Lines
    st = iris.sql.prepare(
        "INSERT INTO SC_Data.SalesShipment (uid, customerId, status, carrierId, originLocationId, destinationLocationId, "
        "actualShipDate, estimatedTimeOfArrival, actualTimeOfArrival, requestedTimeOfArrival, committedTimeOfArrival, transportMode, latestCoordinate) "
        "VALUES (?,?,?,?,?,?,NULLIF(?,''),NULLIF(?,''),NULLIF(?,''),NULLIF(?,''),NULLIF(?,''),?,?)"
    )
    for r in read_csv(dataset_dir / "salesShipments.csv"):
        st.execute(
            r["ID"], r["CustomerId"], r["Status"], r["CarrierID"], r["OriginId"], r["DestinationId"],
            norm_date(r["ShipDate"]), norm_date(r["ETA"]), norm_date(r["DeliveryDate"]),
            norm_date(r["RequestedDeliveryDate"]), norm_date(r["CommittedDeliveryDate"]),
            r["TransportMode"], r["LatestCoordinate"]
        )

    st = iris.sql.prepare(
        "INSERT INTO SC_Data.SalesShipmentLine (uid, salesShipmentId, lineNumber, salesOrderLineId, salesOrderId, "
        "salesOrderLineNumber, productId, quantityShipped, unitOfMeasure) VALUES (?,?,?,?,?,?,?,?,?)"
    )
    for r in read_csv(dataset_dir / "salesShipmentLines.csv"):
        st.execute(
            r["ID"], r["ShipmentId"], int(fnum(r["lineNumber"])), r["OrderLineId"],
            r["OrderId"], int(fnum(r["OrderLineNumber"])), r["ProductId"], fnum(r["Quantity"]), r["UoM"]
        )

    # 14. Populate Analytical Fact Table: SecondSource.Data.SupplierReceiptFact
    st = iris.sql.prepare(
        "INSERT INTO SecondSource_Data.SupplierReceiptFact "
        "(OrderId, SupplierId, SupplierName, SupplierType, Status, RequestedDeliveryDate, ActualDeliveryDate, "
        "OrderValueUSD, IsDelivered, IsOnTime, IsLate, IsOpenPastDue, DelayDays, OpenRiskValueUSD) "
        "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
    )
    for r in po_rows:
        poid = r["ID"]
        sid = r["SupplierId"]
        sname, stype = suppliers.get(sid, (sid, ""))
        req = (r["RequestedDeliveryDate"] or "")[:10]
        val = fnum(r["OrderValue"])
        deliv_dates = [sh["DeliveryDate"][:10] for sh in ship_by_po.get(poid, []) if sh.get("DeliveryDate")]
        if deliv_dates:
            actual = max(deliv_dates)
            diff = (datetime.strptime(actual, "%Y-%m-%d") - datetime.strptime(req, "%Y-%m-%d")).days
            is_deliv = 1
            is_ontime = 1 if diff <= 0 else 0
            is_late = 1 if diff > 0 else 0
            delay = max(0, diff)
            is_open_past = 0
            risk_val = 0.0
        else:
            actual = ""
            is_deliv = 0
            is_ontime = 0
            is_late = 0
            delay = 0
            is_open_past = 1 if (req and req <= "2026-12-11") else 0
            risk_val = val if is_open_past else 0.0
        st.execute(
            poid, sid, sname, stype, r["Status"], req, actual,
            val, is_deliv, is_ontime, is_late, is_open_past, delay, risk_val
        )

    # 15. Populate Analytical Fact Table: SecondSource.Data.WarehouseOrderFact
    st = iris.sql.prepare(
        "INSERT INTO SecondSource_Data.WarehouseOrderFact "
        "(LineId, OrderId, CustomerId, ProductId, ProductName, ProductFamily, OrderStatus, Quantity, LineRevenueUSD, IsLateSalesOrder) "
        "VALUES (?,?,?,?,?,?,?,?,?,?)"
    )
    for r in sol_rows:
        cust_id, ostatus, is_late = so_meta.get(r["OrderId"], ("", "Open", 0))
        pname, pfam = products.get(r["ProductId"], (r["ProductId"], ""))
        st.execute(
            r["ID"], r["OrderId"], cust_id, r["ProductId"], pname, pfam,
            ostatus, fnum(r["Quantity"]), fnum(r["Value"]), is_late
        )

    # 16. Load Custom Dataset (backup_supplier_offers.csv) into DPI-I-393 Transient SpotQuote
    offers_csv = custom_dir / "backup_supplier_offers.csv"
    for r in read_csv(offers_csv):
        q = iris.cls("SecondSource.Data.SpotQuote")._New()
        q.QuoteId = r["quote_id"]
        q.BackupSupplierId = r["backup_supplier_id"]
        q.BackupSupplierName = r["backup_supplier_name"]
        q.Region = r["region"]
        q.ProductId = r["product_id"]
        q.ProductName = r["product_name"]
        q.UnitPriceUSD = fnum(r["unit_price_usd"])
        q.RushFreightUSD = fnum(r["rush_freight_usd"])
        q.MoqUnits = int(fnum(r["moq_units"]))
        q.MaxCapacityUnits = int(fnum(r["max_capacity_units"]))
        q.LeadTimeHours = int(fnum(r["lead_time_hours"]))
        q.ReliabilityPct = fnum(r["reliability_pct"])
        q.MoistureSafePack = 1 if int(fnum(r["moisture_safe_pack"])) else 0
        q.TransientRule = r.get("quote_ttl_rule") or "24h"
        q.ContactChannel = r["contact_channel"]
        sc = q._Save()
        if iris.system.Status.IsError(sc):
            raise RuntimeError(iris.system.Status.GetErrorText(sc))
}

/// Refresh the simulated backup dataset when all quotes have expired (normal installation).
/// The Developer Cloud demo may refill only missing CSV quote IDs after the scheduled purge.
ClassMethod EnsureActiveSpotQuotes(fillMissing As %Boolean = 0) [ Language = python ]
{
    import csv
    from datetime import datetime, timezone
    from pathlib import Path
    import iris

    existing_ids = set()
    if fillMissing:
        # The scheduled purge already removed expired rows. Never delete surviving or
        # unrelated quotes, reissue only missing IDs from the fixed synthetic dataset.
        existing_ids = {str(row[0]) for row in iris.sql.exec(
            "SELECT QuoteId FROM SecondSource_Data.SpotQuote"
        )}
    else:
        now_utc = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
        active_cnt = 0
        st_cnt = iris.sql.prepare("SELECT COUNT(*) FROM SecondSource_Data.SpotQuote WHERE ExpiresAtUTC > ?")
        for row in st_cnt.execute(now_utc):
            active_cnt = int(row[0] or 0)
        if active_cnt > 0:
            return

        try:
            iris.sql.exec("DELETE FROM SecondSource_Data.SpotQuote")
        except Exception:
            pass

    offers_path = Path("/secondsource/data/backup_supplier_offers.csv")
    if not offers_path.exists():
        return
    with offers_path.open(encoding="utf-8-sig", newline="") as f:
        for r in csv.DictReader(f):
            if r["quote_id"] in existing_ids:
                continue
            q = iris.cls("SecondSource.Data.SpotQuote")._New()
            q.QuoteId = r["quote_id"]
            q.BackupSupplierId = r["backup_supplier_id"]
            q.BackupSupplierName = r["backup_supplier_name"]
            q.Region = r["region"]
            q.ProductId = r["product_id"]
            q.ProductName = r["product_name"]
            q.UnitPriceUSD = float(r["unit_price_usd"] or 0)
            q.RushFreightUSD = float(r["rush_freight_usd"] or 0)
            q.MoqUnits = int(float(r["moq_units"] or 0))
            q.MaxCapacityUnits = int(float(r["max_capacity_units"] or 0))
            q.LeadTimeHours = int(float(r["lead_time_hours"] or 0))
            q.ReliabilityPct = float(r["reliability_pct"] or 0)
            q.MoistureSafePack = 1 if int(float(r["moisture_safe_pack"] or 0)) else 0
            q.TransientRule = r.get("quote_ttl_rule") or "24h"
            q.ContactChannel = r["contact_channel"]
            sc = q._Save()
            if iris.system.Status.IsError(sc):
                raise RuntimeError(iris.system.Status.GetErrorText(sc))
}

ClassMethod Install() As %Status
{
    Set sc = $$$OK
    Try {
        If '$get(^SecondSource("loaded")) {
            Do ..LoadData()
            Set ^SecondSource("loaded") = 1
        } Else {
            Do ..EnsureActiveSpotQuotes()
        }
        // Build DeepSee Analytics Cubes
        $$$ThrowOnError(##class(%DeepSee.Utils).%BuildCube("SecondSourceSupplierReliability", 0, 0))
        $$$ThrowOnError(##class(%DeepSee.Utils).%BuildCube("SecondSourceWarehouseHealth", 0, 0))

        // Initial humidity ingest & HumidityRisk cube + SC.Data.Issue creation
        Do ##class(SecondSource.Integration.WeatherService).IngestHumidity(75, 0)

        // Register WeatherService in SCDefaultProduction (Task 3) with 3600s CallInterval (respects Open-Meteo quota)
        Set production = ##class(Ens.Config.Production).%OpenId("SC.Core.BP.SCDefaultProduction")
        If $isobject(production) {
            Set item = production.FindItemByConfigName("SecondSource Weather Service")
            If '$isobject(item) {
                Set item = ##class(Ens.Config.Item).%New()
                Set item.Name = "SecondSource Weather Service"
                Set item.ClassName = "SecondSource.Integration.WeatherService"
                Set item.Enabled = 1
                Do production.Items.Insert(item)
            }
            Set hasInterval = 0
            For idx=1:1:item.Settings.Count() {
                Set stg = item.Settings.GetAt(idx)
                If stg.Name = "CallInterval" {
                    Set stg.Value = "3600"
                    Set hasInterval = 1
                }
            }
            If 'hasInterval {
                Set stg = ##class(Ens.Config.Setting).%New()
                Set stg.Target = "Adapter"
                Set stg.Name = "CallInterval"
                Set stg.Value = "3600"
                Do item.Settings.Insert(stg)
            }
            $$$ThrowOnError(production.%Save())
            $$$ThrowOnError(production.SaveToClass())
            $$$ThrowOnError(##class(Ens.Director).UpdateProduction(30))
        }

        // Register DPI-I-393 scheduled transient purge task
        $$$ThrowOnError(##class(SecondSource.Transient.PurgeTask).EnsureScheduled())

        // Task 4: native IRIS BI dashboard "SecondSource/Monday Sourcing" in the SCO user portal
        $$$ThrowOnError(##class(SecondSource.BI.Dashboard).Install())
    } Catch err {
        Set sc = err.AsStatus()
    }
    Quit sc
}

}
