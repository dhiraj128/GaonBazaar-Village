# Gaon Dukaan (Vendor) — Play Policy, Permissions & Data Safety Audit

**Package:** `com.gaonbazaar.vendor` | **Version:** `1.0.2+7001`  
**Audit Source:** `apps/vendor/build/app/intermediates/merged_manifest/release/outputReleaseAppLinkSettings/AndroidManifest.xml` and `apps/vendor/pubspec.yaml`.

---

## 1. Merged Release Manifest Audit

| Declaration / Permission / Service | Source | Purpose & Compliance Check |
|---|---|---|
| `INTERNET` & `ACCESS_NETWORK_STATE` | App + SDKs | Order sync, catalog search, payout APIs |
| `CAMERA` (`uses-feature android.hardware.camera`) | App + `mobile_scanner` + `image_picker` | Scanning UIDAI Aadhaar Secure QR codes during KYC + optional shop/product/KYC photo capture |
| `ACCESS_FINE_LOCATION` & `ACCESS_COARSE_LOCATION` | App + `geolocator` | One-tap shop pin setup (`getCurrentPosition` on user tap only; **no background location**) |
| `POST_NOTIFICATIONS` | App | Incoming order & onboarding alerts |
| `ImagePickerFileProvider` | `image_picker` | Product/KYC image file upload (`FileProvider`) |
| `com.baseflow.geolocator.GeolocatorLocationService` (`foregroundServiceType="location"`) | Merged by `geolocator_android` | Vendor app **does not** declare `FOREGROUND_SERVICE*` permissions and does not run continuous location services |
| `com.google.android.gms.permission.AD_ID` | **ABSENT** | Verified NOT present in merged manifest |

---

## 2. Google Play Data Safety Form Guide

- **Collects or shares required user data?** **Yes**
- **Encrypted in transit?** **Yes** (HTTPS/TLS + `flutter_secure_storage` Android Keystore for tokens)
- **Deletion URL / In-App Deletion?** **Yes** (`https://www.apnagaonbazaar.in/delete-account` + in-app *Profile -> Delete Account Permanently*)
- **Account deletion behavior (verified in `backend/app/api/v1/auth.py`):** Purges personal user identity (`name`, `phone`, KYC fields), anonymizes `Store` (`owner_name="Deleted Vendor"`, clears `upi_id`, `bank_account_info`, `fssai_license`, `gst_number`, `banner_url`), marks `PayoutAccount` rows `DELETED` with cleared bank/IFSC/UPI PII, and deletes `Notification` rows while retaining statutory audit/tax ledger records (`AuditLog`).

### Data Types Collected
| Play Category | Play Data Type | Collected? | Shared? | Purpose | Optional? |
|---|---|---|---|---|---|
| **Personal info** | Name, Phone number, Store address | Yes | Address/Shop name shown to customers; phone shared strictly as needed for fulfillment | Account auth (OTP), store listing, order coordination | Required |
| **Government ID / KYC** | Masked Aadhaar last-4, DOB, Verified Name/Address (`UIDAI Secure QR`) or Manual Review redacted JPEG | Yes | No (stored encrypted/verified in database; e-Aadhaar PDF password NEVER stored) | 18+ Vendor KYC & merchant compliance | Required to publish store |
| **Location** | Precise / Approximate shop coordinates | Yes (when permitted) | Shared with customers/runners for 8 km store discovery & pickup | Store geocoding | Required for map pin (manual coordinate/village entry also supported) |
| **Financial info** | UPI ID, Bank account number & IFSC (`PayoutAccount`), GST/FSSAI (optional) | Yes | Shared only with admin payout/banking rails | Merchant sales settlement | Required for online payout onboarding |
| **Photos and files** | Product photos, KYC document images/PDFs | Yes (when uploaded) | Product photos shown to buyers; KYC files restricted to Admin Review | Catalog & KYC compliance | Optional/Required per flow |
| **Device or other IDs** | Advertising ID (`AD_ID`) | **No** | **No** | N/A | — |

---

## 3. Required Play Console Declarations
1. **Target Audience:** **18+ only** (`Adults`), matching statutory KYC age check.
2. **Government ID & Financial Features:** Declare UIDAI QR / KYC merchant verification + merchant UPI/Bank settlement payout registration.
3. **App Access:** Supply a revocable Play reviewer test vendor phone/OTP workflow.
4. **Ads:** Contains Ads -> **No**.
5. **OSM Tile Policy Note:** `flutter_map` displays OpenStreetMap attribution; evaluate dedicated tile hosting if merchant traffic scales significantly.
