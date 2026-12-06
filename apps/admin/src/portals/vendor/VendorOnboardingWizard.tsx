import React, { useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Crosshair,
  Loader2,
  MapPin,
  Search,
  Store,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
  reverseGeocodeCoords,
  searchGeoPlaces,
  type CategoryItem,
  type GeoSearchPlace,
  type PortalLang,
  type PortalUser,
  type StoreItem,
} from '../shared/apiClient';
import LeafletMap from '../shared/LeafletMap';
import AadhaarKycStep from '../shared/AadhaarKycStep';
import PayoutStep, { type PayoutDraft } from '../shared/PayoutStep';

const FALLBACK_STORE_CATEGORIES = [
  'Grocery',
  'Vegetables & Fruits',
  'Dairy & Eggs',
  'Bakery & Snacks',
  'Household & Cleaning',
  'Personal Care',
  'Pharmacy',
  'Electronics & Hardware',
];

interface Props {
  lang: PortalLang;
  user: PortalUser;
  categories: CategoryItem[];
  existingStore?: StoreItem | null;
  onCompleted: (store: StoreItem, updatedUser?: PortalUser) => void;
}

export const VendorOnboardingWizard: React.FC<Props> = ({
  lang,
  user,
  categories,
  existingStore,
  onCompleted,
}) => {
  const isHi = lang === 'hi';
  const [step, setStep] = useState<1 | 2 | 3 | 4 | 5>(1);
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  // Step 1: Store Details (Owner Name comes from Aadhaar KYC in Step 3!)
  const [shopName, setShopName] = useState(existingStore?.shop_name || '');
  const [category, setCategory] = useState(existingStore?.category || 'Grocery');

  // Step 2: Store Location
  const [coords, setCoords] = useState<[number, number]>([
    existingStore?.latitude || DEFAULT_COORDS.lat,
    existingStore?.longitude || DEFAULT_COORDS.lng,
  ]);
  const [village, setVillage] = useState(existingStore?.village || DEFAULT_COORDS.village);
  const [panchayat, setPanchayat] = useState(existingStore?.panchayat || '');
  const [landmark, setLandmark] = useState(existingStore?.landmark || '');
  const [block, setBlock] = useState(existingStore?.block || DEFAULT_COORDS.block);
  const [district, setDistrict] = useState(existingStore?.district || DEFAULT_COORDS.district);
  const [stateName, setStateName] = useState(existingStore?.state || DEFAULT_COORDS.state);
  const [pinCode, setPinCode] = useState(existingStore?.pin_code || DEFAULT_COORDS.pin_code);
  const [searchQ, setSearchQ] = useState('');
  const [places, setPlaces] = useState<GeoSearchPlace[]>([]);
  const [detecting, setDetecting] = useState(false);

  // Step 3: Aadhaar KYC
  const [kycVerified, setKycVerified] = useState(
    Boolean(user.aadhaar_verified || existingStore?.aadhaar_verified)
  );
  const [kycManualSubmitted, setKycManualSubmitted] = useState(
    Boolean(user.manual_kyc_submitted || existingStore?.manual_kyc_submitted)
  );
  const [verifiedName, setVerifiedName] = useState(
    user.verified_identity_name || user.name || existingStore?.owner_name || ''
  );
  const [maskedAadhaar, setMaskedAadhaar] = useState(user.masked_aadhaar || null);

  // Step 4: Payout & Optional Licenses
  const [payout, setPayout] = useState<PayoutDraft>({
    payout_method: 'upi',
    upi_id: existingStore?.upi_id && existingStore.upi_id !== 'NOT_CONFIGURED' ? existingStore.upi_id : '',
    confirm_upi_id:
      existingStore?.upi_id && existingStore.upi_id !== 'NOT_CONFIGURED' ? existingStore.upi_id : '',
    account_holder_name: verifiedName,
    account_number: '',
    confirm_account_number: '',
    ifsc_code: '',
  });
  const [fssai, setFssai] = useState(existingStore?.fssai_license || '');
  const [gst, setGst] = useState(existingStore?.gst_number || '');

  const categoryChoices =
    categories.length > 0 ? categories.map((c) => c.name_en) : FALLBACK_STORE_CATEGORIES;

  const reverseFill = async (lat: number, lng: number) => {
    setCoords([lat, lng]);
    try {
      const g = await reverseGeocodeCoords('vendor', lat, lng);
      if (g.village) setVillage(g.village);
      if (g.panchayat) setPanchayat(g.panchayat);
      if (g.landmark) setLandmark(g.landmark);
      if (g.block) setBlock(g.block);
      if (g.district) setDistrict(g.district);
      if (g.state) setStateName(g.state);
      if (g.pin_code) setPinCode(g.pin_code);
    } catch {
      // Non-fatal
    }
  };

  const handleDetectGps = () => {
    if (!navigator.geolocation) {
      setError(isHi ? 'GPS समर्थित नहीं है।' : 'Browser geolocation is not supported.');
      return;
    }
    setDetecting(true);
    setError(null);
    navigator.geolocation.getCurrentPosition(
      async (pos) => {
        await reverseFill(
          Number(pos.coords.latitude.toFixed(6)),
          Number(pos.coords.longitude.toFixed(6))
        );
        setDetecting(false);
      },
      () => {
        setDetecting(false);
        setError(isHi ? 'GPS नहीं मिल सका, नक्शे पर दुकान चुनें।' : 'Could not detect GPS. Tap map or search village below.');
      },
      { enableHighAccuracy: true, timeout: 10000 }
    );
  };

  const handlePlaceSearch = async () => {
    if (searchQ.trim().length < 2) return;
    setError(null);
    try {
      const list = await searchGeoPlaces('vendor', searchQ.trim(), coords[0], coords[1]);
      setPlaces(list);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Location search failed');
    }
  };

  const validateAndNext = () => {
    setError(null);
    if (step === 1) {
      if (shopName.trim().length < 3) {
        setError(isHi ? 'कृपया अपनी दुकान का पूरा नाम लिखें (कम से कम 3 अक्षर)।' : 'Enter your Shop Name (at least 3 characters).');
        return;
      }
      setStep(2);
    } else if (step === 2) {
      if (!village.trim()) {
        setError(isHi ? 'कृपया अपने गाँव / बाजार का नाम दर्ज करें।' : 'Village / Town name is required.');
        return;
      }
      setStep(3);
    } else if (step === 3) {
      if (!kycVerified && !kycManualSubmitted) {
        setError(
          isHi
            ? 'आगे बढ़ने से पहले कृपया आधार 18+ KYC (QR या दस्तावेज़) पूरा करें।'
            : 'Please complete 18+ Aadhaar KYC verification before continuing.'
        );
        return;
      }
      if (!payout.account_holder_name && verifiedName) {
        setPayout((p) => ({ ...p, account_holder_name: verifiedName }));
      }
      setStep(4);
    } else if (step === 4) {
      if (payout.payout_method === 'upi') {
        const u1 = payout.upi_id.trim().toLowerCase();
        const u2 = payout.confirm_upi_id.trim().toLowerCase();
        if (!/^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$/.test(u1)) {
          setError(isHi ? 'कृपया मान्य बिज़नेस UPI ID दर्ज करें।' : 'Enter a valid Business UPI ID.');
          return;
        }
        if (u1 !== u2) {
          setError(isHi ? 'UPI ID मेल नहीं खा रही।' : 'UPI ID confirmation does not match.');
          return;
        }
      } else {
        const a1 = payout.account_number.replace(/\D/g, '');
        const a2 = payout.confirm_account_number.replace(/\D/g, '');
        if (a1.length < 9 || a1.length > 18 || a1 !== a2) {
          setError(isHi ? 'कृपया सही बैंक खाता संख्या और पुष्टि दर्ज करें।' : 'Enter valid matching 9-18 digit bank account numbers.');
          return;
        }
        if (!/^[A-Z]{4}0[A-Z0-9]{6}$/.test(payout.ifsc_code.trim().toUpperCase())) {
          setError(isHi ? 'मान्य 11-अक्षरी IFSC कोड दर्ज करें।' : 'Enter a valid 11-character IFSC code.');
          return;
        }
      }
      setStep(5);
    }
  };

  const handleSubmit = async () => {
    setError(null);
    setSubmitting(true);
    try {
      const store = await apiFetch<StoreItem>('vendor', '/stores/onboard', {
        method: 'POST',
        body: JSON.stringify({
          shop_name: shopName.trim(),
          category: category.trim(),
          latitude: coords[0],
          longitude: coords[1],
          village: village.trim(),
          panchayat: panchayat.trim() || undefined,
          landmark: landmark.trim() || undefined,
          block: block.trim(),
          district: district.trim(),
          state: stateName.trim(),
          pin_code: pinCode.trim() || undefined,
          payout_method: payout.payout_method,
          upi_id: payout.payout_method === 'upi' ? payout.upi_id.trim().toLowerCase() : undefined,
          confirm_upi_id: payout.payout_method === 'upi' ? payout.confirm_upi_id.trim().toLowerCase() : undefined,
          account_holder_name:
            payout.payout_method === 'bank' ? (payout.account_holder_name || verifiedName).trim() : undefined,
          account_number: payout.payout_method === 'bank' ? payout.account_number.replace(/\D/g, '') : undefined,
          confirm_account_number:
            payout.payout_method === 'bank' ? payout.confirm_account_number.replace(/\D/g, '') : undefined,
          ifsc_code: payout.payout_method === 'bank' ? payout.ifsc_code.trim().toUpperCase() : undefined,
          fssai_license: fssai.trim() || undefined,
          gst_number: gst.trim() || undefined,
        }),
      });
      onCompleted(store, {
        ...user,
        name: verifiedName || user.name,
        aadhaar_verified: kycVerified,
        manual_kyc_submitted: kycManualSubmitted,
      });
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Store submission failed');
    } finally {
      setSubmitting(false);
    }
  };

  const titles = isHi
    ? ['दुकान विवरण', 'दुकान लोकेशन', '18+ आधार KYC', 'बैंक / UPI पेआउट', 'समीक्षा और सबमिट']
    : ['Shop Details', 'Store Location', '18+ Aadhaar KYC', 'Payout Account', 'Review & Submit'];

  return (
    <div className="max-w-2xl mx-auto p-4 sm:p-6">
      <div className="bg-white rounded-3xl border border-slate-200 shadow-lg p-5 sm:p-8 space-y-6">
        <div className="flex items-center justify-between gap-3">
          <div className="flex items-center gap-3">
            <div className="w-11 h-11 rounded-2xl bg-orange-100 text-orange-700 flex items-center justify-center">
              <Store className="w-6 h-6" />
            </div>
            <div>
              <h1 className="text-lg sm:text-xl font-black text-slate-900">
                {isHi ? 'गाँव दुकान पंजीकरण' : 'Gaon Dukaan Partner Onboarding'}
              </h1>
              <p className="text-xs font-bold text-orange-700">
                Step {step} of 5 — {titles[step - 1]}
              </p>
            </div>
          </div>
          <span className="px-3 py-1 rounded-full bg-emerald-50 border border-emerald-200 text-[11px] font-extrabold text-emerald-800">
            0% Commission
          </span>
        </div>

        {/* Stepper progress bar */}
        <div className="grid grid-cols-5 gap-1.5">
          {[1, 2, 3, 4, 5].map((s) => (
            <div
              key={s}
              className={`h-2 rounded-full transition ${
                s <= step ? 'bg-orange-600' : 'bg-slate-200'
              }`}
            />
          ))}
        </div>

        {error && (
          <div className="flex items-start gap-2 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{error}</span>
          </div>
        )}

        {/* Step 1: Shop Name & Category (Owner identity comes from Aadhaar) */}
        {step === 1 && (
          <div className="space-y-4">
            <div className="p-3 rounded-xl bg-orange-50 border border-orange-200 text-xs text-orange-900 font-semibold">
              {isHi
                ? 'दुकान मालिक का कानूनी नाम चरण 3 में आपके UIDAI आधार कार्ड से स्वतः सत्यापित किया जाएगा।'
                : 'Your legal owner name is verified automatically from Aadhaar KYC in Step 3.'}
            </div>
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1.5">
                {isHi ? 'दुकान का नाम *' : 'Shop / Dukaan Name *'}
              </label>
              <input
                type="text"
                value={shopName}
                onChange={(e) => setShopName(e.target.value)}
                placeholder={isHi ? 'उदा. गुप्ता किराना स्टोर' : 'e.g. Gupta Kirana Store'}
                className="w-full px-3.5 py-2.5 rounded-xl border border-slate-300 text-sm font-bold outline-none focus:ring-2 focus:ring-orange-500"
              />
            </div>
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1.5">
                {isHi ? 'दुकान की मुख्य श्रेणी *' : 'Primary Store Category *'}
              </label>
              <select
                value={category}
                onChange={(e) => setCategory(e.target.value)}
                className="w-full px-3.5 py-2.5 rounded-xl border border-slate-300 text-sm font-bold bg-white"
              >
                {categoryChoices.map((c) => (
                  <option key={c} value={c}>
                    {c}
                  </option>
                ))}
              </select>
            </div>
          </div>
        )}

        {/* Step 2: Store Location */}
        {step === 2 && (
          <div className="space-y-3">
            <div className="flex flex-wrap gap-2">
              <button
                type="button"
                disabled={detecting}
                onClick={handleDetectGps}
                className="px-3.5 py-2 rounded-xl bg-orange-600 hover:bg-orange-700 text-white text-xs font-extrabold flex items-center gap-1.5"
              >
                {detecting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Crosshair className="w-4 h-4" />}
                {isHi ? 'दुकान की लाइव GPS लोकेशन लें' : 'Detect Shop GPS'}
              </button>
              <div className="flex-1 min-w-[200px] flex gap-1.5">
                <input
                  type="text"
                  value={searchQ}
                  onChange={(e) => setSearchQ(e.target.value)}
                  placeholder={isHi ? 'गाँव या पिनकोड खोजें...' : 'Search village or PIN...'}
                  className="flex-1 px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
                <button
                  type="button"
                  onClick={() => void handlePlaceSearch()}
                  className="px-3 py-2 rounded-xl bg-slate-900 text-white text-xs font-bold"
                >
                  <Search className="w-4 h-4" />
                </button>
              </div>
            </div>

            {places.length > 0 && (
              <div className="max-h-32 overflow-y-auto border border-slate-200 rounded-xl divide-y divide-slate-100 bg-slate-50">
                {places.map((p, idx) => (
                  <button
                    key={idx}
                    type="button"
                    onClick={async () => {
                      await reverseFill(p.latitude ?? p.lat ?? coords[0], p.longitude ?? p.lng ?? coords[1]);
                      setPlaces([]);
                    }}
                    className="w-full text-left px-3 py-2 text-xs hover:bg-orange-50 font-semibold"
                  >
                    {p.display_name || [p.village || p.name, p.block, p.district].filter(Boolean).join(', ')}
                  </button>
                ))}
              </div>
            )}

            <LeafletMap
              center={coords}
              zoom={15}
              interactive
              onSelectPosition={(lat, lng) => void reverseFill(lat, lng)}
              className="h-52 w-full rounded-2xl overflow-hidden border border-slate-200"
            />

            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'गाँव / कस्बा *' : 'Village *'}</label>
                <input type="text" value={village} onChange={(e) => setVillage(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'पंचायत' : 'Panchayat'}</label>
                <input type="text" value={panchayat} onChange={(e) => setPanchayat(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'पहचान चिह्न' : 'Landmark'}</label>
                <input type="text" value={landmark} onChange={(e) => setLandmark(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'प्रखंड' : 'Block'}</label>
                <input type="text" value={block} onChange={(e) => setBlock(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'जिला' : 'District'}</label>
                <input type="text" value={district} onChange={(e) => setDistrict(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'पिनकोड' : 'PIN Code'}</label>
                <input type="text" maxLength={6} value={pinCode} onChange={(e) => setPinCode(e.target.value.replace(/\D/g, ''))} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
            </div>
          </div>
        )}

        {/* Step 3: Mandatory 18+ Aadhaar KYC */}
        {step === 3 && (
          <AadhaarKycStep
            role="vendor"
            lang={lang}
            isVerified={kycVerified}
            isManualSubmitted={kycManualSubmitted}
            verifiedName={verifiedName}
            maskedAadhaar={maskedAadhaar}
            onSuccess={(info) => {
              setKycVerified(info.verified);
              setKycManualSubmitted(info.manualSubmitted);
              setVerifiedName(info.name);
              setMaskedAadhaar(info.maskedAadhaar || null);
            }}
          />
        )}

        {/* Step 4: Bank / UPI Payout & Optional Licenses */}
        {step === 4 && (
          <div className="space-y-4">
            <PayoutStep
              role="vendor"
              lang={lang}
              draft={payout}
              onChange={setPayout}
              defaultHolderName={verifiedName}
              shopName={shopName}
            />
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-2 border-t border-slate-100">
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">
                  {isHi ? 'FSSAI लाइसेंस (वैकल्पिक)' : 'FSSAI License (Optional)'}
                </label>
                <input
                  type="text"
                  value={fssai}
                  onChange={(e) => setFssai(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">
                  {isHi ? 'GSTIN नंबर (वैकल्पिक)' : 'GSTIN Number (Optional)'}
                </label>
                <input
                  type="text"
                  value={gst}
                  onChange={(e) => setGst(e.target.value.toUpperCase())}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold uppercase"
                />
              </div>
            </div>
          </div>
        )}

        {/* Step 5: Final Review & Submit */}
        {step === 5 && (
          <div className="space-y-3 p-4 rounded-2xl bg-slate-50 border border-slate-200 text-xs">
            <div className="flex items-center gap-2 font-extrabold text-emerald-700">
              <CheckCircle2 className="w-4 h-4" />
              {isHi ? 'पंजीकरण विवरण की जांच करें' : 'Confirm Store Registration Summary'}
            </div>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 pt-1">
              <div><span className="text-slate-500">Shop:</span> <strong>{shopName} ({category})</strong></div>
              <div><span className="text-slate-500">Verified Owner:</span> <strong>{verifiedName || 'Verified Resident'}</strong></div>
              <div><span className="text-slate-500">Address:</span> <strong><MapPin className="inline w-3 h-3" /> {village}, {block}, {district}</strong></div>
              <div>
                <span className="text-slate-500">Payout:</span>{' '}
                <strong>
                  {payout.payout_method === 'upi'
                    ? `UPI (${payout.upi_id})`
                    : `Bank ••••${payout.account_number.slice(-4)} (${payout.ifsc_code})`}
                </strong>
              </div>
            </div>
          </div>
        )}

        {/* Step Navigation Buttons */}
        <div className="flex items-center justify-between pt-2 border-t border-slate-100">
          {step > 1 ? (
            <button
              type="button"
              onClick={() => setStep((s) => (s - 1) as 1 | 2 | 3 | 4 | 5)}
              className="px-4 py-2.5 rounded-xl border border-slate-300 text-xs font-extrabold text-slate-700 hover:bg-slate-50 flex items-center gap-1"
            >
              <ChevronLeft className="w-4 h-4" />
              {isHi ? 'पीछे' : 'Back'}
            </button>
          ) : (
            <div />
          )}

          {step < 5 ? (
            <button
              type="button"
              onClick={validateAndNext}
              className="px-5 py-2.5 rounded-xl bg-orange-600 hover:bg-orange-700 text-white text-xs font-extrabold flex items-center gap-1 shadow-sm"
            >
              {isHi ? 'आगे बढ़ें' : 'Next'}
              <ChevronRight className="w-4 h-4" />
            </button>
          ) : (
            <button
              type="button"
              disabled={submitting}
              onClick={handleSubmit}
              className="px-6 py-2.5 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold flex items-center gap-2 shadow-sm disabled:opacity-50"
            >
              {submitting && <Loader2 className="w-4 h-4 animate-spin" />}
              {isHi ? 'समीक्षा के लिए दुकान सबमिट करें' : 'Submit Store for Approval'}
            </button>
          )}
        </div>
      </div>
    </div>
  );
};

export default VendorOnboardingWizard;
