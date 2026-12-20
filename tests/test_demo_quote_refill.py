"""Offline regression checks for the opt-in rehearsal-only quote refill."""
import csv
from pathlib import Path
import sys
import textwrap
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]

class DemoQuoteRefillTest(unittest.TestCase):
    def run_embedded(self, fill_missing, existing, active=1):
        source=(ROOT/"iris/SecondSource/Setup.cls").read_text()
        body=source.split("ClassMethod EnsureActiveSpotQuotes(", 1)[1].split("[ Language = python ]\n{\n",1)[1].split("\n}",1)[0]
        namespace={}
        exec("def run(fillMissing):\n"+textwrap.indent(textwrap.dedent(body),"    "),namespace)
        inserted=[]
        def new_quote():
            q=SimpleNamespace()
            q._Save=lambda: inserted.append(q.QuoteId) or 1
            return q
        sql=Mock()
        sql.exec=Mock(side_effect=lambda statement: [(x,) for x in existing] if statement.startswith("SELECT QuoteId") else [])
        sql.prepare=Mock(return_value=SimpleNamespace(execute=lambda _: [(active,)]))
        iris=SimpleNamespace(sql=sql,cls=lambda _: SimpleNamespace(_New=new_quote),
                             system=SimpleNamespace(Status=SimpleNamespace(IsError=lambda _: False)))
        path=ROOT/"data/backup_supplier_offers.csv"
        with patch.dict(sys.modules,{"iris":iris}), patch("pathlib.Path",return_value=path):
            namespace["run"](fill_missing)
        return inserted,[c.args[0] for c in sql.exec.call_args_list]

    def test_missing_synthetic_quotes_only(self):
        with (ROOT/"data/backup_supplier_offers.csv").open() as f:
            fixture_ids={r["quote_id"] for r in csv.DictReader(f)}
        inserted,sql=self.run_embedded(True,{"SQ-001","unrelated-transient"})
        self.assertEqual(set(inserted),fixture_ids-{"SQ-001"})
        self.assertEqual(sql,["SELECT QuoteId FROM SecondSource_Data.SpotQuote"])

    def test_normal_install_does_not_refill_when_active(self):
        inserted,sql=self.run_embedded(False,{"SQ-001"})
        self.assertEqual(inserted,[])
        self.assertEqual(sql,[])

    def test_task_opt_in_and_generic_purge(self):
        task=(ROOT/"iris/SecondSource/Transient/PurgeTask.cls").read_text()
        self.assertIn('PurgeAllSubclasses()',task)
        self.assertIn('If $Get(^SecondSource("demo", "refreshSpotQuotes")) Do ##class(SecondSource.Setup).EnsureActiveSpotQuotes(1)',task)
        self.assertIn('set ^SecondSource("demo","refreshSpotQuotes")=1',(ROOT/"devcloud/start.sh").read_text())

if __name__ == "__main__":
    unittest.main()
