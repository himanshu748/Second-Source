#!/usr/bin/env python3
"""Download the official CrunchCo Holiday Rush snapshot into ./dataset.

Per InterSystems contest guidelines, the 17 official CrunchCo CSV files are
fetched on install from the pinned commit of isc-chlangle/sc-developer-contest-setup
and verified against SHA-256 checksums rather than committed to this repository.
"""

from __future__ import annotations

import hashlib
from pathlib import Path
import sys
import urllib.request

ROOT = Path(__file__).resolve().parent
DATASET_DIR = ROOT / "dataset"
SOURCE_REPO = "isc-chlangle/sc-developer-contest-setup"
SOURCE_COMMIT = "0d839e1ef5915e6890657341d14586da55e49bfe"
BASE_URL = f"https://raw.githubusercontent.com/{SOURCE_REPO}/{SOURCE_COMMIT}/dataset/"

CHECKSUMS: dict[str, str] = {
    "BOM.csv": "840d398e22e3787031881cc6ba788cf7108c64499f54f41ca6bff1e911a77c16",
    "carriers.csv": "d695064972435872dfd46cdd3e29888eba22b99d1dc3c247952b970f65859d34",
    "customers.csv": "b81852662e326fd924b3231fe566041f185a6e4264d051e755691530128526f3",
    "demandPlan.csv": "a2dba63922291d3984ebfdd737bc74f3830248ce4d3fb9bd367d3c8c4fcd95d3",
    "inventoryThresholds.csv": "43ce0abefbb8a17e045eb98ae79722fa1f2767dc8fde9300d0399d1c90497047",
    "locations.csv": "d11d1ab784af399a3680ebda2fd6a6583256a9888f6579a7f300c7bbad6e6b45",
    "productInventory.csv": "18791bc28acfb60d9817953a66834a31b1417be0d794702c0a09ca5274315104",
    "products.csv": "f94d761d56e7a3d0efee4edc5bdb36565413592c5e1f941d370077978b98de52",
    "purchaseOrderLines.csv": "7a3a2ff748127ff2f2e4744740a2c31e927806a5fd913aa55aa6a8753246de08",
    "purchaseOrders.csv": "86835e24850b17af4c3d89dbeb044234d479276cff82198ef716b465b89788a3",
    "salesOrderLines.csv": "3f3366b587f2eb19a53517fe208662f3e0b62023d812f618ec6ce438ece23496",
    "salesOrders.csv": "c69f348703a51cf5eddb7a8397734d513f77bf786a12e9806473c65badaad0f1",
    "salesShipmentLines.csv": "77244e2237fb9b971f25c6221fa4e8ae69796a2efd84e772ec76907fd8731c53",
    "salesShipments.csv": "36029ccddf1173d4a2b91f51c79fbbd0cdad23180e7912ed8c4f27e4f24dc705",
    "suppliers.csv": "dcda6dc4e0ec31760853ec4651e1a1b28d5cb7ed8fd6bd1bbfe87755a12d7db9",
    "supplyShipmentLines.csv": "74df38c647adc75e397775025e56079981e613de021ce441bb2d8fe25ae28967",
    "supplyShipments.csv": "e36b47be75ba9384c4f289753d9b31daa949ffcf823e5a4809be90283b7cdf88",
}


def _sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def ensure_dataset(target: Path = DATASET_DIR, *, quiet: bool = False) -> Path:
    target.mkdir(parents=True, exist_ok=True)
    for filename, expected in CHECKSUMS.items():
        dest = target / filename
        if dest.exists() and _sha256(dest) == expected:
            continue
        url = BASE_URL + filename
        if not quiet:
            print(f"Downloading {filename} from {SOURCE_REPO}@{SOURCE_COMMIT[:7]}...")
        with urllib.request.urlopen(url, timeout=60) as resp:
            payload = resp.read()
        actual = hashlib.sha256(payload).hexdigest()
        if actual != expected:
            raise RuntimeError(
                f"Checksum mismatch for {filename}: expected {expected}, got {actual}"
            )
        tmp = dest.with_suffix(".tmp")
        tmp.write_bytes(payload)
        tmp.replace(dest)
    return target


if __name__ == "__main__":
    try:
        ensure_dataset()
    except Exception as exc:
        sys.exit(f"Failed to fetch official CrunchCo snapshot: {exc}")
    print(f"Official CrunchCo snapshot ready in {DATASET_DIR} ({len(CHECKSUMS)} verified CSVs).")
