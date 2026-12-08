# Gaon Mitra (Runner) — Play Policy, Permissions & Data Safety Audit

**Package:** `com.gaonbazaar.runner` | **Version:** `1.0.2+7001`  
**Audit Source:** `apps/runner/build/app/intermediates/merged_manifest/release/outputReleaseAppLinkSettings/AndroidManifest.xml` and `apps/runner/pubspec.yaml`.

---

## 1. Merged Release Manifest Audit

| Declaration / Permission / Service | Source | Purpose & Compliance Check |
|---|---|---|
| `INTERNET` & `ACCESS_NETWORK_STATE` | App + SDKs | Order dispatch, live telemetry, payout sync |
| `ACCESS_FINE_LOCATION` & `ACCESS_COARSE_LOCATION` | App + `geolocator` | 8 km service zone center setup + active order pickup/drop navigation |
| `FOREGROUND_SERVICE` & `FOREGROUND_SERVICE_LOCATION` | App manifest | Active delivery route tracking while Runner is executing an accepted delivery (`foregroundServiceType="location"`) |
| `com.baseflow.geolocator.GeolocatorLocationService` (`foregroundServiceType="location"`) | `geolocator_android` | Runtime Android Foreground Service with persistent notification during active delivery |
| `CAMERA` (`uses-feature android.hardware.camera`) | App + `mobile_scanner` | Scanning UIDAI Aadhaar Secure QR codes during 18+ KYC onboarding |
| `POST_NOTIFICATIONS` | App | Delivery assignments + foreground location notification |
| `com.google.android.gms.permission.AD_ID` | **ABSENT** | Verified NOT present in merged manifest |

---

## 2. Critical Google Play Policy Action: Foreground Service (`LOCATION`)

Google Play requires explicit approval whenever `FOREGROUND_SERVICE_LOCATION` / `foregroundServiceType="location"` is present in a release `.aab`:
1. In **Play Console -> App content -> Foreground service permissions**, select **Location**.
2. Explain clearly:
   - **Core functionality:** Live delivery partner location sharing with the customer and dispatch admin while fulfilling an accepted local village order (`Active Run`), plus matching nearby 8 km pickup opportunities while marked Online.
   - **User-initiated & visible:** Runner explicitly taps Online / accepts a delivery; an ongoing Android status-bar notification remains visible and tracking stops on Offline / Logout / Delivery Completion.
   - **Video Requirement:** Record and upload a brief video showing: (a) location permission prompt, (b) Runner going online / viewing Active Run map & foreground notification, and (c) delivery completion stopping tracking.

---

## 3. Google Play Data Safety Form Guide

- **Collects or shares required user data?** **Yes**
- **Encrypted in transit?** **Yes** (HTTPS/TLS + `flutter_secure_storage` Android Keystore)
- **Deletion URL / In-App Deletion?** **Yes** (`https://www.apnagaonbazaar.in/delete-account` + in-app *Profile -> Delete Account Permanently*)
- **Account deletion behavior (verified in `backend/app/api/v1/auth.py`):** Purges user PII/KYC fields, anonymizes `Runner` (`full_name="Deleted Partner"`, clears `vehicle_number`, `driving_licence_no`, `upi_id`, `bank_account_info`, `current_latitude`/`current_longitude`), marks `PayoutAccount` rows `DELETED` with cleared bank/IFSC/UPI PII, and deletes `Notification` rows while retaining statutory financial/delivery audit records (`AuditLog`).

### Data Types Collected
| Play Category | Play Data Type | Collected? | Shared? | Purpose | Optional? |
|---|---|---|---|---|---|
| **Personal info** | Name, Phone number | Yes | Shown to store/customer strictly during active order fulfillment | Auth (OTP), delivery coordination | Required |
| **Government ID / KYC** | Masked Aadhaar last-4, DOB, Verified details (`UIDAI Secure QR`) or Manual Review file | Yes | No (restricted to Admin Review; e-Aadhaar password NEVER stored) | 18+ delivery partner KYC | Required to go active |
| **Location** | Precise / Approximate location (including active delivery Foreground Service) | Yes | Shared transiently with ordered Customer & Store dispatch during active delivery | Order dispatch, live delivery tracking, 8 km zone matching | Required for active deliveries |
| **Financial info** | UPI ID, Bank account / IFSC (`PayoutAccount`), COD cash ledger & 80% earnings ledger | Yes | Shared only with admin settlement rails | Partner payout disbursement & hub COD reconciliation | Required for payout |
| **Device or other IDs** | Advertising ID (`AD_ID`) | **No** | **No** | N/A | — |

---

## 4. Required Play Console Declarations
1. **Foreground Service (`LOCATION`):** Mandatory questionnaire + demo video (see Section 2).
2. **Target Audience:** **18+ only** (`Adults`), matching statutory KYC age check.
3. **App Access:** Supply a revocable Play reviewer test runner phone/OTP workflow showing both onboarding/zone setup and an active delivery state.
4. **Ads:** Contains Ads -> **No**.
