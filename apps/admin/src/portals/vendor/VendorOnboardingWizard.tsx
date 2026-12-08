import React, { useState } from 'react';
import {
  AlertCircle,
  ArrowLeft,
  ChevronRight,
  Crosshair,
  Loader2,
  LogOut,
  Search,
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
  'Vegetables',
  'Fruits',
  'Dairy',
  'Food',
  'Snacks',
  'Fashion',
  'Footwear',
  'Mobiles',
  'Laptops',
  'Electronics',
  'MobileAccessories',
  'HomeAppliances',
  'Beauty',
  'Pooja',
  'Electrical',
  'PersonalCare',
  'Cleaning',
  'Household',
  'Kitchen',
  'Stationery',
];

interface Props {
  lang: PortalLang;
  user: PortalUser;
  categories: CategoryItem[];
  existingStore?: StoreItem | null;
  onCompleted: (store: StoreItem, updatedUser?: PortalUser) => void;
  onSignOut: () => Promise<void>;
}

export const VendorOnboardingWizard: React.FC<Props> = ({
  lang,
  user,
  categories,
  existingStore,
  onCompleted,
  onSignOut,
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
  const [locationConfirmed, setLocationConfirmed] = useState(
    Boolean(existingStore?.latitude && existingStore?.longitude)
  );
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

  // Step 5: Mandatory Authenticity Declaration Checkbox (vendor_authenticity_checkbox)
  const [authenticityConsent, setAuthenticityConsent] = useState(false);

  const categoryChoices =
    categories.length > 0 ? categories.map((c) => c.name_en) : FALLBACK_STORE_CATEGORIES;

  const reverseFill = async (lat: number, lng: number) => {
    setCoords([lat, lng]);
    setLocationConfirmed(true);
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
      if (shopName.trim().length < 2) {
        setError(isHi ? 'कृपया दुकान का पूरा नाम दर्ज करें' : 'Please enter your Store Name');
        return;
      }
      setStep(2);
    } else if (step === 2) {
      if (!locationConfirmed && !village.trim()) {
        setError(
          isHi
            ? 'कृपया लोकेशन या मानचित्र पिन से दुकान का स्थान पक्का करें'
            : 'Please set your store pin using Current Location or Choose Location on Map'
        );
        return;
      }
      if (!village.trim()) {
        setError(isHi ? 'कृपया अपने गाँव / बाजार का नाम दर्ज करें।' : 'Please enter Village / Market name.');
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
    if (!authenticityConsent) {
      setError(
        isHi
          ? 'आवेदन जमा करने के लिए कृपया घोषणा बॉक्स पर टिक करें।'
          : 'Please check the authenticity declaration before submitting.'
      );
      return;
    }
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

  const stepLabels = isHi
    ? ['दुकान', 'स्थान', 'आधार क्यूआर', 'पेआउट', 'सबमिट']
    : ['Store', 'Location', 'Aadhaar QR', 'Payout', 'Review'];

  const nextCtaLabel = () => {
    if (step === 2) return isHi ? 'दुकान का स्थान पक्का करें' : 'Confirm Store Location';
    return isHi ? 'आगे बढ़ें' : 'Next Step';
  };

  const isManualKyc = !kycVerified && kycManualSubmitted;

  return (
    <div className="min-h-screen bg-[#F8F9FA] flex flex-col">
      {/* Header */}
      <header className="bg-white border-b border-[#E5E7EB] sticky top-0 z-20">
        <div className="max-w-5xl mx-auto px-4 lg:px-6 py-3 flex items-center justify-between">
          <div className="flex items-center gap-3">
            {step > 1 && (
              <button
                type="button"
                onClick={() => setStep((s) => (s - 1) as 1 | 2 | 3 | 4 | 5)}
                className="p-1.5 -ml-1.5 rounded-full hover:bg-slate-100 text-[#111827]"
                aria-label="Back"
              >
                <ArrowLeft className="w-5 h-5" />
              </button>
            )}
            <h1 className="text-[16px] md:text-lg font-extrabold text-[#111827]">
              {isHi ? 'दुकानदार पंजीकरण' : 'Vendor Onboarding'}
            </h1>
          </div>
          <button
            type="button"
            onClick={() => void onSignOut()}
            className="p-2 rounded-full hover:bg-slate-100 text-[#4B5563]"
            title={isHi ? 'लॉग आउट' : 'Sign Out'}
          >
            <LogOut className="w-5 h-5" />
          </button>
        </div>
      </header>

      {/* Mobile 5-Step Progress Strip */}
      <div className="md:hidden bg-[#0C8346]/[0.06] border-b border-[#E5E7EB] px-4 py-3">
        <div className="max-w-2xl mx-auto space-y-2">
          <div className="h-1.5 w-full bg-[#E5E7EB] rounded-full overflow-hidden">
            <div
              className="h-full bg-[#0C8346] transition-all duration-300"
              style={{ width: `${(step / 5) * 100}%` }}
            />
          </div>
          <div className="grid grid-cols-5 text-center gap-1">
            {stepLabels.map((lbl, idx) => {
              const sNum = idx + 1;
              const activeOrDone = sNum <= step;
              return (
                <span
                  key={lbl}
                  className={`text-[11px] truncate ${
                    sNum === step
                      ? 'font-extrabold text-[#0C8346]'
                      : activeOrDone
                      ? 'font-bold text-[#0C8346]'
                      : 'font-semibold text-[#9CA3AF]'
                  }`}
                >
                  {lbl}
                </span>
              );
            })}
          </div>
        </div>
      </div>

      {/* Main Responsive Step Workspace */}
      <div className="max-w-5xl w-full mx-auto p-4 sm:p-6 flex-1 md:grid md:grid-cols-12 md:gap-6 items-start">
        {/* Desktop Stepper Sidebar */}
        <aside className="hidden md:block md:col-span-4 bg-white rounded-2xl border border-[#E5E7EB] p-5 space-y-4 sticky top-20 shadow-2xs">
          <div>
            <div className="text-xs font-extrabold uppercase tracking-wider text-[#B45309]">
              {isHi ? 'गाँव दुकान पार्टनर' : 'Gaon Dukaan Partner'}
            </div>
            <div className="text-sm font-black text-[#111827] mt-1">
              {isHi ? '5 आसान चरणों में दुकान शुरू करें' : 'Complete 5 Steps to Go Live'}
            </div>
          </div>

          <div className="space-y-2">
            {stepLabels.map((lbl, idx) => {
              const sNum = idx + 1;
              const isCurr = sNum === step;
              const isDone = sNum < step;
              return (
                <div
                  key={lbl}
                  className={`p-3 rounded-xl border flex items-center gap-3 ${
                    isCurr
                      ? 'border-[#0C8346] bg-[#0C8346]/6'
                      : isDone
                      ? 'border-[#E5E7EB] bg-emerald-50/40'
                      : 'border-[#E5E7EB] bg-white'
                  }`}
                >
                  <span
                    className={`w-7 h-7 rounded-full flex items-center justify-center text-xs font-extrabold shrink-0 ${
                      isCurr
                        ? 'bg-[#0C8346] text-white'
                        : isDone
                        ? 'bg-[#16A34A] text-white'
                        : 'bg-[#F3F4F6] text-[#4B5563]'
                    }`}
                  >
                    {isDone ? '✓' : sNum}
                  </span>
                  <div className="min-w-0">
                    <div className="text-[10.5px] font-bold text-[#9CA3AF]">
                      {isHi ? `चरण ${sNum}` : `Step ${sNum}`}
                    </div>
                    <div className={`text-xs font-extrabold truncate ${isCurr ? 'text-[#0C8346]' : 'text-[#111827]'}`}>
                      {lbl}
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        </aside>

        <div className="md:col-span-8 bg-white rounded-2xl border border-[#E5E7EB] p-5 sm:p-7 space-y-5 shadow-2xs">
          {error && (
            <div className="flex items-start gap-2 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-[#DC2626]">
              <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
              <span>{error}</span>
            </div>
          )}

          {/* Step 1: Store Name & Category */}
          {step === 1 && (
            <div className="space-y-4">
              <div>
                <h2 className="text-[18px] font-black text-[#111827]">
                  {isHi ? 'दुकान की जानकारी भरें' : 'Store Details'}
                </h2>
                <p className="text-xs text-[#4B5563] mt-0.5">
                  {isHi
                    ? '0% कमीशन के साथ अपनी गाँव दुकान जोड़ें। मालिक का नाम चरण 3 में आधार से अपने-आप जाँच हो जाएगा।'
                    : 'Join GaonBazaar with 0% commission. Owner legal name will verify automatically via Aadhaar in Step 3.'}
                </p>
              </div>
              <div>
                <label className="block text-xs font-bold text-[#111827] mb-1.5">
                  {isHi ? 'दुकान का नाम *' : 'Store Name *'}
                </label>
                <input
                  type="text"
                  value={shopName}
                  onChange={(e) => setShopName(e.target.value)}
                  placeholder={isHi ? 'उदा. गुप्ता किराना स्टोर' : 'e.g. Gupta Kirana Store'}
                  className="w-full px-3.5 py-2.5 rounded-[10px] border border-[#E5E7EB] text-sm font-semibold outline-none focus:border-[#0C8346]"
                />
              </div>
              <div>
                <label className="block text-xs font-bold text-[#111827] mb-1.5">
                  {isHi ? 'दुकान की कैटेगरी *' : 'Store Category *'}
                </label>
                <select
                  value={category}
                  onChange={(e) => setCategory(e.target.value)}
                  className="w-full px-3.5 py-2.5 rounded-[10px] border border-[#E5E7EB] text-sm font-semibold bg-white outline-none focus:border-[#0C8346]"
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
            <div className="space-y-3.5">
              <div>
                <h2 className="text-[18px] font-black text-[#111827]">
                  {isHi ? 'दुकान का स्थान चुनें' : 'Store Location & Address'}
                </h2>
              </div>

              <div className="flex flex-wrap gap-2">
                <button
                  type="button"
                  disabled={detecting}
                  onClick={handleDetectGps}
                  className="px-3.5 py-2 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold flex items-center gap-1.5"
                >
                  {detecting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Crosshair className="w-4 h-4" />}
                  {isHi ? 'अभी की GPS लोकेशन इस्तेमाल करें' : 'Use Current GPS Location'}
                </button>
                <div className="flex-1 min-w-[200px] flex gap-1.5">
                  <input
                    type="text"
                    value={searchQ}
                    onChange={(e) => setSearchQ(e.target.value)}
                    placeholder={isHi ? 'गाँव या पिनकोड खोजें...' : 'Search village or PIN...'}
                    className="flex-1 px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold outline-none focus:border-[#0C8346]"
                  />
                  <button
                    type="button"
                    onClick={() => void handlePlaceSearch()}
                    className="px-3 py-2 rounded-[10px] bg-[#111827] text-white text-xs font-bold"
                  >
                    <Search className="w-4 h-4" />
                  </button>
                </div>
              </div>

              {places.length > 0 && (
                <div className="max-h-32 overflow-y-auto border border-[#E5E7EB] rounded-xl divide-y divide-[#E5E7EB] bg-[#F8F9FA]">
                  {places.map((p, idx) => (
                    <button
                      key={idx}
                      type="button"
                      onClick={async () => {
                        await reverseFill(p.latitude ?? p.lat ?? coords[0], p.longitude ?? p.lng ?? coords[1]);
                        setPlaces([]);
                      }}
                      className="w-full text-left px-3 py-2 text-xs hover:bg-[#0C8346]/5 font-semibold"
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
                className="h-52 w-full rounded-xl overflow-hidden border border-[#E5E7EB]"
              />

              <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'गाँव / बाज़ार *' : 'Village / Market *'}</label>
                  <input type="text" value={village} onChange={(e) => setVillage(e.target.value)} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'ग्राम पंचायत' : 'Gram Panchayat'}</label>
                  <input type="text" value={panchayat} onChange={(e) => setPanchayat(e.target.value)} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'पहचान चिह्न' : 'Landmark'}</label>
                  <input type="text" value={landmark} onChange={(e) => setLandmark(e.target.value)} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'ब्लॉक' : 'Block'}</label>
                  <input type="text" value={block} onChange={(e) => setBlock(e.target.value)} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'जिला' : 'District'}</label>
                  <input type="text" value={district} onChange={(e) => setDistrict(e.target.value)} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'पिन कोड' : 'PIN Code'}</label>
                  <input type="text" maxLength={6} value={pinCode} onChange={(e) => setPinCode(e.target.value.replace(/\D/g, ''))} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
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

          {/* Step 4: Payout & Optional Licenses */}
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
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-2 border-t border-[#E5E7EB]">
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">
                    {isHi ? 'FSSAI लाइसेंस (वैकल्पिक)' : 'FSSAI License (Optional)'}
                  </label>
                  <input
                    type="text"
                    value={fssai}
                    onChange={(e) => setFssai(e.target.value)}
                    className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                  />
                </div>
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">
                    {isHi ? 'GSTIN नंबर (वैकल्पिक)' : 'GSTIN Number (Optional)'}
                  </label>
                  <input
                    type="text"
                    value={gst}
                    onChange={(e) => setGst(e.target.value.toUpperCase())}
                    className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold uppercase"
                  />
                </div>
              </div>
            </div>
          )}

          {/* Step 5: Exact Review Cards & Mandatory Declaration Checkbox */}
          {step === 5 && (
            <div className="space-y-3">
              <div>
                <h2 className="text-[18px] font-black text-[#111827]">
                  {isHi ? 'जाँच लें और सबमिट करें' : 'Review & Submit'}
                </h2>
                <p className="text-xs text-[#4B5563] mt-0.5">
                  {isHi
                    ? 'भेजने से पहले अपनी दुकान, जगह, पहचान और पेमेंट की जानकारी ठीक से जाँच लें।'
                    : 'Review your store, location, Aadhaar identity, and payout details before submitting.'}
                </p>
              </div>

              {/* Card 1: Store Details */}
              <div className="p-3.5 rounded-xl border border-[#E5E7EB] bg-white space-y-1.5 text-xs">
                <div className="font-extrabold text-[13.5px] text-[#0C8346] border-b border-[#E5E7EB] pb-1.5">
                  {isHi ? 'दुकान की जानकारी' : 'Store Details'}
                </div>
                <div className="flex justify-between"><span className="text-[#4B5563]">{isHi ? 'दुकान का नाम' : 'Store Name'}</span><span className="font-bold text-[#111827]">{shopName}</span></div>
                <div className="flex justify-between"><span className="text-[#4B5563]">{isHi ? 'कैटेगरी' : 'Category'}</span><span className="font-bold text-[#111827]">{category}</span></div>
                {fssai.trim() && <div className="flex justify-between"><span className="text-[#4B5563]">FSSAI</span><span className="font-bold text-[#111827]">{fssai}</span></div>}
                {gst.trim() && <div className="flex justify-between"><span className="text-[#4B5563]">GSTIN</span><span className="font-bold text-[#111827]">{gst}</span></div>}
              </div>

              {/* Card 2: Store Location */}
              <div className="p-3.5 rounded-xl border border-[#E5E7EB] bg-white space-y-1.5 text-xs">
                <div className="font-extrabold text-[13.5px] text-[#0C8346] border-b border-[#E5E7EB] pb-1.5">
                  {isHi ? 'दुकान की जगह' : 'Store Location'}
                </div>
                <div className="flex justify-between"><span className="text-[#4B5563]">{isHi ? 'गाँव / बाज़ार' : 'Village'}</span><span className="font-bold text-[#111827]">{village}</span></div>
                <div className="flex justify-between"><span className="text-[#4B5563]">{isHi ? 'ब्लॉक / जिला' : 'Block / District'}</span><span className="font-bold text-[#111827]">{block}, {district}</span></div>
                <div className="flex justify-between"><span className="text-[#4B5563]">{isHi ? 'राज्य / पिन' : 'State / PIN'}</span><span className="font-bold text-[#111827]">{stateName} {pinCode}</span></div>
              </div>

              {/* Card 3: Identity Verification */}
              <div className="p-3.5 rounded-xl border border-[#E5E7EB] bg-white space-y-1.5 text-xs">
                <div className="font-extrabold text-[13.5px] text-[#0C8346] border-b border-[#E5E7EB] pb-1.5">
                  {isManualKyc
                    ? isHi ? 'आधार कागज़ात जाँच' : 'Aadhaar Manual Review'
                    : isHi ? 'आधार QR से पक्की पहचान' : 'Verified Identity (Aadhaar QR)'}
                </div>
                <div className="flex justify-between">
                  <span className="text-[#4B5563]">{isManualKyc ? (isHi ? 'लिखा गया नाम' : 'Submitted Name') : (isHi ? 'जाँचा गया नाम' : 'Verified Name')}</span>
                  <span className="font-bold text-[#111827]">{verifiedName || user.name || '-'}</span>
                </div>
                {maskedAadhaar && (
                  <div className="flex justify-between"><span className="text-[#4B5563]">{isHi ? 'आधार' : 'Masked Aadhaar'}</span><span className="font-bold text-[#111827]">{maskedAadhaar}</span></div>
                )}
                <div className="flex justify-between gap-3">
                  <span className="text-[#4B5563] shrink-0">{isHi ? 'KYC जाँच की स्थिति' : 'KYC Status'}</span>
                  <span className="font-bold text-[#111827] text-right">
                    {isManualKyc
                      ? isHi
                        ? 'कागज़ात की फ़ोटो जमा हो गई है • एडमिन जाँच बाकी है'
                        : 'Manual Documents Submitted • Pending Admin Review'
                      : isHi
                      ? 'आधार QR से जाँच हो गई'
                      : 'UIDAI Signature Verified • Pending Admin Approval'}
                  </span>
                </div>
              </div>

              {/* Card 4: Payout Method */}
              <div className="p-3.5 rounded-xl border border-[#E5E7EB] bg-white space-y-1.5 text-xs">
                <div className="font-extrabold text-[13.5px] text-[#0C8346] border-b border-[#E5E7EB] pb-1.5">
                  {isHi ? 'पेमेंट मिलने का तरीका' : 'Payout Method'}
                </div>
                <div className="flex justify-between">
                  <span className="text-[#4B5563]">{isHi ? 'तरीका' : 'Method'}</span>
                  <span className="font-bold text-[#111827]">{payout.payout_method === 'upi' ? (isHi ? 'दुकान UPI ID' : 'Business UPI ID') : isHi ? 'बैंक खाता' : 'Bank Account'}</span>
                </div>
                <div className="flex justify-between">
                  <span className="text-[#4B5563]">{isHi ? 'खाता / यूपीआई' : 'Destination'}</span>
                  <span className="font-bold text-[#111827]">
                    {payout.payout_method === 'upi' ? payout.upi_id : `XXXX${payout.account_number.slice(-4)} (${payout.ifsc_code})`}
                  </span>
                </div>
              </div>

              {/* Mandatory Authenticity Declaration Checkbox */}
              <label className="flex items-start gap-2.5 pt-2 cursor-pointer text-[12.5px] text-[#111827]">
                <input
                  type="checkbox"
                  checked={authenticityConsent}
                  onChange={(e) => setAuthenticityConsent(e.target.checked)}
                  className="mt-0.5 w-4 h-4 accent-[#0C8346]"
                />
                <span>
                  {isHi
                    ? 'मैं पक्का करता हूँ कि दुकान और मेरी पहचान से जुड़ी सारी जानकारी बिल्कुल सही है।'
                    : 'I declare that all submitted store, Aadhaar identity, and payout details are authentic and accurate.'}
                </span>
              </label>
            </div>
          )}

          {/* Footer Next / Submit Button */}
          <div className="pt-2 border-t border-[#E5E7EB] flex items-center justify-between gap-3">
            {step > 1 ? (
              <button
                type="button"
                onClick={() => setStep((s) => (s - 1) as 1 | 2 | 3 | 4 | 5)}
                className="px-4 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold text-[#111827] hover:bg-slate-50"
              >
                {isHi ? 'पीछे' : 'Back'}
              </button>
            ) : (
              <div />
            )}

            {step < 5 ? (
              <button
                type="button"
                onClick={validateAndNext}
                className="flex-1 sm:flex-none px-6 py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold flex items-center justify-center gap-1.5"
              >
                {nextCtaLabel()}
                <ChevronRight className="w-4 h-4" />
              </button>
            ) : (
              <button
                type="button"
                disabled={submitting || !authenticityConsent}
                onClick={handleSubmit}
                className="flex-1 sm:flex-none px-6 py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold flex items-center justify-center gap-2 disabled:opacity-50"
              >
                {submitting && <Loader2 className="w-4 h-4 animate-spin" />}
                {isHi ? 'आवेदन जमा करें' : 'Submit Application'}
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
};

export default VendorOnboardingWizard;
