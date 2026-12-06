import React, { useState } from 'react';
import {
  AlertCircle,
  Bike,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Crosshair,
  Loader2,
  MapPin,
  Search,
  Truck,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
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
}

export const RunnerOnboardingWizard: React.FC<Props> = ({
  lang,
  user,
  existingProfile,
  onCompleted,
}) => {
  const isHi = lang === 'hi';
  const [step, setStep] = useState<1 | 2 | 3 | 4 | 5>(1);
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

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

  const titles = isHi
    ? ['वाहन चुनें', '8 किमी डिलीवरी क्षेत्र', '18+ आधार KYC', 'पेआउट खाता', 'समीक्षा और सबमिट']
    : ['Vehicle Selection', '8 km Service Area', '18+ Aadhaar KYC', 'Payout Account', 'Review & Submit'];

  return (
    <div className="max-w-2xl mx-auto p-4 sm:p-6">
      <div className="bg-white rounded-3xl border border-slate-200 shadow-lg p-5 sm:p-8 space-y-6">
        <div className="flex items-center justify-between gap-3">
          <div className="flex items-center gap-3">
            <div className="w-11 h-11 rounded-2xl bg-blue-100 text-blue-700 flex items-center justify-center">
              <Truck className="w-6 h-6" />
            </div>
            <div>
              <h1 className="text-lg sm:text-xl font-black text-slate-900">
                {isHi ? 'गाँव मित्र पार्टनर पंजीकरण' : 'Gaon Mitra Runner Onboarding'}
              </h1>
              <p className="text-xs font-bold text-blue-700">
                Step {step} of 5 — {titles[step - 1]}
              </p>
            </div>
          </div>
          <span className="px-3 py-1 rounded-full bg-blue-50 border border-blue-200 text-[11px] font-extrabold text-blue-800">
            80% Delivery Share
          </span>
        </div>

        <div className="grid grid-cols-5 gap-1.5">
          {[1, 2, 3, 4, 5].map((s) => (
            <div key={s} className={`h-2 rounded-full transition ${s <= step ? 'bg-blue-600' : 'bg-slate-200'}`} />
          ))}
        </div>

        {error && (
          <div className="flex items-start gap-2 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{error}</span>
          </div>
        )}

        {/* Step 1: Vehicle Selection */}
        {step === 1 && (
          <div className="space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
              {VEHICLE_OPTIONS.map((v) => {
                const selected = vehicleType === v.id;
                return (
                  <button
                    key={v.id}
                    type="button"
                    onClick={() => setVehicleType(v.id)}
                    className={`p-3.5 rounded-2xl border-2 text-left flex items-center gap-3 transition ${
                      selected ? 'border-blue-600 bg-blue-50' : 'border-slate-200 bg-white hover:bg-slate-50'
                    }`}
                  >
                    <Bike className={`w-5 h-5 shrink-0 ${selected ? 'text-blue-700' : 'text-slate-500'}`} />
                    <div>
                      <div className="text-xs font-extrabold text-slate-900">{isHi ? v.hi : v.en}</div>
                      <div className="text-[10px] text-slate-500">
                        {v.needsReg ? (isHi ? 'पंजीकरण नंबर दर्ज करें' : 'Plate number required') : isHi ? 'कोई नंबर ज़रूरी नहीं' : 'No registration needed'}
                      </div>
                    </div>
                  </button>
                );
              })}
            </div>

            {selectedVehicleMeta.needsReg && (
              <div>
                <label className="block text-xs font-bold text-slate-700 mb-1.5">
                  {isHi ? 'वाहन नंबर प्लेट (उदा. BR06AB1234) *' : 'Vehicle Registration Number *'}
                </label>
                <input
                  type="text"
                  value={vehicleNumber}
                  onChange={(e) => setVehicleNumber(e.target.value.toUpperCase())}
                  placeholder="BR06AB1234"
                  className="w-full px-3.5 py-2.5 rounded-xl border border-slate-300 text-sm font-extrabold uppercase tracking-wider outline-none focus:ring-2 focus:ring-blue-500"
                />
              </div>
            )}

            <p className="text-[11px] text-slate-500 bg-slate-50 p-3 rounded-xl border border-slate-200">
              {isHi
                ? 'आपका कानूनी नाम चरण 3 में आपके आधार से स्वतः भरा जाएगा। ड्राइविंग लाइसेंस की आवश्यकता नहीं है।'
                : 'Your full name is verified via Aadhaar KYC in Step 3. No separate driving licence upload required.'}
            </p>
          </div>
        )}

        {/* Step 2: 8 km Service Area Circle Center */}
        {step === 2 && (
          <div className="space-y-3">
            <div className="flex flex-wrap gap-2">
              <button
                type="button"
                disabled={detecting}
                onClick={handleDetectGps}
                className="px-3.5 py-2 rounded-xl bg-blue-600 hover:bg-blue-700 text-white text-xs font-extrabold flex items-center gap-1.5"
              >
                {detecting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Crosshair className="w-4 h-4" />}
                {isHi ? 'वर्तमान GPS केंद्र चुनें' : 'Use My Current GPS'}
              </button>
              <div className="flex-1 min-w-[200px] flex gap-1.5">
                <input
                  type="text"
                  value={searchQ}
                  onChange={(e) => setSearchQ(e.target.value)}
                  placeholder={isHi ? 'मुख्य गाँव या पिनकोड खोजें...' : 'Search home village or PIN...'}
                  className="flex-1 px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
                <button type="button" onClick={() => void handlePlaceSearch()} className="px-3 py-2 rounded-xl bg-slate-900 text-white">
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
                    className="w-full text-left px-3 py-2 text-xs hover:bg-blue-50 font-semibold"
                  >
                    {p.display_name || [p.village || p.name, p.block, p.district].filter(Boolean).join(', ')}
                  </button>
                ))}
              </div>
            )}

            <LeafletMap
              center={coords}
              radiusKm={MAX_DELIVERY_RADIUS_KM}
              interactive
              onSelectPosition={(lat, lng) => void reverseFill(lat, lng)}
              className="h-56 w-full rounded-2xl overflow-hidden border border-slate-200"
            />
            <p className="text-[11px] font-bold text-blue-800">
              {isHi
                ? `नीला घेरा आपके चुने केंद्र से ${MAX_DELIVERY_RADIUS_KM} किमी डिलीवरी क्षेत्र दर्शाता है।`
                : `The blue circle highlights your ${MAX_DELIVERY_RADIUS_KM} km delivery radius centered on this pin.`}
            </p>

            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'मुख्य गाँव / कस्बा *' : 'Service Village *'}</label>
                <input type="text" value={village} onChange={(e) => setVillage(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'प्रखंड' : 'Block'}</label>
                <input type="text" value={block} onChange={(e) => setBlock(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'जिला' : 'District'}</label>
                <input type="text" value={district} onChange={(e) => setDistrict(e.target.value)} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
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

        {/* Step 5: Summary & Submit */}
        {step === 5 && (
          <div className="space-y-3 p-4 rounded-2xl bg-slate-50 border border-slate-200 text-xs">
            <div className="flex items-center gap-2 font-extrabold text-emerald-700">
              <CheckCircle2 className="w-4 h-4" />
              {isHi ? 'पंजीकरण विवरण की समीक्षा करें' : 'Confirm Runner Application'}
            </div>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 pt-1">
              <div><span className="text-slate-500">Partner:</span> <strong>{verifiedName || 'Verified Resident'}</strong></div>
              <div><span className="text-slate-500">Vehicle:</span> <strong>{vehicleType} {selectedVehicleMeta.needsReg ? `(${vehicleNumber})` : ''}</strong></div>
              <div><span className="text-slate-500">Delivery Area:</span> <strong><MapPin className="inline w-3 h-3" /> {village}, {block} (8 km)</strong></div>
              <div>
                <span className="text-slate-500">Payout:</span>{' '}
                <strong>
                  {payout.payout_method === 'upi'
                    ? `UPI (${payout.upi_id})`
                    : `Bank ••••${payout.account_number.slice(-4)}`}
                </strong>
              </div>
            </div>
          </div>
        )}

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
              className="px-5 py-2.5 rounded-xl bg-blue-600 hover:bg-blue-700 text-white text-xs font-extrabold flex items-center gap-1"
            >
              {isHi ? 'आगे बढ़ें' : 'Next'}
              <ChevronRight className="w-4 h-4" />
            </button>
          ) : (
            <button
              type="button"
              disabled={submitting}
              onClick={handleSubmit}
              className="px-6 py-2.5 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold flex items-center gap-2 disabled:opacity-50"
            >
              {submitting && <Loader2 className="w-4 h-4 animate-spin" />}
              {isHi ? 'रनर आवेदन सबमिट करें' : 'Submit Application'}
            </button>
          )}
        </div>
      </div>
    </div>
  );
};

export default RunnerOnboardingWizard;
