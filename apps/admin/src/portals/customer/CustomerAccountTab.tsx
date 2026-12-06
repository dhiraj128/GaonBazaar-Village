import React, { useCallback, useEffect, useState } from 'react';
import {
  CheckCircle2,
  Download,
  HelpCircle,
  Loader2,
  LogOut,
  MapPin,
  MessageCircle,
  Send,
  Shield,
  ShieldAlert,
  User,
  Wallet,
} from 'lucide-react';
import {
  apiFetch,
  logoutRoleSession,
  type AddressItem,
  type PortalLang,
  type PortalUser,
  type SupportTicketItem,
} from '../shared/apiClient';
import { DeleteAccountModal, LegalFooter, StatusBadge } from '../shared/components';

interface Props {
  lang: PortalLang;
  user: PortalUser | null;
  addresses: AddressItem[];
  onToggleLang: () => void;
  onUserUpdated: (next: PortalUser | null) => void;
  onOpenLocationModal: () => void;
  onRequireLogin: () => void;
}

export const CustomerAccountTab: React.FC<Props> = ({
  lang,
  user,
  addresses,
  onToggleLang,
  onUserUpdated,
  onOpenLocationModal,
  onRequireLogin,
}) => {
  const isHi = lang === 'hi';
  const [section, setSection] = useState<'overview' | 'support' | 'privacy'>('overview');
  const [nameInput, setNameInput] = useState(user?.name || '');
  const [emailInput, setEmailInput] = useState(user?.email || '');
  const [savingProfile, setSavingProfile] = useState(false);
  const [profileMsg, setProfileMsg] = useState<string | null>(null);

  // Payment pref state
  const [prefMethod, setPrefMethod] = useState<string>('COD');
  const [upiVpa, setUpiVpa] = useState<string>('');
  const [savingPref, setSavingPref] = useState(false);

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

  useEffect(() => {
    setNameInput(user?.name || '');
    setEmailInput(user?.email || '');
  }, [user?.name, user?.email]);

  const loadAccountDetails = useCallback(async () => {
    if (!user) return;
    try {
      const [pref, tks, con] = await Promise.all([
        apiFetch<{ preferred_method?: string }>('customer', '/payments/customer-preferences').catch(() => null),
        apiFetch<SupportTicketItem[]>('customer', '/support/tickets').catch(() => []),
        apiFetch<{ optional_consents?: typeof consents }>('customer', '/privacy/consents').catch(() => null),
      ]);
      if (pref?.preferred_method) setPrefMethod(pref.preferred_method);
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
        <div className="bg-white rounded-3xl border border-slate-200 p-6 text-center space-y-4 shadow-sm">
          <div className="w-14 h-14 mx-auto rounded-2xl bg-emerald-50 text-emerald-700 flex items-center justify-center">
            <User className="w-7 h-7" />
          </div>
          <h2 className="text-lg font-extrabold text-slate-900">
            {isHi ? 'अपना खाता देखें' : 'Sign In to Your Account'}
          </h2>
          <p className="text-xs text-slate-600">
            {isHi
              ? 'ऑर्डर ट्रैक करने, पते सहेजने और सहायता चैट के लिए OTP से लॉगिन करें।'
              : 'Sign in with your mobile OTP to manage addresses, track deliveries, and view refunds.'}
          </p>
          <button
            type="button"
            onClick={onRequireLogin}
            className="w-full py-3 rounded-2xl bg-emerald-600 hover:bg-emerald-700 text-white text-sm font-extrabold"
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

  const savePaymentPref = async () => {
    setSavingPref(true);
    try {
      await apiFetch('customer', '/payments/customer-preferences', {
        method: 'PUT',
        body: JSON.stringify({
          preferred_method: prefMethod,
          upi_id: upiVpa.trim() || undefined,
        }),
      });
      setProfileMsg(isHi ? 'भुगतान प्राथमिकता सहेजी गई ✓' : 'Payment preference saved ✓');
    } catch (err) {
      setProfileMsg(err instanceof Error ? err.message : 'Failed to save payment preference');
    } finally {
      setSavingPref(false);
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

  return (
    <div className="max-w-3xl mx-auto space-y-4">
      {/* Sub-navigation pills */}
      <div className="flex flex-wrap gap-2">
        <button
          type="button"
          onClick={() => setSection('overview')}
          className={`px-4 py-2 rounded-xl text-xs font-extrabold border transition ${
            section === 'overview'
              ? 'bg-emerald-600 text-white border-emerald-600'
              : 'bg-white text-slate-700 border-slate-200 hover:bg-slate-50'
          }`}
        >
          {isHi ? 'प्रोफ़ाइल और पते' : 'Profile & Preferences'}
        </button>
        <button
          type="button"
          onClick={() => setSection('support')}
          className={`px-4 py-2 rounded-xl text-xs font-extrabold border transition ${
            section === 'support'
              ? 'bg-emerald-600 text-white border-emerald-600'
              : 'bg-white text-slate-700 border-slate-200 hover:bg-slate-50'
          }`}
        >
          {isHi ? 'सहायता और टिकट' : 'Help & Support'}
        </button>
        <button
          type="button"
          onClick={() => setSection('privacy')}
          className={`px-4 py-2 rounded-xl text-xs font-extrabold border transition ${
            section === 'privacy'
              ? 'bg-emerald-600 text-white border-emerald-600'
              : 'bg-white text-slate-700 border-slate-200 hover:bg-slate-50'
          }`}
        >
          {isHi ? 'गोपनीयता और खाता हटाएँ' : 'Privacy & Delete Account'}
        </button>
      </div>

      {profileMsg && (
        <div className="p-3 rounded-xl bg-emerald-50 border border-emerald-200 text-xs font-bold text-emerald-800 flex items-center gap-2">
          <CheckCircle2 className="w-4 h-4" />
          <span>{profileMsg}</span>
        </div>
      )}

      {section === 'overview' && (
        <div className="space-y-4">
          <form onSubmit={saveProfile} className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-3">
                <div className="w-11 h-11 rounded-2xl bg-emerald-100 text-emerald-800 font-black flex items-center justify-center">
                  {(user.name || 'U').slice(0, 1).toUpperCase()}
                </div>
                <div>
                  <h3 className="text-sm font-extrabold text-slate-900">{user.name || 'GaonBazaar Customer'}</h3>
                  <p className="text-xs text-slate-500">+91 {user.phone}</p>
                </div>
              </div>
              <button
                type="button"
                onClick={onToggleLang}
                className="px-3 py-1.5 rounded-lg border border-slate-200 text-xs font-bold text-slate-700 hover:bg-slate-50"
              >
                {isHi ? 'Switch to English' : 'हिन्दी में बदलें'}
              </button>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-2">
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'पूरा नाम' : 'Full Name'}</label>
                <input
                  type="text"
                  value={nameInput}
                  onChange={(e) => setNameInput(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
              <div>
                <label className="block text-[11px] font-bold text-slate-600 mb-1">{isHi ? 'ईमेल (वैकल्पिक)' : 'Email (Optional)'}</label>
                <input
                  type="email"
                  value={emailInput}
                  onChange={(e) => setEmailInput(e.target.value)}
                  placeholder="name@example.com"
                  className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                />
              </div>
            </div>
            <button
              type="submit"
              disabled={savingProfile}
              className="px-4 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold inline-flex items-center gap-1.5"
            >
              {savingProfile && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              {isHi ? 'प्रोफ़ाइल सहेजें' : 'Save Profile'}
            </button>
          </form>

          {/* Saved Addresses Summary */}
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-2.5">
            <div className="flex items-center justify-between">
              <h3 className="text-xs sm:text-sm font-extrabold text-slate-900 flex items-center gap-1.5">
                <MapPin className="w-4 h-4 text-emerald-600" />
                {isHi ? `सहेजे गए पते (${addresses.length})` : `Saved Addresses (${addresses.length})`}
              </h3>
              <button
                type="button"
                onClick={onOpenLocationModal}
                className="text-xs font-extrabold text-emerald-700 hover:underline"
              >
                {isHi ? 'प्रबंधित करें' : 'Manage'}
              </button>
            </div>
            {addresses.length === 0 ? (
              <p className="text-xs text-slate-500">
                {isHi ? 'कोई सहेजा गया पता नहीं है।' : 'No saved addresses yet.'}
              </p>
            ) : (
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                {addresses.slice(0, 4).map((a) => (
                  <div key={a.id} className="p-3 rounded-xl bg-slate-50 border border-slate-200 text-xs">
                    <div className="font-extrabold text-slate-800">{a.title}</div>
                    <div className="text-slate-600 truncate">
                      {a.village}, {a.block}
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>

          {/* Payment Preference */}
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
            <h3 className="text-xs sm:text-sm font-extrabold text-slate-900 flex items-center gap-1.5">
              <Wallet className="w-4 h-4 text-emerald-600" />
              {isHi ? 'डिफ़ॉल्ट भुगतान प्राथमिकता' : 'Default Payment Preference'}
            </h3>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
              <select
                value={prefMethod}
                onChange={(e) => setPrefMethod(e.target.value)}
                className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-bold"
              >
                <option value="COD">Cash on Delivery (COD)</option>
                <option value="UPI_GPAY">Google Pay UPI</option>
                <option value="UPI_PHONEPE">PhonePe UPI</option>
                <option value="UPI_PAYTM">Paytm UPI</option>
                <option value="UPI_OTHER">Other UPI</option>
              </select>
              <input
                type="text"
                value={upiVpa}
                onChange={(e) => setUpiVpa(e.target.value)}
                placeholder={isHi ? 'वैकल्पिक UPI ID (उदा. name@oksbi)' : 'Optional UPI VPA (e.g. name@oksbi)'}
                className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
              />
            </div>
            <button
              type="button"
              disabled={savingPref}
              onClick={savePaymentPref}
              className="px-4 py-2 rounded-xl bg-slate-900 hover:bg-slate-800 text-white text-xs font-extrabold inline-flex items-center gap-1.5"
            >
              {savingPref && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              {isHi ? 'प्राथमिकता सहेजें' : 'Save Preference'}
            </button>
          </div>
        </div>
      )}

      {section === 'support' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
            <h3 className="text-sm font-extrabold text-slate-900 flex items-center gap-2">
              <MessageCircle className="w-4 h-4 text-emerald-600" />
              {isHi ? 'तुरंत ग्राहक सहायता चैट' : 'Live Support Assistant'}
            </h3>
            <div className="max-h-52 overflow-y-auto space-y-2 p-3 rounded-xl bg-slate-50 border border-slate-200">
              {chatHistory.length === 0 && (
                <p className="text-xs text-slate-500">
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
                      ? 'ml-auto bg-emerald-600 text-white'
                      : 'bg-white border border-slate-200 text-slate-800'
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
                className="flex-1 px-3 py-2 rounded-xl border border-slate-300 text-xs outline-none focus:ring-2 focus:ring-emerald-500"
              />
              <button
                type="submit"
                disabled={chatLoading}
                className="px-4 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold flex items-center gap-1"
              >
                {chatLoading ? <Loader2 className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
              </button>
            </form>
          </div>

          <form onSubmit={createSupportTicket} className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
            <h3 className="text-sm font-extrabold text-slate-900 flex items-center gap-2">
              <HelpCircle className="w-4 h-4 text-emerald-600" />
              {isHi ? 'नया सहायता टिकट दर्ज करें' : 'Raise a Support Ticket'}
            </h3>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
              <select
                value={ticketForm.category}
                onChange={(e) => setTicketForm({ ...ticketForm, category: e.target.value })}
                className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-bold"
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
                className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
              />
            </div>
            <textarea
              rows={2}
              required
              value={ticketForm.message}
              onChange={(e) => setTicketForm({ ...ticketForm, message: e.target.value })}
              placeholder={isHi ? 'अपनी समस्या लिखें...' : 'Describe your issue...'}
              className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs"
            />
            <button
              type="submit"
              disabled={creatingTicket}
              className="px-4 py-2 rounded-xl bg-slate-900 hover:bg-slate-800 text-white text-xs font-extrabold inline-flex items-center gap-1.5"
            >
              {creatingTicket && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
              {isHi ? 'टिकट सबमिट करें' : 'Submit Ticket'}
            </button>

            {tickets.length > 0 && (
              <div className="pt-3 border-t border-slate-100 space-y-2">
                <p className="text-xs font-bold text-slate-600">{isHi ? 'आपके टिकट' : 'Your Tickets'}</p>
                {tickets.slice(0, 5).map((t) => (
                  <div key={t.id} className="p-3 rounded-xl bg-slate-50 border border-slate-200 flex items-center justify-between gap-2">
                    <div>
                      <div className="text-xs font-extrabold text-slate-900">{t.subject}</div>
                      <div className="text-[11px] text-slate-500 line-clamp-1">{t.message}</div>
                    </div>
                    <StatusBadge status={t.status} />
                  </div>
                ))}
              </div>
            )}
          </form>
        </div>
      )}

      {section === 'privacy' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
            <h3 className="text-sm font-extrabold text-slate-900 flex items-center gap-2">
              <Shield className="w-4 h-4 text-emerald-600" />
              {isHi ? 'गोपनीयता एवं डेटा नियंत्रण' : 'Privacy & Consent Controls'}
            </h3>

            {[
              {
                key: 'promotional_updates' as const,
                en: 'Promotional offers & festival discounts',
                hi: 'प्रोमोशनल ऑफ़र और त्यौहार छूट संदेश',
              },
              {
                key: 'personalized_suggestions' as const,
                en: 'Personalized grocery suggestions in AI assistant',
                hi: 'AI सहायक में व्यक्तिगत राशन सुझाव',
              },
              {
                key: 'analytics_diagnostics' as const,
                en: 'Crash & performance diagnostics',
                hi: 'ऐप प्रदर्शन और त्रुटि निदान',
              },
            ].map((item) => (
              <label key={item.key} className="flex items-center justify-between p-3 rounded-xl bg-slate-50 border border-slate-200 cursor-pointer">
                <span className="text-xs font-bold text-slate-800">{isHi ? item.hi : item.en}</span>
                <input
                  type="checkbox"
                  checked={consents[item.key]}
                  onChange={(e) => void updateConsent(item.key, e.target.checked)}
                  className="w-4 h-4 accent-emerald-600"
                />
              </label>
            ))}

            <button
              type="button"
              disabled={exporting}
              onClick={downloadDataExport}
              className="inline-flex items-center gap-2 px-4 py-2.5 rounded-xl border border-slate-300 bg-white hover:bg-slate-50 text-xs font-extrabold text-slate-800"
            >
              {exporting ? <Loader2 className="w-4 h-4 animate-spin" /> : <Download className="w-4 h-4 text-emerald-600" />}
              {isHi ? 'मेरा व्यक्तिगत डेटा डाउनलोड करें (JSON)' : 'Download My Personal Data (JSON)'}
            </button>
          </div>

          <div className="bg-white rounded-2xl border border-red-200 p-4 sm:p-5 space-y-3">
            <div className="flex items-center justify-between">
              <div>
                <h4 className="text-sm font-extrabold text-red-700 flex items-center gap-1.5">
                  <ShieldAlert className="w-4 h-4" />
                  {isHi ? 'सत्र और खाता नियंत्रण' : 'Session & Account Deletion'}
                </h4>
                <p className="text-xs text-slate-600 mt-0.5">
                  {isHi ? 'लॉगआउट करें या स्व-सेवा द्वारा अपना खाता हटाएँ।' : 'Sign out cleanly or permanently delete your account.'}
                </p>
              </div>
            </div>

            <div className="flex flex-wrap gap-2.5">
              <button
                type="button"
                onClick={async () => {
                  await logoutRoleSession('customer');
                  onUserUpdated(null);
                }}
                className="px-4 py-2.5 rounded-xl border border-slate-300 text-xs font-extrabold text-slate-800 hover:bg-slate-50 inline-flex items-center gap-1.5"
              >
                <LogOut className="w-4 h-4" />
                {isHi ? 'लॉग आउट' : 'Sign Out'}
              </button>
              <button
                type="button"
                onClick={() => setDeleteOpen(true)}
                className="px-4 py-2.5 rounded-xl bg-red-600 hover:bg-red-700 text-white text-xs font-extrabold"
              >
                {isHi ? 'खाता निष्क्रिय / हटाएँ' : 'Deactivate / Delete Account'}
              </button>
            </div>
          </div>
        </div>
      )}

      <LegalFooter lang={lang} />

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
    </div>
  );
};

export default CustomerAccountTab;
