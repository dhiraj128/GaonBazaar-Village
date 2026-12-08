# Gaon Dukaan (Vendor) — Build & Test Verification Report

- **Package:** `com.gaonbazaar.vendor`
- **Version:** `1.0.2` (`versionCode: 7001`)
- **Build Command:** `flutter build appbundle --release --dart-define=API_BASE_URL=https://gaonbazaar-village.onrender.com/api/v1`
- **Release Bundle:** `release/com.gaonbazaar.vendor-1.0.2+7001.aab` (`68,054,825 bytes` / `64.9 MB`)
- **Signing Verification (`jarsigner -verify`):** `jar verified.` (`CN=Apna GaonBazaar, OU=Engineering, O=Apna GaonBazaar, L=Muzaffarpur, ST=Bihar, C=IN`, SHA-1 `13:9F:59:71:EE:BF:35:D7:3F:00:61:18:1C:F3:44:3B:68:CD:D4:64`)
- **Static Analysis:** `flutter analyze --no-fatal-infos packages/design_system apps/customer apps/vendor apps/runner --no-pub` exited `0` (`0` errors, `0` warnings).
- **Automated Tests Run After All Final Edits:**
  - `apps/vendor` (`flutter test --no-pub`): **23 passed, 0 failed** (`VENDOR_AUDIT_TOTAL_ERRORS=0`).
  - `packages/design_system` (`flutter test --no-pub`): **6 passed, 0 failed**.
  - `packages/api_client` (`flutter test --no-pub`): **3 passed, 0 failed**.
  - Backend full suite (`pytest -v`): **232 passed, 0 failed, 0 skipped**.
