import React, { useState } from 'react';
import {
  AlertTriangle,
  ChevronDown,
  ChevronUp,
  Crosshair,
  Info,
  LogOut,
  Mail,
  Moon,
  Phone,
  Search,
  ShieldCheck,
  Smartphone,
  Sun,
  Trash2,
  Volume2,
  X,
} from 'lucide-react';
import {
  apiFetch,
  reverseGeocodeCoords,
  searchGeoPlaces,
  type GeoSearchPlace,
  type PortalLang,
  type PortalUser,
  type RunnerProfile,
  type SupportTicketItem,
} from '../shared/apiClient';
import { LegalFooter, StatusBadge } from '../shared/components';
import LeafletMap from '../shared/LeafletMap';
import PayoutStep, { type PayoutDraft } from '../shared/PayoutStep';
import { VEHICLE_OPTIONS } from './RunnerOnboardingWizard';

export type RunnerThemeMode = 'light' | 'dark' | 'system';

export interface RunnerNotificationPrefs {
  newDeliveryAlerts: boolean;
  orderUpdates: boolean;
  returnPickups: boolean;
  payoutsAndSettlements: boolean;
  soundEnabled: boolean;
  vibrationEnabled: boolean;
}

export const DEFAULT_RUNNER_NOTIF_PREFS: RunnerNotificationPrefs = {
  newDeliveryAlerts: true,
  orderUpdates: true,
  returnPickups: true,
  payoutsAndSettlements: true,
  soundEnabled: true,
  vibrationEnabled: true,
};

export const RUNNER_WEB_VERSION = '1.0.6+9007';

export function playRunnerWebAlertCue(prefs: RunnerNotificationPrefs) {
  if (prefs.soundEnabled && typeof window !== 'undefined') {
    try {
      const AudioCtx = window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
      if (AudioCtx) {
        const ctx = new AudioCtx();
        const now = ctx.currentTime;
        const playTone = (freq: number, start: number, dur: number) => {
          const osc = ctx.createOscillator();
          const gain = ctx.createGain();
          osc.type = 'sine';
          osc.frequency.setValueAtTime(freq, start);
          gain.gain.setValueAtTime(0.001, start);
          gain.gain.exponentialRampToValueAtTime(0.18, start + 0.03);
          gain.gain.exponentialRampToValueAtTime(0.001, start + dur);
          osc.connect(gain);
          gain.connect(ctx.destination);
          osc.start(start);
          osc.stop(start + dur);
        };
        playTone(660, now, 0.16);
        playTone(880, now + 0.16, 0.22);
      }
    } catch {
      // ignore autoplay restriction
    }
  }
  if (prefs.vibrationEnabled && typeof navigator !== 'undefined' && typeof navigator.vibrate === 'function') {
    try {
      navigator.vibrate([120, 80, 140]);
    } catch {
      // ignore on desktop
    }
  }
}

export type ActiveProfileModal =
  | null
  | 'my_profile'
  | 'vehicle'
  | 'delivery_area'
  | 'kyc_payouts'
  | 'app_preferences'
  | 'help_support'
  | 'legal_policies'
  | 'account_settings'
  | 'about';

interface RunnerProfileModalsProps {
  activeModal: ActiveProfileModal;
  onClose: () => void;
  lang: PortalLang;
  onSetLang: (lang: PortalLang) => void;
  themeMode: RunnerThemeMode;
  onSetThemeMode: (mode: RunnerThemeMode) => void;
  isDark?: boolean;
  notifPrefs: RunnerNotificationPrefs;
  onSetNotifPrefs: (prefs: RunnerNotificationPrefs) => void;
  user: PortalUser;
  profile: RunnerProfile;
  liveRadiusKm: number;
  serviceCoords: [number, number];
  onChangeServiceCoords: (coords: [number, number]) => void;
  payoutDraft: PayoutDraft;
  onChangePayoutDraft: (draft: PayoutDraft) => void;
  tickets: SupportTicketItem[];
  onTicketCreated: (ticket: SupportTicketItem) => void;
  onRefreshState: () => Promise<void>;
  onShowToast: (msg: string) => void;
  onRequestLogout: () => void;
  onRequestDeleteAccount: () => void;
}

const ABOUT_TOPICS = [
  {
    en: 'What is Gaon Mitra?',
    hi: 'गाँव मित्र क्या है?',
    bodyEn: 'Gaon Mitra is the delivery partner portal and Android app of Apna GaonBazaar connecting local riders with neighborhood stores and customers.',
    bodyHi: 'गाँव मित्र अपना गाँव बाज़ार का डिलीवरी पार्टनर पोर्टल और ऐप है जो स्थानीय राइडर को पास की दुकानों और ग्राहकों से जोड़ता है।',
  },
  {
    en: 'How Duty On/Off works',
    hi: 'ड्यूटी चालू/बंद कैसे काम करता है',
    bodyEn: 'Turn On Duty when ready to receive nearby orders. Turn Off Duty anytime to rest; your active account remains active with calm paused dashboard graphics.',
    bodyHi: 'जब आप डिलीवरी करने के लिए तैयार हों तो ड्यूटी चालू करें। आराम करने के लिए कभी भी ड्यूटी बंद करें।',
  },
  {
    en: 'Transparent 80% Delivery Fee Share',
    hi: 'डिलीवरी शुल्क का 80% हिस्सा',
    bodyEn: 'You earn 80% of every delivery fee with 0% extra platform deductions, plus any approved reverse-pickup or cancellation compensations.',
    bodyHi: 'हर डिलीवरी शुल्क का 80% हिस्सा बिना किसी अतिरिक्त कटौती के सीधे राइडर को मिलता है।',
  },
  {
    en: '48-Hour Earnings Settlement Cycle',
    hi: '48 घंटे का पेआउट सेटलमेंट',
    bodyEn: 'Delivered order earnings clear within 48 hours into Available Payout so Admin can disburse them directly to your verified Bank or UPI.',
    bodyHi: 'डिलीवरी पूरी होने के 48 घंटे के भीतर कमाई बैंक या UPI में भेजने के लिए तैयार हो जाती है।',
  },
  {
    en: 'COD Cash in Hand & Hub Deposit',
    hi: 'पास में कैश और हब जमा नियम',
    bodyEn: 'Collect cash carefully on Cash-on-Delivery runs (unless customer selects Admin QR), and deposit collected cash at your local hub before 7:00 PM daily.',
    bodyHi: 'COD ऑर्डर पर नकद सावधानी से लें और इकट्ठा कैश रोज़ शाम 7:00 बजे तक नज़दीकी हब पर जमा करें।',
  },
  {
    en: 'No Driving Licence Lock on Cycle/E-Bike',
    hi: 'साइकिल/ई-बाइक के लिए लाइसेंस अनिवार्य नहीं',
    bodyEn: 'Riders on bicycles or electric cycles do not need a driving licence to onboard or update vehicle details.',
    bodyHi: 'साइकिल या ई-बाइक राइडर बिना ड्राइविंग लाइसेंस के भी अपना वाहन पंजीकृत कर सकते हैं।',
  },
  {
    en: 'Privacy, Aadhaar KYC & Support',
    hi: 'गोपनीयता, केवाईसी और मदद',
    bodyEn: 'UIDAI Secure QR verification protects partner trust without storing raw sensitive numbers. Contact contact@apnagaonbazaar.in anytime for help.',
    bodyHi: 'आधार QR सत्यापन आपके डेटा को सुरक्षित रखता है। सहायता के लिए contact@apnagaonbazaar.in पर लिखें।',
  },
];

export const RunnerProfileModals: React.FC<RunnerProfileModalsProps> = ({
  activeModal,
  onClose,
  lang,
  onSetLang,
  themeMode,
  onSetThemeMode,
  isDark = false,
  notifPrefs,
  onSetNotifPrefs,
  user,
  profile,
  liveRadiusKm,
  serviceCoords,
  onChangeServiceCoords,
  payoutDraft,
  onChangePayoutDraft,
  tickets,
  onTicketCreated,
  onRefreshState,
  onShowToast,
  onRequestLogout,
  onRequestDeleteAccount,
}) => {
  const isHi = lang === 'hi';

  const [fullName, setFullName] = useState(profile.full_name || user.name || '');
  const [emailInput, setEmailInput] = useState(user.email || '');
  const [savingProfile, setSavingProfile] = useState(false);

  const [vehicleType, setVehicleType] = useState(profile.vehicle_type || 'Motorcycle');
  const [vehicleNum, setVehicleNum] = useState(profile.vehicle_number || '');
  const [savingVehicle, setSavingVehicle] = useState(false);

  const [areaQuery, setAreaQuery] = useState('');
  const [areaResults, setAreaResults] = useState<GeoSearchPlace[]>([]);
  const [areaSearching, setAreaSearching] = useState(false);
  const [areaSaving, setAreaSaving] = useState(false);
  const [areaLabel, setAreaLabel] = useState(profile.service_area_village || '');

  const [ticketSub, setTicketSub] = useState('');
  const [ticketMsg, setTicketMsg] = useState('');
  const [ticketBusy, setTicketBusy] = useState(false);
  const [openTopicIdx, setOpenTopicIdx] = useState<number | null>(0);

  if (!activeModal) return null;

  const selectedVehicleMeta = VEHICLE_OPTIONS.find((v) => v.id === vehicleType) || VEHICLE_OPTIONS[0];
  const modalCardCls = isDark
    ? 'bg-[#131C31] text-[#F8FAFC] rounded-2xl border border-[#283757] max-w-lg w-full p-5 space-y-4 max-h-[90vh] overflow-y-auto shadow-2xl'
    : 'bg-white text-[#0F172A] rounded-2xl border border-[#E2E8F0] max-w-lg w-full p-5 space-y-4 max-h-[90vh] overflow-y-auto shadow-2xl';
  const inputCls = isDark
    ? 'w-full px-3 py-2.5 rounded-xl border border-[#283757] bg-[#090F1E] text-xs font-semibold text-white outline-none focus:border-[#1D4ED8]'
    : 'w-full px-3 py-2.5 rounded-xl border border-[#E2E8F0] bg-white text-xs font-semibold text-[#0F172A] outline-none focus:border-[#1D4ED8]';
  const dividerCls = isDark ? 'border-b border-[#283757] pb-2.5' : 'border-b border-[#E2E8F0] pb-2.5';
  const subBoxCls = isDark
    ? 'p-3 rounded-xl bg-[#1B2742] border border-[#283757] text-[#CBD5E1]'
    : 'p-3 rounded-xl bg-[#EFF4FF] border border-[#BFDBFE] text-[#132E6B]';
  const rowBorderCls = isDark ? 'border-[#283757]' : 'border-[#E2E8F0]';
  const mutedTxtCls = isDark ? 'text-[#CBD5E1]' : 'text-slate-600';

  return (
    <div className="fixed inset-0 z-50 bg-slate-950/60 backdrop-blur-[1px] flex items-center justify-center p-4">
      {activeModal === 'my_profile' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">{isHi ? 'मेरी प्रोफाइल' : 'My Profile'}</h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500 hover:text-slate-800">
              <X className="w-5 h-5" />
            </button>
          </div>
          <div className="space-y-3">
            <div>
              <label className="block text-[11px] font-bold text-slate-500 mb-1">{isHi ? 'पूरा नाम' : 'Full Name'}</label>
              <input type="text" value={fullName} onChange={(e) => setFullName(e.target.value)} className={inputCls} />
            </div>
            <div>
              <label className="block text-[11px] font-bold text-slate-500 mb-1">{isHi ? 'मोबाइल नंबर (सत्यापित)' : 'Mobile Number (Verified)'}</label>
              <input type="text" disabled value={`+91 ${user.phone}`} className={`${inputCls} opacity-65`} />
            </div>
            <div>
              <label className="block text-[11px] font-bold text-slate-500 mb-1">{isHi ? 'ईमेल (वैकल्पिक)' : 'Email (Optional)'}</label>
              <input type="email" value={emailInput} onChange={(e) => setEmailInput(e.target.value)} placeholder="name@example.com" className={inputCls} />
            </div>
            <button
              type="button"
              disabled={savingProfile || !fullName.trim()}
              onClick={async () => {
                setSavingProfile(true);
                try {
                  await apiFetch('runner', '/auth/me', {
                    method: 'PATCH',
                    body: JSON.stringify({ name: fullName.trim(), email: emailInput.trim() || null }),
                  });
                  onShowToast(isHi ? 'प्रोफाइल अपडेट हो गई ✓' : 'Profile updated ✓');
                  await onRefreshState();
                  onClose();
                } catch (e) {
                  onShowToast(e instanceof Error ? e.message : 'Could not update profile');
                } finally {
                  setSavingProfile(false);
                }
              }}
              className="w-full py-2.5 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] disabled:opacity-50 text-white text-xs font-extrabold"
            >
              {savingProfile ? (isHi ? 'सेव हो रहा है...' : 'Saving...') : isHi ? 'प्रोफाइल सेव करें' : 'Save Profile'}
            </button>
          </div>
        </div>
      )}

      {activeModal === 'vehicle' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">{isHi ? 'वाहन विवरण' : 'Vehicle Details'}</h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>
          <div className={`${subBoxCls} text-[11.5px] font-semibold`}>
            {isHi
              ? 'ड्राइविंग लाइसेंस की ज़रूरत नहीं है। बस अपने वाहन का प्रकार और नंबर (मोटरसाइकिल/स्कूटर होने पर) चुनें।'
              : 'Driving licence is not required. Simply choose your vehicle type and registration plate where applicable.'}
          </div>
          <select value={vehicleType} onChange={(e) => setVehicleType(e.target.value)} className={inputCls}>
            {VEHICLE_OPTIONS.map((v) => (
              <option key={v.id} value={v.id}>{isHi ? v.hi : v.en}</option>
            ))}
          </select>
          {selectedVehicleMeta.needsReg && (
            <input
              type="text"
              value={vehicleNum}
              onChange={(e) => setVehicleNum(e.target.value.toUpperCase())}
              placeholder="BR06AB1234"
              className={`${inputCls} uppercase`}
            />
          )}
          <button
            type="button"
            disabled={savingVehicle}
            onClick={async () => {
              setSavingVehicle(true);
              try {
                await apiFetch('runner', '/runner/update-vehicle', {
                  method: 'POST',
                  body: JSON.stringify({
                    vehicle_type: vehicleType,
                    vehicle_number: selectedVehicleMeta.needsReg ? vehicleNum.trim() : null,
                  }),
                });
                onShowToast(isHi ? 'वाहन विवरण सेव हो गया ✓' : 'Vehicle details updated ✓');
                await onRefreshState();
                onClose();
              } catch (e) {
                onShowToast(e instanceof Error ? e.message : 'Vehicle update failed');
              } finally {
                setSavingVehicle(false);
              }
            }}
            className="w-full py-2.5 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-xs font-extrabold"
          >
            {isHi ? 'वाहन सेव करें' : 'Save Vehicle'}
          </button>
        </div>
      )}

      {activeModal === 'delivery_area' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">
              {isHi ? `डिलीवरी क्षेत्र (${profile.service_radius_km || liveRadiusKm} किमी)` : `Delivery Area (${profile.service_radius_km || liveRadiusKm} km)`}
            </h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>
          <div className="flex gap-2">
            <input
              type="text"
              value={areaQuery}
              onChange={(e) => setAreaQuery(e.target.value)}
              placeholder={isHi ? 'गाँव, कस्बा या पिनकोड खोजें...' : 'Search village, town or pincode...'}
              className={inputCls}
            />
            <button
              type="button"
              disabled={areaSearching || !areaQuery.trim()}
              onClick={async () => {
                setAreaSearching(true);
                try {
                  const res = await searchGeoPlaces('runner', areaQuery.trim(), serviceCoords[0], serviceCoords[1]);
                  setAreaResults(Array.isArray(res) ? res : []);
                } catch {
                  setAreaResults([]);
                } finally {
                  setAreaSearching(false);
                }
              }}
              className="px-3.5 py-2 rounded-xl bg-[#1D4ED8] text-white text-xs font-bold flex items-center gap-1 shrink-0"
            >
              <Search className="w-3.5 h-3.5" />
              {isHi ? 'खोजें' : 'Find'}
            </button>
          </div>
          {areaResults.length > 0 && (
            <div className={`max-h-32 overflow-y-auto rounded-xl border ${rowBorderCls} divide-y divide-slate-100`}>
              {areaResults.slice(0, 5).map((p, idx) => (
                <button
                  key={`${p.latitude}_${p.longitude}_${idx}`}
                  type="button"
                  onClick={() => {
                    onChangeServiceCoords([p.latitude, p.longitude]);
                    setAreaLabel(p.village || p.town || p.name || p.display_name || '');
                    setAreaResults([]);
                  }}
                  className="w-full text-left px-3 py-2 text-xs hover:bg-blue-500/10"
                >
                  <div className="font-bold truncate">{p.name || p.village || p.display_name}</div>
                  <div className="text-[10.5px] text-slate-500 truncate">{p.display_name}</div>
                </button>
              ))}
            </div>
          )}
          <div className="flex items-center justify-between gap-2 text-xs">
            <span className={`font-semibold ${mutedTxtCls} truncate`}>
              {areaLabel || profile.service_area_village || (isHi ? 'नक्शे पर स्थान चुनें' : 'Tap map or detect GPS')}
            </span>
            <button
              type="button"
              onClick={() => {
                if (!navigator.geolocation) return;
                navigator.geolocation.getCurrentPosition(
                  async (pos) => {
                    const lat = Number(pos.coords.latitude.toFixed(6));
                    const lng = Number(pos.coords.longitude.toFixed(6));
                    onChangeServiceCoords([lat, lng]);
                    const geo = await reverseGeocodeCoords('runner', lat, lng).catch(() => null);
                    if (geo?.village) setAreaLabel(geo.village);
                  },
                  () => onShowToast(isHi ? 'वर्तमान लोकेशन नहीं मिल सकी' : 'Could not access browser location'),
                  { enableHighAccuracy: true, timeout: 6000 }
                );
              }}
              className="inline-flex items-center gap-1 font-bold text-[#1D4ED8] shrink-0"
            >
              <Crosshair className="w-3.5 h-3.5" />
              {isHi ? 'मेरी लोकेशन' : 'Use GPS'}
            </button>
          </div>
          <LeafletMap
            center={serviceCoords}
            radiusKm={profile.service_radius_km || liveRadiusKm}
            interactive
            onSelectPosition={(lat, lng) => onChangeServiceCoords([lat, lng])}
            className="h-56 w-full rounded-xl overflow-hidden border border-[#E2E8F0]"
          />
          <button
            type="button"
            disabled={areaSaving}
            onClick={async () => {
              setAreaSaving(true);
              try {
                const geo = await reverseGeocodeCoords('runner', serviceCoords[0], serviceCoords[1]).catch(() => null);
                await apiFetch('runner', '/runner/service-area', {
                  method: 'PUT',
                  body: JSON.stringify({
                    latitude: serviceCoords[0],
                    longitude: serviceCoords[1],
                    village: geo?.village || areaLabel || profile.service_area_village,
                    block: geo?.block || profile.service_area_block,
                    district: geo?.district || profile.service_area_district,
                  }),
                });
                onShowToast(isHi ? 'डिलीवरी क्षेत्र सेव हो गया ✓' : 'Delivery area updated ✓');
                await onRefreshState();
                onClose();
              } catch (e) {
                onShowToast(e instanceof Error ? e.message : 'Failed to update area');
              } finally {
                setAreaSaving(false);
              }
            }}
            className="w-full py-2.5 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-xs font-extrabold"
          >
            {isHi ? 'क्षेत्र सेव करें' : 'Save Delivery Area'}
          </button>
        </div>
      )}

      {activeModal === 'kyc_payouts' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">{isHi ? 'केवाईसी और पेआउट' : 'KYC & Payouts'}</h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>
          <div className={`${subBoxCls} p-3.5 space-y-1.5 text-xs`}>
            <div className="flex items-center gap-2 font-extrabold">
              <ShieldCheck className="w-4 h-4 text-[#1D4ED8]" />
              {profile.aadhaar_verified ? (isHi ? 'आधार सुरक्षित QR सत्यापित ✓' : 'Aadhaar Secure QR Verified ✓') : (profile.kyc_status || 'Pending Review')}
            </div>
            {(profile.verified_identity_name || user.verified_identity_name) && (
              <div className={mutedTxtCls}>
                {isHi ? 'सत्यापित नाम:' : 'Verified Name:'} <strong>{profile.verified_identity_name || user.verified_identity_name}</strong>
              </div>
            )}
            {user.masked_aadhaar && (
              <div className={`font-mono ${mutedTxtCls}`}>Aadhaar: {user.masked_aadhaar}</div>
            )}
          </div>
          <PayoutStep
            role="runner"
            lang={lang}
            draft={payoutDraft}
            onChange={onChangePayoutDraft}
            defaultHolderName={profile.full_name || ''}
            standaloneSave
            onSaved={() => {
              onClose();
              void onRefreshState();
            }}
          />
        </div>
      )}

      {activeModal === 'app_preferences' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">{isHi ? 'ऐप सेटिंग्स' : 'App Preferences'}</h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>

          <div className="space-y-2">
            <div className="text-xs font-extrabold uppercase tracking-wide text-slate-500">{isHi ? 'ऐप भाषा' : 'Language'}</div>
            <div className="grid grid-cols-2 gap-2">
              {(['en', 'hi'] as const).map((l) => (
                <button
                  key={l}
                  type="button"
                  onClick={() => onSetLang(l)}
                  className={`py-2.5 rounded-xl border text-xs font-extrabold ${
                    lang === l
                      ? 'bg-[#1D4ED8] text-white border-[#1D4ED8]'
                      : rowBorderCls
                  }`}
                >
                  {l === 'hi' ? 'हिंदी' : 'English'}
                </button>
              ))}
            </div>
          </div>

          <div className="space-y-2">
            <div className="text-xs font-extrabold uppercase tracking-wide text-slate-500">{isHi ? 'थीम मोड' : 'App Theme'}</div>
            <div className="grid grid-cols-3 gap-2">
              {[
                { id: 'light' as const, en: 'Light', hi: 'लाइट', Icon: Sun },
                { id: 'dark' as const, en: 'Dark', hi: 'डार्क', Icon: Moon },
                { id: 'system' as const, en: 'System', hi: 'सिस्टम', Icon: Smartphone },
              ].map((t) => (
                <button
                  key={t.id}
                  type="button"
                  onClick={() => onSetThemeMode(t.id)}
                  className={`py-2.5 px-2 rounded-xl border text-xs font-bold flex items-center justify-center gap-1.5 ${
                    themeMode === t.id
                      ? 'bg-[#1D4ED8] text-white border-[#1D4ED8]'
                      : rowBorderCls
                  }`}
                >
                  <t.Icon className="w-3.5 h-3.5" />
                  {isHi ? t.hi : t.en}
                </button>
              ))}
            </div>
          </div>

          <div className="space-y-2">
            <div className="flex items-center justify-between">
              <div className="text-xs font-extrabold uppercase tracking-wide text-slate-500">
                {isHi ? 'सूचनाएं और अलर्ट' : 'Notifications & Alerts'}
              </div>
              <button
                type="button"
                onClick={() => playRunnerWebAlertCue(notifPrefs)}
                className="text-[11px] font-bold text-[#1D4ED8] inline-flex items-center gap-1"
              >
                <Volume2 className="w-3.5 h-3.5" />
                {isHi ? 'टेस्ट करें' : 'Test Alert'}
              </button>
            </div>
            {(
              [
                ['newDeliveryAlerts', 'New Delivery Alerts', 'नए डिलीवरी ऑर्डर अलर्ट'],
                ['orderUpdates', 'Order Progress Updates', 'डिलीवरी स्टेटस अपडेट'],
                ['returnPickups', 'Return Pickup Alerts', 'रिटर्न पिकअप सूचनाएं'],
                ['payoutsAndSettlements', 'Payouts & Settlement Updates', 'पेआउट और हिसाब सूचनाएं'],
                ['soundEnabled', 'Alert Sound / Chime', 'अलर्ट आवाज़'],
                ['vibrationEnabled', 'Vibration', 'वाइब्रेशन'],
              ] as const
            ).map(([key, en, hi]) => (
              <label key={key} className={`flex items-center justify-between p-2.5 rounded-xl border ${rowBorderCls} text-xs font-bold cursor-pointer`}>
                <span>{isHi ? hi : en}</span>
                <input
                  type="checkbox"
                  checked={notifPrefs[key]}
                  onChange={(e) => onSetNotifPrefs({ ...notifPrefs, [key]: e.target.checked })}
                  className="w-4 h-4 accent-[#1D4ED8]"
                />
              </label>
            ))}
          </div>
        </div>
      )}

      {activeModal === 'help_support' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">{isHi ? 'मदद और सहायता' : 'Help & Support'}</h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>
          <div className="grid grid-cols-2 gap-2.5 text-xs">
            <a href="mailto:contact@apnagaonbazaar.in" className={`${subBoxCls} font-bold flex items-center gap-2`}>
              <Mail className="w-4 h-4 text-[#1D4ED8] shrink-0" />
              <span className="truncate">contact@apnagaonbazaar.in</span>
            </a>
            <a href="tel:112" className="p-3 rounded-xl bg-red-50 border border-red-200 font-bold flex items-center gap-2 text-red-700">
              <Phone className="w-4 h-4 shrink-0" />
              <span>{isHi ? 'आपातकालीन SOS' : 'Emergency SOS'}</span>
            </a>
          </div>
          <form
            onSubmit={async (e) => {
              e.preventDefault();
              if (!ticketSub.trim() || !ticketMsg.trim()) return;
              setTicketBusy(true);
              try {
                const t = await apiFetch<SupportTicketItem>('runner', '/support/tickets', {
                  method: 'POST',
                  body: JSON.stringify({ subject: ticketSub.trim(), message: ticketMsg.trim(), category: 'RUNNER_SUPPORT' }),
                });
                onTicketCreated(t);
                setTicketSub('');
                setTicketMsg('');
                onShowToast(isHi ? 'सहायता टिकट भेज दिया गया ✓' : 'Support ticket submitted ✓');
              } catch (err) {
                onShowToast(err instanceof Error ? err.message : 'Ticket failed');
              } finally {
                setTicketBusy(false);
              }
            }}
            className="space-y-2.5"
          >
            <input type="text" required value={ticketSub} onChange={(e) => setTicketSub(e.target.value)} placeholder={isHi ? 'समस्या का विषय' : 'Subject (e.g. Pickup / Payment help)'} className={inputCls} />
            <textarea rows={3} required value={ticketMsg} onChange={(e) => setTicketMsg(e.target.value)} placeholder={isHi ? 'अपनी समस्या लिखें...' : 'Describe your issue...'} className={inputCls} />
            <button type="submit" disabled={ticketBusy} className="w-full py-2.5 rounded-xl bg-[#1D4ED8] text-white text-xs font-extrabold">
              {isHi ? 'सहायता अनुरोध भेजें' : 'Submit Ticket'}
            </button>
          </form>
          {tickets.slice(0, 4).map((t) => (
            <div key={t.id} className={`p-2.5 rounded-xl border ${rowBorderCls} ${isDark ? 'bg-[#090F1E]' : 'bg-[#F8FAFC]'} text-xs space-y-1`}>
              <div className="flex justify-between items-center gap-2">
                <span className="font-bold truncate">{t.subject}</span>
                <StatusBadge status={t.status} />
              </div>
              {t.resolution_notes && <div className="text-[11px] text-slate-500">{t.resolution_notes}</div>}
            </div>
          ))}
        </div>
      )}

      {activeModal === 'legal_policies' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">{isHi ? 'नियम और नीतियां' : 'Legal & Policies'}</h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>
          <div className={`space-y-2.5 text-xs ${mutedTxtCls} leading-relaxed`}>
            <p><strong>{isHi ? 'डिलीवरी पार्टनर नीति:' : 'Partner Terms:'}</strong> {isHi ? 'सभी ऑर्डर समय पर और सुरक्षित हैंडओवर पिन व OTP के साथ पूरे करें।' : 'Complete assigned orders safely using vendor handover PIN and customer delivery OTP.'}</p>
            <p><strong>{isHi ? 'गोपनीयता एवं डेटा:' : 'Privacy:'}</strong> {isHi ? 'स्थान और केवाईसी जानकारी केवल लाइव डिलीवरी और सत्यापन के लिए उपयोग होती है।' : 'Location and Aadhaar QR status are used strictly for verification and active delivery tracking.'}</p>
            <p><strong>{isHi ? 'शिकायत अधिकारी:' : 'Grievance Contact:'}</strong> contact@apnagaonbazaar.in</p>
          </div>
          <LegalFooter lang={lang} />
        </div>
      )}

      {activeModal === 'account_settings' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <h3 className="text-base font-extrabold">{isHi ? 'अकाउंट सेटिंग्स' : 'Account Settings'}</h3>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>
          <p className="text-xs text-slate-500">
            {isHi ? 'यहाँ से लॉगआउट करें या स्थायी रूप से खाता बंद करें।' : 'Sign out from this browser or permanently delete your delivery partner account.'}
          </p>
          <button
            type="button"
            onClick={() => {
              onClose();
              onRequestLogout();
            }}
            className="w-full py-3 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-xs font-extrabold flex items-center justify-center gap-2"
          >
            <LogOut className="w-4 h-4" />
            {isHi ? 'लॉगआउट करें' : 'Logout'}
          </button>
          <button
            type="button"
            onClick={() => {
              onClose();
              onRequestDeleteAccount();
            }}
            className="w-full py-3 rounded-xl border border-red-300 bg-red-50 hover:bg-red-100 text-red-700 text-xs font-extrabold flex items-center justify-center gap-2"
          >
            <Trash2 className="w-4 h-4" />
            {isHi ? 'खाता स्थायी रूप से हटाएं' : 'Delete Rider Account'}
          </button>
          <div className="flex items-center gap-2 text-[11px] text-amber-800 bg-amber-50 border border-amber-200 rounded-xl p-2.5">
            <AlertTriangle className="w-4 h-4 shrink-0" />
            <span>{isHi ? 'सक्रिय डिलीवरी के दौरान खाता हटाना लॉक रहेगा।' : 'Account deletion is blocked while an active delivery is in progress.'}</span>
          </div>
        </div>
      )}

      {activeModal === 'about' && (
        <div className={modalCardCls}>
          <div className={`flex items-center justify-between ${dividerCls}`}>
            <div className="flex items-center gap-2">
              <Info className="w-5 h-5 text-[#1D4ED8]" />
              <h3 className="text-base font-extrabold">{isHi ? 'गाँव मित्र के बारे में' : 'About Gaon Mitra'}</h3>
            </div>
            <button type="button" onClick={onClose} className="p-1 text-slate-500"><X className="w-5 h-5" /></button>
          </div>
          <div className="p-3 rounded-xl bg-[#0A1D45] text-white flex items-center justify-between text-xs">
            <div>
              <div className="font-black text-sm">Gaon Mitra • Apna GaonBazaar</div>
              <div className="text-blue-200 text-[11px]">{isHi ? 'डिलीवरी पार्टनर पोर्टल' : 'Delivery Partner Portal'}</div>
            </div>
            <span className="px-2.5 py-1 rounded-full bg-[#1D4ED8] font-mono text-[11px] font-bold">v{RUNNER_WEB_VERSION}</span>
          </div>
          <div className="space-y-2">
            {ABOUT_TOPICS.map((topic, idx) => {
              const open = openTopicIdx === idx;
              return (
                <div key={topic.en} className={`rounded-xl border ${rowBorderCls} overflow-hidden`}>
                  <button
                    type="button"
                    onClick={() => setOpenTopicIdx(open ? null : idx)}
                    className="w-full px-3.5 py-2.5 flex items-center justify-between gap-2 text-left text-xs font-extrabold hover:bg-blue-500/10"
                  >
                    <span>{isHi ? topic.hi : topic.en}</span>
                    {open ? <ChevronUp className="w-4 h-4 shrink-0" /> : <ChevronDown className="w-4 h-4 shrink-0" />}
                  </button>
                  {open && (
                    <div className={`px-3.5 pb-3 text-xs ${mutedTxtCls} leading-relaxed`}>
                      {isHi ? topic.bodyHi : topic.bodyEn}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
};

export default RunnerProfileModals;
