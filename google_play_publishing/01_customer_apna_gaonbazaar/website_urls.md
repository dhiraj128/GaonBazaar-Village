# Apna GaonBazaar (Customer) — Public URLs & Support Contact

| Field | Value | Notes |
|---|---|---|
| **App Privacy Policy URL** | `https://www.apnagaonbazaar.in/privacy-policy` | Public static HTML; accessible cleanly without login |
| **Terms & Conditions URL** | `https://www.apnagaonbazaar.in/terms` | Covers customer pricing, cancellation (180s), issues (2h) |
| **Account Deletion Request URL** | `https://www.apnagaonbazaar.in/delete-account` | Required in Google Play Data Safety form |
| **Support / Contact Website URL** | `https://www.apnagaonbazaar.in/contact` | Public help & grievance officer contact page (`/support` also rewrites here once deployed) |
| **Developer Marketing / Home Website** | `https://www.apnagaonbazaar.in` | Production portal landing page |
| **Support Email** | `support@apnagaonbazaar.in` | Listed in Store Listing, Legal Pages & Customer App |
| **Grievance / General Contact Email** | `contact@apnagaonbazaar.in` | Listed in Privacy Policy / Contact Desk |
| **Grievance Officer & Address** | `Dhiraj Kumar, Minapur Block, Muzaffarpur District, Bihar - 843128, India` | Verify entity/address before final submission |

> **Deployment Note:** Deploy uncommitted changes in `apps/admin/public/*.html` and `vercel.json` / `apps/admin/vercel.json` before submitting Play Console URLs so `/contact` and updated legal/deletion pages are live on `www.apnagaonbazaar.in`.
