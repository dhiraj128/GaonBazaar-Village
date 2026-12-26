import React, { useCallback, useEffect, useState } from 'react';
import {
  ArrowLeft,
  ChevronRight,
  Download,
  Edit3,
  Globe,
  Headphones,
  HelpCircle,
  Loader2,
  LogOut,
  MapPin,
  MessageCircle,
  ReceiptText,
  Send,
  Settings,
  Shield,
  ShieldAlert,
  ShieldCheck,
  User,
  Wallet,
} from 'lucide-react';
import {
  apiFetch,
  logoutRoleSession,
  type AddressItem,
  type PaymentCapabilities,
  type PortalLang,
  type PortalUser,
  type SupportTicketItem,
} from '../shared/apiClient';
import { DeleteAccountModal, LegalFooter, StatusBadge } from '../shared/components';
import { CustomerPaymentSettings } from './CustomerPaymentSettings';

interface Props {
  lang: PortalLang;
  user: PortalUser | null;
  addresses: AddressItem[];
  onToggleLang: () => void;
  onSetLang?: (next: PortalLang) => void;
  onUserUpdated: (next: PortalUser | null) => void;
  onOpenLocationModal: () => void;
  onNavigateOrders?: () => void;
  onRequireLogin: () => void;
}

type AccountView =
  | 'overview'
  | 'profile'
  | 'payments'
  | 'support'
  | 'settings'
  | 'policies'
  | 'privacy';

export const CustomerAccountTab: React.FC<Props> = ({
  lang,
  user,
  addresses,
  onToggleLang,
  onSetLang,
  onUserUpdated,
  onOpenLocationModal,
  onNavigateOrders,
  onRequireLogin,
}) => {
  const isHi = lang === 'hi';
  const [view, setView] = useState<AccountView>('overview');
  const [nameInput, setNameInput] = useState(user?.name || '');
  const [emailInput, setEmailInput] = useState(user?.email || '');
  const [savingProfile, setSavingProfile] = useState(false);
  const [profileMsg, setProfileMsg] = useState<string | null>(null);

  const [payCaps, setPayCaps] = useState<PaymentCapabilities | null>(null);

  // App Settings state
  const [orderNotifications, setOrderNotifications] = useState<boolean>(() => {
    try {
      return window.localStorage.getItem('gb_order_notifications') !== 'false';
    } catch {
      return true;
    }
  });

  // Support AI Chat + Tickets
  const [chatHistory, setChatHistory] = useState<Array<{ from: 'user' | 'bot'; text: string }>>([]);
  const [chatQuery, setChatQuery] = useState('');
  const [chatLoading, setChatLoading] = useState(false);
  const [tickets, setTickets] = useState<SupportTicketItem[]>([]);
  const [ticketForm, setTicketForm] = useState({ subject: '', message: '', category: 'GENERAL_HELP' });
  const [creatingTicket, setCreatingTicket] = useState(false);

  // Privacy consents & Delete modal
  const [consents, setConsents] = useState({
    promotional_updates: false,
    personalized_suggestions: true,
    analytics_diagnostics: true,
  });
  const [deleteOpen, setDeleteOpen] = useState(false);
  const [exporting, setExporting] = useState(false);
  const [logoutConfirmOpen, setLogoutConfirmOpen] = useState(false);
  const [faqQuery, setFaqQuery] = useState('');

  useEffect(() => {
    setNameInput(user?.name || '');
    setEmailInput(user?.email || '');
  }, [user?.name, user?.email]);

  const loadAccountDetails = useCallback(async () => {
    if (!user) return;
    try {
      const [capsRes, tks, con] = await Promise.all([
        apiFetch<PaymentCapabilities>('customer', '/payments/capabilities', { auth: false }).catch(() => null),
        apiFetch<SupportTicketItem[]>('customer', '/support/tickets').catch(() => []),
        apiFetch<{ optional_consents?: typeof consents }>('customer', '/privacy/consents').catch(() => null),
      ]);
      if (capsRes) setPayCaps(capsRes);
      if (Array.isArray(tks)) setTickets(tks);
      if (con?.optional_consents) setConsents(con.optional_consents);
    } catch {
      // non-fatal
    }
  }, [user]);

  useEffect(() => {
    void loadAccountDetails();
  }, [loadAccountDetails]);

  if (!user) {
    return (
      <div className="max-w-lg mx-auto py-8 px-4">
        <div className="bg-white rounded-2xl border border-[#E5E7EB] p-6 text-center space-y-4">
          <div className="w-14 h-14 mx-auto rounded-2xl bg-[#0C8346]/10 text-[#0C8346] flex items-center justify-center">
            <User className="w-7 h-7" />
          </div>
          <h2 className="text-lg font-extrabold text-[#111827]">
            {isHi ? 'अपना खाता देखें' : 'Sign In to Your Account'}
          </h2>
          <p className="text-xs text-[#4B5563]">
            {isHi
              ? 'ऑर्डर ट्रैक करने, पते सहेजने और सहायता चैट के लिए OTP से लॉगिन करें।'
              : 'Sign in with your mobile OTP to manage addresses, track deliveries, and view refunds.'}
          </p>
          <button
            type="button"
            onClick={onRequireLogin}
            className="w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold"
          >
            {isHi ? 'मोबाइल OTP से लॉगिन करें' : 'Login with Mobile OTP'}
          </button>
          <LegalFooter lang={lang} />
        </div>
      </div>
    );
  }

  const saveProfile = async (e: React.FormEvent) => {
    e.preventDefault();
    setSavingProfile(true);
    setProfileMsg(null);
    try {
      const updated = await apiFetch<PortalUser>('customer', '/auth/me', {
        method: 'PATCH',
        body: JSON.stringify({
          name: nameInput.trim(),
          email: emailInput.trim() || undefined,
          preferred_language: lang,
        }),
      });
      onUserUpdated({ ...user, ...updated });
      setProfileMsg(isHi ? 'प्रोफ़ाइल सहेजी गई ✓' : 'Profile updated ✓');
    } catch (err) {
      setProfileMsg(err instanceof Error ? err.message : 'Update failed');
    } finally {
      setSavingProfile(false);
    }
  };

  const sendSupportQuery = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!chatQuery.trim()) return;
    const q = chatQuery.trim();
    setChatHistory((prev) => [...prev, { from: 'user', text: q }]);
    setChatQuery('');
    setChatLoading(true);
    try {
      const res = await apiFetch<{ reply?: string; reply_hi?: string; reply_en?: string }>(
        'customer',
        '/support/ai-chat',
        {
          method: 'POST',
          body: JSON.stringify({ query: q, preferred_language: lang }),
        }
      );
      const ans = isHi ? res.reply_hi || res.reply : res.reply_en || res.reply;
      setChatHistory((prev) => [...prev, { from: 'bot', text: ans || 'Okay.' }]);
    } catch (err) {
      setChatHistory((prev) => [
        ...prev,
        { from: 'bot', text: err instanceof Error ? err.message : 'Support service unavailable.' },
      ]);
    } finally {
      setChatLoading(false);
    }
  };

  const createSupportTicket = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!ticketForm.subject.trim() || !ticketForm.message.trim()) return;
    setCreatingTicket(true);
    try {
      const created = await apiFetch<SupportTicketItem>('customer', '/support/tickets', {
        method: 'POST',
        body: JSON.stringify(ticketForm),
      });
      setTickets((prev) => [created, ...prev]);
      setTicketForm({ subject: '', message: '', category: 'GENERAL_HELP' });
      setProfileMsg(isHi ? 'सहायता टिकट सबमिट हो गया ✓' : 'Support ticket submitted ✓');
    } catch (err) {
      setProfileMsg(err instanceof Error ? err.message : 'Could not create ticket');
    } finally {
      setCreatingTicket(false);
    }
  };

  const updateConsent = async (key: keyof typeof consents, value: boolean) => {
    const next = { ...consents, [key]: value };
    setConsents(next);
    try {
      await apiFetch('customer', '/privacy/consents', {
        method: 'PUT',
        body: JSON.stringify(next),
      });
    } catch {
      // Keep UI responsive
    }
  };

  const downloadDataExport = async () => {
    setExporting(true);
    try {
      const payload = await apiFetch<Record<string, unknown>>('customer', '/privacy/data-export', {
        method: 'POST',
      });
      const blob = new Blob([JSON.stringify(payload, null, 2)], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `gaonbazaar-my-data-${new Date().toISOString().slice(0, 10)}.json`;
      a.click();
      URL.revokeObjectURL(url);
    } catch (err) {
      setProfileMsg(err instanceof Error ? err.message : 'Export failed');
    } finally {
      setExporting(false);
    }
  };

  const faqs = [
    {
      q: isHi ? '1. अपना गाँव बाज़ार पर ऑर्डर कैसे करें?' : '1. How do I place an order on Apna GaonBazaar?',
      a: isHi
        ? 'अपना डिलीवरी पता चुनें, अपने 8.0 किमी दायरे की दुकान से सामान कार्ट में जोड़ें और UPI, कार्ड, नेट बैंकिंग, EMI या कैश ऑन डिलीवरी (COD) से ऑर्डर पूरा करें।'
        : 'Confirm your delivery location, pick any store within 8.0 km, add items to cart, and checkout via UPI, Card, Net Banking, eligible EMI, or Cash on Delivery (COD).',
    },
    {
      q: isHi ? '2. प्लेटफ़ॉर्म शुल्क और डिलीवरी शुल्क कितना लगता है?' : '2. What are the platform fee and delivery charges?',
      a: isHi
        ? 'हर ऑर्डर पर ₹5 निश्चित प्लेटफ़ॉर्म शुल्क है। मानक डिलीवरी शुल्क दूरी के अनुसार: 0–500 मी ₹5 | 500 मी–1 किमी ₹10 | 1–2 किमी ₹15 | 2–4 किमी ₹20 | 4–6 किमी ₹25 | 6–8 किमी ₹35 (लॉन्च ऑफर के योग्य ऑर्डर पर मुफ़्त डिलीवरी)।'
        : 'Fixed ₹5 platform fee per order. Standard distance-based delivery fee: 0–500 m: ₹5 | 500 m–1 km: ₹10 | 1–2 km: ₹15 | 2–4 km: ₹20 | 4–6 km: ₹25 | 6–8 km: ₹35. Eligible orders also qualify for free delivery under our Grand Launch Offer.',
    },
    {
      q: isHi ? '3. मुफ़्त डिलीवरी का ग्रैंड लॉन्च ऑफर क्या है?' : '3. What is the Grand Launch Offer for free delivery?',
      a: isHi
        ? 'पहला ऑर्डर: 3 किमी के भीतर ₹99+ के पहले पूर्ण ऑर्डर पर मुफ़्त डिलीवरी (रद्द या असफल ऑर्डर इस ऑफर को खर्च नहीं करते)। दोबारा ऑर्डर (सीमित समय): 2 किमी के भीतर ₹199+ और 2–3 किमी के बीच ₹299+ पर मुफ़्त डिलीवरी। इनसे कम राशि या 3 किमी से बाहर मानक डिलीवरी शुल्क लागू होता है। यह सीमित समय का प्रचार ऑफर है और अपना गाँव बाज़ार इसे कभी भी बदलने या समाप्त करने का अधिकार रखता है।'
        : '1st Order Free Delivery: Free delivery on your 1st completed order of ₹99+ within 3 km (cancelled or failed orders do not consume this offer). Repeat Orders (Limited-Time): Free delivery on ₹199+ (within 2 km) and ₹299+ (between 2 km and 3 km). Standard distance-based delivery fees apply below these minimums or beyond 3 km. This is a limited-time promotional offer and Apna GaonBazaar reserves the right to modify or end it at any time.',
    },
    {
      q: isHi ? '4. कौन-कौन से भुगतान तरीके उपलब्ध हैं?' : '4. Which payment methods are accepted?',
      a: isHi
        ? 'चेकआउट पर UPI (GPay, PhonePe, Paytm, BHIM व Razorpay UPI), डेबिट/क्रेडिट कार्ड, नेट बैंकिंग, योग्य EMI विकल्प और कैश ऑन डिलीवरी (COD) समर्थित हैं। हम कभी आपका कार्ड नंबर या CVV सहेजते नहीं हैं।'
        : 'Checkout supports UPI (GPay, PhonePe, Paytm, BHIM, Razorpay UPI), Debit & Credit Cards, Net Banking, eligible EMI options, and Cash on Delivery (COD). Raw card numbers and CVVs are never stored.',
    },
    {
      q: isHi ? '5. कैश ऑन डिलीवरी (COD) पर ₹10 हैंडलिंग चार्ज क्यों है?' : '5. Why is there a ₹10 handling fee on Cash on Delivery (COD)?',
      a: isHi
        ? 'कैश लेने और संभालने के लिए सिर्फ COD ऑर्डर पर ₹10 हैंडलिंग चार्ज लगता है। ऑनलाइन पेमेंट (UPI, कार्ड, नेट बैंकिंग, EMI) पर हैंडलिंग चार्ज ₹0 रहता है।'
        : 'COD orders include a ₹10 cash handling fee. Paying online (UPI, Card, Net Banking, EMI) avoids this fee completely (₹0 handling charge).',
    },
    {
      q: isHi ? '6. अलग-अलग सामान पर वापसी और बदलने के नियम कैसे काम करते हैं?' : '6. How do category return & exchange windows work?',
      a: isHi
        ? 'ऑर्डर देने के 2 मिनट (120 सेकंड) में ऑर्डर कैंसिल कर सकते हैं। डिलीवरी के बाद: ताज़ा खाना/सब्ज़ी/फल/डेयरी (2 घंटे), ब्यूटी (24 घंटे), कपड़े/जूते साइज बदलना व इलेक्ट्रॉनिक्स (48 घंटे) के लिए ऑर्डर डिटेल से अर्जी दे सकते हैं।'
        : 'Cancel within 120s (2 minutes) after placing an order. Post-delivery return/exchange windows: Food & perishables (2h), Beauty (24h), Fashion/Footwear size exchange & Electronics/Appliances (48h) directly from Order Details.',
    },
  ].filter(
    (item) =>
      !faqQuery.trim() ||
      item.q.toLowerCase().includes(faqQuery.toLowerCase()) ||
      item.a.toLowerCase().includes(faqQuery.toLowerCase())
  );

  const defaultAddr = addresses.find((a) => a.is_default) || addresses[0];
  const addrSubtitle = defaultAddr
    ? `${defaultAddr.village}${defaultAddr.block ? `, ${defaultAddr.block}` : ''}`
    : isHi
    ? 'अपना डिलीवरी पता जोड़ें'
    : 'Add your delivery address';

  const renderSubViewHeader = (title: string) => (
    <div className="md:hidden bg-white border-b border-[#E5E7EB] px-4 py-3 flex items-center gap-3 sticky top-0 z-10">
      <button
        type="button"
        onClick={() => {
          setProfileMsg(null);
          setView('overview');
        }}
        className="p-1.5 -ml-1.5 rounded-full hover:bg-slate-100 text-[#111827]"
        aria-label="Back"
      >
        <ArrowLeft className="w-5 h-5" />
      </button>
      <h2 className="text-[17px] font-extrabold text-[#111827]">{title}</h2>
    </div>
  );

  const showSavedCardsSettings = Boolean(payCaps?.online_enabled && payCaps?.saved_cards_enabled);

  const menuRows = [
    {
      key: 'profile',
      Icon: User,
      title: isHi ? 'मेरी प्रोफ़ाइल' : 'My Profile',
      subtitle: isHi ? 'यूज़रनेम और ईमेल पता' : 'Username and email address',
      onClick: () => setView('profile'),
    },
    {
      key: 'addresses',
      Icon: MapPin,
      title: isHi ? 'मेरे पते' : 'My Addresses',
      subtitle: addrSubtitle,
      onClick: onOpenLocationModal,
    },
    ...(showSavedCardsSettings
      ? [
          {
            key: 'payments',
            Icon: Wallet,
            title: isHi ? 'सेव किए गए कार्ड' : 'Saved Cards',
            subtitle: isHi ? 'Razorpay टोकनाइज़्ड कार्ड प्रबंधित करें' : 'Manage saved cards via Razorpay',
            onClick: () => setView('payments'),
          },
        ]
      : []),
    {
      key: 'orders',
      Icon: ReceiptText,
      title: isHi ? 'मेरे ऑर्डर' : 'My Orders',
      subtitle: isHi ? 'सक्रिय व पुराने ऑर्डर और ट्रैकिंग' : 'Track current & past orders',
      onClick: () => onNavigateOrders?.(),
    },
    {
      key: 'support',
      Icon: Headphones,
      title: isHi ? 'सहायता व मदद' : 'Help & Support',
      subtitle: isHi ? 'सपोर्ट चैट, टिकट व ग्राहक सेवा' : 'Support Chat, tickets & assistance',
      onClick: () => setView('support'),
    },
    {
      key: 'settings',
      Icon: Settings,
      title: isHi ? 'ऐप सेटिंग्स' : 'App Settings',
      subtitle: isHi ? 'भाषा: हिंदी • थीम: लाइट' : 'Language: English • Theme: Light',
      onClick: () => setView('settings'),
    },
    {
      key: 'policies',
      Icon: ShieldCheck,
      title: isHi ? 'सवाल-जवाब और शर्तें' : 'FAQ & Terms',
      subtitle: isHi ? 'सवाल-जवाब, सहायता विषय, शर्तें व लाइसेंस' : 'FAQs, help topics, terms, policies & licenses',
      onClick: () => setView('policies'),
    },
    {
      key: 'privacy',
      Icon: Shield,
      title: isHi ? 'गोपनीयता व सुरक्षा' : 'Privacy & Security',
      subtitle: isHi ? 'गोपनीयता केंद्र, डेटा, सहमति व खाता नियंत्रण' : 'Privacy Center, data, consents & account controls',
      onClick: () => setView('privacy'),
    },
  ];

  const activeDesktopView: Exclude<AccountView, 'overview'> =
    view === 'overview' ? 'profile' : view;
  const showDetailPane = (target: Exclude<AccountView, 'overview'>) =>
    view === target || (view === 'overview' && target === 'profile');

  return (
    <div className="max-w-6xl mx-auto px-4 md:px-0 py-4 pb-10 md:grid md:grid-cols-12 md:gap-6 items-start">
      {/* Left Navigation Sidebar (Full view on Mobile overview, persistent sidebar on Desktop/Tablet) */}
      <aside className={`${view === 'overview' ? 'block' : 'hidden md:block'} md:col-span-5 lg:col-span-4 space-y-4`}>
        {/* User Profile Card */}
        <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 flex items-center gap-3.5">
          <div className="w-14 h-14 rounded-2xl bg-[#0C8346]/10 text-[#0C8346] font-black text-xl flex items-center justify-center shrink-0">
            {(user.name || 'G').slice(0, 1).toUpperCase()}
          </div>
          <div className="min-w-0 flex-1">
            <h3 className="text-[16px] font-extrabold text-[#111827] truncate">
              {user.name || (isHi ? 'गाँव बाज़ार ग्राहक' : 'GaonBazaar Customer')}
            </h3>
            <p className="text-[13px] text-[#4B5563] mt-0.5">+91 {user.phone}</p>
            {user.email && <p className="text-[12px] text-[#4B5563] truncate">{user.email}</p>}
            <span className="inline-block mt-1.5 px-2 py-0.5 rounded bg-[#0C8346]/10 text-[#0C8346] text-[10px] font-bold">
              {isHi ? 'गाँव बाज़ार सदस्य' : 'GaonBazaar Member'}
            </span>
          </div>
          <button
            type="button"
            onClick={() => setView('profile')}
            className="p-2 rounded-lg text-[#0C8346] hover:bg-[#0C8346]/10"
            aria-label="Edit profile"
          >
            <Edit3 className="w-5 h-5" />
          </button>
        </div>

        {(user.ordering_restricted || user.cod_disabled || (user.consecutive_abusive_cancels ?? 0) > 0) && (
          <div
            className={`rounded-[14px] border p-3.5 text-xs space-y-1.5 ${
              user.ordering_restricted
                ? 'bg-rose-50 border-rose-200 text-rose-900'
                : 'bg-amber-50 border-amber-200 text-amber-900'
            }`}
          >
            <div className="flex items-center justify-between gap-2">
              <span className="font-extrabold flex items-center gap-1.5">
                <ShieldAlert className="w-4 h-4 shrink-0" />
                {user.ordering_restricted
                  ? isHi
                    ? 'खाता समीक्षा के अधीन (नए ऑर्डर बंद)'
                    : 'Account Under Review (Ordering Restricted)'
                  : user.cod_disabled
                  ? isHi
                    ? 'COD अस्थायी रूप से बंद'
                    : 'COD Temporarily Disabled'
                  : isHi
                  ? 'रद्दीकरण चेतावनी'
                  : 'Cancellation Warning'}
              </span>
              <span className="px-2 py-0.5 rounded-full bg-white/80 font-mono text-[10px] font-bold">
                {user.consecutive_abusive_cancels ?? 0}/3
              </span>
            </div>
            <p className="text-[11px] leading-relaxed">
              {user.ordering_restricted
                ? isHi
                  ? 'नए ऑर्डर अस्थायी रूप से रोके गए हैं। पुराने ऑर्डर, रिफंड, खाता डेटा और सहायता टिकट पूरी तरह उपलब्ध हैं।'
                  : 'New ordering is temporarily paused. All active orders, refunds, account controls, and support remain accessible.'
                : user.cod_disabled
                ? isHi
                  ? 'कृपया ऑर्डर करने के लिए UPI, कार्ड या नेट बैंकिंग का उपयोग करें।'
                  : 'Please use UPI, Card, Net Banking, or EMI at checkout.'
                : isHi
                ? 'डिलीवरी पूरी होने पर चेतावनी रीसेट हो जाती है।'
                : 'Strike count resets automatically upon a successful delivered order.'}
            </p>
            <button
              type="button"
              onClick={() => setView('support')}
              className="text-[11px] font-extrabold underline"
            >
              {isHi ? 'सहायता टीम से संपर्क करें' : 'Contact Support / Request Review'}
            </button>
          </div>
        )}

        {/* Exact 8 Menu Rows Card */}
        <div className="bg-white rounded-[14px] border border-[#E5E7EB] overflow-hidden divide-y divide-[#E5E7EB]">
          {menuRows.map((row) => {
            const isActiveDesktop = activeDesktopView === row.key;
            return (
              <button
                key={row.key}
                type="button"
                onClick={row.onClick}
                className={`w-full px-4 py-3.5 flex items-center gap-3.5 text-left transition ${
                  isActiveDesktop ? 'md:bg-[#0C8346]/6' : 'hover:bg-slate-50'
                }`}
              >
                <div
                  className={`w-9 h-9 rounded-xl flex items-center justify-center shrink-0 ${
                    isActiveDesktop
                      ? 'md:bg-[#0C8346] md:text-white bg-[#0C8346]/10 text-[#0C8346]'
                      : 'bg-[#0C8346]/10 text-[#0C8346]'
                  }`}
                >
                  <row.Icon className="w-[18px] h-[18px]" />
                </div>
                <div className="min-w-0 flex-1">
                  <div className={`text-[14px] font-bold truncate ${isActiveDesktop ? 'md:text-[#0C8346] text-[#111827]' : 'text-[#111827]'}`}>
                    {row.title}
                  </div>
                  <div className="text-[12px] text-[#4B5563] truncate">{row.subtitle}</div>
                </div>
                <ChevronRight className="w-4 h-4 text-[#9CA3AF] shrink-0" />
              </button>
            );
          })}
        </div>

        {/* Sign Out Card */}
        <div className="bg-white rounded-[14px] border border-[#E5E7EB] overflow-hidden">
          <button
            type="button"
            onClick={() => setLogoutConfirmOpen(true)}
            className="w-full px-4 py-3.5 flex items-center gap-3.5 text-left hover:bg-slate-50 transition"
          >
            <div className="w-9 h-9 rounded-xl bg-[#0C8346]/10 text-[#0C8346] flex items-center justify-center shrink-0">
              <LogOut className="w-[18px] h-[18px]" />
            </div>
            <div className="min-w-0 flex-1">
              <div className="text-[14px] font-bold text-[#111827]">{isHi ? 'साइन आउट' : 'Sign Out'}</div>
              <div className="text-[12px] text-[#4B5563]">
                {isHi ? 'इस डिवाइस पर अपना सत्र समाप्त करें' : 'Sign out of your current session on this device'}
              </div>
            </div>
            <ChevronRight className="w-4 h-4 text-[#9CA3AF] shrink-0" />
          </button>
        </div>

        <LegalFooter lang={lang} />
      </aside>

      {/* Right Detail Content Column (Mobile drilldown when view !== overview, persistent right panel on Desktop) */}
      <div className={`${view === 'overview' ? 'hidden md:block' : 'block'} md:col-span-7 lg:col-span-8`}>
      {showDetailPane('profile') && (
        <>
          {renderSubViewHeader(isHi ? 'मेरी प्रोफ़ाइल' : 'My Profile')}
          <div className="md:p-0 p-4 space-y-4">
            <h3 className="hidden md:block text-lg font-extrabold text-[#111827]">
              {isHi ? 'मेरी प्रोफ़ाइल' : 'My Profile'}
            </h3>
            {profileMsg && (
              <div className="p-3 rounded-xl bg-[#0C8346]/10 text-[#0C8346] text-xs font-bold">{profileMsg}</div>
            )}
            <form onSubmit={saveProfile} className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 space-y-3">
              <div>
                <label className="block text-xs font-bold text-[#4B5563] mb-1">
                  {isHi ? 'मोबाइल नंबर' : 'Mobile Number'}
                </label>
                <input
                  type="text"
                  disabled
                  value={`+91 ${user.phone}`}
                  className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] bg-[#F8F9FA] text-xs font-bold text-[#4B5563]"
                />
              </div>
              <div>
                <label className="block text-xs font-bold text-[#4B5563] mb-1">{isHi ? 'पूरा नाम' : 'Full Name'}</label>
                <input
                  type="text"
                  value={nameInput}
                  onChange={(e) => setNameInput(e.target.value)}
                  className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-sm font-semibold focus:border-[#0C8346] outline-none"
                />
              </div>
              <div>
                <label className="block text-xs font-bold text-[#4B5563] mb-1">
                  {isHi ? 'ईमेल (वैकल्पिक)' : 'Email (Optional)'}
                </label>
                <input
                  type="email"
                  value={emailInput}
                  onChange={(e) => setEmailInput(e.target.value)}
                  placeholder="name@example.com"
                  className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-sm font-semibold focus:border-[#0C8346] outline-none"
                />
              </div>
              <button
                type="submit"
                disabled={savingProfile}
                className="w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold flex items-center justify-center gap-2"
              >
                {savingProfile && <Loader2 className="w-4 h-4 animate-spin" />}
                {isHi ? 'प्रोफ़ाइल सहेजें' : 'Save Changes'}
              </button>
            </form>
          </div>
        </>
      )}

      {showDetailPane('payments') && showSavedCardsSettings && (
        <>
          {renderSubViewHeader(isHi ? 'सेव किए गए कार्ड' : 'Saved Cards')}
          <div className="md:p-0 p-4 space-y-4">
            <h3 className="hidden md:block text-lg font-extrabold text-[#111827]">
              {isHi ? 'सेव किए गए कार्ड' : 'Saved Cards'}
            </h3>
            <CustomerPaymentSettings
              lang={lang}
              user={user}
              caps={payCaps}
            />
          </div>
        </>
      )}

      {view === 'settings' && (
        <>
          {renderSubViewHeader(isHi ? 'ऐप सेटिंग्स' : 'App Settings')}
          <div className="p-4 space-y-4">
            <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 space-y-3">
              <div className="text-xs font-extrabold uppercase tracking-wider text-[#4B5563]">
                {isHi ? 'भाषा चुनें' : 'App Language'}
              </div>
              <div className="grid grid-cols-2 gap-2.5">
                {(['hi', 'en'] as const).map((code) => (
                  <button
                    key={code}
                    type="button"
                    onClick={() => {
                      if (onSetLang) onSetLang(code);
                      else if (code !== lang) onToggleLang();
                    }}
                    className={`py-3 px-4 rounded-[10px] border-2 text-sm font-bold flex items-center justify-center gap-2 ${
                      lang === code ? 'border-[#0C8346] bg-[#0C8346]/5 text-[#0C8346]' : 'border-[#E5E7EB] text-[#111827]'
                    }`}
                  >
                    <Globe className="w-4 h-4" />
                    {code === 'hi' ? 'हिंदी' : 'English'}
                  </button>
                ))}
              </div>
            </div>

            <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 flex items-center justify-between">
              <div>
                <div className="text-sm font-bold text-[#111827]">
                  {isHi ? 'ऑर्डर और डिलीवरी सूचनाएँ' : 'Order & Delivery Notifications'}
                </div>
                <div className="text-xs text-[#4B5563]">
                  {isHi ? 'ब्राउज़र में ऑर्डर स्थिति अलर्ट दिखाएँ' : 'Show order status updates in portal'}
                </div>
              </div>
              <input
                type="checkbox"
                checked={orderNotifications}
                onChange={(e) => {
                  const val = e.target.checked;
                  setOrderNotifications(val);
                  try {
                    window.localStorage.setItem('gb_order_notifications', String(val));
                  } catch {
                    // ignore
                  }
                }}
                className="w-5 h-5 accent-[#0C8346]"
              />
            </div>
          </div>
        </>
      )}

      {view === 'support' && (
        <>
          {renderSubViewHeader(isHi ? 'सहायता और सपोर्ट' : 'Help & Support')}
          <div className="p-4 space-y-4">
            {profileMsg && (
              <div className="p-3 rounded-xl bg-[#0C8346]/10 text-[#0C8346] text-xs font-bold">{profileMsg}</div>
            )}
            <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 space-y-3">
              <h3 className="text-sm font-extrabold text-[#111827] flex items-center gap-2">
                <MessageCircle className="w-4 h-4 text-[#0C8346]" />
                {isHi ? 'तुरंत ग्राहक सहायता चैट' : 'Live Support Assistant'}
              </h3>
              <div className="max-h-52 overflow-y-auto space-y-2 p-3 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB]">
                {chatHistory.length === 0 && (
                  <p className="text-xs text-[#4B5563]">
                    {isHi
                      ? 'ऑर्डर स्टेटस, रिफंड, डिलीवरी समय या किसी समस्या के बारे में पूछें।'
                      : 'Ask about your recent orders, refunds, delivery times, or request a callback.'}
                  </p>
                )}
                {chatHistory.map((m, idx) => (
                  <div
                    key={idx}
                    className={`text-xs px-3 py-2 rounded-xl max-w-[85%] ${
                      m.from === 'user'
                        ? 'ml-auto bg-[#0C8346] text-white'
                        : 'bg-white border border-[#E5E7EB] text-[#111827]'
                    }`}
                  >
                    {m.text}
                  </div>
                ))}
              </div>
              <form onSubmit={sendSupportQuery} className="flex gap-2">
                <input
                  type="text"
                  value={chatQuery}
                  onChange={(e) => setChatQuery(e.target.value)}
                  placeholder={isHi ? 'मेरा ऑर्डर कहाँ है? / रिफंड स्थिति...' : 'Where is my order? / Refund help...'}
                  className="flex-1 px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs outline-none focus:border-[#0C8346]"
                />
                <button
                  type="submit"
                  disabled={chatLoading}
                  className="px-4 py-2 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold flex items-center gap-1"
                >
                  {chatLoading ? <Loader2 className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
                </button>
              </form>
            </div>

            <form onSubmit={createSupportTicket} className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 space-y-3">
              <h3 className="text-sm font-extrabold text-[#111827] flex items-center gap-2">
                <HelpCircle className="w-4 h-4 text-[#0C8346]" />
                {isHi ? 'नया सहायता टिकट दर्ज करें' : 'Raise a Support Ticket'}
              </h3>
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                <select
                  value={ticketForm.category}
                  onChange={(e) => setTicketForm({ ...ticketForm, category: e.target.value })}
                  className="px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-bold bg-white"
                >
                  <option value="GENERAL_HELP">General Help</option>
                  <option value="ORDER_DELAY">Delivery Delay</option>
                  <option value="REFUND_ISSUE">Payment / Refund</option>
                  <option value="ITEM_QUALITY">Item Quality / Missing</option>
                </select>
                <input
                  type="text"
                  required
                  value={ticketForm.subject}
                  onChange={(e) => setTicketForm({ ...ticketForm, subject: e.target.value })}
                  placeholder={isHi ? 'विषय (संक्षिप्त)' : 'Subject'}
                  className="px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold outline-none focus:border-[#0C8346]"
                />
              </div>
              <textarea
                rows={2}
                required
                value={ticketForm.message}
                onChange={(e) => setTicketForm({ ...ticketForm, message: e.target.value })}
                placeholder={isHi ? 'अपनी समस्या लिखें...' : 'Describe your issue...'}
                className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs outline-none focus:border-[#0C8346]"
              />
              <button
                type="submit"
                disabled={creatingTicket}
                className="w-full py-2.5 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold flex items-center justify-center gap-1.5"
              >
                {creatingTicket && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                {isHi ? 'टिकट सबमिट करें' : 'Submit Ticket'}
              </button>

              {tickets.length > 0 && (
                <div className="pt-3 border-t border-[#E5E7EB] space-y-2">
                  <p className="text-xs font-bold text-[#4B5563]">{isHi ? 'आपके टिकट' : 'Your Tickets'}</p>
                  {tickets.slice(0, 5).map((t) => (
                    <div key={t.id} className="p-3 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB] flex items-center justify-between gap-2">
                      <div>
                        <div className="text-xs font-extrabold text-[#111827]">{t.subject}</div>
                        <div className="text-[11px] text-[#4B5563] line-clamp-1">{t.message}</div>
                      </div>
                      <StatusBadge status={t.status} />
                    </div>
                  ))}
                </div>
              )}
            </form>
          </div>
        </>
      )}

      {view === 'policies' && (
        <>
          {renderSubViewHeader(isHi ? 'सवाल-जवाब और शर्तें' : 'FAQ & Terms')}
          <div className="p-4 space-y-4">
            <input
              type="text"
              value={faqQuery}
              onChange={(e) => setFaqQuery(e.target.value)}
              placeholder={isHi ? 'सवाल खोजें...' : 'Search help topics & FAQs...'}
              className="w-full px-3.5 py-2.5 rounded-[10px] border border-[#E5E7EB] bg-white text-xs font-semibold outline-none focus:border-[#0C8346]"
            />
            <div className="space-y-2.5">
              {faqs.map((faq) => (
                <details key={faq.q} className="bg-white rounded-xl border border-[#E5E7EB] p-3.5 group">
                  <summary className="text-xs font-extrabold text-[#111827] cursor-pointer list-none flex items-center justify-between">
                    <span>{faq.q}</span>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF] group-open:rotate-90 transition-transform shrink-0" />
                  </summary>
                  <p className="text-xs text-[#4B5563] mt-2 leading-relaxed">{faq.a}</p>
                </details>
              ))}
            </div>
            <LegalFooter lang={lang} />
          </div>
        </>
      )}

      {view === 'privacy' && (
        <>
          {renderSubViewHeader(isHi ? 'गोपनीयता व सुरक्षा' : 'Privacy & Security')}
          <div className="p-4 space-y-4">
            <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 space-y-3">
              <h3 className="text-sm font-extrabold text-[#111827] flex items-center gap-2">
                <Shield className="w-4 h-4 text-[#0C8346]" />
                {isHi ? 'प्राइवेसी और डेटा कंट्रोल' : 'Privacy & Consent Controls'}
              </h3>

              {[
                {
                  key: 'promotional_updates' as const,
                  en: 'Promotional offers & festival discounts',
                  hi: 'ऑफ़र और त्योहार छूट की जानकारी',
                },
                {
                  key: 'personalized_suggestions' as const,
                  en: 'Personalized grocery suggestions in AI assistant',
                  hi: 'बोलकर मदद में आपकी पसंद के सामान के सुझाव',
                },
                {
                  key: 'analytics_diagnostics' as const,
                  en: 'Crash & performance diagnostics',
                  hi: 'ऐप की रफ़्तार और खराबी ठीक करने की जानकारी',
                },
              ].map((item) => (
                <label
                  key={item.key}
                  className="flex items-center justify-between p-3 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB] cursor-pointer"
                >
                  <span className="text-xs font-bold text-[#111827]">{isHi ? item.hi : item.en}</span>
                  <input
                    type="checkbox"
                    checked={consents[item.key]}
                    onChange={(e) => void updateConsent(item.key, e.target.checked)}
                    className="w-4 h-4 accent-[#0C8346]"
                  />
                </label>
              ))}

              <button
                type="button"
                disabled={exporting}
                onClick={downloadDataExport}
                className="w-full py-2.5 rounded-[10px] border border-[#E5E7EB] bg-white hover:bg-slate-50 text-xs font-bold text-[#111827] flex items-center justify-center gap-2"
              >
                {exporting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Download className="w-4 h-4 text-[#0C8346]" />}
                {isHi ? 'मेरा निजी डेटा डाउनलोड करें (JSON)' : 'Download My Personal Data (JSON)'}
              </button>
            </div>

            <div className="bg-white rounded-[14px] border border-red-200 p-4 space-y-3">
              <h4 className="text-sm font-extrabold text-[#DC2626] flex items-center gap-1.5">
                <ShieldAlert className="w-4 h-4" />
                {isHi ? 'खाता कंट्रोल' : 'Account Deletion & Deactivation'}
              </h4>
              <p className="text-xs text-[#4B5563]">
                {isHi
                  ? 'आप कुछ समय के लिए खाता बंद कर सकते हैं या अकाउंट डिलीट कर सकते हैं।'
                  : 'Deactivate your account temporarily or request permanent account deletion.'}
              </p>
              <button
                type="button"
                onClick={() => setDeleteOpen(true)}
                className="w-full py-2.5 rounded-[10px] bg-[#DC2626] hover:bg-red-700 text-white text-xs font-bold"
              >
                {isHi ? 'खाता बंद / डिलीट करें' : 'Deactivate / Delete Account'}
              </button>
            </div>

            <LegalFooter lang={lang} />
          </div>
        </>
      )}

      <DeleteAccountModal
        open={deleteOpen}
        role="customer"
        lang={lang}
        onClose={() => setDeleteOpen(false)}
        onDone={() => {
          setDeleteOpen(false);
          onUserUpdated(null);
        }}
      />

      {logoutConfirmOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-4 border border-[#E5E7EB] shadow-xl">
            <h3 className="text-base font-extrabold text-[#111827]">
              {isHi ? 'साइन आउट करें?' : 'Sign Out?'}
            </h3>
            <p className="text-xs text-[#4B5563]">
              {isHi
                ? 'क्या आप अपने खाते से साइन आउट करना चाहते हैं?'
                : 'Are you sure you want to sign out from this device?'}
            </p>
            <div className="flex justify-end gap-2">
              <button
                type="button"
                onClick={() => setLogoutConfirmOpen(false)}
                className="px-4 py-2 rounded-lg text-xs font-bold text-[#4B5563] hover:bg-slate-100"
              >
                {isHi ? 'नहीं' : 'Cancel'}
              </button>
              <button
                type="button"
                onClick={async () => {
                  setLogoutConfirmOpen(false);
                  await logoutRoleSession('customer');
                  onUserUpdated(null);
                }}
                className="px-4 py-2 rounded-lg bg-[#0C8346] text-white text-xs font-bold"
              >
                {isHi ? 'साइन आउट' : 'Sign Out'}
              </button>
            </div>
          </div>
        </div>
      )}
      </div>
    </div>
  );
};

export default CustomerAccountTab;
