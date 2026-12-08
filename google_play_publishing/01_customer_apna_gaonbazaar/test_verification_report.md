# Apna GaonBazaar (Customer) — Build & Test Verification Report

- **Package:** `com.gaonbazaar.customer`
- **Version:** `1.0.2` (`versionCode: 5001`)
- **Build Command:** `flutter build appbundle --release --dart-define=API_BASE_URL=https://gaonbazaar-village.onrender.com/api/v1`
- **Release Bundle:** `release/com.gaonbazaar.customer-1.0.2+5001.aab` (`61,130,897 bytes` / `58.3 MB`)
- **Signing Verification (`jarsigner -verify`):** `jar verified.` (`CN=Apna GaonBazaar, OU=Engineering, O=Apna GaonBazaar, L=Muzaffarpur, ST=Bihar, C=IN`, SHA-1 `13:9F:59:71:EE:BF:35:D7:3F:00:61:18:1C:F3:44:3B:68:CD:D4:64`)
- **Static Analysis:** `flutter analyze --no-fatal-infos packages/design_system apps/customer apps/vendor apps/runner --no-pub` exited `0` (`0` errors, `0` warnings; 105 info-level deprecation notices).
- **Automated Tests Run After All Final Edits:**
  - `apps/customer` (`flutter test --no-pub`): **45 passed, 0 failed** (`CUSTOMER_AUDIT_TOTAL_ERRORS=0`).
  - `packages/design_system` (`flutter test --no-pub`): **6 passed, 0 failed**.
  - `packages/api_client` (`flutter test --no-pub`): **3 passed, 0 failed**.
  - Backend full suite (`pytest -v`): **232 passed, 0 failed, 0 skipped**.
- **Important Maps Key & CI Bundle Note:**
  - The local Customer `.aab` (`61,130,897 bytes`) was built with `GOOGLE_MAPS_ANDROID_API_KEY` unset locally (`com.google.android.geo.API_KEY=""`).
  - GitHub Actions workflow **`GaonBazaar Android Review Builds`** run **`47523257595`** (`https://github.com/dhiraj128/GaonBazaar-Village/actions/runs/47523257595`, commit `b1087fc`) injected `secrets.GOOGLE_MAPS_ANDROID_API_KEY` (`len=39`) and `ANDROID_KEYSTORE_BASE64`, producing signed artifact **`gaonbazaar-customer-release-aab`** (`60.9 MB` on runner). Because Azure Blob CDN (`productionresultssa31.blob.core.windows.net`) timed out/throttled from this local network, download `gaonbazaar-customer-release-aab` from that run and place it at `release/com.gaonbazaar.customer-1.0.2+5001.aab` before Play Console upload so native Google Maps selection is enabled.
