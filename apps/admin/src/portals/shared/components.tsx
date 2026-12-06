import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  ArrowLeft,
  Bell,
  Check,
  CheckCircle2,
  Clock,
  Globe,
  Languages,
  Loader2,
  LogOut,
  MapPin,
  Package,
  RefreshCw,
  Shield,
  ShieldAlert,
  ShieldCheck,
  Store,
  Trash2,
  Truck,
  Wallet,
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

// Official GaonBazaar Design System Tokens (packages/design_system/lib/src/colors.dart)
export const GB_PRIMARY = '#0C8346';
export const GB_PRIMARY_DARK = '#065F36';
export const GB_BG_LIGHT = '#F8F9FA';
export const GB_BORDER_LIGHT = '#E5E7EB';

export const SPLASH_CONFIG: Record<
  PortalRole,
  {
    bgStyle: React.CSSProperties;
    iconColor: string;
    titleHi: string;
    titleEn: string;
    subtitle?: string;
    pillText: string;
  }
> = {
  customer: {
    bgStyle: {
      background: 'radial-gradient(circle at 50% 35%, #0C8346 0%, #095C31 65%, #042915 100%)',
    },
    iconColor: '#0C8346',
    titleHi: 'गाँव बाज़ार',
    titleEn: 'GaonBazaar',
    pillText: 'गाँव का अपना डिलीवरी बाज़ार',
  },
  vendor: {
    bgStyle: {
      background: 'radial-gradient(circle at 50% 35%, #B45309 0%, #8C3B06 65%, #3B1602 100%)',
    },
    iconColor: '#B45309',
    titleHi: 'गाँव दुकान',
    titleEn: 'Gaon Dukaan',
    subtitle: 'GaonBazaar Shopkeeper Partner',
    pillText: '0% कमीशन • तुरंत डिलीवरी • स्थानीय बाज़ार',
  },
  runner: {
    bgStyle: {
      background: 'radial-gradient(circle at 50% 35%, #1E3A8A 0%, #112254 65%, #060C1D 100%)',
    },
    iconColor: '#1E3A8A',
    titleHi: 'गाँव मित्र',
    titleEn: 'Gaon Mitra',
    subtitle: 'GaonBazaar Delivery Partner',
    pillText: '8 किमी क्षेत्र • तुरंत भुगतान • स्थानीय डिलीवरी',
  },
};

export const SplashScreenView: React.FC<{
  role: PortalRole;
  durationMs?: number;
  onFinish: () => void;
}> = ({ role, durationMs = 2500, onFinish }) => {
  const cfg = SPLASH_CONFIG[role];

  useEffect(() => {
    const t = window.setTimeout(onFinish, durationMs);
    return () => window.clearTimeout(t);
  }, [durationMs, onFinish]);

  return (
    <div
      style={cfg.bgStyle}
      className="min-h-screen w-full flex flex-col items-center justify-center p-6 sm:p-10 text-white select-none"
    >
      <div className="flex flex-col items-center text-center max-w-xl">
        <div className="w-28 h-28 md:w-32 md:h-32 rounded-full bg-white flex items-center justify-center shadow-2xl mb-6 md:mb-7">
          {role === 'customer' && <Truck className="w-14 h-14 md:w-16 md:h-16" style={{ color: cfg.iconColor }} />}
          {role === 'vendor' && <Store className="w-14 h-14 md:w-16 md:h-16" style={{ color: cfg.iconColor }} />}
          {role === 'runner' && (
            <svg viewBox="0 0 24 24" fill="currentColor" className="w-14 h-14 md:w-16 md:h-16" style={{ color: cfg.iconColor }}>
              <path d="M19 7c-.8 0-1.5.3-2.1.8L14.4 5H11v2h2.4l1.5 1.7-3.4 2.8H8.6c-.7-1.2-2-2-3.6-2C2.8 9.5 1 11.3 1 13.5S2.8 17.5 5 17.5c1.9 0 3.5-1.3 3.9-3.1h3l4.1-3.4c.1 0 .2 0 .3 0-1.3.7-2.3 2.1-2.3 3.7 0 2.2 1.8 4 4 4s4-1.8 4-4-1.8-4-4-4zm-14 8.5c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2zm14 0c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2z" />
            </svg>
          )}
        </div>

        <h1 className="text-[32px] md:text-[42px] font-black tracking-tight leading-tight">{cfg.titleHi}</h1>
        <p className="text-lg md:text-2xl font-extrabold tracking-wide text-white/90 mt-1">{cfg.titleEn}</p>
        {cfg.subtitle && <p className="text-[13px] md:text-sm font-semibold text-white/85 mt-1.5">{cfg.subtitle}</p>}

        <div className="mt-4 md:mt-5 px-4 py-1.5 md:px-5 md:py-2 rounded-full bg-white/15 border border-white/20 text-xs md:text-sm font-bold text-white/95">
          {cfg.pillText}
        </div>

        <div className="mt-10 md:mt-12">
          <Loader2 className="w-6 h-6 md:w-7 md:h-7 animate-spin text-white/85" />
        </div>
      </div>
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
        className={`${className} bg-[#F3F4F6] border border-[#E5E7EB] flex flex-col items-center justify-center text-[#9CA3AF] select-none rounded-lg`}
      >
        <Package className="w-7 h-7 mb-1" />
        <span className="text-[10px] font-semibold px-1 text-center text-[#6B7280] line-clamp-1">
          No Image
        </span>
      </div>
    );
  }

  return (
    <img
      src={resolved}
      alt={alt}
      onError={() => setFailed(true)}
      className={`${className} object-contain bg-white`}
    />
  );
};

export const StatusBadge: React.FC<{ status: string }> = ({ status }) => {
  const upper = (status || '').toUpperCase();
  let cls = 'bg-slate-100 text-slate-700 border-slate-200';
  if (['DELIVERED', 'APPROVED', 'PAID', 'ONLINE', 'VERIFIED', 'AADHAAR_QR_VERIFIED'].includes(upper)) {
    cls = 'bg-[#D1FAE5] text-[#065F46] border-emerald-200';
  } else if (['CANCELLED', 'REJECTED', 'SUSPENDED', 'FAILED', 'OFFLINE'].includes(upper)) {
    cls = 'bg-[#FEE2E2] text-[#991B1B] border-red-200';
  } else if (['OUT_FOR_DELIVERY', 'PICKED_UP', 'RUNNER_ASSIGNED', 'PACKED', 'READY_FOR_PICKUP'].includes(upper)) {
    cls = 'bg-[#DCFCE7] text-[#166534] border-emerald-200';
  } else if (['PENDING', 'PLACED', 'CONFIRMED', 'ACCEPTED', 'PENDING_APPROVAL', 'MANUAL_REVIEW_PENDING'].includes(upper)) {
    cls = 'bg-[#FEF3C7] text-[#92400E] border-amber-200';
  }
  return (
    <span className={`inline-flex items-center px-2.5 py-0.5 rounded-full text-[11px] font-bold border ${cls}`}>
      {status.replace(/_/g, ' ')}
    </span>
  );
};

export const NotificationBellButton: React.FC<{
  unreadCount: number;
  onClick: () => void;
}> = ({ unreadCount, onClick }) => (
  <button
    type="button"
    onClick={onClick}
    aria-label="Notifications"
    className="relative p-2 rounded-full text-[#111827] hover:bg-slate-100 transition"
  >
    <Bell className="w-5 h-5" />
    {unreadCount > 0 && (
      <span className="absolute top-1 right-1 min-w-[16px] h-4 px-1 rounded-full bg-[#DC2626] text-white text-[10px] font-extrabold flex items-center justify-center">
        {unreadCount}
      </span>
    )}
  </button>
);

export interface NotificationItemData {
  id: string;
  title: string;
  body: string;
  created_at?: string;
  is_read?: boolean;
  type?: string;
}

export const NotificationSheetModal: React.FC<{
  open: boolean;
  lang: PortalLang;
  notifications: NotificationItemData[];
  onClose: () => void;
  onMarkAllRead: () => void;
}> = ({ open, lang, notifications, onClose, onMarkAllRead }) => {
  if (!open) return null;
  const isHi = lang === 'hi';
  return (
    <div className="fixed inset-0 z-50 bg-slate-900/50 backdrop-blur-xs flex items-end sm:items-center justify-center p-0 sm:p-4">
      <div className="bg-white rounded-t-3xl sm:rounded-2xl max-w-lg w-full max-h-[82vh] flex flex-col border border-[#E5E7EB] shadow-2xl overflow-hidden">
        <div className="px-5 py-4 border-b border-[#E5E7EB] flex items-center justify-between">
          <div className="flex items-center gap-2">
            <Bell className="w-5 h-5 text-[#0C8346]" />
            <h3 className="text-base font-extrabold text-[#111827]">
              {isHi ? 'सूचनाएँ' : 'Notifications'}
            </h3>
          </div>
          <div className="flex items-center gap-2">
            {notifications.some((n) => !n.is_read) && (
              <button
                type="button"
                onClick={onMarkAllRead}
                className="text-xs font-bold text-[#0C8346] hover:underline"
              >
                {isHi ? 'सभी पढ़ा चिह्नित करें' : 'Mark all read'}
              </button>
            )}
            <button
              type="button"
              onClick={onClose}
              className="p-1.5 rounded-lg text-[#4B5563] hover:bg-slate-100"
            >
              <X className="w-5 h-5" />
            </button>
          </div>
        </div>
        <div className="flex-1 overflow-y-auto p-4 space-y-2.5 bg-[#F8F9FA]">
          {notifications.length === 0 ? (
            <div className="text-center py-10 text-xs text-[#4B5563]">
              {isHi ? 'अभी कोई नई सूचना नहीं है।' : 'No notifications yet.'}
            </div>
          ) : (
            notifications.map((n) => (
              <div
                key={n.id}
                className={`p-3.5 rounded-xl border ${
                  n.is_read ? 'bg-white border-[#E5E7EB]' : 'bg-[#0C8346]/5 border-[#0C8346]/30'
                }`}
              >
                <div className="flex items-start justify-between gap-2">
                  <div className="text-xs font-extrabold text-[#111827]">{n.title}</div>
                  {n.created_at && (
                    <span className="text-[10px] text-[#9CA3AF] shrink-0">
                      {new Date(n.created_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                    </span>
                  )}
                </div>
                <p className="text-xs text-[#4B5563] mt-1 leading-relaxed">{n.body}</p>
              </div>
            ))
          )}
        </div>
      </div>
    </div>
  );
};

// Exact GBLegalAuthFooter (packages/design_system/lib/src/legal_links_section.dart)
export const LegalFooter: React.FC<{ lang: PortalLang; className?: string }> = ({ lang, className = '' }) => {
  const isHi = lang === 'hi';
  return (
    <div className={`text-center py-3 px-2 ${className}`}>
      <p className="text-[11.5px] text-[#4B5563]">
        {isHi
          ? 'आगे बढ़कर आप हमारी सेवा शर्तों व गोपनीयता नीति से सहमत होते हैं।'
          : 'By continuing, you agree to GaonBazaar Terms of Service & Privacy Policy.'}
      </p>
      <div className="mt-1.5 flex flex-wrap items-center justify-center gap-x-2 gap-y-1 text-xs font-bold text-[#0C8346]">
        <a
          href="https://www.apnagaonbazaar.in/privacy-policy"
          target="_blank"
          rel="noopener noreferrer"
          className="underline hover:text-[#065F36]"
        >
          {isHi ? 'गोपनीयता नीति' : 'Privacy Policy'}
        </a>
        <span className="text-[#4B5563] font-normal">•</span>
        <a
          href="https://www.apnagaonbazaar.in/terms"
          target="_blank"
          rel="noopener noreferrer"
          className="underline hover:text-[#065F36]"
        >
          {isHi ? 'सेवा शर्तें' : 'Terms'}
        </a>
        <span className="text-[#4B5563] font-normal">•</span>
        <a
          href="https://www.apnagaonbazaar.in/delete-account"
          target="_blank"
          rel="noopener noreferrer"
          className="underline hover:text-[#065F36]"
        >
          {isHi ? 'खाता हटाएँ' : 'Delete Account'}
        </a>
        <span className="text-[#4B5563] font-normal">•</span>
        <a
          href="https://www.apnagaonbazaar.in/contact"
          target="_blank"
          rel="noopener noreferrer"
          className="underline hover:text-[#065F36]"
        >
          {isHi ? 'संपर्क सहायता' : 'Support'}
        </a>
      </div>
    </div>
  );
};

// ---------------------------------------------------------------------------
// Exact Flutter Language Selection Screen (Matches runner_lang.png + Flutter source)
// ---------------------------------------------------------------------------

const PortalAuthSplitShell: React.FC<{
  role: PortalRole;
  lang: PortalLang;
  children: React.ReactNode;
}> = ({ role, lang, children }) => {
  const isHi = lang === 'hi';
  const cfg = SPLASH_CONFIG[role];

  const highlights =
    role === 'vendor'
      ? [
          {
            icon: <Store className="w-5 h-5 shrink-0" />,
            title: isHi ? '0% प्लेटफ़ॉर्म कमीशन' : '0% Platform Commission',
            desc: isHi ? 'हर बिक्री की 100% राशि सीधे आपकी दुकान को मिलती है।' : 'Keep 100% of your product earnings with transparent payouts.',
          },
          {
            icon: <ShieldCheck className="w-5 h-5 shrink-0" />,
            title: isHi ? 'आधार सत्यापित ऑनबोर्डिंग' : 'Aadhaar-Verified Storefront',
            desc: isHi ? 'सुरक्षित केवाईसी, तुरंत इन्वेंट्री और लाइव ऑर्डर अलर्ट।' : 'Verified identity, catalog stock control & instant order alerts.',
          },
          {
            icon: <Wallet className="w-5 h-5 shrink-0" />,
            title: isHi ? 'सीधा UPI व बैंक निपटान' : 'Direct Bank & UPI Settlements',
            desc: isHi ? 'पूरी बही-खाता पारदर्शिता और तेज़ सेटलमेंट।' : 'Track daily earnings, ledger balances & verified settlements.',
          },
        ]
      : role === 'runner'
      ? [
          {
            icon: <Truck className="w-5 h-5 shrink-0" />,
            title: isHi ? 'डिलीवरी शुल्क का 80% आपका' : 'Keep 80% of Delivery Fees',
            desc: isHi ? 'हर पूरी डिलीवरी पर सीधी कमाई व ग्राहक टिप।' : 'Earn per completed trip within your chosen local radius.',
          },
          {
            icon: <MapPin className="w-5 h-5 shrink-0" />,
            title: isHi ? '8 किमी स्थानीय डिलीवरी ज़ोन' : '8 km Hyperlocal Delivery Zone',
            desc: isHi ? 'सिर्फ अपने गाँव व पास के बाज़ार में सुविधाजनक काम।' : 'Work close to home with clear pickup and drop OTP safety.',
          },
          {
            icon: <Wallet className="w-5 h-5 shrink-0" />,
            title: isHi ? 'तुरंत बही-खाता व भुगतान' : 'Transparent Ledger & Payouts',
            desc: isHi ? 'लाइव मिशन, कैश कलेक्शन और बैंक/UPI निकासी।' : 'Monitor COD cash balances, online settlements & daily income.',
          },
        ]
      : [
          {
            icon: <MapPin className="w-5 h-5 shrink-0" />,
            title: isHi ? '8 किमी के अंदर विश्वसनीय दुकानें' : 'Trusted Local Stores Within 8 km',
            desc: isHi ? 'पास की किराना, सब्ज़ी, डेयरी व रोज़मर्रा के सामान।' : 'Fresh groceries, ration, dairy & daily essentials from nearby shops.',
          },
          {
            icon: <ShieldCheck className="w-5 h-5 shrink-0" />,
            title: isHi ? 'लाइव ट्रैकिंग व डिलीवरी OTP' : 'Live Tracking & Delivery OTP',
            desc: isHi ? 'सुरक्षित डिलीवरी पिन, चैट व 2 घंटे में बदलाव सुविधा।' : 'Track your runner live on map with verified delivery PIN protection.',
          },
          {
            icon: <Wallet className="w-5 h-5 shrink-0" />,
            title: isHi ? 'ऑनलाइन UPI व कैश ऑन डिलीवरी' : 'Flexible UPI & Cash on Delivery',
            desc: isHi ? 'ऑनलाइन UPI पर ₹0 हैंडलिंग शुल्क या नकद भुगतान।' : 'Save ₹10 COD handling fee with instant UPI or pay cash at doorstep.',
          },
        ];

  return (
    <div className="min-h-screen w-full bg-[#F8F9FA] md:grid md:grid-cols-12">
      {/* Left Desktop/Tablet Brand Panel */}
      <aside
        style={cfg.bgStyle}
        className="hidden md:flex md:col-span-5 lg:col-span-6 relative overflow-hidden p-8 lg:p-14 flex-col justify-between text-white"
      >
        <div className="relative z-10 flex items-center gap-3.5">
          <div className="w-12 h-12 rounded-2xl bg-white flex items-center justify-center shadow-lg shrink-0">
            {role === 'customer' && <Truck className="w-7 h-7" style={{ color: cfg.iconColor }} />}
            {role === 'vendor' && <Store className="w-7 h-7" style={{ color: cfg.iconColor }} />}
            {role === 'runner' && (
              <svg viewBox="0 0 24 24" fill="currentColor" className="w-7 h-7" style={{ color: cfg.iconColor }}>
                <path d="M19 7c-.8 0-1.5.3-2.1.8L14.4 5H11v2h2.4l1.5 1.7-3.4 2.8H8.6c-.7-1.2-2-2-3.6-2C2.8 9.5 1 11.3 1 13.5S2.8 17.5 5 17.5c1.9 0 3.5-1.3 3.9-3.1h3l4.1-3.4c.1 0 .2 0 .3 0-1.3.7-2.3 2.1-2.3 3.7 0 2.2 1.8 4 4 4s4-1.8 4-4-1.8-4-4-4zm-14 8.5c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2zm14 0c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2z" />
              </svg>
            )}
          </div>
          <div>
            <div className="text-xl font-black tracking-tight">{cfg.titleHi}</div>
            <div className="text-xs font-bold uppercase tracking-wider text-white/80">{cfg.titleEn}</div>
          </div>
        </div>

        <div className="relative z-10 my-auto py-8 max-w-lg">
          <span className="inline-flex items-center px-3.5 py-1.5 rounded-full bg-white/15 border border-white/25 text-xs font-bold text-white mb-5">
            {cfg.pillText}
          </span>
          <h2 className="text-2xl lg:text-4xl font-black leading-tight tracking-tight">
            {role === 'vendor'
              ? isHi
                ? 'अपने गाँव की दुकान को डिजिटल बनाएं, बिना किसी कमीशन के'
                : 'Grow Your Village Store Online with Zero Commission'
              : role === 'runner'
              ? isHi
                ? 'अपने क्षेत्र में डिलीवरी करें और हर ट्रिप पर कमाई बढ़ाएं'
                : 'Deliver Locally Across Villages & Earn on Every Trip'
              : isHi
              ? 'ताज़ा राशन और गाँव की सभी ज़रूरतें, सीधे आपके दरवाज़े पर'
              : 'Village Groceries & Essentials Delivered to Your Doorstep'}
          </h2>

          <div className="mt-7 space-y-4">
            {highlights.map((item) => (
              <div
                key={item.title}
                className="flex items-start gap-3.5 p-3.5 rounded-2xl bg-white/10 border border-white/15 backdrop-blur-xs"
              >
                <div className="w-9 h-9 rounded-xl bg-white/15 flex items-center justify-center shrink-0 mt-0.5">
                  {item.icon}
                </div>
                <div>
                  <div className="text-sm font-extrabold text-white">{item.title}</div>
                  <div className="text-xs text-white/80 leading-relaxed mt-0.5">{item.desc}</div>
                </div>
              </div>
            ))}
          </div>
        </div>

        <div className="relative z-10 text-xs font-semibold text-white/75 flex items-center justify-between border-t border-white/15 pt-4">
          <span>{isHi ? 'अपना गाँव बाज़ार • सुरक्षित मोबाइल OTP लॉगिन' : 'Apna GaonBazaar • Verified Mobile OTP'}</span>
          <span>Chaturshi • Minapur • Bihar</span>
        </div>
      </aside>

      {/* Right Interactive Auth / Language Column */}
      <main className="col-span-12 md:col-span-7 lg:col-span-6 flex items-center justify-center md:p-8 lg:p-12 bg-white md:bg-[#F8F9FA]">
        <div className="w-full max-w-[460px] md:max-w-[500px] min-h-screen md:min-h-0 bg-white md:rounded-3xl md:border md:border-[#E5E7EB] md:shadow-xl flex flex-col justify-between">
          {children}
        </div>
      </main>
    </div>
  );
};

export const LanguageSelectionView: React.FC<{
  role: PortalRole;
  lang: PortalLang;
  onSelectLang: (lang: PortalLang) => void;
  onContinue: (lang: PortalLang) => void;
}> = ({ role, lang, onSelectLang, onContinue }) => {
  const isHi = lang === 'hi';

  const copy =
    role === 'vendor'
      ? {
          titleHi: 'दुकानदार भाषा चुनें',
          titleEn: 'Select Shop Language',
          subHi: 'गाँव बाज़ार विक्रेता पोर्टल में आपका स्वागत है। अपनी कार्य भाषा चुनें:',
          subEn: 'Welcome to GaonBazaar Vendor Portal. Choose your working language:',
          hiDesc: 'दुकानदार पोर्टल और इन्वेंट्री हिंदी में प्रबंधित करें',
          enDesc: 'Manage store orders & inventory in English',
        }
      : role === 'runner'
      ? {
          titleHi: 'डिलीवरी साथी भाषा चुनें',
          titleEn: 'Select Partner Language',
          subHi: 'गाँव बाज़ार डिलीवरी साथी पोर्टल में आपका स्वागत है। अपनी कार्य भाषा चुनें:',
          subEn: 'Welcome to GaonBazaar Delivery Partner Portal. Choose your working language:',
          hiDesc: 'डिलीवरी ऑर्डर और दैनिक कमाई हिंदी में देखें',
          enDesc: 'View delivery jobs and daily payouts in English',
        }
      : {
          titleHi: 'अपनी भाषा चुनें',
          titleEn: 'Choose Your Language',
          subHi: 'गाँव बाज़ार में आपका स्वागत है। अपनी पसंदीदा भाषा चुनें:',
          subEn: 'Welcome to GaonBazaar. Select your preferred app language:',
          hiDesc: 'गाँव का अपना बाज़ार हिंदी में चलाएं',
          enDesc: 'Shop village essentials in English',
        };

  return (
    <PortalAuthSplitShell role={role} lang={lang}>
      <div className="min-h-screen md:min-h-0 flex flex-col justify-between px-6 py-8 md:p-9">
        <div>
          <div className="w-14 h-14 rounded-xl bg-[#0C8346]/10 flex items-center justify-center mb-5">
            {role === 'customer' && <Languages className="w-8 h-8 text-[#0C8346]" />}
            {role === 'vendor' && <Store className="w-8 h-8 text-[#0C8346]" />}
            {role === 'runner' && (
              <svg viewBox="0 0 24 24" fill="currentColor" className="w-8 h-8 text-[#0C8346]">
                <path d="M19 7c-.8 0-1.5.3-2.1.8L14.4 5H11v2h2.4l1.5 1.7-3.4 2.8H8.6c-.7-1.2-2-2-3.6-2C2.8 9.5 1 11.3 1 13.5S2.8 17.5 5 17.5c1.9 0 3.5-1.3 3.9-3.1h3l4.1-3.4c.1 0 .2 0 .3 0-1.3.7-2.3 2.1-2.3 3.7 0 2.2 1.8 4 4 4s4-1.8 4-4-1.8-4-4-4zm-14 8.5c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2zm14 0c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2z" />
              </svg>
            )}
          </div>

          <h1 className="text-[26px] md:text-[28px] font-black text-[#111827] leading-tight">
            {isHi ? copy.titleHi : copy.titleEn}
          </h1>
          <p className="text-[14px] text-[#4B5563] mt-2 leading-relaxed">
            {isHi ? copy.subHi : copy.subEn}
          </p>

          <div className="mt-7 space-y-4">
            {[
              { code: 'hi' as const, title: 'हिंदी', subtitle: copy.hiDesc },
              { code: 'en' as const, title: 'English', subtitle: copy.enDesc },
            ].map((opt) => {
              const selected = lang === opt.code;
              return (
                <button
                  key={opt.code}
                  type="button"
                  onClick={() => onSelectLang(opt.code)}
                  className={`w-full flex items-center justify-between gap-3 p-[18px] rounded-[14px] text-left transition ${
                    selected
                      ? 'border-2 border-[#0C8346] bg-[#0C8346]/5'
                      : 'border border-[#E5E7EB] bg-white hover:bg-slate-50'
                  }`}
                >
                  <div>
                    <div className={`text-[17px] font-extrabold ${selected ? 'text-[#0C8346]' : 'text-[#111827]'}`}>
                      {opt.title}
                    </div>
                    <div className="text-[13px] text-[#4B5563] mt-0.5">{opt.subtitle}</div>
                  </div>
                  {selected ? (
                    <span className="w-6 h-6 rounded-full bg-[#0C8346] text-white flex items-center justify-center shrink-0">
                      <Check className="w-4 h-4 stroke-[3]" />
                    </span>
                  ) : (
                    <span className="w-6 h-6 rounded-full border-2 border-[#9CA3AF] shrink-0" />
                  )}
                </button>
              );
            })}
          </div>
        </div>

        <div className="mt-8 space-y-4">
          <button
            type="button"
            onClick={() => onContinue(lang)}
            className="w-full py-3.5 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-[16px] font-bold transition active:scale-[0.99]"
          >
            {isHi ? 'आगे बढ़ें' : 'Continue'}
          </button>
          <LegalFooter lang={lang} className="hidden md:block pt-2" />
        </div>
      </div>
    </PortalAuthSplitShell>
  );
};

// ---------------------------------------------------------------------------
// Exact Flutter Two-Screen Phone Auth + OTP Verification (Matches customer_phone.png & runner_phone.png)
// ---------------------------------------------------------------------------

export const PhoneOtpAuthView: React.FC<{
  role: PortalRole;
  lang: PortalLang;
  onToggleLang: () => void;
  onBackToLanguage?: () => void;
  onAuthenticated: (result: { access_token: string; refresh_token?: string; user: PortalUser }) => void;
}> = ({ role, lang, onToggleLang, onBackToLanguage, onAuthenticated }) => {
  const isHi = lang === 'hi';
  const [phone, setPhone] = useState('');
  const [otp, setOtp] = useState('');
  const [sessionId, setSessionId] = useState<string | undefined>(undefined);
  const [step, setStep] = useState<'PHONE' | 'OTP'>('PHONE');
  const [loading, setLoading] = useState(false);
  const [cooldown, setCooldown] = useState(0);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (cooldown <= 0) return;
    const t = window.setTimeout(() => setCooldown((c) => Math.max(0, c - 1)), 1000);
    return () => window.clearTimeout(t);
  }, [cooldown]);

  const handleSendOtp = async (e?: React.FormEvent) => {
    e?.preventDefault();
    setError(null);
    const clean = isValidIndianMobile(phone);
    if (!clean) {
      setError(
        isHi
          ? 'कृपया सही 10 अंकों का मोबाइल नंबर दर्ज करें (6-9 से शुरू)'
          : 'Please enter a valid 10-digit mobile number (starts with 6-9)'
      );
      return;
    }
    setLoading(true);
    try {
      const res = await sendPhoneOtp(role, clean);
      setPhone(clean);
      setSessionId(res.session_id);
      setStep('OTP');
      setCooldown(role === 'customer' ? 60 : 30);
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
      setError(
        isHi
          ? 'अमान्य ओटीपी कोड। कृपया सही 6 अंकों का पिन दर्ज करें'
          : 'Invalid OTP code. Please enter the correct 6-digit PIN'
      );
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
      setError(err instanceof Error ? err.message : 'Invalid OTP code');
    } finally {
      setLoading(false);
    }
  };

  const appBarTitle =
    role === 'vendor'
      ? isHi
        ? 'विक्रेता लॉगिन'
        : 'Vendor Login'
      : role === 'runner'
      ? isHi
        ? 'डिलीवरी पार्टनर लॉगिन'
        : 'Delivery Partner Login'
      : '';

  const phoneTitle =
    role === 'customer'
      ? isHi
        ? 'मोबाइल नंबर दर्ज करें'
        : 'Enter Mobile Number'
      : isHi
      ? 'मोबाइल नंबर सत्यापन'
      : 'Mobile Number Verification';

  const phoneSub =
    role === 'customer'
      ? isHi
        ? 'ओटीपी सत्यापन के लिए 10 अंकों का मोबाइल नंबर दर्ज करें'
        : 'Enter your 10-digit mobile number for OTP verification'
      : role === 'vendor'
      ? isHi
        ? 'अपने 10-अंकीय मोबाइल नंबर से लॉगिन करें या अपनी दुकान पंजीकृत करें।'
        : 'Sign in or register your store with your 10-digit mobile number.'
      : isHi
      ? 'अपने 10-अंकीय मोबाइल नंबर से लॉगिन करें या डिलीवरी पार्टनर के रूप में जुड़ें।'
      : 'Sign in or register as a delivery partner with your 10-digit mobile number.';

  return (
    <PortalAuthSplitShell role={role} lang={lang}>
      <div className="min-h-screen md:min-h-0 flex flex-col">
        {/* AppBar */}
        <header className="h-14 px-3 md:px-5 flex items-center justify-between bg-white md:rounded-t-3xl md:border-b md:border-[#F3F4F6]">
          <div className="flex items-center gap-2">
            {(step === 'OTP' || onBackToLanguage) && (
              <button
                type="button"
                aria-label="Back"
                onClick={() => {
                  if (step === 'OTP') {
                    setStep('PHONE');
                    setOtp('');
                    setError(null);
                  } else {
                    onBackToLanguage?.();
                  }
                }}
                className="p-2 rounded-full text-[#111827] hover:bg-slate-100"
              >
                <ArrowLeft className="w-5 h-5" />
              </button>
            )}
            {appBarTitle && (
              <span className="text-[17px] font-extrabold text-[#111827]">{appBarTitle}</span>
            )}
          </div>
          <div className="flex items-center gap-1">
            {role !== 'customer' ? (
              <button
                type="button"
                onClick={onToggleLang}
                aria-label="Change Language"
                className="p-2 rounded-full text-[#111827] hover:bg-slate-100"
              >
                <Globe className="w-5 h-5" />
              </button>
            ) : (
              <button
                type="button"
                onClick={onToggleLang}
                className="hidden md:inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full border border-[#E5E7EB] text-xs font-bold text-[#111827] hover:bg-slate-50"
              >
                <Globe className="w-3.5 h-3.5 text-[#0C8346]" />
                {lang === 'hi' ? 'EN' : 'हिंदी'}
              </button>
            )}
          </div>
        </header>

        <div className="flex-1 px-6 pt-4 pb-6 md:p-9">
          {step === 'PHONE' ? (
            <form onSubmit={handleSendOtp}>
              <h1 className="text-[26px] md:text-[28px] font-black text-[#111827] leading-snug">{phoneTitle}</h1>
              <p className="text-[14px] text-[#4B5563] mt-2 leading-relaxed">{phoneSub}</p>

              <div
                className={`mt-8 flex items-center rounded-[12px] bg-white px-3.5 py-2.5 border-[1.5px] ${
                  error ? 'border-[#DC2626]' : 'border-[#E5E7EB] focus-within:border-[#0C8346]'
                }`}
              >
                <span className="text-[16px] font-bold text-[#111827] pr-3 shrink-0 whitespace-nowrap">
                  {role === 'customer' ? '+91' : '🇮🇳 +91'}
                </span>
                <span className="w-px h-6 bg-[#E5E7EB] mr-3 shrink-0" />
                <input
                  type="tel"
                  inputMode="numeric"
                  maxLength={10}
                  value={phone}
                  onChange={(e) => setPhone(e.target.value.replace(/\D/g, '').slice(0, 10))}
                  placeholder={isHi ? '10 अंकों का मोबाइल नंबर' : '10-digit mobile number'}
                  className="w-full text-[18px] font-semibold tracking-wider text-[#111827] placeholder:text-[#4B5563] bg-transparent outline-none"
                  required
                />
              </div>

              {error && <p className="mt-2.5 text-[13px] font-medium text-[#DC2626]">{error}</p>}

              <button
                type="submit"
                disabled={loading}
                className="mt-6 w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-[16px] font-bold flex items-center justify-center gap-2 transition disabled:opacity-70"
              >
                {loading && <Loader2 className="w-5 h-5 animate-spin" />}
                {role === 'customer'
                  ? isHi
                    ? 'ओटीपी प्राप्त करें'
                    : 'Get OTP'
                  : isHi
                  ? 'ओटीपी भेजें'
                  : 'Send OTP'}
              </button>

              <LegalFooter lang={lang} className="mt-8" />
            </form>
          ) : (
            <form onSubmit={handleVerifyOtp}>
              <h1 className="text-[26px] md:text-[28px] font-black text-[#111827] leading-snug">
                {role === 'customer'
                  ? isHi
                    ? 'ओटीपी सत्यापित करें'
                    : 'Verify OTP'
                  : isHi
                  ? 'मोबाइल नंबर सत्यापित करें'
                  : 'Verify Mobile Number'}
              </h1>
              <p className="text-[14px] text-[#4B5563] mt-2 leading-relaxed">
                {isHi
                  ? `+91 ${phone} पर भेजा गया 6-अंकीय ओटीपी दर्ज करें`
                  : `Enter the 6-digit OTP sent to +91 ${phone}`}
              </p>

              <div
                className={`mt-7 rounded-[12px] bg-white px-4 py-2 border-[1.5px] ${
                  error ? 'border-[#DC2626]' : 'border-[#E5E7EB] focus-within:border-[#0C8346]'
                }`}
              >
                <input
                  type="tel"
                  inputMode="numeric"
                  maxLength={6}
                  autoFocus
                  value={otp}
                  onChange={(e) => setOtp(e.target.value.replace(/\D/g, '').slice(0, 6))}
                  placeholder="------"
                  className="w-full text-center text-[24px] font-extrabold tracking-[0.4em] text-[#111827] bg-transparent outline-none py-1"
                  required
                />
              </div>

              {error && <p className="mt-2.5 text-[13px] font-medium text-[#DC2626]">{error}</p>}

              <div className="mt-5 flex items-center justify-between text-xs">
                <span className="text-[#4B5563]">
                  {cooldown > 0
                    ? isHi
                      ? `ओटीपी दोबारा भेजने में समय ${cooldown} सेकंड`
                      : `Resend OTP in ${cooldown} seconds`
                    : isHi
                    ? 'ओटीपी नहीं मिला?'
                    : "Didn't receive OTP?"}
                </span>
                <button
                  type="button"
                  disabled={cooldown > 0 || loading}
                  onClick={() => handleSendOtp()}
                  className={`font-bold ${cooldown > 0 ? 'text-slate-400' : 'text-[#0C8346]'}`}
                >
                  {isHi ? 'ओटीपी दोबारा भेजें' : 'Resend OTP'}
                </button>
              </div>

              <div className="mt-4 p-3 rounded-[8px] bg-[#0C8346]/10 border border-[#0C8346]/20 flex items-start gap-2 text-[#0C8346] text-xs font-semibold">
                <Shield className="w-4 h-4 shrink-0 mt-0.5" />
                <span>
                  {isHi
                    ? 'सुरक्षा: अपना ओटीपी किसी के साथ साझा न करें। गाँव बाज़ार कभी भी आपका सत्यापन कोड नहीं मांगता है।'
                    : 'Security: Never share your OTP with anyone. GaonBazaar representatives never ask for your verification code.'}
                </span>
              </div>

              <button
                type="submit"
                disabled={loading}
                className="mt-6 w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-[16px] font-bold flex items-center justify-center gap-2 transition disabled:opacity-70"
              >
                {loading && <Loader2 className="w-5 h-5 animate-spin" />}
                {isHi ? 'सत्यापित करें और आगे बढ़ें' : 'Verify & Proceed'}
              </button>
            </form>
          )}
        </div>
      </div>
    </PortalAuthSplitShell>
  );
};

// ---------------------------------------------------------------------------
// Exact Flutter Partner Pending / Rejected / Suspended Screen (Matches vendor_after_splash.png)
// ---------------------------------------------------------------------------

export const PartnerPendingApprovalView: React.FC<{
  role: 'vendor' | 'runner';
  lang: PortalLang;
  isSuspended: boolean;
  isRejected: boolean;
  rejectionReason?: string | null;
  summaryTitle: string;
  summaryRows: Array<{ label: string; value: string; highlight?: boolean }>;
  onToggleLang: () => void;
  onRefresh: () => Promise<void>;
  onEditResubmit?: () => void;
  onSignOut: () => Promise<void>;
  onOpenDeleteAccount: () => void;
}> = ({
  role,
  lang,
  isSuspended,
  isRejected,
  rejectionReason,
  summaryTitle,
  summaryRows,
  onToggleLang,
  onRefresh,
  onEditResubmit,
  onSignOut,
  onOpenDeleteAccount,
}) => {
  const isHi = lang === 'hi';
  const [checking, setChecking] = useState(false);

  const heading = isSuspended
    ? isHi
      ? 'खाता प्रतिबंधित / निलंबित'
      : 'Account Restricted'
    : isRejected
    ? isHi
      ? 'आवेदन अस्वीकृत — सुधार आवश्यक'
      : 'Correction Needed'
    : isHi
    ? 'पंजीकरण सफलतापूर्वक सबमिट हुआ'
    : 'Registration Submitted Successfully';

  const subtitle = isSuspended
    ? isHi
      ? 'प्रशासन द्वारा इस खाते को अस्थायी रूप से निलंबित किया गया है। अधिक जानकारी के लिए सहायता से संपर्क करें।'
      : 'This account has been suspended by administration. Please contact support for details.'
    : isRejected
    ? rejectionReason?.trim()
      ? isHi
        ? `अस्वीकृति कारण: ${rejectionReason}`
        : `Admin Note: ${rejectionReason}`
      : isHi
      ? 'सुपर एडमिन द्वारा आपके आवेदन में सुधार की आवश्यकता पाई गई है। कृपया विवरण ठीक कर पुनः जमा करें।'
      : 'Super Admin requested corrections in your application. Please edit and resubmit.'
    : role === 'vendor'
    ? isHi
      ? 'आपकी दुकान का विवरण और आधार पहचान जानकारी सफलतापूर्वक सबमिट हो चुकी है। सुपर एडमिन समीक्षा में आमतौर पर 1–2 कार्य दिवस लगते हैं।'
      : 'Your store registration and KYC details have been submitted for Pending Admin Review. Verification typically takes 1–2 working days.'
    : isHi
    ? 'आपका डिलीवरी पार्टनर विवरण और आधार पहचान जानकारी सफलतापूर्वक सबमिट हो चुकी है। सत्यापन में आमतौर पर 1–2 कार्य दिवस लगते हैं।'
    : 'Your delivery partner registration and KYC details have been submitted for Pending Admin Review. Verification typically takes 1–2 working days.';

  const accentCls = isSuspended || isRejected ? 'text-[#DC2626]' : 'text-[#D97706]';
  const circleCls = isSuspended || isRejected ? 'bg-red-100 text-[#DC2626]' : 'bg-[#FEF3C7] text-[#D97706]';

  return (
    <div className="min-h-screen bg-[#F8F9FA] flex flex-col">
      <header className="h-14 md:h-16 bg-white border-b border-[#E5E7EB]">
        <div className="max-w-6xl mx-auto h-full px-4 sm:px-6 flex items-center justify-between">
          <h1 className="text-[16px] md:text-lg font-extrabold text-[#111827]">
            {isSuspended
              ? isHi
                ? 'खाता स्थिति'
                : 'Account Status'
              : role === 'vendor'
              ? isHi
                ? 'दुकान सत्यापन स्थिति'
                : 'Store Verification Status'
              : isHi
              ? 'साथी सत्यापन स्थिति'
              : 'Partner Verification Status'}
          </h1>
          <div className="flex items-center gap-1.5">
            <button type="button" onClick={onToggleLang} className="p-2 rounded-full text-[#111827] hover:bg-slate-100" title="Change Language">
              <Globe className="w-5 h-5" />
            </button>
            <button type="button" onClick={() => void onSignOut()} className="p-2 rounded-full text-[#111827] hover:bg-slate-100" title="Sign Out">
              <LogOut className="w-5 h-5" />
            </button>
          </div>
        </div>
      </header>

      <main className="flex-1 w-full max-w-5xl mx-auto px-4 sm:px-6 py-6 md:py-10 flex items-start md:items-center">
        <div className={`w-full grid grid-cols-1 ${!isSuspended ? 'md:grid-cols-12' : ''} gap-6 items-start`}>
          {/* Status Card & Actions */}
          <div className={`${!isSuspended ? 'md:col-span-6' : 'max-w-lg mx-auto w-full'} bg-white rounded-3xl border border-[#E5E7EB] p-6 sm:p-7 flex flex-col items-center shadow-2xs`}>
            <div className={`w-[88px] h-[88px] rounded-full flex items-center justify-center ${circleCls}`}>
              {isSuspended || isRejected ? <AlertCircle className="w-11 h-11" /> : <Clock className="w-11 h-11" />}
            </div>

            <h2 className={`text-[22px] font-black text-center mt-4 leading-snug ${accentCls}`}>{heading}</h2>
            <p className="text-[13.5px] text-[#4B5563] text-center mt-2.5 leading-relaxed">{subtitle}</p>

            <div className="w-full mt-6 space-y-3">
              {isRejected && onEditResubmit && (
                <button
                  type="button"
                  onClick={onEditResubmit}
                  className="w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-[15px] font-bold flex items-center justify-center gap-2"
                >
                  {isHi ? 'सुधार कर पुनः सबमिट करें' : 'Edit & Resubmit Application'}
                </button>
              )}

              <button
                type="button"
                disabled={checking}
                onClick={async () => {
                  setChecking(true);
                  try {
                    await onRefresh();
                  } finally {
                    setChecking(false);
                  }
                }}
                className="w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-[16px] font-bold flex items-center justify-center gap-2 disabled:opacity-60"
              >
                {checking ? <Loader2 className="w-5 h-5 animate-spin" /> : <RefreshCw className="w-4 h-4" />}
                {isHi ? 'अनुमोदन स्थिति जांचें' : 'Check Approval Status'}
              </button>

              <button
                type="button"
                onClick={() => void onSignOut()}
                className="w-full py-3 rounded-[10px] border-[1.5px] border-[#0C8346] bg-white hover:bg-[#0C8346]/5 text-[#0C8346] text-[15px] font-bold flex items-center justify-center gap-2"
              >
                <LogOut className="w-4 h-4" />
                {isHi ? 'साइन आउट' : 'Sign Out'}
              </button>
            </div>

            <button
              type="button"
              onClick={onOpenDeleteAccount}
              className="mt-4 text-xs font-bold text-[#DC2626] underline"
            >
              {isHi ? 'खाता निष्क्रिय / हटाएँ' : 'Deactivate / Delete Account'}
            </button>

            <LegalFooter lang={lang} className="mt-4" />
          </div>

          {/* Summary Panel */}
          {!isSuspended && (
            <div className="md:col-span-6 bg-white rounded-3xl border border-[#E5E7EB] p-5 sm:p-7 shadow-2xs">
              <h3 className="text-[15px] font-extrabold text-[#111827] pb-3 border-b border-[#E5E7EB]">
                {summaryTitle}
              </h3>
              <div className="pt-3 space-y-3 text-[13.5px]">
                {summaryRows.map((row) => (
                  <div key={row.label} className="flex items-start justify-between gap-4">
                    <span className="text-[#4B5563]">{row.label}</span>
                    <span
                      className={`font-bold text-right break-all ${
                        row.highlight ? accentCls : 'text-[#111827]'
                      }`}
                    >
                      {row.value}
                    </span>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      </main>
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
      <div className="bg-white rounded-2xl max-w-md w-full p-6 shadow-2xl border border-[#E5E7EB] space-y-4">
        <div className="flex items-start justify-between">
          <div className="flex items-center gap-2.5">
            <div className="w-10 h-10 rounded-xl bg-red-50 text-[#DC2626] flex items-center justify-center">
              <ShieldAlert className="w-5 h-5" />
            </div>
            <div>
              <h3 className="text-base font-extrabold text-[#111827]">
                {isHi ? 'खाता निष्क्रिय / स्थायी रूप से हटाएँ' : 'Deactivate or Delete Account'}
              </h3>
              <p className="text-xs text-[#4B5563]">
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
              mode === 'deactivate' ? 'border-[#D97706] bg-amber-50 text-amber-900' : 'border-[#E5E7EB] text-[#4B5563]'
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
              mode === 'delete' ? 'border-[#DC2626] bg-red-50 text-red-900' : 'border-[#E5E7EB] text-[#4B5563]'
            }`}
          >
            <div>{isHi ? 'स्थायी रूप से हटाएँ' : 'Delete Permanently'}</div>
            <div className="text-[11px] font-normal mt-0.5">
              {isHi ? 'डेटा हटाया जाएगा' : 'Erases personal profile'}
            </div>
          </button>
        </div>

        <div>
          <label className="block text-xs font-bold text-[#111827] mb-1">
            {isHi ? 'कारण (वैकल्पिक)' : 'Reason (optional)'}
          </label>
          <textarea
            rows={2}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            placeholder={isHi ? 'हमें सुधारने के लिए बताएं...' : 'Let us know why you are leaving...'}
            className="w-full rounded-xl border border-[#E5E7EB] px-3 py-2 text-xs outline-none focus:border-[#DC2626]"
          />
        </div>

        <label className="flex items-start gap-2.5 text-xs text-[#111827] cursor-pointer">
          <input
            type="checkbox"
            checked={confirmed}
            onChange={(e) => setConfirmed(e.target.checked)}
            className="mt-0.5 accent-[#DC2626]"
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

        {err && <p className="text-xs font-semibold text-[#DC2626]">{err}</p>}

        <div className="flex gap-2.5 pt-1">
          <button
            type="button"
            onClick={onClose}
            className="flex-1 py-2.5 rounded-xl border border-[#E5E7EB] text-xs font-bold text-[#111827] hover:bg-slate-50"
          >
            {isHi ? 'रद्द करें' : 'Cancel'}
          </button>
          <button
            type="button"
            disabled={busy}
            onClick={submit}
            className="flex-1 py-2.5 rounded-xl bg-[#DC2626] hover:bg-red-700 text-white text-xs font-bold flex items-center justify-center gap-1.5 disabled:opacity-50"
          >
            {busy ? <Loader2 className="w-4 h-4 animate-spin" /> : mode === 'delete' ? <Trash2 className="w-4 h-4" /> : <LogOut className="w-4 h-4" />}
            {mode === 'delete' ? (isHi ? 'स्थायी हटाएँ' : 'Delete Forever') : isHi ? 'निष्क्रिय करें' : 'Deactivate'}
          </button>
        </div>
      </div>
    </div>
  );
};
