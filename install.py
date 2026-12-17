#!/usr/bin/env python3
"""One-command clean installer for Second-Source on InterSystems SCO CE 2026.1-1.7.3."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time
import urllib.request

from fetch_dataset import ensure_dataset

ROOT = Path(__file__).resolve().parent
COMPOSE = ["docker", "compose"]
PORT = os.getenv("SECOND_SOURCE_PORT", "8096")
BASE_URL = f"http://127.0.0.1:{PORT}"
# Pinned IPM release so a new "latest" installer cannot change the judged install.
IPM_URL = "https://pm.community.intersystems.com/packages/zpm/0.10.11/installer"
IPM_SHA256 = "dd992e92e0958c5cbcb304d7cb73abece561a1b35e76bf1e83746e5fdc070908"
IPM_CACHE = ROOT / "dataset" / "ipm-0.10.11.xml"


def fetch_ipm_installer() -> Path:
    """Download the pinned IPM installer on the host and verify its SHA-256."""
    if IPM_CACHE.exists() and hashlib.sha256(IPM_CACHE.read_bytes()).hexdigest() == IPM_SHA256:
        return IPM_CACHE
    with urllib.request.urlopen(IPM_URL, timeout=120) as response:
        payload = response.read()
    digest = hashlib.sha256(payload).hexdigest()
    if digest != IPM_SHA256:
        raise RuntimeError(f"IPM installer checksum mismatch: {digest}")
    IPM_CACHE.parent.mkdir(parents=True, exist_ok=True)
    IPM_CACHE.write_bytes(payload)
    return IPM_CACHE


def iris_session(namespace: str, commands: str, timeout: int = 180) -> str:
    proc = subprocess.run(
        COMPOSE + ["exec", "-T", "sco", "iris", "session", "IRIS", "-U", namespace],
        input=commands + "\nhalt\n",
        text=True,
        capture_output=True,
        timeout=timeout,
    )
    return proc.stdout + proc.stderr


def run_iris_steps(namespace: str, steps: list[str], secret_to_mask: str) -> None:
    lines = []
    for step in steps:
        lines.append(step)
        lines.append('if $system.Status.IsError(sc) do $system.Status.DisplayError(sc) halt')
    lines.append('write "SECONDSOURCE-OK",!')
    out = iris_session(namespace, "\n".join(lines))
    if "SECONDSOURCE-OK" not in out or "ERROR #" in out:
        raise RuntimeError(out.replace(secret_to_mask, "***"))


def ensure_env() -> str:
    env_path = ROOT / ".env"
    if not env_path.exists() or not env_path.stat().st_size:
        env_path.touch(mode=0o600, exist_ok=True)
        env_path.chmod(0o600)
        key = "Ss7!" + secrets.token_hex(16)
        env_path.write_text(f"SS_USER=SecondSourceDesk\nSS_KEY={key}\n", encoding="utf-8")
        return key
    for line in env_path.read_text(encoding="utf-8").splitlines():
        if line.startswith("SS_KEY="):
            return line.split("=", 1)[1].strip()
    raise RuntimeError("Existing .env is missing SS_KEY")


def main() -> None:
    os.chdir(ROOT)
    print("1/6 Ensuring official CrunchCo dataset (SHA-256 verified)...", flush=True)
    ensure_dataset()

    password = ensure_env()

    print("2/6 Starting InterSystems SCO CE 2026.1-1.7.3 container...", flush=True)
    subprocess.run(COMPOSE + ["up", "-d", "sco"], check=True)

    for _ in range(90):
        out = iris_session(
            "SC", 'if ##class(Ens.Director).IsProductionRunning() write "SC-READY",!'
        )
        if "SC-READY" in out:
            break
        time.sleep(2)
    else:
        raise RuntimeError("SCO production did not become ready in time. Check `docker compose logs sco`.")

    print("3/6 Installing InterSystems Package Manager (IPM/ZPM) if absent...", flush=True)
    ipm_check = iris_session(
        "%SYS", 'write "IPM=",##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main"),!'
    )
    if "IPM=1" not in ipm_check:
        installer = fetch_ipm_installer()
        subprocess.run(
            COMPOSE + ["cp", str(installer), "sco:/tmp/ipm.xml"],
            check=True,
        )
        run_iris_steps(
            "%SYS",
            [
                'set sc=$system.OBJ.Load("/tmp/ipm.xml","ck")',
            ],
            password,
        )
    ipm_map = iris_session("%SYS", 'zpm "enable -map -globally"')
    if "ERROR" in ipm_map.upper():
        raise RuntimeError(f"IPM global mapping failed:\n{ipm_map}")

    print("4/6 Loading & activating second-source IPM module (zpm \"load /secondsource -v\")...", flush=True)
    ipm_load = iris_session("SC", 'zpm "load /secondsource -v"\nzpm "list"')
    if "Activate SUCCESS" not in ipm_load or "second-source" not in ipm_load:
        raise RuntimeError(f"IPM load/activation failed:\n{ipm_load}")

    print("5/6 Loading native SCO tables, custom backup quotes, and building DeepSee cubes...", flush=True)
    run_iris_steps(
        "SC",
        [
            'set sc=##class(SecondSource.Setup).Install()',
        ],
        password,
    )

    print("6/6 Ensuring service user, registering native SCO Business KPIs, and launching console...", flush=True)
    run_iris_steps(
        "%SYS",
        [
            'set sc=1 if \'##class(Security.Users).Exists("SecondSourceDesk") set sc=##class(Security.Users).Create("SecondSourceDesk","%All","'
            + password
            + '","Second-Source Local Service","SC")',
            'set app="/secondsource",p("NameSpace")="SC",p("DispatchClass")="SecondSource.Api",p("AutheEnabled")=32,p("Enabled")=1,p("IsNameSpaceDefault")=0,sc=1',
            "if '##class(Security.Applications).Exists(app) set sc=##class(Security.Applications).Create(app,.p)",
        ],
        password,
    )
    subprocess.run(COMPOSE + ["run", "--rm", "--no-deps", "desk", "bootstrap"], check=True)
    subprocess.run(COMPOSE + ["up", "-d", "--no-deps", "--force-recreate", "desk"], check=True)

    for _ in range(25):
        try:
            with urllib.request.urlopen(BASE_URL + "/api/health", timeout=5) as resp:
                if resp.status == 200:
                    sco_port = os.getenv("SCO_WEB_PORT", "52775")
                    print(f"Second-Source is live at {BASE_URL}", flush=True)
                    print(
                        f"  Native SCO dashboard: http://127.0.0.1:{sco_port}/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=SecondSource/Monday%20Sourcing.dashboard\n"
                        f"  Management portal:    http://127.0.0.1:{sco_port}/csp/sys/%25CSP.Portal.Home.zen?$NAMESPACE=SC\n"
                        "  IRIS sign-in for both: the SS_USER and SS_KEY values in .env",
                        flush=True,
                    )
                    return
        except OSError:
            time.sleep(1)
    raise RuntimeError("Second-Source desk did not respond on /api/health. Check `docker compose logs desk`.")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        sys.exit(f"Install failed: {exc}")
