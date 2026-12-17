#!/usr/bin/env python3
"""End-to-end verification suite for Second-Source on live InterSystems SCO CE."""

from __future__ import annotations

import json
import os
from pathlib import Path
import re
import subprocess
import time
import unittest
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
BASE_URL = "http://127.0.0.1:" + os.getenv("SECOND_SOURCE_PORT", "8096")


def http_json(path: str, *, method: str = "GET", body: dict | None = None) -> tuple[int, dict | list]:
    data = json.dumps(body).encode("utf-8") if body is not None else None
    headers = {"Accept": "application/json"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(BASE_URL + path, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


class TestSecondSourceLive(unittest.TestCase):
    def test_01_health_and_ui(self) -> None:
        st, data = http_json("/api/health")
        self.assertEqual(st, 200)
        self.assertEqual(data["status"], "ok")
        self.assertEqual(data["namespace"], "SC")
        with urllib.request.urlopen(BASE_URL + "/", timeout=10) as resp:
            html = resp.read().decode("utf-8")
            self.assertEqual(resp.status, 200)
            self.assertIn("Second-Source", html)

    def test_02_task1_supplier_kpis_and_sco_bi(self) -> None:
        st, ov = http_json("/api/overview")
        self.assertEqual(st, 200)
        self.assertEqual(len(ov["suppliers"]), 6)
        by_id = {s["supplierId"]: s for s in ov["suppliers"]}
        # Known chronically late suppliers in official CrunchCo snapshot
        self.assertLess(by_id["SUP-0005"]["onTimePct"], 65.0)
        self.assertLess(by_id["SUP-0002"]["onTimePct"], 65.0)
        self.assertGreater(by_id["SUP-0006"]["onTimePct"], 90.0)

        st_kpi, kpis = http_json("/api/sco-kpis")
        self.assertEqual(st_kpi, 200)
        names = {k["name"] for k in kpis["kpis"]}
        self.assertIn("SecondSourceSupplierOnTimePct", names)
        self.assertIn("SecondSourceProductRevenueUSD", names)
        self.assertIn("SecondSourceHumidityRiskHours", names)
        for k in kpis["kpis"]:
            self.assertEqual(k["httpStatus"], 200, f"SCO KPI {k['name']} failed")

    def test_03_task2_fefo_next_expiring_lot_api(self) -> None:
        for part_id in ("PART001", "PART004", "PART008"):
            st, res = http_json(f"/api/lots/next-expiring/{part_id}?asOf=2026-12-11&minShelfDays=21")
            self.assertEqual(st, 200)
            lot = res["nextExpiringShippableLot"]
            self.assertIsNotNone(lot, f"Expected shippable FEFO lot for {part_id}")
            self.assertGreater(lot["expirationDate"], "2027-01-01")
            self.assertGreater(lot["daysUntilExpiration"], 21)
        # PART004 has expired and too-soon lots that must be skipped
        _, res4 = http_json("/api/lots/next-expiring?item=PART004&asOf=2026-12-11&minShelfDays=21")
        self.assertGreater(res4["skippedExpiredCount"], 0)
        self.assertGreater(res4["skippedTooSoonCount"], 0)

    def test_04_task3_humidity_ingest_and_sco_issue(self) -> None:
        st, res = http_json("/api/weather/refresh?threshold=75&simulateSpike=1", method="POST")
        self.assertEqual(st, 200)
        self.assertGreater(res["highRiskHours"], 0)
        self.assertTrue(res["issueUid"].startswith("SS-HUMIDITY-"))

        _, ov = http_json("/api/overview")
        humidity_issues = [i for i in ov["issues"] if i["category"] == "HumidityAlert"]
        self.assertGreaterEqual(len(humidity_issues), 1)
        for iss in humidity_issues:
            self.assertLessEqual(len(iss["issueData"] or ""), 512)

    def remove_test_decision(self, decision_id: str) -> None:
        self.assertRegex(decision_id, r"^SS-PO-[A-F0-9]{8}$")
        commands = f'''
tstart
set id="{decision_id}"
set decision=##class(%SQL.Statement).%ExecDirect(,"DELETE FROM SecondSource_Data.BackupDecision WHERE DecisionId=? AND Notes=?",id,"Automated E2E verification commit")
if decision.%ROWCOUNT'=1 trollback 1 halt
set issue=##class(%SQL.Statement).%ExecDirect(,"DELETE FROM SC_Data.Issue WHERE uid=? AND issueCategory=?","SS-BACKUP-"_id,"EmergencyProcurement")
if issue.%ROWCOUNT'=1 trollback 1 halt
tcommit
write "Test purchase removed",!
halt
'''
        result = subprocess.run(
            ["docker", "compose", "exec", "-T", "sco", "iris", "session", "IRIS", "-U", "SC"],
            cwd=ROOT, input=commands, text=True, capture_output=True, check=True, timeout=30,
        )
        self.assertIn("Test purchase removed", result.stdout)

    def test_05_task4_embedded_python_optimizer_and_commit(self) -> None:
        st, opt_wide = http_json("/api/optimize?budget=8000&maxLeadHours=48&requireMoistureSafe=0")
        self.assertEqual(st, 200)
        self.assertGreater(opt_wide["summary"]["recommendationsCount"], 0)
        self.assertGreater(opt_wide["summary"]["acuteShortfallCoveredUnits"], 0)
        self.assertGreater(opt_wide["summary"]["maxSelectedLeadHours"], 0)
        self.assertGreater(opt_wide["summary"]["affectedOrderExposureProxyUSD"], 0)
        self.assertIn("methodologyNote", opt_wide["summary"])
        self.assertGreater(opt_wide["summary"]["acuteCoveragePct"], 50.0)

        # Tighter budget must reduce spend
        _, opt_tight = http_json("/api/optimize?budget=2500&maxLeadHours=48&requireMoistureSafe=1")
        self.assertLessEqual(opt_tight["summary"]["totalEmergencySpendUSD"], 2500.0)
        for rec in opt_tight["recommendations"]:
            if rec["productId"] in ("PART001", "PART003", "PART004", "PART005", "PART006"):
                self.assertTrue(rec["moistureSafePack"])

        # Split-order overbuy check: PART001 exact gap filled without MOQ excess
        part1_recs = [r for r in opt_wide["recommendations"] if r["productId"] == "PART001"]
        part1_sh = next((s for s in opt_wide["shortages"] if s["productId"] == "PART001"), None)
        if part1_recs and part1_sh and part1_sh["acuteShortfallUnits"] > 0:
            self.assertEqual(
                sum(r["orderQuantity"] for r in part1_recs),
                part1_sh["acuteShortfallUnits"],
                "Split-order MOQ trimming should match exact PART001 shortfall without overbuy",
            )

        # Tight-budget split-order regression: $1,500 / 36h must keep 400 PART001 packs ($1,385), not trim to 367
        st_tb, opt_tb = http_json("/api/optimize?budget=1500&maxLeadHours=36&requireMoistureSafe=0")
        self.assertEqual(st_tb, 200)
        tb_part1 = [r for r in opt_tb["recommendations"] if r["productId"] == "PART001"]
        self.assertEqual(len(tb_part1), 1)
        self.assertEqual(tb_part1[0]["orderQuantity"], 400)
        self.assertEqual(tb_part1[0]["totalCostUSD"], 1385.0)

        # Exact-budget split-order regression: $1,787.70 / 36h must fill 367 + 100 = 467 PART001 packs (integer cents)
        st_eb, opt_eb = http_json("/api/optimize?budget=1787.70&maxLeadHours=36&requireMoistureSafe=0")
        self.assertEqual(st_eb, 200)
        eb_part1 = [r for r in opt_eb["recommendations"] if r["productId"] == "PART001"]
        self.assertEqual(len(eb_part1), 2)
        self.assertEqual(sum(r["orderQuantity"] for r in eb_part1), 467)
        self.assertEqual(round(sum(r["totalCostUSD"] for r in eb_part1), 2), 1787.70)

        # Commit first recommendation and verify persistence + SC.Data.Issue trail + reduced shortfall
        first = opt_wide["recommendations"][0]
        before_shortfall = opt_wide["summary"]["acuteShortfallUnits"]
        st_c, dec = http_json(
            "/api/decisions",
            method="POST",
            body={
                "quoteId": first["quoteId"],
                "orderQuantity": first["orderQuantity"],
                "affectedOrderExposureProxyUSD": first["affectedOrderExposureProxyUSD"],
                "notes": "Automated E2E verification commit",
            },
        )
        self.addCleanup(self.remove_test_decision, dec["decisionId"])
        self.assertEqual(st_c, 201)
        self.assertTrue(dec["decisionId"].startswith("SS-PO-"))
        self.assertTrue(dec["linkedIssueId"].startswith("SS-BACKUP-"))

        _, opt_after = http_json("/api/optimize?budget=8000&maxLeadHours=48&requireMoistureSafe=0")
        self.assertLess(opt_after["summary"]["acuteShortfallUnits"], before_shortfall)

        summary = opt_after["summary"]
        self.assertEqual(summary["committedSpendUSD"], first["totalCostUSD"])
        self.assertAlmostEqual(
            summary["committedSpendUSD"] + summary["totalEmergencySpendUSD"] + summary["remainingBudgetUSD"],
            8000,
        )

        # Cumulative quote capacity enforcement: attempting to exceed remaining quote capacity fails with 400
        try:
            http_json(
                "/api/decisions",
                method="POST",
                body={
                    "quoteId": first["quoteId"],
                    "orderQuantity": first["orderQuantity"],
                    "notes": "Over-capacity check",
                },
            )
            self.fail("Expected HTTP 400 when exceeding cumulative quote capacity")
        except urllib.error.HTTPError as err:
            self.assertEqual(err.code, 400)

    def test_06_community_idea_dpi_i_393_transient_ttl(self) -> None:
        st_s, status = http_json("/api/transient/status")
        self.assertEqual(st_s, 200)
        self.assertEqual(status["ideaId"], "DPI-I-393")
        self.assertTrue(status["scheduledTask"]["scheduled"])

        # Create a 2-second transient quote, wait 3s, and verify PurgeExpired() removes it
        st_q, created = http_json("/api/transient/demo-quote?rule=2s", method="POST")
        self.assertEqual(st_q, 201)
        self.assertEqual(created["ttlSeconds"], 2)
        qid = created["quoteId"]

        time.sleep(3)
        st_p, purged = http_json("/api/transient/purge", method="POST")
        self.assertEqual(st_p, 200)
        self.assertGreaterEqual(purged["totalDeleted"], 1)

        _, after = http_json("/api/transient/status")
        remaining_ids = {q["quoteId"] for q in after["quotes"]}
        self.assertNotIn(qid, remaining_ids)
        # Standard 24h quotes must still be intact
        self.assertGreaterEqual(len(remaining_ids), 24)

    def test_07_powerbi_pbip_schemas_and_live_endpoints(self) -> None:
        pbip_root = ROOT / "bi" / "powerbi"
        json_files = [
            pbip_root / "SecondSource.pbip",
            pbip_root / "SecondSource.SemanticModel" / "definition.pbism",
            pbip_root / "SecondSource.Report" / "definition.pbir",
            pbip_root / "SecondSource.Report" / "definition" / "version.json",
            pbip_root / "SecondSource.Report" / "definition" / "report.json",
            pbip_root / "SecondSource.Report" / "definition" / "pages" / "pages.json",
            pbip_root / "SecondSource.Report" / "definition" / "pages" / "overview" / "page.json",
            pbip_root / "SecondSource.Report" / "definition" / "pages" / "overview" / "visuals" / "supplierOnTimeChart" / "visual.json",
            pbip_root / "SecondSource.Report" / "definition" / "pages" / "overview" / "visuals" / "backupSpendChart" / "visual.json",
            pbip_root / "SecondSource.Report" / "definition" / "pages" / "overview" / "visuals" / "backupPlanTable" / "visual.json",
        ]
        for jf in json_files:
            self.assertTrue(jf.is_file(), f"Missing PBIP file: {jf}")
            parsed = json.loads(jf.read_text(encoding="utf-8"))
            self.assertIn("$schema", parsed, f"Missing $schema in {jf}")
            if jf.name == "version.json":
                self.assertEqual(parsed.get("version"), "2.0.0")
            if jf.name == "report.json":
                self.assertEqual(parsed.get("layoutOptimization"), "None")

        # Verify every Power Query M endpoint in TMDL tables returns live matching columns
        tmdl_dir = pbip_root / "SecondSource.SemanticModel" / "definition" / "tables"
        for tmdl in sorted(tmdl_dir.glob("*.tmdl")):
            text = tmdl.read_text(encoding="utf-8")
            m = re.search(r'Web\.Contents\("http://127\.0\.0\.1:8096(/api/bi/[a-z-]+)"\)', text)
            self.assertIsNotNone(m, f"No Power Query endpoint in {tmdl.name}")
            endpoint = m.group(1)
            st, rows = http_json(endpoint)
            self.assertEqual(st, 200)
            self.assertIsInstance(rows, list)
            self.assertGreater(len(rows), 0, f"Empty BI feed {endpoint}")
            cols = re.findall(r"sourceColumn:\s*(\w+)", text)
            for col in cols:
                self.assertIn(col, rows[0], f"Column {col} missing from {endpoint}")

    def test_08_task4_native_sco_dashboard(self) -> None:
        """The native IRIS BI dashboard exists, its pivots run and the plan KPI matches the optimizer."""
        commands = r'''
write "DASH=",##class(%DeepSee.UserLibrary.Utils).%FolderItemExists("SecondSource/Monday Sourcing.dashboard"),!
set ok=0,names=$lb("Supplier delivery","Open supplier risk","Inventory by expiration status","Order lines by status","Revenue by basket","Humidity risk")
for i=1:1:$ll(names) { set pv=##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem("SecondSource/"_$li(names,i)_".pivot") continue:'$isobject(pv)  set rs=##class(%DeepSee.ResultSet).%New() set sc=rs.%PrepareMDX(pv.mdx) set:sc sc=rs.%Execute() set:sc&&(rs.%GetRowCount()>0) ok=ok+1 }
write "PIVOTS=",ok,!
set kpi=##class(SecondSource.BI.PlanKPI).%New() set sc=kpi.%OnLoadKPI() set cost=0 for i=1:1:kpi.%seriesCount { set cost=cost+kpi.%data(i,"Cost") }
write "KPI=",kpi.%seriesCount,":",$fn(cost,"",2),!
halt
'''
        result = subprocess.run(
            ["docker", "compose", "exec", "-T", "sco", "iris", "session", "IRIS", "-U", "SC"],
            cwd=ROOT, input=commands, text=True, capture_output=True, check=True, timeout=120,
        )
        self.assertIn("DASH=1", result.stdout)
        self.assertIn("PIVOTS=6", result.stdout)
        st, plan = http_json("/api/optimize?budget=8000&maxLeadHours=48&requireMoistureSafe=0")
        self.assertEqual(st, 200)
        expected = f"KPI={len(plan['recommendations'])}:{plan['summary']['totalEmergencySpendUSD']:.2f}"
        self.assertIn(expected, result.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
