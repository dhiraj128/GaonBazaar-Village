import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  Globe,
  Loader2,
  LogOut,
  Package,
  Phone,
  ShieldAlert,
  ShieldCheck,
  Store,
  Trash2,
  Truck,
  X,
} from 'lucide-react';
import {
  deactivateAccount,
  deleteAccountPermanently,
  isValidIndianMobile,
  resolveMediaUrl,
  sendPhoneOtp,
  verifyPhoneOtp,
  type PortalLang,
  type PortalRole,
  type PortalUser,
} from './apiClient';

export const ROLE_THEMES: Record<
  PortalRole,
  {
    nameEn: string;
    nameHi: string;
    taglineEn: string;
    taglineHi: string;
    primaryBg: string;
    primaryHover: string;
    primaryText: string;
    lightBg: string;
    border: string;
    ring: string;
    gradient: string;
  }
> = {
  customer: {
    nameEn: 'Apna GaonBazaar',
    nameHi: 'अपना गाँव बाज़ार',
    taglineEn: 'Fresh Village Groceries & Essentials in Minutes',
    taglineHi: 'ताज़ा राशन और ज़रूरी सामान आपके गाँव में',
    primaryBg: 'bg-emerald-600',
    primaryHover: 'hover:bg-emerald-700',
    primaryText: 'text-emerald-700',
    lightBg: 'bg-emerald-50',
    border: 'border-emerald-200',
    ring: 'focus:ring-emerald-500',
    gradient: 'from-emerald-700 via-emerald-600 to-green-700',
  },
  vendor: {
    nameEn: 'Gaon Dukaan',
    nameHi: 'गाँव दुकान',
    taglineEn: 'Zero-Commission Village Store Partner Portal',
    taglineHi: '0% कमीशन के साथ अपनी दुकान ऑनलाइन बढ़ाएँ',
    primaryBg: 'bg-orange-600',
    primaryHover: 'hover:bg-orange-700',
    primaryText: 'text-orange-700',
    lightBg: 'bg-orange-50',
    border: 'border-orange-200',
    ring: 'focus:ring-orange-500',
    gradient: 'from-orange-600 via-amber-600 to-orange-700',
  },
  runner: {
    nameEn: 'Gaon Mitra',
    nameHi: 'गाँव मित्र',
    taglineEn: 'Keep 80% Delivery Fee • Local Village Delivery Partner',
    taglineHi: 'डिलीवरी शुल्क का 80% आपका • स्थानीय डिलीवरी साथी',
    primaryBg: 'bg-blue-600',
    primaryHover: 'hover:bg-blue-700',
    primaryText: 'text-blue-700',
    lightBg: 'bg-blue-50',
    border: 'border-blue-200',
    ring: 'focus:ring-blue-500',
    gradient: 'from-blue-700 via-blue-600 to-indigo-700',
  },
};

export const PortalBrandIcon: React.FC<{ role: PortalRole; size?: 'sm' | 'md' | 'lg' }> = ({
  role,
  size = 'md',
}) => {
  const dim = size === 'sm' ? 'w-9 h-9 rounded-xl' : size === 'lg' ? 'w-16 h-16 rounded-2xl' : 'w-12 h-12 rounded-2xl';
  const iconSize = size === 'sm' ? 'w-5 h-5' : size === 'lg' ? 'w-8 h-8' : 'w-6 h-6';
  const theme = ROLE_THEMES[role];
  return (
    <div
      className={`${dim} bg-gradient-to-br ${theme.gradient} text-white flex items-center justify-center shadow-md shrink-0`}
    >
      {role === 'customer' && <Package className={iconSize} />}
      {role === 'vendor' && <Store className={iconSize} />}
      {role === 'runner' && <Truck className={iconSize} />}
    </div>
  );
};

export const ProductThumbnail: React.FC<{
  src?: string | null;
  alt: string;
  className?: string;
}> = ({ src, alt, className = 'w-full h-32' }) => {
  const [failed, setFailed] = useState(false);
  const resolved = resolveMediaUrl(src);

  if (!resolved || failed) {
    return (
      <div
        className={`${className} bg-gradient-to-br from-emerald-50 to-slate-100 flex flex-col items-center justify-center text-emerald-700/70 select-none`}
      >
        <Package className="w-7 h-7 mb-1" />
        <span className="text-[10px] font-semibold px-2 text-center line-clamp-1">{alt}</span>
      </div>
    );
  }

  return (
    <img
      src={resolved}
      alt={alt}
      loading="lazy"
      onError={() => setFailed(true)}
      className={`${className} object-cover bg-slate-50`}
    />
  );
};

export const StatusBadge: React.FC<{ status: string }> = ({ status }) => {
  const upper = (status || '').toUpperCase();
  let cls = 'bg-slate-100 text-slate-700 border-slate-200';
  if (['DELIVERED', 'APPROVED', 'PAID', 'ONLINE', 'VERIFIED', 'AADHAAR_QR_VERIFIED'].includes(upper)) {
    cls = 'bg-emerald-50 text-emerald-700 border-emerald-200';
  } else if (['CANCELLED', 'REJECTED', 'SUSPENDED', 'FAILED', 'OFFLINE'].includes(upper)) {
    cls = 'bg-red-50 text-red-700 border-red-200';
  } else if (['OUT_FOR_DELIVERY', 'PICKED_UP', 'RUNNER_ASSIGNED', 'PACKED', 'READY_FOR_PICKUP'].includes(upper)) {
    cls = 'bg-blue-50 text-blue-700 border-blue-200';
  } else if (['PENDING', 'PLACED', 'CONFIRMED', 'ACCEPTED', 'PENDING_APPROVAL', 'MANUAL_REVIEW_PENDING'].includes(upper)) {
    cls = 'bg-amber-50 text-amber-800 border-amber-200';
  }
  return (
    <span className={`inline-flex items-center px-2.5 py-0.5 rounded-full text-[11px] font-bold border ${cls}`}>
      {status.replace(/_/g, ' ')}
    </span>
  );
};

export const LegalFooter: React.FC<{ lang: PortalLang; className?: string }> = ({ lang, className = '' }) => {
  const isHi = lang === 'hi';
  return (
    <footer className={`text-center text-xs text-slate-500 py-4 px-3 ${className}`}>
      <div className="flex flex-wrap items-center justify-center gap-x-4 gap-y-1.5 font-medium">
        <a
          href="https://www.apnagaonbazaar.in/privacy-policy"
          target="_blank"
          rel="noopener noreferrer"
          className="hover:text-slate-900 underline underline-offset-2"
        >
          {isHi ? 'गोपनीयता नीति' : 'Privacy Policy'}
        </a>
        <a
          href="https://www.apnagaonbazaar.in/terms"
          target="_blank"
          rel="noopener noreferrer"
          className="hover:text-slate-900 underline underline-offset-2"
        >
          {isHi ? 'नियम और शर्तें' : 'Terms of Service'}
        </a>
        <a
          href="https://www.apnagaonbazaar.in/delete-account"
          target="_blank"
          rel="noopener noreferrer"
          className="hover:text-slate-900 underline underline-offset-2"
        >
          {isHi ? 'खाता हटाएँ' : 'Account Deletion'}
        </a>
        <a
          href="https://www.apnagaonbazaar.in/contact"
          target="_blank"
          rel="noopener noreferrer"
          className="hover:text-slate-900 underline underline-offset-2"
        >
          {isHi ? 'संपर्क करें' : 'Contact Support'}
        </a>
      </div>
      <p className="mt-2 text-[11px] text-slate-400">
        © {new Date().getFullYear()} Apna GaonBazaar • Chaturshi, Muzaffarpur
      </p>
    </footer>
  );
};

// ---------------------------------------------------------------------------
// Language Selection View (Bilingual Onboarding Screen)
// ---------------------------------------------------------------------------

export const LanguageSelectionView: React.FC<{
  role: PortalRole;
  lang: PortalLang;
  onSelectLang: (lang: PortalLang) => void;
  onContinue: (lang: PortalLang) => void;
}> = ({ role, lang, onSelectLang, onContinue }) => {
  const theme = ROLE_THEMES[role];
  return (
    <div className="min-h-screen bg-gradient-to-b from-slate-50 via-white to-slate-100 flex flex-col justify-between p-4 sm:p-6">
      <div className="max-w-lg w-full mx-auto my-auto bg-white border border-slate-200/90 rounded-3xl shadow-xl p-6 sm:p-8 space-y-6">
        <div className="flex flex-col items-center text-center space-y-3">
          <PortalBrandIcon role={role} size="lg" />
          <div>
            <h1 className="text-2xl font-extrabold text-slate-900">{theme.nameEn}</h1>
            <p className="text-sm font-bold text-slate-600">{theme.nameHi}</p>
            <p className="text-xs text-slate-500 mt-1">
              {lang === 'hi' ? theme.taglineHi : theme.taglineEn}
            </p>
          </div>
        </div>

        <div className="space-y-3">
          <p className="text-sm font-bold text-slate-800 text-center">
            अपनी भाषा चुनें / Choose Your Language
          </p>

          <button
            type="button"
            onClick={() => onSelectLang('hi')}
            className={`w-full flex items-center justify-between p-4 rounded-2xl border-2 text-left transition ${
              lang === 'hi' ? `${theme.border} ${theme.lightBg} shadow-xs` : 'border-slate-200 hover:bg-slate-50'
            }`}
          >
            <div>
              <div className="text-base font-extrabold text-slate-900">हिन्दी (Hindi)</div>
              <div className="text-xs text-slate-600">गाँव के लिए आसान और स्पष्ट भाषा</div>
            </div>
            {lang === 'hi' && <CheckCircle2 className={`w-6 h-6 ${theme.primaryText}`} />}
          </button>

          <button
            type="button"
            onClick={() => onSelectLang('en')}
            className={`w-full flex items-center justify-between p-4 rounded-2xl border-2 text-left transition ${
              lang === 'en' ? `${theme.border} ${theme.lightBg} shadow-xs` : 'border-slate-200 hover:bg-slate-50'
            }`}
          >
            <div>
              <div className="text-base font-extrabold text-slate-900">English</div>
              <div className="text-xs text-slate-600">Clean English interface for web & mobile</div>
            </div>
            {lang === 'en' && <CheckCircle2 className={`w-6 h-6 ${theme.primaryText}`} />}
          </button>
        </div>

        <button
          type="button"
          onClick={() => onContinue(lang)}
          className={`w-full py-3.5 rounded-2xl text-white font-extrabold text-base shadow-md transition active:scale-[0.99] ${theme.primaryBg} ${theme.primaryHover}`}
        >
          {lang === 'hi' ? 'आगे बढ़ें (Continue)' : 'Continue'}
        </button>
      </div>

      <LegalFooter lang={lang} />
    </div>
  );
};

// ---------------------------------------------------------------------------
// Shared Phone + 6-digit OTP Authentication Screen (2Factor SMS + Play Review)
// ---------------------------------------------------------------------------

export const PhoneOtpAuthView: React.FC<{
  role: PortalRole;
  lang: PortalLang;
  onToggleLang: () => void;
  onAuthenticated: (result: { access_token: string; refresh_token?: string; user: PortalUser }) => void;
  onSkipToBrowse?: () => void;
}> = ({ role, lang, onToggleLang, onAuthenticated, onSkipToBrowse }) => {
  const isHi = lang === 'hi';
  const theme = ROLE_THEMES[role];
  const [phone, setPhone] = useState('');
  const [otp, setOtp] = useState('');
  const [sessionId, setSessionId] = useState<string | undefined>(undefined);
  const [step, setStep] = useState<'PHONE' | 'OTP'>('PHONE');
  const [loading, setLoading] = useState(false);
  const [cooldown, setCooldown] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);

  useEffect(() => {
    if (cooldown <= 0) return;
    const t = window.setTimeout(() => setCooldown((c) => Math.max(0, c - 1)), 1000);
    return () => window.clearTimeout(t);
  }, [cooldown]);

  const handleSendOtp = async (e?: React.FormEvent) => {
    e?.preventDefault();
    setError(null);
    setInfo(null);
    const clean = isValidIndianMobile(phone);
    if (!clean) {
      setError(isHi ? 'कृपया मान्य 10 अंकों का मोबाइल नंबर दर्ज करें' : 'Please enter a valid 10-digit Indian mobile number.');
      return;
    }
    setLoading(true);
    try {
      const res = await sendPhoneOtp(role, clean);
      setPhone(clean);
      setSessionId(res.session_id);
      setStep('OTP');
      setCooldown(30);
      setInfo(res.message || (isHi ? 'आपके मोबाइल पर 6 अंकों का OTP भेजा गया है।' : '6-digit OTP sent to your mobile number.'));
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Failed to send OTP');
    } finally {
      setLoading(false);
    }
  };

  const handleVerifyOtp = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    const clean = isValidIndianMobile(phone);
    if (!clean) {
      setStep('PHONE');
      return;
    }
    const cleanOtp = otp.replace(/\D/g, '');
    if (!/^\d{6}$/.test(cleanOtp)) {
      setError(isHi ? 'कृपया मान्य 6 अंकों का OTP दर्ज करें' : 'Please enter a valid 6-digit OTP.');
      return;
    }
    setLoading(true);
    try {
      const res = await verifyPhoneOtp(role, {
        phone: clean,
        otp: cleanOtp,
        session_id: sessionId,
        preferred_language: lang,
      });
      onAuthenticated(res);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'OTP verification failed');
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="min-h-screen bg-gradient-to-b from-slate-50 via-white to-slate-100 flex flex-col justify-between p-4 sm:p-6">
      <div className="max-w-4xl w-full mx-auto flex justify-end">
        <button
          type="button"
          onClick={onToggleLang}
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full bg-white border border-slate-200 text-xs font-bold text-slate-700 hover:bg-slate-50 shadow-xs"
        >
          <Globe className="w-3.5 h-3.5" />
          {isHi ? 'English' : 'हिन्दी'}
        </button>
      </div>

      <div className="max-w-md w-full mx-auto my-4 bg-white border border-slate-200 rounded-3xl shadow-xl p-6 sm:p-8 space-y-6">
        <div className="flex flex-col items-center text-center space-y-2.5">
          <PortalBrandIcon role={role} size="lg" />
          <h1 className="text-xl sm:text-2xl font-extrabold text-slate-900">
            {isHi ? theme.nameHi : theme.nameEn}
          </h1>
          <p className="text-xs sm:text-sm text-slate-600">
            {isHi ? theme.taglineHi : theme.taglineEn}
          </p>
        </div>

        {error && (
          <div className="flex items-start gap-2.5 p-3 rounded-xl bg-red-50 border border-red-200 text-red-700 text-xs font-semibold">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{error}</span>
          </div>
        )}
        {info && (
          <div className="flex items-start gap-2.5 p-3 rounded-xl bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs font-semibold">
            <ShieldCheck className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{info}</span>
          </div>
        )}

        {step === 'PHONE' ? (
          <form onSubmit={handleSendOtp} className="space-y-4">
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1.5">
                {isHi ? '10 अंकों का मोबाइल नंबर' : '10-Digit Mobile Number'}
              </label>
              <div className="flex items-center border border-slate-300 rounded-2xl overflow-hidden bg-slate-50 focus-within:bg-white focus-within:ring-2 focus-within:ring-emerald-500">
                <span className="px-3.5 py-3 text-sm font-extrabold text-slate-700 bg-slate-100 border-r border-slate-200">
                  +91
                </span>
                <input
                  type="tel"
                  inputMode="numeric"
                  maxLength={10}
                  value={phone}
                  onChange={(e) => setPhone(e.target.value.replace(/\D/g, '').slice(0, 10))}
                  placeholder={isHi ? 'जैसे 98765XXXXX' : '10-digit mobile number'}
                  className="w-full px-3.5 py-3 text-base font-bold text-slate-900 bg-transparent outline-none"
                  required
                />
              </div>
            </div>

            <button
              type="submit"
              disabled={loading || phone.length < 10}
              className={`w-full py-3.5 rounded-2xl text-white font-extrabold text-sm sm:text-base shadow-md transition flex items-center justify-center gap-2 disabled:opacity-50 ${theme.primaryBg} ${theme.primaryHover}`}
            >
              {loading && <Loader2 className="w-4 h-4 animate-spin" />}
              <Phone className="w-4 h-4" />
              {isHi ? 'OTP भेजें' : 'Send OTP'}
            </button>
          </form>
        ) : (
          <form onSubmit={handleVerifyOtp} className="space-y-4">
            <div className="flex items-center justify-between text-xs text-slate-600 bg-slate-50 px-3 py-2 rounded-xl border border-slate-200">
              <span>
                +91 <strong>{phone}</strong>
              </span>
              <button
                type="button"
                onClick={() => {
                  setStep('PHONE');
                  setOtp('');
                  setError(null);
                  setInfo(null);
                }}
                className="font-bold text-emerald-700 hover:underline"
              >
                {isHi ? 'नंबर बदलें' : 'Change'}
              </button>
            </div>

            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1.5">
                {isHi ? '6 अंकों का OTP दर्ज करें' : 'Enter 6-Digit OTP'}
              </label>
              <input
                type="tel"
                inputMode="numeric"
                maxLength={6}
                autoFocus
                value={otp}
                onChange={(e) => setOtp(e.target.value.replace(/\D/g, '').slice(0, 6))}
                placeholder="• • • • • •"
                className="w-full px-4 py-3 text-center tracking-[0.5em] text-xl font-extrabold text-slate-900 bg-slate-50 border border-slate-300 rounded-2xl focus:bg-white focus:ring-2 focus:ring-emerald-500 outline-none"
                required
              />
            </div>

            <button
              type="submit"
              disabled={loading || otp.length < 6}
              className={`w-full py-3.5 rounded-2xl text-white font-extrabold text-sm sm:text-base shadow-md transition flex items-center justify-center gap-2 disabled:opacity-50 ${theme.primaryBg} ${theme.primaryHover}`}
            >
              {loading && <Loader2 className="w-4 h-4 animate-spin" />}
              {isHi ? 'OTP सत्यापित करें और लॉगिन करें' : 'Verify OTP & Sign In'}
            </button>

            <div className="text-center">
              <button
                type="button"
                disabled={cooldown > 0 || loading}
                onClick={() => handleSendOtp()}
                className="text-xs font-bold text-slate-600 hover:text-slate-900 disabled:opacity-50"
              >
                {cooldown > 0
                  ? isHi
                    ? `${cooldown} सेकंड में फिर से भेजें`
                    : `Resend OTP in ${cooldown}s`
                  : isHi
                  ? 'OTP फिर से भेजें'
                  : 'Resend OTP'}
              </button>
            </div>
          </form>
        )}

        {onSkipToBrowse && (
          <button
            type="button"
            onClick={onSkipToBrowse}
            className="w-full py-2.5 rounded-xl border border-slate-200 text-xs font-bold text-slate-600 hover:bg-slate-50 transition"
          >
            {isHi ? 'लॉगिन किए बिना दुकानें देखें' : 'Browse Stores as Guest'}
          </button>
        )}
      </div>

      <LegalFooter lang={lang} />
    </div>
  );
};

// ---------------------------------------------------------------------------
// Account Deletion & Deactivation Modal
// ---------------------------------------------------------------------------

export const DeleteAccountModal: React.FC<{
  open: boolean;
  role: PortalRole;
  lang: PortalLang;
  onClose: () => void;
  onDone: () => void;
}> = ({ open, role, lang, onClose, onDone }) => {
  const isHi = lang === 'hi';
  const [mode, setMode] = useState<'deactivate' | 'delete'>('delete');
  const [reason, setReason] = useState('');
  const [confirmed, setConfirmed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  if (!open) return null;

  const submit = async () => {
    setErr(null);
    if (!confirmed) {
      setErr(isHi ? 'कृपया पुष्टि बॉक्स पर टिक करें' : 'Please confirm that you want to proceed.');
      return;
    }
    setBusy(true);
    try {
      if (mode === 'delete') {
        await deleteAccountPermanently(role, reason);
      } else {
        await deactivateAccount(role, reason);
      }
      onDone();
    } catch (e) {
      setErr(e instanceof Error ? e.message : 'Action failed');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 bg-slate-900/60 backdrop-blur-xs flex items-center justify-center p-4">
      <div className="bg-white rounded-3xl max-w-md w-full p-6 shadow-2xl border border-slate-200 space-y-4">
        <div className="flex items-start justify-between">
          <div className="flex items-center gap-2.5">
            <div className="w-10 h-10 rounded-xl bg-red-50 text-red-600 flex items-center justify-center">
              <ShieldAlert className="w-5 h-5" />
            </div>
            <div>
              <h3 className="text-base font-extrabold text-slate-900">
                {isHi ? 'खाता निष्क्रिय / स्थायी रूप से हटाएँ' : 'Deactivate or Delete Account'}
              </h3>
              <p className="text-xs text-slate-500">
                {isHi ? 'स्व-सेवा गोपनीयता नियंत्रण' : 'Self-service account control'}
              </p>
            </div>
          </div>
          <button type="button" onClick={onClose} className="p-1.5 rounded-lg text-slate-400 hover:bg-slate-100">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="grid grid-cols-2 gap-2">
          <button
            type="button"
            onClick={() => setMode('deactivate')}
            className={`p-3 rounded-xl border text-left text-xs font-bold transition ${
              mode === 'deactivate' ? 'border-amber-500 bg-amber-50 text-amber-900' : 'border-slate-200 text-slate-600'
            }`}
          >
            <div>{isHi ? 'अस्थायी निष्क्रिय' : 'Deactivate'}</div>
            <div className="text-[11px] font-normal mt-0.5">
              {isHi ? 'OTP लॉगिन से पुनः सक्रिय' : 'Restore anytime via OTP'}
            </div>
          </button>
          <button
            type="button"
            onClick={() => setMode('delete')}
            className={`p-3 rounded-xl border text-left text-xs font-bold transition ${
              mode === 'delete' ? 'border-red-500 bg-red-50 text-red-900' : 'border-slate-200 text-slate-600'
            }`}
          >
            <div>{isHi ? 'स्थायी रूप से हटाएँ' : 'Delete Permanently'}</div>
            <div className="text-[11px] font-normal mt-0.5">
              {isHi ? 'डेटा हटाया जाएगा' : 'Erases personal profile'}
            </div>
          </button>
        </div>

        <div>
          <label className="block text-xs font-bold text-slate-700 mb-1">
            {isHi ? 'कारण (वैकल्पिक)' : 'Reason (optional)'}
          </label>
          <textarea
            rows={2}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            placeholder={isHi ? 'हमें सुधारने के लिए बताएं...' : 'Let us know why you are leaving...'}
            className="w-full rounded-xl border border-slate-300 px-3 py-2 text-xs outline-none focus:ring-2 focus:ring-red-500"
          />
        </div>

        <label className="flex items-start gap-2.5 text-xs text-slate-700 cursor-pointer">
          <input
            type="checkbox"
            checked={confirmed}
            onChange={(e) => setConfirmed(e.target.checked)}
            className="mt-0.5 accent-red-600"
          />
          <span>
            {mode === 'delete'
              ? isHi
                ? 'मैं समझता हूँ कि मेरा खाता स्थायी रूप से हटा दिया जाएगा और वैधानिक चालान रिकॉर्ड के अलावा व्यक्तिगत जानकारी हटा दी जाएगी।'
                : 'I understand my account will be permanently deleted and personal data removed (statutory order/tax records excepted).'
              : isHi
              ? 'मैं अपना खाता अस्थायी रूप से निष्क्रिय करना चाहता हूँ।'
              : 'I want to temporarily deactivate my account.'}
          </span>
        </label>

        {err && <p className="text-xs font-semibold text-red-600">{err}</p>}

        <div className="flex gap-2.5 pt-1">
          <button
            type="button"
            onClick={onClose}
            className="flex-1 py-2.5 rounded-xl border border-slate-200 text-xs font-bold text-slate-700 hover:bg-slate-50"
          >
            {isHi ? 'रद्द करें' : 'Cancel'}
          </button>
          <button
            type="button"
            disabled={busy}
            onClick={submit}
            className="flex-1 py-2.5 rounded-xl bg-red-600 hover:bg-red-700 text-white text-xs font-bold flex items-center justify-center gap-1.5 disabled:opacity-50"
          >
            {busy ? <Loader2 className="w-4 h-4 animate-spin" /> : mode === 'delete' ? <Trash2 className="w-4 h-4" /> : <LogOut className="w-4 h-4" />}
            {mode === 'delete' ? (isHi ? 'स्थायी हटाएँ' : 'Delete Forever') : isHi ? 'निष्क्रिय करें' : 'Deactivate'}
          </button>
        </div>
      </div>
    </div>
  );
};
