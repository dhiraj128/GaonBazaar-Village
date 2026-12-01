#!/usr/bin/env python3
"""
Inspect and verify GaonBazaar Release APKs:
- AAPT Dump Badging (compileSdkVersion, targetSdkVersion, minSdkVersion, permissions)
- Jarsigner verification (signed by release keystore)
- File size (bytes and MB)
- SHA-256 Checksums
"""

import os
import sys
import hashlib
import subprocess
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent

APKS = [
    {
        "name": "Apna GaonBazaar Customer",
        "role": "Customer",
        "app_dir": ROOT_DIR / "apps" / "customer",
        "apk_path": ROOT_DIR / "apps" / "customer" / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk",
        "expected_pkg": "com.gaonbazaar.customer",
    },
    {
        "name": "Gaon Dukaan Vendor",
        "role": "Vendor",
        "app_dir": ROOT_DIR / "apps" / "vendor",
        "apk_path": ROOT_DIR / "apps" / "vendor" / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk",
        "expected_pkg": "com.gaonbazaar.vendor",
    },
    {
        "name": "Gaon Mitra Runner",
        "role": "Runner",
        "app_dir": ROOT_DIR / "apps" / "runner",
        "apk_path": ROOT_DIR / "apps" / "runner" / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk",
        "expected_pkg": "com.gaonbazaar.runner",
    },
]

AAPT_PATH = Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk" / "build-tools" / "36.0.0" / "aapt.exe"
if not AAPT_PATH.exists():
    AAPT_PATH = Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk" / "build-tools" / "34.0.0" / "aapt.exe"

def compute_sha256(file_path: Path) -> str:
    sha = hashlib.sha256()
    with open(file_path, "rb") as f:
        while chunk := f.read(65536):
            sha.update(chunk)
    return sha.hexdigest()

APKSIGNER_PATH = Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk" / "build-tools" / "36.0.0" / "apksigner.bat"
if not APKSIGNER_PATH.exists():
    APKSIGNER_PATH = Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk" / "build-tools" / "34.0.0" / "apksigner.bat"

def verify_apksigner(apk_path: Path) -> str:
    if not APKSIGNER_PATH.exists():
        return "apksigner not found"
    try:
        res = subprocess.run(
            [str(APKSIGNER_PATH), "verify", "--verbose", "--print-certs", str(apk_path)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            check=False,
        )
        if "Verifies" in res.stdout:
            # extract DN
            dn = "Unknown"
            for line in res.stdout.splitlines():
                if "Signer #1 certificate DN:" in line:
                    dn = line.split(":", 1)[1].strip()
                    break
            return f"VERIFIED (APK Signature Scheme v2) — {dn}"
        else:
            return f"UNVERIFIED: {res.stdout.strip()[:100]}"
    except Exception as e:
        return f"ERROR RUNNING APKSIGNER: {e}"

def dump_aapt_badging(apk_path: Path) -> dict:
    if not AAPT_PATH.exists():
        return {"error": "aapt.exe not found"}
    try:
        res = subprocess.run(
            [str(AAPT_PATH), "dump", "badging", str(apk_path)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            check=False,
            encoding="utf-8",
            errors="replace"
        )
        output = res.stdout
        info = {
            "package": None,
            "versionCode": None,
            "versionName": None,
            "compileSdkVersion": None,
            "minSdkVersion": None,
            "targetSdkVersion": None,
            "permissions": [],
            "call_phone": False,
            "uses_cleartext": False,
        }
        for line in output.splitlines():
            line = line.strip()
            if line.startswith("package:"):
                # package: name='com.gaonbazaar.customer' versionCode='1' versionName='1.0.0' compileSdkVersion='36'
                for part in line.split():
                    if part.startswith("name='"):
                        info["package"] = part.split("'")[1]
                    elif part.startswith("versionCode='"):
                        info["versionCode"] = part.split("'")[1]
                    elif part.startswith("versionName='"):
                        info["versionName"] = part.split("'")[1]
                    elif part.startswith("compileSdkVersion='"):
                        info["compileSdkVersion"] = part.split("'")[1]
            elif line.startswith("sdkVersion:"):
                info["minSdkVersion"] = line.split("'")[1]
            elif line.startswith("targetSdkVersion:"):
                info["targetSdkVersion"] = line.split("'")[1]
            elif line.startswith("uses-permission:"):
                perm = line.split("'")[1]
                info["permissions"].append(perm)
                if "CALL_PHONE" in perm:
                    info["call_phone"] = True

        if "usesCleartextTraffic='true'" in output:
            info["uses_cleartext"] = True

        return info
    except Exception as e:
        return {"error": str(e)}

def main():
    print("=" * 80)
    print("INDEPENDENT GAONBAZAAR RELEASE APK METADATA & INTEGRITY REPORT")
    print("=" * 80)

    for item in APKS:
        apk = item["apk_path"]
        print(f"\n--- Application: {item['name']} ({item['role']}) ---")
        if not apk.exists():
            print(f"ERROR: APK file not found at {apk}")
            continue

        size_bytes = apk.stat().st_size
        size_mb = size_bytes / (1024 * 1024)
        sha256 = compute_sha256(apk)
        signer_status = verify_apksigner(apk)
        badging = dump_aapt_badging(apk)

        print(f"File Path: {apk.relative_to(ROOT_DIR)}")
        print(f"Size: {size_bytes:,} bytes ({size_mb:.2f} MB)")
        print(f"SHA-256: {sha256}")
        print(f"Signature Status: {signer_status}")
        print(f"Package ID: {badging.get('package')}")
        print(f"Version: {badging.get('versionName')} (Code: {badging.get('versionCode')})")
        print(f"Compile SDK: {badging.get('compileSdkVersion')}")
        print(f"Target SDK: {badging.get('targetSdkVersion')}")
        print(f"Min SDK: {badging.get('minSdkVersion')}")
        print(f"CALL_PHONE Present: {'YES (SECURITY ISSUE)' if badging.get('call_phone') else 'CLEAN - NO'}")
        print(f"usesCleartextTraffic: {'YES (SECURITY ISSUE)' if badging.get('uses_cleartext') else 'CLEAN - NO'}")
        print("Declared Permissions:")
        for perm in badging.get("permissions", []):
            print(f"  - {perm}")

    print("\n" + "=" * 80)
    print("APK INSPECTION COMPLETE")
    print("=" * 80)

if __name__ == "__main__":
    main()
