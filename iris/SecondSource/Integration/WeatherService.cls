/// Interoperability Business Service for Task 3 (Humidity Alerts).
/// Registered inside SC.Core.BP.SCDefaultProduction; polls Open-Meteo for CrunchCo's
/// Harrisburg, PA warehouse coordinates from SC.Data.Location, stores transient
/// SecondSource.Data.HumidityReading rows (DPI-I-393, 12h TTL), rebuilds the
/// SecondSourceHumidityRisk DeepSee cube, and raises/updates a native SC.Data.Issue
/// when relative humidity meets or exceeds the threshold.
Class SecondSource.Integration.WeatherService Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Property HumidityThreshold As %Numeric [ InitialExpression = 75 ];

Parameter SETTINGS = "HumidityThreshold:SecondSource";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    Set sc = $$$OK
    Try {
        Set res = ..IngestHumidity(..HumidityThreshold)
    } Catch err {
        Set sc = err.AsStatus()
    }
    Quit sc
}

/// Embedded Python humidity ingestion callable both from the Production Business Service
/// and on-demand via REST API.
ClassMethod IngestHumidity(threshold As %Numeric = 75, simulateSpike As %Boolean = 0) As %String [ Language = python ]
{
    import json
    from datetime import datetime, timezone
    from pathlib import Path
    import urllib.request
    import iris

    threshold_val = float(threshold or 75)
    # Read warehouse coordinates from native SC.Data.Location
    loc_id = "LOC-WARE-001"
    loc_name = "CrunchCo Distribution Center"
    lat, lon = 40.26407, -76.79541
    rs = iris.sql.exec(
        "SELECT uid, name, coordinates FROM SC_Data.Location WHERE uid = 'LOC-WARE-001'"
    )
    for row in rs:
        loc_id = row[0] or loc_id
        loc_name = row[1] or loc_name
        coords = (row[2] or "").split(",")
        if len(coords) == 2:
            try:
                lat = float(coords[0].strip())
                lon = float(coords[1].strip())
            except ValueError:
                pass

    source = "open-meteo-live"
    hourly_rows = []

    if not simulateSpike:
        url = (
            f"https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}"
            "&hourly=relative_humidity_2m,temperature_2m&forecast_days=2&timezone=UTC"
        )
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "SecondSource-SCO/1.0"})
            with urllib.request.urlopen(req, timeout=8) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            all_times = data.get("hourly", {}).get("time", [])
            all_rhs = data.get("hourly", {}).get("relative_humidity_2m", [])
            all_temps = data.get("hourly", {}).get("temperature_2m", [])
            now_hour_key = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:00")
            start_idx = 0
            for idx, t in enumerate(all_times):
                if str(t)[:16] >= now_hour_key:
                    start_idx = idx
                    break
            times = all_times[start_idx : start_idx + 24]
            rhs = all_rhs[start_idx : start_idx + 24]
            temps = all_temps[start_idx : start_idx + 24]
            for t, rh, tmp in zip(times, rhs, temps):
                if rh is None:
                    continue
                hourly_rows.append(
                    {
                        "time": t if t.endswith("Z") else t + "Z",
                        "relative_humidity_2m": float(rh),
                        "temperature_2m": float(tmp) if tmp is not None else 0.0,
                    }
                )
        except Exception:
            hourly_rows = []

    if not hourly_rows:
        fallback_path = Path("/secondsource/data/harrisburg_humidity_fallback.json")
        if fallback_path.exists():
            fb = json.loads(fallback_path.read_text(encoding="utf-8"))
            hourly_rows = fb.get("hourly", [])
            source = "simulated-winter-storm" if simulateSpike else fb.get("source", "fallback-fixture")

    # Clear previous readings for this location and write fresh transient rows (DPI-I-393, 12h TTL)
    try:
        st_del = iris.sql.prepare("DELETE FROM SecondSource_Data.HumidityReading WHERE LocationId = ?")
        st_del.execute(loc_id)
    except Exception:
        pass

    high_risk_hours = 0
    peak_rh = 0.0
    peak_hour = ""
    for item in hourly_rows:
        rh = float(item["relative_humidity_2m"])
        tmp = float(item.get("temperature_2m", 0.0))
        hr = str(item["time"])
        is_high = 1 if rh >= threshold_val else 0
        if is_high:
            high_risk_hours += 1
        if rh > peak_rh:
            peak_rh = rh
            peak_hour = hr
        rec = iris.cls("SecondSource.Data.HumidityReading")._New()
        rec.LocationId = loc_id
        rec.ForecastHourUTC = hr
        rec.RelativeHumidityPct = rh
        rec.TemperatureC = tmp
        rec.IsHighRisk = is_high
        rec.DataSource = source
        rec.TransientRule = "12h"
        sc = rec._Save()
        if iris.system.Status.IsError(sc):
            raise RuntimeError(iris.system.Status.GetErrorText(sc))

    # Rebuild HumidityRisk DeepSee Cube
    iris.cls("%DeepSee.Utils")._BuildCube("SecondSourceHumidityRisk", 0, 0)

    # Create, update, or close native SC.Data.Issue based on humidity risk (issueData <= 512 chars!)
    issue_uid = f"SS-HUMIDITY-{loc_id}"
    existing_id = None
    st_iss = iris.sql.prepare("SELECT ID FROM SC_Data.Issue WHERE uid = ?")
    for row in st_iss.execute(issue_uid):
        existing_id = row[0]
        break
    existing = iris.cls("SC.Data.Issue")._OpenId(existing_id) if existing_id else None

    if high_risk_hours > 0:
        if existing is None:
            issue = iris.cls("SC.Data.Issue")._New()
            issue.uid = issue_uid
        else:
            issue = existing
        issue.description = (
            f"High humidity alert at {loc_name}: peak {peak_rh:.0f}% RH "
            f"({high_risk_hours}h >= {threshold_val:.0f}%). Soft goods at risk."
        )
        issue.issueCategory = "HumidityAlert"
        issue.impactedObjectType = "Location"
        issue.impactedObjectId = loc_id
        issue.source = "SecondSource.Integration.WeatherService"
        issue.severity = 1 if peak_rh >= 85 else 2
        issue.status = "open"
        # Respect SCO CE 512-char limit on SC.Data.Issue.issueData
        compact_payload = json.dumps(
            {
                "loc": loc_id,
                "peakRH": round(peak_rh, 1),
                "peakHr": peak_hour,
                "riskHrs": high_risk_hours,
                "thresh": threshold_val,
                "src": source,
                "action": "Require moisture-safe backup supplier packaging",
            },
            separators=(",", ":"),
        )
        issue.issueData = compact_payload[:500]
        sc = issue._Save()
        if iris.system.Status.IsError(sc):
            raise RuntimeError(iris.system.Status.GetErrorText(sc))
    elif existing is not None and existing.status != "closed":
        existing.status = "closed"
        existing.description = (
            f"Humidity risk cleared at {loc_name}: 0h >= {threshold_val:.0f}% RH "
            f"(peak {peak_rh:.1f}%)."
        )
        sc = existing._Save()
        if iris.system.Status.IsError(sc):
            raise RuntimeError(iris.system.Status.GetErrorText(sc))
        issue_uid = ""
    else:
        issue_uid = ""

    return json.dumps(
        {
            "locationId": loc_id,
            "locationName": loc_name,
            "source": source,
            "thresholdPct": threshold_val,
            "readingsStored": len(hourly_rows),
            "highRiskHours": high_risk_hours,
            "peakHumidityPct": round(peak_rh, 1),
            "peakHourUTC": peak_hour,
            "issueUid": issue_uid,
            "ingestedAtUTC": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        }
    )
}

}
