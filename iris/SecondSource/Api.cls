/// Native InterSystems IRIS %CSP.REST API for Second-Source (/secondsource).
/// Serves Task 2 (Next-Expiring Lot FEFO API), Tasks 1/3/4 analytics & humidity alerts,
/// the Embedded Python Emergency Backup Procurement Optimizer, DPI-I-393 Transient TTL controls,
/// and flat JSON feeds for Power BI Desktop.
Class SecondSource.Api Extends %CSP.REST
{

Parameter HandleCorsRequest = 1;

Parameter CONTENTTYPE = "application/json";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/health" Method="GET" Call="Health" />
  <Route Url="/overview" Method="GET" Call="Overview" />
  <Route Url="/lots/next-expiring" Method="GET" Call="NextExpiringLotQuery" />
  <Route Url="/lots/next-expiring/:item" Method="GET" Call="NextExpiringLotPath" />
  <Route Url="/optimize" Method="GET" Call="Optimize" />
  <Route Url="/decisions" Method="POST" Call="CommitDecision" />
  <Route Url="/weather/refresh" Method="POST" Call="RefreshWeather" />
  <Route Url="/transient/status" Method="GET" Call="TransientStatus" />
  <Route Url="/transient/demo-quote" Method="POST" Call="CreateDemoTransientQuote" />
  <Route Url="/transient/purge" Method="POST" Call="PurgeTransient" />
  <Route Url="/bi/suppliers" Method="GET" Call="BiSuppliers" />
  <Route Url="/bi/recommendations" Method="GET" Call="BiRecommendations" />
  <Route Url="/bi/fefo-inventory" Method="GET" Call="BiFefoInventory" />
  <Route Url="/bi/product-revenue" Method="GET" Call="BiProductRevenue" />
  <Route Url="/bi/humidity" Method="GET" Call="BiHumidity" />
</Routes>
}

ClassMethod WriteJson(payload As %String, statusCode As %String = "200 OK") As %Status
{
    Set %response.ContentType = "application/json; charset=utf-8"
    Set %response.Status = statusCode
    Write payload
    Quit $$$OK
}

ClassMethod Health() As %Status
{
    Set out = "{""status"":""ok"",""service"":""SecondSource.Api"",""namespace"":"""_$namespace_"""}"
    Quit ..WriteJson(out)
}

ClassMethod Overview() As %Status
{
    Set asOf = $get(%request.Data("asOf", 1), "2026-12-11")
    Set payload = ##class(SecondSource.Engine.Optimizer).WarehouseOverview(asOf)
    Quit ..WriteJson(payload)
}

ClassMethod NextExpiringLotQuery() As %Status
{
    Set item = $get(%request.Data("item", 1), $get(%request.Data("productId", 1), ""))
    Quit ..NextExpiringLotPath(item)
}

ClassMethod NextExpiringLotPath(item As %String = "") As %Status
{
    If item = "" {
        Quit ..WriteJson("{""error"":""Provide ?item=PART001 or /lots/next-expiring/PART001""}", "400 Bad Request")
    }
    Set asOf = $get(%request.Data("asOf", 1), "2026-12-11")
    Set minDays = +$get(%request.Data("minShelfDays", 1), 21)
    Set payload = ##class(SecondSource.Engine.Optimizer).NextExpiringLot(item, asOf, minDays)
    Quit ..WriteJson(payload)
}

ClassMethod Optimize() As %Status
{
    Set budget = +$get(%request.Data("budget", 1), 8000)
    Set maxLead = +$get(%request.Data("maxLeadHours", 1), 48)
    Set moisture = +$get(%request.Data("requireMoistureSafe", 1), 0)
    Set asOf = $get(%request.Data("asOf", 1), "2026-12-11")
    Set payload = ##class(SecondSource.Engine.Optimizer).Optimize(budget, maxLead, moisture, asOf)
    Quit ..WriteJson(payload)
}

ClassMethod CommitDecision() As %Status
{
    Set body = ""
    If $isobject(%request.Content) {
        While '%request.Content.AtEnd {
            Set body = body _ %request.Content.Read(32000)
        }
    }
    Set payload = ##class(SecondSource.Engine.Optimizer).CommitDecision(body)
    If payload [ """error""" {
        Quit ..WriteJson(payload, "400 Bad Request")
    }
    Quit ..WriteJson(payload, "201 Created")
}

ClassMethod RefreshWeather() As %Status
{
    Set threshold = +$get(%request.Data("threshold", 1), 75)
    Set sim = +$get(%request.Data("simulateSpike", 1), 0)
    Set payload = ##class(SecondSource.Integration.WeatherService).IngestHumidity(threshold, sim)
    Quit ..WriteJson(payload)
}

ClassMethod TransientStatus() As %Status [ Language = python ]
{
    import json
    from datetime import datetime, timezone
    import iris

    now_dt = datetime.now(timezone.utc)
    now_str = now_dt.strftime("%Y-%m-%d %H:%M:%S")

    quotes = []
    for row in iris.sql.exec(
        "SELECT QuoteId, BackupSupplierName, ProductId, UnitPriceUSD, TransientRule, CreatedAtUTC, ExpiresAtUTC "
        "FROM SecondSource_Data.SpotQuote ORDER BY ExpiresAtUTC ASC"
    ):
        exp_str = str(row[6] or "")
        rem_sec = 0
        expired = False
        if exp_str:
            try:
                exp_dt = datetime.strptime(exp_str[:19], "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc)
                rem_sec = int((exp_dt - now_dt).total_seconds())
                expired = rem_sec <= 0
            except ValueError:
                pass
        quotes.append(
            {
                "quoteId": row[0],
                "backupSupplierName": row[1],
                "productId": row[2],
                "unitPriceUSD": float(row[3] or 0),
                "transientRule": row[4],
                "createdAtUTC": str(row[5] or ""),
                "expiresAtUTC": exp_str,
                "remainingSeconds": max(0, rem_sec),
                "isExpired": expired,
            }
        )

    humidity_cnt = 0
    humidity_exp = 0
    for row in iris.sql.exec("SELECT ExpiresAtUTC FROM SecondSource_Data.HumidityReading"):
        humidity_cnt += 1
        if row[0] and str(row[0]) <= now_str:
            humidity_exp += 1

    task_info = {"scheduled": False, "name": "SecondSource Transient TTL Purge (DPI-I-393)"}
    for row in iris.sql.exec(
        "SELECT ID, Name, DailyIncrement, Suspended FROM %SYS.Task "
        "WHERE Name = 'SecondSource Transient TTL Purge (DPI-I-393)'"
    ):
        task_info = {
            "scheduled": True,
            "taskId": row[0],
            "name": row[1],
            "intervalMinutes": int(row[2] or 15),
            "suspended": bool(row[3]),
        }

    out = json.dumps(
        {
            "ideaId": "DPI-I-393",
            "ideaUrl": "https://ideas.intersystems.com/ideas/DPI-I-393",
            "nowUTC": now_str,
            "scheduledTask": task_info,
            "classes": [
                {
                    "className": "SecondSource.Data.SpotQuote",
                    "defaultRule": "24h",
                    "totalRows": len(quotes),
                    "expiredRows": len([q for q in quotes if q["isExpired"]]),
                },
                {
                    "className": "SecondSource.Data.HumidityReading",
                    "defaultRule": "12h",
                    "totalRows": humidity_cnt,
                    "expiredRows": humidity_exp,
                },
            ],
            "quotes": quotes,
        }
    )
    return iris.cls("SecondSource.Api").WriteJson(out)
}

ClassMethod CreateDemoTransientQuote() As %Status [ Language = python ]
{
    import json
    import uuid
    import iris

    rule = "15s"
    # Read query param rule if provided
    rule_param = iris.cls("SecondSource.Api").GetQueryParam("rule", "15s")
    if rule_param:
        rule = str(rule_param)
    # Validate rule via DPI-I-393 parser
    secs = iris.cls("SecondSource.Transient.Persistent").ParseRuleSeconds(rule)
    qid = "SQ-FLASH-" + uuid.uuid4().hex[:6].upper()
    q = iris.cls("SecondSource.Data.SpotQuote")._New()
    q.QuoteId = qid
    q.BackupSupplierId = "BSUP-999"
    q.BackupSupplierName = "Flash Spot Broker (Transient Demo)"
    q.Region = "Harrisburg PA"
    q.ProductId = "PART001"
    q.ProductName = "Candy Canes (12 ct)"
    q.UnitPriceUSD = 2.75
    q.RushFreightUSD = 95.0
    q.MoqUnits = 50
    q.MaxCapacityUnits = 200
    q.LeadTimeHours = 12
    q.ReliabilityPct = 97.0
    q.MoistureSafePack = 1
    q.TransientRule = rule
    q.ContactChannel = "flash@spotbroker.example"
    sc = q._Save()
    if iris.system.Status.IsError(sc):
        return iris.cls("SecondSource.Api").WriteJson(
            json.dumps({"error": iris.system.Status.GetErrorText(sc)}), "400 Bad Request"
        )
    out = json.dumps(
        {
            "quoteId": qid,
            "transientRule": rule,
            "ttlSeconds": int(secs),
            "createdAtUTC": str(q.CreatedAtUTC),
            "expiresAtUTC": str(q.ExpiresAtUTC),
        }
    )
    return iris.cls("SecondSource.Api").WriteJson(out, "201 Created")
}

ClassMethod GetQueryParam(name As %String, defaultVal As %String = "") As %String
{
    Quit $get(%request.Data(name, 1), defaultVal)
}

ClassMethod PurgeTransient() As %Status
{
    Set summary = ##class(SecondSource.Transient.Persistent).PurgeAllSubclasses()
    Quit ..WriteJson(summary)
}

ClassMethod BiSuppliers() As %Status [ Language = python ]
{
    import json
    import iris
    ov = json.loads(iris.cls("SecondSource.Engine.Optimizer").WarehouseOverview("2026-12-11"))
    return iris.cls("SecondSource.Api").WriteJson(json.dumps(ov["suppliers"]))
}

ClassMethod BiRecommendations() As %Status [ Language = python ]
{
    import json
    import iris
    opt = json.loads(iris.cls("SecondSource.Engine.Optimizer").Optimize(8000, 48, 0, "2026-12-11"))
    return iris.cls("SecondSource.Api").WriteJson(json.dumps(opt["recommendations"]))
}

ClassMethod BiFefoInventory() As %Status [ Language = python ]
{
    import json
    import iris
    ov = json.loads(iris.cls("SecondSource.Engine.Optimizer").WarehouseOverview("2026-12-11"))
    return iris.cls("SecondSource.Api").WriteJson(json.dumps(ov["inventoryHealth"]))
}

ClassMethod BiProductRevenue() As %Status [ Language = python ]
{
    import json
    import iris
    ov = json.loads(iris.cls("SecondSource.Engine.Optimizer").WarehouseOverview("2026-12-11"))
    return iris.cls("SecondSource.Api").WriteJson(json.dumps(ov["revenueByProduct"]))
}

ClassMethod BiHumidity() As %Status [ Language = python ]
{
    import json
    import iris
    ov = json.loads(iris.cls("SecondSource.Engine.Optimizer").WarehouseOverview("2026-12-11"))
    return iris.cls("SecondSource.Api").WriteJson(json.dumps(ov["humidity"]["readings"]))
}

}
