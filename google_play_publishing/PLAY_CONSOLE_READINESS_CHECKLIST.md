# Google Play Store Publishing Package — Master Readiness Checklist

**Project:** Apna GaonBazaar Rural Hyperlocal Platform  
**Maintained Packages:**
1. **Customer — Apna GaonBazaar** (`com.gaonbazaar.customer`, `1.0.2+5001`)
2. **Vendor — Gaon Dukaan** (`com.gaonbazaar.vendor`, `1.0.2+7001`)
3. **Runner — Gaon Mitra** (`com.gaonbazaar.runner`, `1.0.2+7001`)

> This package prepares store assets, policy documentation, legal pages, verified signed `.aab` artifacts, and automated test verification. Nothing has been submitted to Google Play Console automatically; final store declarations, console uploads, and production web/backend deployments below require your action.

---

## Release Artifacts & Upload Key Fingerprint

| App | Package Name | Version Name (`Code`) | `.aab` Output | Verified Size | Upload Certificate SHA-1 / SHA-256 |
|---|---|---|---|---|---|
| **Apna GaonBazaar (Customer)** | `com.gaonbazaar.customer` | `1.0.2` (`5001`) | `01_customer_apna_gaonbazaar/release/com.gaonbazaar.customer-1.0.2+5001.aab` | 61,130,897 bytes (58.3 MB) | SHA-1: `13:9F:59:71:EE:BF:35:D7:3F:00:61:18:1C:F3:44:3B:68:CD:D4:64`<br>SHA-256: `DA:E6:84:89:97:19:0C:75:8B:35:27:68:85:D6:30:29:8C:0A:FD:17:B0:1E:19:03:86:EB:D3:EE:84:B2:29:17` |
| **Gaon Dukaan (Vendor)** | `com.gaonbazaar.vendor` | `1.0.2` (`7001`) | `02_vendor_gaon_dukaan/release/com.gaonbazaar.vendor-1.0.2+7001.aab` | 68,054,825 bytes (64.9 MB) | Same (`gaonbazaar-upload-keystore.jks`, alias verified `jar verified`, valid `2026-11-28` to `2054-04-15`) |
| **Gaon Mitra (Runner)** | `com.gaonbazaar.runner` | `1.0.2` (`7001`) | `03_runner_gaon_mitra/release/com.gaonbazaar.runner-1.0.2+7001.aab` | 67,499,192 bytes (64.37 MB) | Same (`gaonbazaar-upload-keystore.jks`, alias verified `jar verified`, valid `2026-11-28` to `2054-04-15`) |

- `compileSdk = 36`, `targetSdk = 36`, `minSdk = 24` across all three apps.
- Production API URL baked into `.aab` builds: `https://gaonbazaar-village.onrender.com/api/v1`.
- Existing package IDs and keystore preserved; `versionCode` strictly increased above both legacy unified builds (`2004`, `4005`, `4006`) and device split-ABI builds (`4004`, `6005`, `6006`).

---

## 1. READY (Completed & Locally Verified)

- [x] **Cohesive Brand Family Assets (`512×512` Icons, Adaptive Icons, `1024×500` Feature Graphics):**
  - Green Customer icon + adaptive foreground/background/monochrome mipmaps (`mdpi`–`xxxhdpi` + `anydpi-v26`) + Feature Graphic (`1024×500` RGB PNG).
  - Orange Vendor icon + adaptive mipmaps + Feature Graphic (`1024×500` RGB PNG).
  - Blue Runner icon + adaptive mipmaps + Feature Graphic (`1024×500` RGB PNG).
  - App names updated to `Apna GaonBazaar`, `Gaon Dukaan`, `Gaon Mitra` (`android:roundIcon="@mipmap/ic_launcher_round"` wired).
- [x] **Store Listing Copy & Genuine Portrait Screenshots:**
  - English & Hindi titles (`<=30` chars), short descriptions (`<=80` chars), full descriptions, release notes, and category metadata written with verified facts (no fabricated ratings, reviews, or false claims).
  - 19 genuine app screenshots captured from live Flutter Web CanvasKit builds backed by the FastAPI engine (`6` Customer, `6` Vendor, `7` Runner), sized `1080×2100` PNG (`aspect ratio 1.94:1 <= 2.0:1`, Google Play compliant).
- [x] **Privacy Policy, Terms, Contact & Account Deletion (Code + Copy Hardened):**
  - Updated `privacy-policy.html`, `terms.html`, `delete-account.html`, `delete-account.js`, `contact.html` (plus `/index.html` mirrors), `sitemap.xml`, `robots.txt`, `vercel.json`, and `apps/admin/vercel.json`.
  - Fixed accurate `8.0 km` 4-tier delivery matrix (`₹15`/`₹20`/`₹25`/`₹35`), `₹3` platform fee, `₹10` COD fee, `80%` runner share, `180s` cancel window, `2h` issue window, HTTPS/Android Keystore security wording, KYC/e-Aadhaar password non-storage, Razorpay, OpenStreetMap, India Post PIN, and Runner Foreground Location disclosures.
  - Hardened backend `DELETE /api/v1/auth/delete-account` and `POST /api/v1/auth/public-deletion-request` (purging Vendor `Store`, Runner `Runner`, and `PayoutAccount` PII + syncing to Supabase + durable `AuditLog`), and wired clickable `GBLegalAuthFooter` / `GBLegalLinksCard` across all three Flutter apps.
- [x] **Merged Release Manifest & Advertising ID Audit:**
  - Confirmed `com.google.android.gms.permission.AD_ID` is **ABSENT** from all three merged release manifests.
- [x] **Automated Code & Bundle Verification:**
  - `flutter analyze --no-fatal-infos --no-pub packages/design_system packages/api_client apps/customer apps/vendor apps/runner`: **Exit 0** (`0` errors, `0` warnings; 105 pre-existing deprecation/async info hints).
  - Dart/Flutter unit & UI tests (verified after all edits): `packages/design_system` (`6/6`), `packages/api_client` (`3/3`), `apps/customer` (`45/45`), `apps/vendor` (`23/23`), `apps/runner` (`24/24`) — **101/101 passed**.
  - Backend full test suite (verified after final edits): `pytest -v` — **238 passed, 0 failed, 0 skipped** (includes `tests/test_play_reviewer_sandbox.py` shared & isolated sandbox suite).
  - `jarsigner -verify` + `keytool -printcert`: **All 3 local `.aab` bundles verified** (`com.gaonbazaar.customer-1.0.2+5001.aab` should still be swapped with `gaonbazaar-customer-release-aab` from GitHub Actions run `47531453546` to include `GOOGLE_MAPS_ANDROID_API_KEY` + `home_tab.dart` saved-address auto-load).

---

## 2. NEEDS FIX / DEPLOY BEFORE SUBMISSION

- [x] **Push & Deploy Public Legal Pages (`www.apnagaonbazaar.in` via Vercel):**
  - Pushed commit `b1087fc` to `main` (without `.aab` files or signing keys/credentials); Vercel deployment succeeded cleanly.
  - Verified live unauthenticated HTTP `200` on `/privacy-policy`, `/terms`, `/delete-account`, `/contact`, `/support`, and `delete-account.js`.
- [ ] **Deploy Shared Play Reviewer Support (`0e5985c42aff10744c009f17d39e335b4d904cc9`) on Render (`srv-dbk3qqk9v7es73bkbbag`):**
  - Shared Play Store reviewer authentication (`PLAY_STORE_REVIEW_ENABLED=true`, `PLAY_REVIEW_SHARED_PHONE`, `PLAY_REVIEW_SHARED_CODE`) and strict Customer/Vendor/Runner role isolation are implemented and pushed to `main` at commit `0e5985c42aff10744c009f17d39e335b4d904cc9`.
  - **Action in `https://dashboard.render.com/web/srv-dbk3qqk9v7es73bkbbag`:**
    - Confirm existing Render env vars remain set: `PLAY_STORE_REVIEW_ENABLED=true`, `PLAY_REVIEW_SHARED_PHONE`, `PLAY_REVIEW_SHARED_CODE`
    - Trigger **Manual Deploy -> Deploy latest commit (`0e5985c42aff10744c009f17d39e335b4d904cc9`)** if not already deploying, then verify `GET https://gaonbazaar-village.onrender.com/health` reports `"commit": "0e5985c42aff10744c009f17d39e335b4d904cc9"`.
- [ ] **Download / Swap Maps-Enabled Customer `.aab` (`47531453546`):**
  - GitHub Actions workflow **`GaonBazaar Android Review Builds`** run **`47531453546`** (`https://github.com/dhiraj128/GaonBazaar-Village/actions/runs/47531453546`) was triggered on commit `986c14c` (`target_app=customer`, `build_mode=appbundle`) so the Customer `.aab` includes both `GOOGLE_MAPS_ANDROID_API_KEY` and the saved-address auto-load update in `home_tab.dart`. Download `gaonbazaar-customer-release-aab` from that completed run and replace `google_play_publishing/01_customer_apna_gaonbazaar/release/com.gaonbazaar.customer-1.0.2+5001.aab` before uploading to Play Console. (Vendor `.aab` `7001` and Runner `.aab` `7001` required no client edits.)
- [ ] **Verify/Confirm Monitored Business Support Inboxes & Entity Details:**
  - All Play Store copy and legal pages reference `support@apnagaonbazaar.in`, `contact@apnagaonbazaar.in`, Grievance Officer `Dhiraj Kumar`, and address `Minapur Block, Muzaffarpur District, Bihar - 843128, India`.
  - **Action:** Confirm these mailboxes actively receive mail and replace `"Apna GaonBazaar"` with your registered proprietor / MSME / LLP / Pvt Ltd legal name if required by Play Organization verification or Indian E-Commerce Rules.
- [ ] **Evaluate OpenStreetMap Tile Usage Policy at Scale (Vendor & Runner):**
  - `flutter_map` displays a build/test reminder regarding `https://operations.osmfoundation.org/policies/tiles`. Keep attribution visible and migrate to a dedicated tile provider if daily tile requests grow beyond hobby/early-rollout traffic.

---

## 3. USER PLAY CONSOLE ACTIONS (Per-App Console Checklist)

- [ ] **App Access Instructions (ALL 3 APPS — CRITICAL):**
  - All three apps use Mobile SMS OTP login. Google Play reviewers **cannot** test authenticated flows unless you supply your shared reviewer phone (`PLAY_REVIEW_SHARED_PHONE`) and 6-digit access code (`PLAY_REVIEW_SHARED_CODE`) under **Play Console -> App content -> App access -> All or some functionality is restricted**.
  - **Action:** Once Render serves `0e5985c42aff10744c009f17d39e335b4d904cc9` and all three reviewer logins are tested live against `https://gaonbazaar-village.onrender.com`, paste the shared phone/code with per-app instructions into Play Console before submitting for review.
- [ ] **Data Safety Forms (ALL 3 APPS):**
  - Complete using the per-app tables in `*/play_policy_and_data_safety.md`. Specifically declare HTTPS encryption in transit and link the live account deletion URL `https://www.apnagaonbazaar.in/delete-account`.
- [ ] **Advertising ID (`AD_ID`) Declaration (ALL 3 APPS):**
  - Select **No** (no advertising ID used; confirmed absent from all three merged release manifests).
- [ ] **Target Audience & Content Rating (IARC Questionnaire):**
  - **Apna GaonBazaar (Customer):** Family-safe e-commerce shopping for local village essentials; typically target `13+` or `18+` depending on whether you want Google Play Families/account-holder checkout rules simplified (`18+` avoids child-directed Family Policy complexity since minors generally do not transact COD/Razorpay independently).
  - **Gaon Dukaan (Vendor) & Gaon Mitra (Runner):** Select **18+ only** (`Adults` target audience) because both apps enforce `18+` Aadhaar KYC age verification and payout onboarding.
- [ ] **Financial Features & Government ID / KYC Declarations (Vendor & Runner):**
  - Declare payment/payout onboarding (`UPI` / bank settlement details) and statutory seller/partner identity verification (`UIDAI` offline Aadhaar QR / sanitized redacted KYC review — never storing Aadhaar XML zip passwords or full unmasked numbers in raw UI responses).
- [ ] **Foreground Service Declaration (CRITICAL FOR RUNNER — `com.gaonbazaar.runner`):**
  - `Gaon Mitra` declares `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_LOCATION` (and `geolocator` merges `GeolocatorLocationService` with `android:foregroundServiceType="location"`).
  - **Action:** In Play Console -> App content -> Foreground service permissions, declare **Location** (`Active delivery order tracking`), explain user benefit (`live customer & store dispatch tracking during an accepted delivery, stopped automatically upon completion`), and upload a short screen-recording video showing the delivery toggle/active delivery route and persistent notification.
  - Note: Customer and Vendor do not declare `FOREGROUND_SERVICE*` permissions, though `geolocator_android` includes the `GeolocatorLocationService` service entry in their merged manifest. If Play Console automated checks prompt on Customer or Vendor, clarify that only one-shot foreground location (`getCurrentPosition`) is invoked on user button tap and no foreground service is started.
- [ ] **Optional Real-Device Screenshots Upgrade:**
  - Included screenshots are genuine `1080×2100` captures from live Flutter CanvasKit Web views against the real FastAPI backend (captured because no ADB device or Android emulator was attached in this workspace). If desired, you can supplement them with physical Android screenshots of the live camera Aadhaar QR scanner (`mobile_scanner`) and Google Maps screen (once `GOOGLE_MAPS_ANDROID_API_KEY` is added).
