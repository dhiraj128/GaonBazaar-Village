# Apna GaonBazaar (Customer) — Play Policy, Permissions & Data Safety Audit

**Package:** `com.gaonbazaar.customer` | **Version:** `1.0.2+5001`  
**Audit Source:** `apps/customer/build/app/intermediates/merged_manifest/release/outputReleaseAppLinkSettings/AndroidManifest.xml` and `apps/customer/pubspec.yaml`.

---

## 1. Merged Release Manifest Audit

| Declaration / Permission / Service | Source | Purpose & Compliance Check |
|---|---|---|
| `INTERNET` & `ACCESS_NETWORK_STATE` | App + SDKs | API calls, catalog images, Razorpay checkout |
| `ACCESS_FINE_LOCATION` & `ACCESS_COARSE_LOCATION` | App + `geolocator` | Village delivery address lookup & 8 km store discovery (`getCurrentPosition` on user tap only; **no background location**) |
| `RECORD_AUDIO` | App + `speech_to_text` | Optional voice grocery search (requested only when tapping mic button) |
| `POST_NOTIFICATIONS` | App | Order status & delivery updates |
| `NFC` (`uses-feature required="false"`) & `READ_BASIC_PHONE_STATE` | `razorpay_flutter` / `razorpay_flutter_customui` | Merged by Razorpay Android SDK for card tap/carrier telemetry |
| `ImagePickerFileProvider` | `image_picker` | Uploading order issue evidence photos |
| `com.baseflow.geolocator.GeolocatorLocationService` (`foregroundServiceType="location"`) | Merged by `geolocator_android` | Customer app **does not** declare `FOREGROUND_SERVICE*` permissions and does not invoke background tracking |
| `com.google.android.geo.API_KEY` | `build.gradle.kts` manifest placeholder | Currently `android:value=""` (no key injected during local build). App falls back with an unavailable notice on native Map Picker. Inject key + rebuild if native Google Map pin picker is needed |
| `com.google.android.gms.permission.AD_ID` | **ABSENT** | Verified NOT present in merged manifest |

---

## 2. Google Play Data Safety Form Guide

- **Does your app collect or share any of the required user data types?** **Yes**
- **Is all of the user data collected by your app encrypted in transit?** **Yes** (HTTPS/TLS to `gaonbazaar-village.onrender.com` & payment gateway)
- **Do you provide a way for users to request that their data is deleted?** **Yes** (`https://www.apnagaonbazaar.in/delete-account` + in-app *Privacy & Security -> Delete Account*)
- **Account deletion retention disclosure:** Personal identifiers (name, addresses, notification records, tokens) are anonymized/deleted; statutory order/payment ledger IDs may be retained where legally required (GST/tax/dispute audit) without public marketing use.

### Data Types Collected (Honest Mapping)
| Play Category | Play Data Type | Collected? | Shared? | Purpose | Optional? |
|---|---|---|---|---|---|
| **Personal info** | Name | Yes | No (shared only with fulfilling store/runner) | Account management, delivery coordination | Required |
| **Personal info** | Phone number | Yes | No (shared only with fulfilling order partner / SMS OTP provider) | Authentication, fraud prevention, delivery contact | Required |
| **Personal info** | Address | Yes | No (shared with store/runner to deliver order) | Order fulfillment & 8 km fee calculation | Required for checkout |
| **Location** | Precise / Approximate location | Yes (when permitted) | No | Pinning village delivery address & nearby store filtering | Optional (manual address entry works) |
| **Financial info** | Purchase history / Payment status | Yes | Yes (payment txn refs routed through Razorpay) | Checkout, COD/online accounting, refunds | Required for ordering |
| **Audio** | Voice recordings | Processed ephemerally for speech-to-text | Only if OS speech engine is invoked | Voice grocery search (`speech_to_text`) | Optional |
| **Photos and videos** | Photos | Yes (when uploaded) | No (only reviewed by admin support) | Order issue evidence (`<= 2h`) | Optional |
| **App info and performance** | Crash / operational diagnostics | Minimal API error/audit logs | No | Reliability & fraud prevention | Required |
| **Device or other IDs** | Advertising ID (`AD_ID`) | **No** | **No** | N/A (Ads disabled) | — |

---

## 3. Required Play Console Declarations Summary
1. **Ads:** Does your app contain ads? -> **No**.
2. **App Access:** Provide a dedicated Play reviewer test phone / OTP flow under **App Access** (SMS OTP blocks unauthenticated automated crawling).
3. **Target Audience:** Recommended **18+** (or **13+**) to avoid Play Families Policy child-directed payment restrictions.
4. **Permissions Justification:** If prompted for `RECORD_AUDIO`, justify as user-triggered Hindi/English voice grocery search.
