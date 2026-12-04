# Trusted UIDAI Public Key Certificates

This directory stores official **non-expired** UIDAI public X.509 certificates loaded by `UidaiCertificateStore` (`backend/app/services/aadhaar_secure_qr.py`) for offline RSA-2048 SHA-256 verification.

## Active Certificate Configured
- **File:** `uidai_offline_publickey_2026.cer` (PEM X.509, RSA-2048, `sha256WithRSAEncryption`)
- **Subject:** `CN=DS Unique Identification Authority of India 06, O=UNIQUE IDENTIFICATION AUTHORITY OF INDIA, ST=Delhi, C=IN`
- **Issuer:** `CN=(n)Code Solutions Sub-CA for DSC 2022, O=Gujarat Narmada Valley Fertilizers and Chemicals Limited, C=IN`
- **Valid (UTC):** `2026-02-03T09:56:12+00:00` to `2029-02-03T17:28:36+00:00`
- **Certificate DER SHA-256:** `e0304b9e61ee3640ecddae2db4b617f2e2678f57dbc2826c2f86ac5c04f277df`
- **Certificate File SHA-256:** `1ea1c3468af581964056203264d470c14b890f928aea72eff611637d88f36a26` (verified against `https://uidai.gov.in/en/data-and-download`)

## Excluded Historical / Expired Certificates
- `uidai_12_06_18_cer.cer` (`CN=DS UNIQUE IDENTIFICATION AUTHORITY OF INDIA 7`) — expired `2021-06-07` — excluded from active production trust.
- `uidai_prod_cdup.cer` (`CN=DS UNIQUE IDENTIFICATION AUTHORITY OF INDIA 4`) — expired `2020-06-07` — excluded from active production trust.
