#!/usr/bin/env python3
"""Second-Source web server & SCO Business KPI bootstrapper.

Runs inside the SCO CE image (stdlib only) to:
  1. `bootstrap`: idempotently register the 5 native SCO Business KPIs in
     /api/SC/scbi/v1/kpi/definitions (handling the SCO CE 2026.1-1.7.3 quirk
     where an empty KPI store returns a JSON object instead of an array).
  2. default: serve the Monday-Morning Operations UI on port 8096 and proxy
     /api/* requests to IRIS /secondsource/* and /api/SC/scbi/v1/*.
"""

from __future__ import annotations

import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import mimetypes
import os
from pathlib import Path
import sys
import urllib.error
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
WEB_DIR = Path(__file__).resolve().parent
KPI_FILE = ROOT / "iris" / "kpi-definitions.json"

SCO_BASE = os.getenv("SCO_BASE_URL", "http://sco:52773")
SCO_USER = os.getenv("SS_USER", "SecondSourceDesk")
SCO_PASS = os.getenv("SS_KEY", "")
LISTEN_PORT = int(os.getenv("SECOND_SOURCE_PORT", "8096"))


def _auth_header() -> str:
    token = base64.b64encode(f"{SCO_USER}:{SCO_PASS}".encode("utf-8")).decode("ascii")
    return f"Basic {token}"


def sco_request(
    path: str,
    *,
    method: str = "GET",
    body: bytes | None = None,
    content_type: str = "application/json",
    timeout: int = 30,
) -> tuple[int, bytes, str]:
    url = SCO_BASE.rstrip("/") + path
    headers = {
        "Authorization": _auth_header(),
        "Accept": "application/json",
    }
    if body is not None:
        headers["Content-Type"] = content_type
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read(), resp.headers.get("Content-Type", "application/json")
    except urllib.error.HTTPError as err:
        return err.code, err.read(), err.headers.get("Content-Type", "application/json")


def list_sco_kpis() -> list[dict]:
    status, raw, _ = sco_request("/api/SC/scbi/v1/kpi/definitions")
    if status >= 400:
        raise RuntimeError(f"Failed to list SCO KPIs ({status}): {raw.decode('utf-8', 'replace')}")
    parsed = json.loads(raw.decode("utf-8") or "[]")
    # SCO CE 2026.1-1.7.3 returns a JSON message object when zero KPIs exist, and a list otherwise.
    if isinstance(parsed, list):
        return parsed
    if isinstance(parsed, dict):
        if isinstance(parsed.get("data"), list):
            return parsed["data"]
        return []
    return []


def bootstrap_kpis() -> None:
    desired = json.loads(KPI_FILE.read_text(encoding="utf-8"))
    existing = {k.get("name") for k in list_sco_kpis() if isinstance(k, dict)}
    created = 0
    for kpi in desired:
        name = kpi["name"]
        if name in existing:
            continue
        payload = json.dumps(kpi).encode("utf-8")
        status, raw, _ = sco_request("/api/SC/scbi/v1/kpi/definitions", method="POST", body=payload)
        if status not in (200, 201):
            raise RuntimeError(
                f"Failed to create SCO KPI {name} ({status}): {raw.decode('utf-8', 'replace')}"
            )
        created += 1
    print(f"SCO Business KPIs ready ({len(desired)} configured, {created} newly registered).", flush=True)


def fetch_sco_kpi_values() -> dict:
    defs = list_sco_kpis()
    ss_defs = [d for d in defs if isinstance(d, dict) and str(d.get("name", "")).startswith("SecondSource")]
    results = []
    for d in ss_defs:
        name = d["name"]
        st, raw, _ = sco_request(f"/api/SC/scbi/v1/kpi/values/{urllib.parse.quote(name)}")
        val_payload = None
        if st == 200:
            try:
                val_payload = json.loads(raw.decode("utf-8"))
            except ValueError:
                val_payload = {"raw": raw.decode("utf-8", "replace")}
        results.append(
            {
                "name": name,
                "label": d.get("label") or name,
                "description": d.get("description", ""),
                "cube": d.get("deepseeKpiSpec", {}).get("cube", ""),
                "measure": d.get("deepseeKpiSpec", {}).get("kpiMeasure", ""),
                "httpStatus": st,
                "value": val_payload,
            }
        )
    return {"count": len(results), "kpis": results}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        return

    def _send(self, code: int, payload: bytes, ctype: str = "application/json; charset=utf-8") -> None:
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)

    def _proxy_iris(self, method: str) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        subpath = parsed.path[len("/api"):]
        if subpath == "/sco-kpis":
            try:
                data = fetch_sco_kpi_values()
                self._send(200, json.dumps(data).encode("utf-8"))
            except Exception as exc:
                self._send(502, json.dumps({"error": str(exc)}).encode("utf-8"))
            return

        target = "/secondsource" + subpath
        if parsed.query:
            target += "?" + parsed.query

        body = None
        if method in ("POST", "PUT", "PATCH"):
            clen = int(self.headers.get("Content-Length", "0") or "0")
            body = self.rfile.read(clen) if clen > 0 else b""

        try:
            st, raw, ctype = sco_request(target, method=method, body=body)
            self._send(st, raw, ctype)
        except Exception as exc:
            self._send(502, json.dumps({"error": str(exc)}).encode("utf-8"))

    def do_GET(self) -> None:
        if self.path.startswith("/api/"):
            self._proxy_iris("GET")
            return
        parsed = urllib.parse.urlsplit(self.path)
        rel = parsed.path.lstrip("/") or "index.html"
        fpath = (WEB_DIR / rel).resolve()
        if not str(fpath).startswith(str(WEB_DIR.resolve())) or not fpath.is_file():
            self._send(404, b"Not Found", "text/plain; charset=utf-8")
            return
        ctype, _ = mimetypes.guess_type(str(fpath))
        self._send(200, fpath.read_bytes(), (ctype or "application/octet-stream") + "; charset=utf-8")

    def do_POST(self) -> None:
        if self.path.startswith("/api/"):
            self._proxy_iris("POST")
            return
        self._send(405, b"Method Not Allowed", "text/plain; charset=utf-8")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "bootstrap":
        bootstrap_kpis()
        sys.exit(0)
    server = ThreadingHTTPServer(("0.0.0.0", LISTEN_PORT), Handler)
    print(f"Second-Source console listening on http://0.0.0.0:{LISTEN_PORT}", flush=True)
    server.serve_forever()
