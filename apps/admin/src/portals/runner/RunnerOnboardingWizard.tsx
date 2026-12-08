import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  ArrowLeft,
  Bike,
  Check,
  ChevronRight,
  Crosshair,
  Loader2,
  LogOut,
  Search,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
  fetchDeliveryConfig,
  MAX_DELIVERY_RADIUS_KM,
  reverseGeocodeCoords,
  searchGeoPlaces,
  type GeoSearchPlace,
  type PortalLang,
  type PortalUser,
  type RunnerProfile,
} from '../shared/apiClient';
import LeafletMap from '../shared/LeafletMap';
import AadhaarKycStep from '../shared/AadhaarKycStep';
import PayoutStep, { type PayoutDraft } from '../shared/PayoutStep';

export const VEHICLE_OPTIONS = [
  { id: 'Motorcycle', en: 'Motorcycle', hi: 'मोटरसाइकिल / बाइक', needsReg: true },
  { id: 'Scooter', en: 'Scooter / Activa', hi: 'स्कूटर / स्कूटी', needsReg: true },
  { id: 'Bicycle', en: 'Bicycle (No Reg Required)', hi: 'साइकिल (नंबर ज़रूरी नहीं)', needsReg: false },
  { id: 'Electric Cycle', en: 'Electric Cycle / E-Bike', hi: 'इलेक्ट्रिक साइकिल', needsReg: false },
] as const;

interface Props {
  lang: PortalLang;
  user: PortalUser;
  existingProfile?: RunnerProfile | null;
  onCompleted: (profile: RunnerProfile, updatedUser?: PortalUser) => void;
  onSignOut: () => Promise<void>;
}

export const RunnerOnboardingWizard: React.FC<Props> = ({
  lang,
  user,
  existingProfile,
  onCompleted,
  onSignOut,
}) => {
  const isHi = lang === 'hi';
  const [step, setStep] = useState<1 | 2 | 3 | 4 | 5>(1);
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [liveRadiusKm, setLiveRadiusKm] = useState<number>(existingProfile?.service_radius_km || MAX_DELIVERY_RADIUS_KM);

  useEffect(() => {
    if (existingProfile?.service_radius_km) return;
    fetchDeliveryConfig('runner')
      .then((cfg) => {
        if (cfg?.default_delivery_radius_km) setLiveRadiusKm(cfg.default_delivery_radius_km);
      })
      .catch(() => null);
  }, [existingProfile?.service_radius_km]);

  // Step 1: Vehicle Type (ZERO Driving Licence!)
  const [vehicleType, setVehicleType] = useState<string>(existingProfile?.vehicle_type || 'Motorcycle');
  const [vehicleNumber, setVehicleNumber] = useState<string>(existingProfile?.vehicle_number || '');

  // Step 2: 8 km Service Area Center
  const [coords, setCoords] = useState<[number, number]>([
    existingProfile?.service_area_latitude || DEFAULT_COORDS.lat,
    existingProfile?.service_area_longitude || DEFAULT_COORDS.lng,
  ]);
  const [village, setVillage] = useState(existingProfile?.service_area_village || DEFAULT_COORDS.village);
  const [panchayat, setPanchayat] = useState(existingProfile?.service_area_panchayat || '');
  const [block, setBlock] = useState(existingProfile?.service_area_block || DEFAULT_COORDS.block);
  const [district, setDistrict] = useState(existingProfile?.service_area_district || DEFAULT_COORDS.district);
  const [stateName, setStateName] = useState(existingProfile?.service_area_state || DEFAULT_COORDS.state);
  const [pinCode, setPinCode] = useState(existingProfile?.service_area_pin_code || DEFAULT_COORDS.pin_code);
  const [searchQ, setSearchQ] = useState('');
  const [places, setPlaces] = useState<GeoSearchPlace[]>([]);
  const [detecting, setDetecting] = useState(false);

  // Step 3: 18+ Aadhaar KYC
  const [kycVerified, setKycVerified] = useState(
    Boolean(user.aadhaar_verified || existingProfile?.aadhaar_verified)
  );
  const [kycManualSubmitted, setKycManualSubmitted] = useState(
    Boolean(user.manual_kyc_submitted || existingProfile?.manual_kyc_submitted)
  );
  const [verifiedName, setVerifiedName] = useState(
    user.verified_identity_name || existingProfile?.verified_identity_name || user.name || ''
  );
  const [maskedAadhaar, setMaskedAadhaar] = useState(user.masked_aadhaar || null);

  // Step 4: Payout Account
  const [payout, setPayout] = useState<PayoutDraft>({
    payout_method: 'upi',
    upi_id: existingProfile?.upi_id && existingProfile.upi_id !== 'NOT_CONFIGURED' ? existingProfile.upi_id : '',
    confirm_upi_id:
      existingProfile?.upi_id && existingProfile.upi_id !== 'NOT_CONFIGURED' ? existingProfile.upi_id : '',
    account_holder_name: verifiedName,
    account_number: '',
    confirm_account_number: '',
    ifsc_code: '',
  });

  // Step 5: Mandatory Authenticity Consent
  const [authenticityConsent, setAuthenticityConsent] = useState(false);

  const selectedVehicleMeta =
    VEHICLE_OPTIONS.find((v) => v.id === vehicleType) || VEHICLE_OPTIONS[0];

  const reverseFill = async (lat: number, lng: number) => {
    setCoords([lat, lng]);
    try {
      const g = await reverseGeocodeCoords('runner', lat, lng);
      if (g.village) setVillage(g.village);
      if (g.panchayat) setPanchayat(g.panchayat);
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
      setError(isHi ? 'ब्राउज़र में GPS समर्थित नहीं है।' : 'Browser geolocation unavailable.');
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
        setError(isHi ? 'GPS नहीं मिल सका, नक्शे पर अपना केंद्र चुनें।' : 'Unable to detect GPS. Tap map or search below.');
      },
      { enableHighAccuracy: true, timeout: 10000 }
    );
  };

  const handlePlaceSearch = async () => {
    if (searchQ.trim().length < 2) return;
    setError(null);
    try {
      const list = await searchGeoPlaces('runner', searchQ.trim(), coords[0], coords[1]);
      setPlaces(list);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Search failed');
    }
  };

  const validateAndNext = () => {
    setError(null);
    if (step === 1) {
      if (selectedVehicleMeta.needsReg && vehicleNumber.trim().length < 4) {
        setError(
          isHi
            ? 'कृपया गाड़ी का नंबर दर्ज करें (साइकिल के लिए आवश्यक नहीं)।'
            : 'Please enter your vehicle registration number (e.g. BR06AB1234).'
        );
        return;
      }
      setStep(2);
    } else if (step === 2) {
      if (!village.trim()) {
        setError(isHi ? 'कृपया अपने मुख्य डिलीवरी क्षेत्र (गाँव/कस्बा) का नाम लिखें।' : 'Enter your Service Area Village / Town.');
        return;
      }
      setStep(3);
    } else if (step === 3) {
      if (!kycVerified && !kycManualSubmitted) {
        setError(
          isHi
            ? 'आगे बढ़ने से पहले कृपया 18+ आधार KYC पूरा करें।'
            : 'Please complete 18+ Aadhaar KYC before proceeding.'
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
        if (!/^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$/.test(u1) || u1 !== u2) {
          setError(isHi ? 'कृपया मान्य व मिलान करने वाली UPI ID दर्ज करें।' : 'Enter a valid matching UPI ID.');
          return;
        }
      } else {
        const a1 = payout.account_number.replace(/\D/g, '');
        const a2 = payout.confirm_account_number.replace(/\D/g, '');
        if (a1.length < 9 || a1.length > 18 || a1 !== a2 || !/^[A-Z]{4}0[A-Z0-9]{6}$/.test(payout.ifsc_code.trim().toUpperCase())) {
          setError(isHi ? 'कृपया सही बैंक खाता संख्या और IFSC दर्ज करें।' : 'Enter valid matching bank account details and 11-char IFSC.');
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
          ? 'आवेदन जमा करने से पहले कृपया घोषणा बॉक्स पर टिक करें।'
          : 'Please confirm the declaration checkbox before submitting.'
      );
      return;
    }
    setSubmitting(true);
    try {
      const profile = await apiFetch<RunnerProfile>('runner', '/runner/onboard', {
        method: 'POST',
        body: JSON.stringify({
          vehicle_type: vehicleType,
          vehicle_number: selectedVehicleMeta.needsReg ? vehicleNumber.trim().toUpperCase() : undefined,
          service_area_latitude: coords[0],
          service_area_longitude: coords[1],
          latitude: coords[0],
          longitude: coords[1],
          service_area_village: village.trim(),
          service_area_panchayat: panchayat.trim() || undefined,
          service_area_block: block.trim(),
          service_area_district: district.trim(),
          service_area_state: stateName.trim(),
          service_area_pin_code: pinCode.trim() || undefined,
          payout_method: payout.payout_method,
          upi_id: payout.payout_method === 'upi' ? payout.upi_id.trim().toLowerCase() : undefined,
          confirm_upi_id: payout.payout_method === 'upi' ? payout.confirm_upi_id.trim().toLowerCase() : undefined,
          account_holder_name:
            payout.payout_method === 'bank' ? (payout.account_holder_name || verifiedName).trim() : undefined,
          account_number: payout.payout_method === 'bank' ? payout.account_number.replace(/\D/g, '') : undefined,
          confirm_account_number:
            payout.payout_method === 'bank' ? payout.confirm_account_number.replace(/\D/g, '') : undefined,
          ifsc_code: payout.payout_method === 'bank' ? payout.ifsc_code.trim().toUpperCase() : undefined,
        }),
      });
      onCompleted(profile, {
        ...user,
        name: verifiedName || user.name,
        aadhaar_verified: kycVerified,
        manual_kyc_submitted: kycManualSubmitted,
      });
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Runner onboarding submission failed');
    } finally {
      setSubmitting(false);
    }
  };

  const stepLabels = isHi
    ? ['वाहन', 'क्षेत्र', 'आधार क्यूआर', 'पेआउट', 'सबमिट']
    : ['Vehicle', 'Area', 'Aadhaar QR', 'Payout', 'Review'];

  const nextCtaLabel = () => {
    if (step === 2) return isHi ? 'डिलीवरी क्षेत्र पक्का करें' : 'Confirm Delivery Area';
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
              {isHi ? 'डिलीवरी पार्टनर पंजीकरण' : 'Delivery Partner Onboarding'}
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
      <div className="md:hidden bg-[#1E3A8A]/[0.07] border-b border-[#E5E7EB] px-4 py-3">
        <div className="max-w-2xl mx-auto space-y-2">
          <div className="h-1.5 w-full bg-[#E5E7EB] rounded-full overflow-hidden">
            <div
              className="h-full bg-[#1E3A8A] transition-all duration-300"
              style={{ width: `${(step / 5) * 100}%` }}
            />
          </div>
          <div className="grid grid-cols-5 gap-1">
            {stepLabels.map((lbl, idx) => {
              const sNum = idx + 1;
              const isDone = sNum < step;
              const isCurr = sNum === step;
              return (
                <div key={lbl} className="flex flex-col items-center gap-1 min-w-0">
                  <div className="flex items-center gap-1">
                    <span
                      className={`w-[18px] h-[18px] rounded-full flex items-center justify-center text-[10px] font-bold ${
                        isCurr
                          ? 'bg-[#1E3A8A] text-white'
                          : isDone
                          ? 'bg-[#16A34A] text-white'
                          : 'bg-[#E5E7EB] text-[#4B5563]'
                      }`}
                    >
                      {isDone ? <Check className="w-3 h-3" /> : sNum}
                    </span>
                    <span
                      className={`text-[10.5px] truncate hidden sm:inline ${
                        isCurr ? 'font-extrabold text-[#1E3A8A]' : 'font-semibold text-[#4B5563]'
                      }`}
                    >
                      {lbl}
                    </span>
                  </div>
                  <span className="text-[10px] truncate sm:hidden font-bold text-[#111827]">{lbl}</span>
                </div>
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
            <div className="text-xs font-extrabold uppercase tracking-wider text-[#1E3A8A]">
              {isHi ? 'गाँव मित्र पार्टनर' : 'Gaon Mitra Partner'}
            </div>
            <div className="text-sm font-black text-[#111827] mt-1">
              {isHi ? '8 किमी डिलीवरी ज़ोन • 80% शुल्क शेयर' : 'Complete 5 Steps to Start Delivering'}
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
                      ? 'border-[#1E3A8A] bg-[#1E3A8A]/6'
                      : isDone
                      ? 'border-[#E5E7EB] bg-emerald-50/40'
                      : 'border-[#E5E7EB] bg-white'
                  }`}
                >
                  <span
                    className={`w-7 h-7 rounded-full flex items-center justify-center text-xs font-extrabold shrink-0 ${
                      isCurr
                        ? 'bg-[#1E3A8A] text-white'
                        : isDone
                        ? 'bg-[#16A34A] text-white'
                        : 'bg-[#F3F4F6] text-[#4B5563]'
                    }`}
                  >
                    {isDone ? <Check className="w-3.5 h-3.5" /> : sNum}
                  </span>
                  <div className="min-w-0">
                    <div className="text-[10.5px] font-bold text-[#9CA3AF]">
                      {isHi ? `चरण ${sNum}` : `Step ${sNum}`}
                    </div>
                    <div className={`text-xs font-extrabold truncate ${isCurr ? 'text-[#1E3A8A]' : 'text-[#111827]'}`}>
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

          {/* Step 1: Vehicle Selection */}
          {step === 1 && (
            <div className="space-y-4">
              <div>
                <h2 className="text-[18px] font-black text-[#111827]">
                  {isHi ? 'अपना डिलीवरी वाहन चुनें' : 'Select Delivery Vehicle'}
                </h2>
                <p className="text-xs text-[#4B5563] mt-0.5">
                  {isHi
                    ? 'आपका नाम चरण 3 में आधार से जाँच हो जाएगा। ड्राइविंग लाइसेंस अपलोड करना ज़रूरी नहीं है।'
                    : 'Your identity is verified via Aadhaar in Step 3. No separate driving licence required.'}
                </p>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                {VEHICLE_OPTIONS.map((v) => {
                  const selected = vehicleType === v.id;
                  return (
                    <button
                      key={v.id}
                      type="button"
                      onClick={() => setVehicleType(v.id)}
                      className={`p-3.5 rounded-xl border-2 text-left flex items-center gap-3 transition ${
                        selected ? 'border-[#1E3A8A] bg-[#1E3A8A]/5' : 'border-[#E5E7EB] bg-white hover:bg-slate-50'
                      }`}
                    >
                      <Bike className={`w-5 h-5 shrink-0 ${selected ? 'text-[#1E3A8A]' : 'text-[#4B5563]'}`} />
                      <div>
                        <div className="text-xs font-extrabold text-[#111827]">{isHi ? v.hi : v.en}</div>
                        <div className="text-[10.5px] text-[#4B5563]">
                          {v.needsReg ? (isHi ? 'गाड़ी नंबर लिखना ज़रूरी है' : 'Registration plate required') : isHi ? 'कोई नंबर ज़रूरी नहीं' : 'No registration needed'}
                        </div>
                      </div>
                    </button>
                  );
                })}
              </div>

              {selectedVehicleMeta.needsReg && (
                <div>
                  <label className="block text-xs font-bold text-[#111827] mb-1.5">
                    {isHi ? 'वाहन नंबर प्लेट (उदा. BR06AB1234) *' : 'Vehicle Registration Number *'}
                  </label>
                  <input
                    type="text"
                    value={vehicleNumber}
                    onChange={(e) => setVehicleNumber(e.target.value.toUpperCase())}
                    placeholder="BR06AB1234"
                    className="w-full px-3.5 py-2.5 rounded-[10px] border border-[#E5E7EB] text-sm font-extrabold uppercase tracking-wider outline-none focus:border-[#1E3A8A]"
                  />
                </div>
              )}
            </div>
          )}

          {/* Step 2: 8 km Delivery Area */}
          {step === 2 && (
            <div className="space-y-3.5">
              <div>
                <h2 className="text-[18px] font-black text-[#111827]">
                  {isHi ? '8 किमी डिलीवरी क्षेत्र चुनें' : 'Select 8 km Delivery Area'}
                </h2>
              </div>

              <div className="flex flex-wrap gap-2">
                <button
                  type="button"
                  disabled={detecting}
                  onClick={handleDetectGps}
                  className="px-3.5 py-2 rounded-[10px] bg-[#1E3A8A] hover:bg-[#172554] text-white text-xs font-bold flex items-center gap-1.5"
                >
                  {detecting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Crosshair className="w-4 h-4" />}
                  {isHi ? 'अभी की GPS लोकेशन चुनें' : 'Use My Current GPS'}
                </button>
                <div className="flex-1 min-w-[200px] flex gap-1.5">
                  <input
                    type="text"
                    value={searchQ}
                    onChange={(e) => setSearchQ(e.target.value)}
                    placeholder={isHi ? 'मुख्य गाँव या पिनकोड खोजें...' : 'Search home village or PIN...'}
                    className="flex-1 px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold outline-none focus:border-[#1E3A8A]"
                  />
                  <button type="button" onClick={() => void handlePlaceSearch()} className="px-3 py-2 rounded-[10px] bg-[#111827] text-white">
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
                      className="w-full text-left px-3 py-2 text-xs hover:bg-blue-50 font-semibold"
                    >
                      {p.display_name || [p.village || p.name, p.block, p.district].filter(Boolean).join(', ')}
                    </button>
                  ))}
                </div>
              )}

              <LeafletMap
                center={coords}
                radiusKm={liveRadiusKm}
                interactive
                onSelectPosition={(lat, lng) => void reverseFill(lat, lng)}
                className="h-56 w-full rounded-xl overflow-hidden border border-[#E5E7EB]"
              />
              <p className="text-[11px] font-bold text-[#1E3A8A]">
                {isHi
                  ? `नीला घेरा आपके चुने केंद्र से ${liveRadiusKm} किमी डिलीवरी क्षेत्र दर्शाता है।`
                  : `Circle highlights your ${liveRadiusKm} km delivery zone centered on this pin.`}
              </p>

              <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'मुख्य गाँव *' : 'Service Village *'}</label>
                  <input type="text" value={village} onChange={(e) => setVillage(e.target.value)} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'ग्राम पंचायत' : 'Gram Panchayat'}</label>
                  <input type="text" value={panchayat} onChange={(e) => setPanchayat(e.target.value)} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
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
              role="runner"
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

          {/* Step 4: Bank / UPI Payout */}
          {step === 4 && (
            <PayoutStep
              role="runner"
              lang={lang}
              draft={payout}
              onChange={setPayout}
              defaultHolderName={verifiedName}
            />
          )}

          {/* Step 5: Summary Cards & Authenticity Checkbox */}
          {step === 5 && (
            <div className="space-y-3">
              <div>
                <h2 className="text-[18px] font-black text-[#111827]">
                  {isHi ? 'जाँच लें और सबमिट करें' : 'Review & Submit'}
                </h2>
                <p className="text-xs text-[#4B5563] mt-0.5">
                  {isHi
                    ? 'भेजने से पहले अपनी पहचान, काम का इलाका, गाड़ी और पेमेंट की जानकारी जाँच लें।'
                    : 'Review your vehicle, delivery area, Aadhaar identity, and payout details before submitting.'}
                </p>
              </div>

              <div className="p-3.5 rounded-xl border border-[#E5E7EB] bg-white space-y-1.5 text-xs">
                <div className="font-extrabold text-[13.5px] text-[#1E3A8A] border-b border-[#E5E7EB] pb-1.5">
                  {isHi ? 'गाड़ी और इलाका' : 'Vehicle & Delivery Zone'}
                </div>
                <div className="flex justify-between">
                  <span className="text-[#4B5563]">{isHi ? 'गाड़ी' : 'Vehicle'}</span>
                  <span className="font-bold text-[#111827]">{vehicleType} {selectedVehicleMeta.needsReg ? `(${vehicleNumber})` : ''}</span>
                </div>
                <div className="flex justify-between">
                  <span className="text-[#4B5563]">{isHi ? 'डिलीवरी इलाका' : 'Service Zone'}</span>
                  <span className="font-bold text-[#111827]">{village}, {block} (8 km)</span>
                </div>
              </div>

              <div className="p-3.5 rounded-xl border border-[#E5E7EB] bg-white space-y-1.5 text-xs">
                <div className="font-extrabold text-[13.5px] text-[#1E3A8A] border-b border-[#E5E7EB] pb-1.5">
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
              </div>

              <div className="p-3.5 rounded-xl border border-[#E5E7EB] bg-white space-y-1.5 text-xs">
                <div className="font-extrabold text-[13.5px] text-[#1E3A8A] border-b border-[#E5E7EB] pb-1.5">
                  {isHi ? 'पेमेंट मिलने का तरीका' : 'Payout Method'}
                </div>
                <div className="flex justify-between">
                  <span className="text-[#4B5563]">{isHi ? 'खाता / यूपीआई' : 'Destination'}</span>
                  <span className="font-bold text-[#111827]">
                    {payout.payout_method === 'upi' ? payout.upi_id : `XXXX${payout.account_number.slice(-4)} (${payout.ifsc_code})`}
                  </span>
                </div>
              </div>

              <label className="flex items-start gap-2.5 pt-2 cursor-pointer text-[12.5px] text-[#111827]">
                <input
                  type="checkbox"
                  checked={authenticityConsent}
                  onChange={(e) => setAuthenticityConsent(e.target.checked)}
                  className="mt-0.5 w-4 h-4 accent-[#1E3A8A]"
                />
                <span>
                  {isHi
                    ? 'मैं घोषणा करता हूँ कि मेरे द्वारा दी गई सभी पहचान, क्षेत्र और वाहन जानकारी सत्य है।'
                    : 'I declare that all submitted identity, delivery area, vehicle, and payout details are accurate.'}
                </span>
              </label>
            </div>
          )}

          {/* Footer Navigation */}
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
                className="flex-1 sm:flex-none px-6 py-3 rounded-[10px] bg-[#1E3A8A] hover:bg-[#172554] text-white text-sm font-bold flex items-center justify-center gap-1.5"
              >
                {nextCtaLabel()}
                <ChevronRight className="w-4 h-4" />
              </button>
            ) : (
              <button
                type="button"
                disabled={submitting || !authenticityConsent}
                onClick={handleSubmit}
                className="flex-1 sm:flex-none px-6 py-3 rounded-[10px] bg-[#1E3A8A] hover:bg-[#172554] text-white text-sm font-bold flex items-center justify-center gap-2 disabled:opacity-50"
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

export default RunnerOnboardingWizard;
