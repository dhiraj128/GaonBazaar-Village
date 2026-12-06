import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  Banknote,
  Bike,
  Clock,
  Globe,
  IndianRupee,
  Loader2,
  LogOut,
  MapPin,
  MessageSquare,
  Navigation,
  Package,
  Phone,
  RefreshCw,
  Send,
  ShieldAlert,
  Truck,
  User,
  X,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
  formatInr,
  getRoleLang,
  getRoleToken,
  getRoleUser,
  hasSavedRoleLang,
  logoutRoleSession,
  MAX_DELIVERY_RADIUS_KM,
  reverseGeocodeCoords,
  setRoleLang,
  type OrderMessage,
  type OrderRecord,
  type PortalLang,
  type PortalUser,
  type RunnerFinances,
  type RunnerProfile,
  type SupportTicketItem,
} from '../shared/apiClient';
import {
  DeleteAccountModal,
  LanguageSelectionView,
  LegalFooter,
  PhoneOtpAuthView,
  PortalBrandIcon,
  StatusBadge,
} from '../shared/components';
import LeafletMap, { type MapMarkerPoint } from '../shared/LeafletMap';
import PayoutStep, { type PayoutDraft } from '../shared/PayoutStep';
import RunnerOnboardingWizard, { VEHICLE_OPTIONS } from './RunnerOnboardingWizard';

type RunnerTab = 'missions' | 'active' | 'ledger' | 'profile';

function computeRunnerHandoverCode(runnerId?: string | null): string {
  if (!runnerId) return '1234';
  let sum = 0;
  for (let i = 0; i < runnerId.length; i++) {
    sum += runnerId.charCodeAt(i) * (i + 1);
  }
  return String((sum % 9000) + 1000);
}

export interface RunnerAppProps {
  initialStage?: 'auto' | 'language' | 'login' | 'dashboard';
}

export const RunnerApp: React.FC<RunnerAppProps> = ({ initialStage = 'auto' }) => {
  const [lang, setLang] = useState<PortalLang>(() => getRoleLang('runner'));
  const [user, setUser] = useState<PortalUser | null>(() => {
    const tok = getRoleToken('runner');
    return tok ? getRoleUser('runner') : null;
  });

  const [stage, setStage] = useState<'language' | 'login' | 'app'>(() => {
    if (initialStage === 'language') return 'language';
    if (initialStage === 'login') return 'login';
    if (getRoleToken('runner')) return 'app';
    if (!hasSavedRoleLang('runner')) return 'language';
    return 'login';
  });

  const [tab, setTab] = useState<RunnerTab>('missions');
  const [loading, setLoading] = useState(false);
  const [profile, setProfile] = useState<RunnerProfile | null>(null);
  const [profileMissing, setProfileMissing] = useState(false);
  const [editingRejected, setEditingRejected] = useState(false);

  const [jobs, setJobs] = useState<OrderRecord[]>([]);
  const [finances, setFinances] = useState<RunnerFinances | null>(null);
  const [tickets, setTickets] = useState<SupportTicketItem[]>([]);

  // Active delivery state
  const [deliveryOtp, setDeliveryOtp] = useState('');
  const [cashCollected, setCashCollected] = useState(true);
  const [actionBusy, setActionBusy] = useState(false);
  const [chatOrder, setChatOrder] = useState<OrderRecord | null>(null);
  const [chatMessages, setChatMessages] = useState<OrderMessage[]>([]);
  const [chatText, setChatText] = useState('');

  // Profile editors
  const [editVehicleType, setEditVehicleType] = useState('Motorcycle');
  const [editVehicleNum, setEditVehicleNum] = useState('');
  const [serviceCoords, setServiceCoords] = useState<[number, number]>([DEFAULT_COORDS.lat, DEFAULT_COORDS.lng]);
  const [payoutDraft, setPayoutDraft] = useState<PayoutDraft>({
    payout_method: 'upi',
    upi_id: '',
    confirm_upi_id: '',
    account_holder_name: '',
    account_number: '',
    confirm_account_number: '',
    ifsc_code: '',
  });
  const [ticketSub, setTicketSub] = useState('');
  const [ticketMsg, setTicketMsg] = useState('');

  const [deleteOpen, setDeleteOpen] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);

  const isHi = lang === 'hi';

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast((c) => (c === msg ? null : c)), 3200);
  };

  const toggleLanguage = () => {
    setLang((prev) => {
      const next: PortalLang = prev === 'hi' ? 'en' : 'hi';
      setRoleLang('runner', next);
      return next;
    });
  };

  const refreshRunnerState = useCallback(async () => {
    if (!getRoleToken('runner')) return;
    setLoading(true);
    setErrorBanner(null);
    try {
      const me = await apiFetch<PortalUser>('runner', '/auth/me');
      setUser(me);

      try {
        const rp = await apiFetch<RunnerProfile>('runner', '/runner/me');
        setProfile(rp);
        setProfileMissing(false);
        setEditVehicleType(rp.vehicle_type || 'Motorcycle');
        setEditVehicleNum(rp.vehicle_number || '');
        setServiceCoords([
          rp.service_area_latitude || DEFAULT_COORDS.lat,
          rp.service_area_longitude || DEFAULT_COORDS.lng,
        ]);
        setPayoutDraft((p) => ({
          ...p,
          account_holder_name: rp.verified_identity_name || rp.full_name || me.name || '',
          upi_id: rp.upi_id && rp.upi_id !== 'NOT_CONFIGURED' ? rp.upi_id : p.upi_id,
          confirm_upi_id: rp.upi_id && rp.upi_id !== 'NOT_CONFIGURED' ? rp.upi_id : p.confirm_upi_id,
        }));

        if (rp.is_approved) {
          const [jobList, fin, tks] = await Promise.all([
            apiFetch<OrderRecord[]>('runner', '/runner/jobs').catch(() => []),
            apiFetch<RunnerFinances>('runner', '/runner/finances').catch(() => null),
            apiFetch<SupportTicketItem[]>('runner', '/support/tickets').catch(() => []),
          ]);
          setJobs(Array.isArray(jobList) ? jobList : []);
          if (fin) setFinances(fin);
          setTickets(Array.isArray(tks) ? tks : []);
        }
      } catch (rErr) {
        if (rErr instanceof Error && 'status' in rErr && (rErr as { status: number }).status === 404) {
          setProfile(null);
          setProfileMissing(true);
        } else {
          throw rErr;
        }
      }
    } catch (err) {
      if (!getRoleToken('runner')) {
        setUser(null);
        setStage('login');
      } else {
        setErrorBanner(err instanceof Error ? err.message : 'Unable to sync runner data');
      }
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (stage === 'app' && user) {
      void refreshRunnerState();
    }
  }, [stage, user?.id, refreshRunnerState]);

  // 10s Live GPS heartbeat when approved & ON duty
  useEffect(() => {
    if (!profile?.is_approved || !profile?.is_online || !navigator.geolocation) return;
    const sendLoc = () => {
      navigator.geolocation.getCurrentPosition(
        (pos) => {
          void apiFetch('runner', '/runner/location', {
            method: 'PUT',
            body: JSON.stringify({
              latitude: Number(pos.coords.latitude.toFixed(6)),
              longitude: Number(pos.coords.longitude.toFixed(6)),
            }),
          }).catch(() => null);
        },
        () => null,
        { enableHighAccuracy: false, timeout: 5000 }
      );
    };
    sendLoc();
    const id = window.setInterval(sendLoc, 10000);
    return () => window.clearInterval(id);
  }, [profile?.is_approved, profile?.is_online]);

  const activeMission = jobs.find(
    (o) => ['RUNNER_ASSIGNED', 'PICKED_UP', 'OUT_FOR_DELIVERY'].includes((o.status || '').toUpperCase())
  ) || null;
  const availableJobs = jobs.filter(
    (o) => !['RUNNER_ASSIGNED', 'PICKED_UP', 'OUT_FOR_DELIVERY', 'DELIVERED', 'CANCELLED'].includes((o.status || '').toUpperCase()) || !o.runner_id
  );

  const handleToggleDuty = async () => {
    if (!profile) return;
    try {
      const next = !profile.is_online;
      await apiFetch('runner', '/runner/status', {
        method: 'PATCH',
        body: JSON.stringify({ is_online: next }),
      });
      setProfile({ ...profile, is_online: next });
      showToast(next ? (isHi ? 'आप अब ऑन ड्यूटी हैं ✓' : 'You are now ON DUTY ✓') : isHi ? 'ऑफ ड्यूटी सेट किया गया' : 'You are now OFF DUTY');
      void refreshRunnerState();
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Could not change duty status');
    }
  };

  const handleJobAction = async (
    orderId: string,
    action: 'ACCEPT' | 'PICKUP' | 'OUT_FOR_DELIVERY' | 'DELIVER',
    extra?: { delivery_otp?: string; cash_collected?: boolean }
  ) => {
    setActionBusy(true);
    try {
      await apiFetch('runner', `/runner/jobs/${orderId}/action`, {
        method: 'POST',
        body: JSON.stringify({ action, ...extra }),
      });
      if (action === 'ACCEPT') setTab('active');
      if (action === 'DELIVER') setDeliveryOtp('');
      showToast(isHi ? `डिलीवरी चरण अपडेट (${action}) ✓` : `Mission updated (${action}) ✓`);
      await refreshRunnerState();
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Mission update failed');
    } finally {
      setActionBusy(false);
    }
  };

  const openOrderChat = async (ord: OrderRecord) => {
    setChatOrder(ord);
    try {
      const msgs = await apiFetch<OrderMessage[]>('runner', `/orders/${ord.id}/messages`);
      setChatMessages(Array.isArray(msgs) ? msgs : []);
    } catch {
      setChatMessages([]);
    }
  };

  const sendOrderChat = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!chatOrder || !chatText.trim()) return;
    try {
      const sent = await apiFetch<OrderMessage>('runner', `/orders/${chatOrder.id}/messages`, {
        method: 'POST',
        body: JSON.stringify({ message: chatText.trim() }),
      });
      setChatMessages((p) => [...p, sent]);
      setChatText('');
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Message failed');
    }
  };

  // Stage 1: Language Onboarding
  if (stage === 'language') {
    return (
      <LanguageSelectionView
        role="runner"
        lang={lang}
        onSelectLang={(next) => {
          setLang(next);
          setRoleLang('runner', next);
        }}
        onContinue={(chosen) => {
          setRoleLang('runner', chosen);
          setStage(user ? 'app' : 'login');
        }}
      />
    );
  }

  // Stage 2: Phone OTP Login
  if (stage === 'login' || !user) {
    return (
      <PhoneOtpAuthView
        role="runner"
        lang={lang}
        onToggleLang={toggleLanguage}
        onAuthenticated={(res) => {
          setUser(res.user);
          setStage('app');
        }}
      />
    );
  }

  // Suspended Guard
  if (user.is_active === false || profile?.is_suspended) {
    return (
      <div className="min-h-screen bg-red-50 flex items-center justify-center p-4">
        <div className="max-w-md w-full bg-white rounded-3xl border border-red-200 p-6 text-center space-y-4 shadow-xl">
          <ShieldAlert className="w-12 h-12 text-red-600 mx-auto" />
          <h1 className="text-lg font-black text-slate-900">
            {isHi ? 'रनर खाता निलंबित है' : 'Runner Account Suspended'}
          </h1>
          <button
            type="button"
            onClick={async () => {
              await logoutRoleSession('runner');
              setUser(null);
              setStage('login');
            }}
            className="w-full py-3 rounded-xl bg-slate-900 text-white text-xs font-extrabold"
          >
            {isHi ? 'लॉग आउट' : 'Sign Out'}
          </button>
          <LegalFooter lang={lang} />
        </div>
      </div>
    );
  }

  // Initial loading
  if (loading && !profile && !profileMissing) {
    return (
      <div className="min-h-screen bg-slate-50 flex flex-col items-center justify-center gap-3 p-4">
        <PortalBrandIcon role="runner" size="lg" />
        <Loader2 className="w-6 h-6 animate-spin text-blue-600" />
        <p className="text-xs font-bold text-slate-600">
          {isHi ? 'गाँव मित्र लोड हो रहा है...' : 'Loading Gaon Mitra Portal...'}
        </p>
      </div>
    );
  }

  // Onboarding Wizard
  const needsOnboarding = profileMissing || !profile || !profile.onboarding_submitted || editingRejected;
  if (needsOnboarding) {
    return (
      <div className="min-h-screen bg-slate-50 flex flex-col justify-between">
        <header className="bg-white border-b border-slate-200 px-4 py-3 flex items-center justify-between">
          <div className="flex items-center gap-2">
            <PortalBrandIcon role="runner" size="sm" />
            <span className="text-sm font-black text-slate-900">{isHi ? 'गाँव मित्र' : 'Gaon Mitra'}</span>
          </div>
          <div className="flex items-center gap-2">
            <button type="button" onClick={toggleLanguage} className="px-3 py-1.5 rounded-xl border border-slate-200 text-xs font-bold">
              {isHi ? 'EN' : 'हिन्दी'}
            </button>
            <button
              type="button"
              onClick={async () => {
                await logoutRoleSession('runner');
                setUser(null);
                setStage('login');
              }}
              className="px-3 py-1.5 rounded-xl bg-slate-100 text-xs font-bold text-slate-700"
            >
              {isHi ? 'लॉग आउट' : 'Sign Out'}
            </button>
          </div>
        </header>

        <RunnerOnboardingWizard
          lang={lang}
          user={user}
          existingProfile={profile}
          onCompleted={(created, updatedUser) => {
            setProfile(created);
            setProfileMissing(false);
            setEditingRejected(false);
            if (updatedUser) setUser(updatedUser);
            showToast(isHi ? 'रनर आवेदन जमा हुआ ✓' : 'Application submitted for admin approval ✓');
          }}
        />
        <LegalFooter lang={lang} />
      </div>
    );
  }

  // Pending / Rejected Approval Screen
  if (!profile.is_approved) {
    const isRejected = Boolean(profile.rejection_reason?.trim());
    return (
      <div className="min-h-screen bg-slate-50 flex flex-col justify-between p-4">
        <header className="max-w-3xl w-full mx-auto flex items-center justify-between py-2">
          <div className="flex items-center gap-2">
            <PortalBrandIcon role="runner" size="sm" />
            <span className="text-sm font-black text-slate-900">{profile.full_name || 'Gaon Mitra'}</span>
          </div>
          <div className="flex items-center gap-2">
            <button type="button" onClick={toggleLanguage} className="px-3 py-1.5 rounded-xl bg-white border border-slate-200 text-xs font-bold">
              {isHi ? 'EN' : 'हिन्दी'}
            </button>
            <button
              type="button"
              onClick={async () => {
                await logoutRoleSession('runner');
                setUser(null);
                setStage('login');
              }}
              className="px-3 py-1.5 rounded-xl bg-white border border-slate-200 text-xs font-bold text-slate-700"
            >
              {isHi ? 'लॉग आउट' : 'Sign Out'}
            </button>
          </div>
        </header>

        <div className="max-w-lg w-full mx-auto my-auto bg-white rounded-3xl border border-slate-200 p-6 sm:p-8 shadow-xl space-y-5 text-center">
          <div className={`w-16 h-16 mx-auto rounded-2xl flex items-center justify-center ${isRejected ? 'bg-red-100 text-red-600' : 'bg-blue-100 text-blue-700'}`}>
            {isRejected ? <AlertCircle className="w-8 h-8" /> : <Clock className="w-8 h-8" />}
          </div>
          <div className="space-y-1.5">
            <h1 className="text-xl font-black text-slate-900">
              {isRejected
                ? isHi
                  ? 'आवेदन में सुधार आवश्यक है'
                  : 'Application Needs Revision'
                : isHi
                ? 'सुपर एडमिन स्वीकृति लंबित है'
                : 'Pending Super Admin Approval'}
            </h1>
            <p className="text-xs sm:text-sm text-slate-600">
              {isRejected
                ? profile.rejection_reason
                : isHi
                ? 'आपका 18+ आधार KYC, 8 किमी सेवा क्षेत्र और पेआउट खाता सत्यापन हेतु समीक्षाधीन है।'
                : 'Your 18+ Aadhaar KYC, 8 km service zone, and payout account are under verification.'}
            </p>
          </div>

          <div className="p-4 rounded-2xl bg-slate-50 border border-slate-200 text-left text-xs space-y-1.5">
            <div className="flex justify-between"><span className="text-slate-500">Vehicle:</span> <strong>{profile.vehicle_type} {profile.vehicle_number ? `(${profile.vehicle_number})` : ''}</strong></div>
            <div className="flex justify-between"><span className="text-slate-500">Service Area:</span> <strong>{profile.service_area_village || 'Configured'} ({profile.service_radius_km || 8} km)</strong></div>
            <div className="flex justify-between"><span className="text-slate-500">KYC Status:</span> <StatusBadge status={profile.aadhaar_verified ? 'VERIFIED' : profile.kyc_status || 'PENDING'} /></div>
            <div className="flex justify-between"><span className="text-slate-500">Payout:</span> <strong>{profile.payout_account_summary || profile.upi_id || 'Configured'}</strong></div>
          </div>

          <div className="flex flex-col sm:flex-row gap-2.5">
            <button
              type="button"
              onClick={() => void refreshRunnerState()}
              className="flex-1 py-3 rounded-xl bg-blue-600 hover:bg-blue-700 text-white text-xs font-extrabold flex items-center justify-center gap-1.5"
            >
              <RefreshCw className="w-4 h-4" />
              {isHi ? 'स्थिति रीफ्रेश करें' : 'Refresh Status'}
            </button>
            {isRejected && (
              <button
                type="button"
                onClick={() => setEditingRejected(true)}
                className="flex-1 py-3 rounded-xl border border-slate-300 bg-white hover:bg-slate-50 text-slate-900 text-xs font-extrabold"
              >
                {isHi ? 'सुधारें और पुनः भेजें' : 'Edit & Resubmit'}
              </button>
            )}
          </div>
          <button type="button" onClick={() => setDeleteOpen(true)} className="text-xs font-bold text-red-600 hover:underline">
            {isHi ? 'खाता हटाएँ' : 'Delete Account'}
          </button>
        </div>

        <LegalFooter lang={lang} />
        <DeleteAccountModal
          open={deleteOpen}
          role="runner"
          lang={lang}
          onClose={() => setDeleteOpen(false)}
          onDone={() => {
            setDeleteOpen(false);
            setUser(null);
            setStage('login');
          }}
        />
      </div>
    );
  }

  // Approved Runner Dashboard
  const activeRoutePoints: MapMarkerPoint[] = [];
  if (activeMission) {
    if (activeMission.store_latitude != null && activeMission.store_longitude != null) {
      activeRoutePoints.push({
        lat: activeMission.store_latitude,
        lng: activeMission.store_longitude,
        label: activeMission.store_name,
        kind: 'store',
      });
    }
    if (profile.current_latitude != null && profile.current_longitude != null) {
      activeRoutePoints.push({
        lat: profile.current_latitude,
        lng: profile.current_longitude,
        label: isHi ? 'आप (रनर)' : 'You (Runner)',
        kind: 'runner',
      });
    }
    if (activeMission.delivery_latitude != null && activeMission.delivery_longitude != null) {
      activeRoutePoints.push({
        lat: activeMission.delivery_latitude,
        lng: activeMission.delivery_longitude,
        label: activeMission.delivery_village || 'Customer',
        kind: 'customer',
      });
    }
  }

  const handoverCode = computeRunnerHandoverCode(profile.id);
  const selectedEditVehicleMeta = VEHICLE_OPTIONS.find((v) => v.id === editVehicleType) || VEHICLE_OPTIONS[0];

  return (
    <div className="min-h-screen bg-slate-50 text-slate-900 flex flex-col pb-20 md:pb-6">
      <header className="sticky top-0 z-30 bg-white/95 backdrop-blur border-b border-slate-200 shadow-xs">
        <div className="max-w-7xl mx-auto px-3 sm:px-6 py-2.5 flex items-center justify-between gap-3">
          <div className="flex items-center gap-2.5 min-w-0">
            <PortalBrandIcon role="runner" size="sm" />
            <div className="min-w-0">
              <div className="text-sm sm:text-base font-black text-slate-900 truncate">
                {profile.full_name || 'Gaon Mitra'}
              </div>
              <div className="text-[11px] text-slate-500 truncate">
                {profile.service_area_village || 'Local Hub'} • {profile.service_radius_km || 8} km Zone
              </div>
            </div>
          </div>

          <nav className="hidden md:flex items-center gap-1">
            {[
              { id: 'missions' as const, label: isHi ? `मिशन (${availableJobs.length})` : `Missions (${availableJobs.length})`, Icon: Package },
              { id: 'active' as const, label: isHi ? 'लाइव डिलीवरी' : 'Active Run', Icon: Navigation },
              { id: 'ledger' as const, label: isHi ? 'कमाई व नकद' : 'Ledger', Icon: IndianRupee },
              { id: 'profile' as const, label: isHi ? 'प्रोफ़ाइल' : 'Profile', Icon: User },
            ].map((nav) => (
              <button
                key={nav.id}
                type="button"
                onClick={() => setTab(nav.id)}
                className={`px-3 py-1.5 rounded-xl text-xs font-extrabold flex items-center gap-1.5 transition ${
                  tab === nav.id ? 'bg-blue-600 text-white' : 'text-slate-600 hover:bg-slate-100'
                }`}
              >
                <nav.Icon className="w-3.5 h-3.5" />
                {nav.label}
              </button>
            ))}
          </nav>

          <div className="flex items-center gap-2 shrink-0">
            <button
              type="button"
              onClick={() => void handleToggleDuty()}
              className={`px-3 py-1.5 rounded-full text-xs font-extrabold border transition flex items-center gap-1.5 ${
                profile.is_online
                  ? 'bg-emerald-600 text-white border-emerald-600 shadow-xs'
                  : 'bg-slate-200 text-slate-800 border-slate-300'
              }`}
            >
              <span className={`w-2 h-2 rounded-full ${profile.is_online ? 'bg-white animate-pulse' : 'bg-slate-500'}`} />
              {profile.is_online ? (isHi ? 'ऑन ड्यूटी' : 'ON DUTY') : isHi ? 'ऑफ ड्यूटी' : 'OFF DUTY'}
            </button>
            <button type="button" onClick={toggleLanguage} className="p-2 rounded-xl border border-slate-200 text-xs font-bold hover:bg-slate-50">
              <Globe className="w-4 h-4" />
            </button>
          </div>
        </div>
      </header>

      <main className="max-w-7xl w-full mx-auto px-3 sm:px-6 py-4 sm:py-6 flex-1 space-y-5">
        {errorBanner && (
          <div className="p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700 flex justify-between">
            <span>{errorBanner}</span>
            <button type="button" onClick={() => void refreshRunnerState()} className="underline font-bold">
              Retry
            </button>
          </div>
        )}

        {/* KPI Bar */}
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'आज की कमाई' : "Today's Earnings"}</div>
            <div className="text-xl font-black text-blue-700 mt-0.5">{formatInr(finances?.today_earnings ?? profile.today_earnings)}</div>
          </div>
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'हाथ में COD नकद' : 'COD Cash in Hand'}</div>
            <div className="text-xl font-black text-amber-700 mt-0.5">{formatInr(finances?.cash_collected_to_remit ?? profile.cash_to_remit)}</div>
          </div>
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'उपलब्ध मिशन' : 'Open Missions'}</div>
            <div className="text-xl font-black text-slate-900 mt-0.5">{availableJobs.length}</div>
          </div>
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'डिलीवरी शेयर' : 'Fee Share'}</div>
            <div className="text-xl font-black text-emerald-700 mt-0.5">80%</div>
          </div>
        </div>

        {/* TAB 1: AVAILABLE MISSIONS */}
        {tab === 'missions' && (
          <div className="space-y-4">
            <div className="flex items-center justify-between">
              <h2 className="text-base font-extrabold text-slate-900">
                {isHi ? `उपलब्ध डिलीवरी मिशन (${availableJobs.length})` : `Available Delivery Missions (${availableJobs.length})`}
              </h2>
              <button
                type="button"
                onClick={() => void refreshRunnerState()}
                className="px-3 py-1.5 rounded-xl border border-slate-200 bg-white text-xs font-bold flex items-center gap-1.5"
              >
                <RefreshCw className="w-3.5 h-3.5" />
                {isHi ? 'रीफ्रेश' : 'Refresh'}
              </button>
            </div>

            {activeMission && (
              <div className="p-4 rounded-2xl bg-blue-50 border-2 border-blue-300 flex flex-wrap items-center justify-between gap-3">
                <div>
                  <div className="text-xs font-extrabold text-blue-900">
                    {isHi ? 'आपका एक सक्रिय ऑर्डर चल रहा है' : 'You have an active delivery run'}
                  </div>
                  <div className="text-xs text-blue-700">
                    #{activeMission.order_id || activeMission.id.slice(0, 8)} • {activeMission.store_name} → {activeMission.delivery_village}
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => setTab('active')}
                  className="px-4 py-2 rounded-xl bg-blue-600 text-white text-xs font-extrabold"
                >
                  {isHi ? 'लाइव डिलीवरी खोलें →' : 'Open Active Run →'}
                </button>
              </div>
            )}

            {availableJobs.length === 0 ? (
              <div className="bg-white rounded-3xl border border-slate-200 p-8 text-center space-y-2">
                <Truck className="w-9 h-9 text-blue-600 mx-auto" />
                <p className="text-sm font-extrabold text-slate-800">
                  {profile.is_online
                    ? isHi
                      ? 'अभी आपके 8 किमी क्षेत्र में कोई नया ऑर्डर उपलब्ध नहीं है।'
                      : 'No pending delivery missions in your 8 km zone right now.'
                    : isHi
                    ? 'मिशन स्वीकार करने के लिए कृपया ऊपर "ऑन ड्यूटी" चालू करें।'
                    : 'Switch ON DUTY above to receive & accept nearby delivery missions.'}
                </p>
              </div>
            ) : (
              <div className="grid grid-cols-1 lg:grid-cols-2 gap-3.5">
                {availableJobs.map((job) => {
                  const runnerPay = job.runner_payout ?? Math.round((job.delivery_fee || 15) * 0.8);
                  return (
                    <div key={job.id} className="bg-white rounded-2xl border border-slate-200 p-4 space-y-3 shadow-2xs">
                      <div className="flex items-start justify-between gap-2">
                        <div>
                          <div className="text-sm font-black text-slate-900">{job.store_name}</div>
                          <div className="text-xs text-slate-500">
                            {job.store_address || 'Pickup Store'} → <strong>{job.delivery_village || 'Customer'}</strong>
                          </div>
                        </div>
                        <span className="px-3 py-1 rounded-xl bg-emerald-50 border border-emerald-200 text-xs font-black text-emerald-800">
                          Earn {formatInr(runnerPay)}
                        </span>
                      </div>

                      <div className="flex flex-wrap gap-2 text-[11px] font-bold text-slate-600">
                        <StatusBadge status={job.status} />
                        {job.distance_km != null && (
                          <span className="px-2.5 py-0.5 rounded-full bg-slate-100">{job.distance_km.toFixed(1)} km</span>
                        )}
                        <span className="px-2.5 py-0.5 rounded-full bg-slate-100">
                          {job.payment_method === 'COD' ? `Collect COD ${formatInr(job.total_amount)}` : 'Prepaid Online ✓'}
                        </span>
                      </div>

                      <button
                        type="button"
                        disabled={actionBusy || !profile.is_online}
                        onClick={() => void handleJobAction(job.id, 'ACCEPT')}
                        className="w-full py-2.5 rounded-xl bg-blue-600 hover:bg-blue-700 disabled:opacity-50 text-white text-xs font-extrabold"
                      >
                        {!profile.is_online
                          ? isHi
                            ? 'पहले ऑन ड्यूटी चालू करें'
                            : 'Go ON DUTY to Accept'
                          : isHi
                          ? 'डिलीवरी स्वीकार करें'
                          : 'Accept Delivery Mission'}
                      </button>
                    </div>
                  );
                })}
              </div>
            )}
          </div>
        )}

        {/* TAB 2: ACTIVE RUN */}
        {tab === 'active' && (
          <div className="max-w-3xl mx-auto space-y-4">
            {!activeMission ? (
              <div className="bg-white rounded-3xl border border-slate-200 p-8 text-center space-y-3">
                <Navigation className="w-10 h-10 text-blue-600 mx-auto" />
                <p className="text-sm font-extrabold text-slate-800">
                  {isHi ? 'कोई सक्रिय डिलीवरी नहीं चल रही है' : 'No active delivery right now'}
                </p>
                <button type="button" onClick={() => setTab('missions')} className="px-5 py-2.5 rounded-xl bg-blue-600 text-white text-xs font-extrabold">
                  {isHi ? 'मिशन देखें' : 'Browse Open Missions'}
                </button>
              </div>
            ) : (
              <div className="bg-white rounded-3xl border border-slate-200 p-4 sm:p-6 space-y-4 shadow-xs">
                <div className="flex items-start justify-between gap-2 border-b border-slate-100 pb-3">
                  <div>
                    <div className="flex items-center gap-2 flex-wrap">
                      <h2 className="text-base font-black text-slate-900">
                        Mission #{activeMission.order_id || activeMission.id.slice(0, 8)}
                      </h2>
                      <StatusBadge status={activeMission.status} />
                    </div>
                    <p className="text-xs text-slate-500 mt-0.5">
                      Payout: <strong>{formatInr(activeMission.runner_payout ?? Math.round((activeMission.delivery_fee || 15) * 0.8))}</strong>
                    </p>
                  </div>
                  <div className="px-3 py-1.5 rounded-xl bg-amber-50 border border-amber-200 text-center">
                    <div className="text-[10px] font-bold text-amber-800">{isHi ? 'दुकान हैंडओवर कोड' : 'Store Handover Code'}</div>
                    <div className="text-sm font-black tracking-widest text-amber-950">{handoverCode}</div>
                  </div>
                </div>

                {activeRoutePoints.length > 0 && (
                  <LeafletMap
                    center={[activeRoutePoints[0].lat, activeRoutePoints[0].lng]}
                    points={activeRoutePoints}
                    connectRoute={activeRoutePoints.length >= 2}
                    className="h-56 w-full rounded-2xl overflow-hidden border border-slate-200"
                  />
                )}

                {/* Pickup & Customer Cards */}
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 text-xs">
                  <div className="p-3.5 rounded-2xl bg-orange-50 border border-orange-200 space-y-1">
                    <div className="font-extrabold text-orange-900">{isHi ? '1. दुकान (पिकअप)' : '1. Pickup Store'}</div>
                    <div className="font-bold text-slate-900">{activeMission.store_name}</div>
                    <div className="text-slate-600">{activeMission.store_address || 'Local Store'}</div>
                    {activeMission.store_phone && (
                      <a href={`tel:${activeMission.store_phone}`} className="inline-flex items-center gap-1 font-extrabold text-orange-800 pt-1">
                        <Phone className="w-3.5 h-3.5" /> {activeMission.store_phone}
                      </a>
                    )}
                  </div>

                  <div className="p-3.5 rounded-2xl bg-emerald-50 border border-emerald-200 space-y-1">
                    <div className="font-extrabold text-emerald-900">{isHi ? '2. ग्राहक (डिलीवरी)' : '2. Customer Dropoff'}</div>
                    <div className="font-bold text-slate-900">{activeMission.customer_name || 'Customer'}</div>
                    <div className="text-slate-600">{activeMission.delivery_address}</div>
                    {activeMission.customer_phone && (
                      <a href={`tel:${activeMission.customer_phone}`} className="inline-flex items-center gap-1 font-extrabold text-emerald-800 pt-1">
                        <Phone className="w-3.5 h-3.5" /> {activeMission.customer_phone}
                      </a>
                    )}
                  </div>
                </div>

                {/* Phase Actions */}
                <div className="p-4 rounded-2xl bg-slate-50 border border-slate-200 space-y-3">
                  {activeMission.status === 'RUNNER_ASSIGNED' && (
                    <button
                      type="button"
                      disabled={actionBusy}
                      onClick={() => void handleJobAction(activeMission.id, 'PICKUP')}
                      className="w-full py-3 rounded-xl bg-blue-600 hover:bg-blue-700 text-white text-sm font-extrabold"
                    >
                      {isHi ? 'दुकान से सामान उठाया (Mark Picked Up)' : 'Confirm Store Pickup'}
                    </button>
                  )}

                  {activeMission.status === 'PICKED_UP' && (
                    <button
                      type="button"
                      disabled={actionBusy}
                      onClick={() => void handleJobAction(activeMission.id, 'OUT_FOR_DELIVERY')}
                      className="w-full py-3 rounded-xl bg-indigo-600 hover:bg-indigo-700 text-white text-sm font-extrabold"
                    >
                      {isHi ? 'डिलीवरी के लिए निकल चुके हैं (Out for Delivery)' : 'Start Transit (Out for Delivery)'}
                    </button>
                  )}

                  {activeMission.status === 'OUT_FOR_DELIVERY' && (
                    <div className="space-y-3">
                      {activeMission.payment_method === 'COD' && (
                        <label className="flex items-start gap-2.5 p-3 rounded-xl bg-amber-50 border border-amber-300 text-xs font-extrabold text-amber-950 cursor-pointer">
                          <input
                            type="checkbox"
                            checked={cashCollected}
                            onChange={(e) => setCashCollected(e.target.checked)}
                            className="mt-0.5 accent-amber-600"
                          />
                          <span>
                            {isHi
                              ? `ग्राहक से नकद ${formatInr(activeMission.total_amount)} (COD) प्राप्त किए`
                              : `Collected Cash ${formatInr(activeMission.total_amount)} from Customer (COD)`}
                          </span>
                        </label>
                      )}

                      <div>
                        <label className="block text-xs font-extrabold text-slate-700 mb-1">
                          {isHi ? 'ग्राहक से 4-अंकों का डिलीवरी OTP दर्ज करें *' : 'Enter 4-Digit Customer Delivery OTP *'}
                        </label>
                        <input
                          type="tel"
                          inputMode="numeric"
                          maxLength={4}
                          value={deliveryOtp}
                          onChange={(e) => setDeliveryOtp(e.target.value.replace(/\D/g, '').slice(0, 4))}
                          placeholder="4-digit OTP"
                          className="w-full px-4 py-2.5 rounded-xl border border-slate-300 text-center text-lg font-black tracking-[0.3em] bg-white"
                        />
                      </div>

                      <button
                        type="button"
                        disabled={actionBusy || deliveryOtp.length < 4}
                        onClick={() =>
                          void handleJobAction(activeMission.id, 'DELIVER', {
                            delivery_otp: deliveryOtp,
                            cash_collected: activeMission.payment_method === 'COD' ? cashCollected : undefined,
                          })
                        }
                        className="w-full py-3 rounded-xl bg-emerald-600 hover:bg-emerald-700 disabled:opacity-50 text-white text-sm font-extrabold"
                      >
                        {isHi ? 'डिलीवरी पूर्ण करें (Verify OTP & Complete)' : 'Verify OTP & Complete Delivery'}
                      </button>
                    </div>
                  )}

                  <button
                    type="button"
                    onClick={() => void openOrderChat(activeMission)}
                    className="w-full py-2.5 rounded-xl border border-slate-300 bg-white text-slate-800 text-xs font-extrabold flex items-center justify-center gap-1.5"
                  >
                    <MessageSquare className="w-4 h-4 text-blue-600" />
                    {isHi ? 'ग्राहक / दुकान से चैट करें' : 'Open Order Chat'}
                  </button>
                </div>
              </div>
            )}
          </div>
        )}

        {/* TAB 3: LEDGER */}
        {tab === 'ledger' && (
          <div className="max-w-4xl mx-auto space-y-4">
            <div className="bg-gradient-to-r from-blue-700 to-indigo-700 text-white rounded-3xl p-5 sm:p-6 shadow-md space-y-3">
              <div className="flex items-center justify-between">
                <span className="text-xs font-extrabold bg-white/20 px-2.5 py-0.5 rounded-full">
                  80% Delivery Share • 0% Platform Deduction
                </span>
                <StatusBadge status={finances?.payout_status || 'UNPAID'} />
              </div>
              <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
                <div>
                  <div className="text-[11px] text-blue-100">{isHi ? 'कुल डिलीवरी कमाई' : 'Total Earned'}</div>
                  <div className="text-xl font-black">{formatInr(finances?.total_delivery_earnings)}</div>
                </div>
                <div>
                  <div className="text-[11px] text-blue-100">{isHi ? 'इस सप्ताह' : 'This Week'}</div>
                  <div className="text-xl font-black">{formatInr(finances?.weekly_earnings)}</div>
                </div>
                <div>
                  <div className="text-[11px] text-blue-100">{isHi ? 'भुगतान हो चुका' : 'Total Paid'}</div>
                  <div className="text-xl font-black">{formatInr(finances?.total_paid)}</div>
                </div>
                <div>
                  <div className="text-[11px] text-blue-100">{isHi ? 'शेष बकाया' : 'Balance Due'}</div>
                  <div className="text-xl font-black">{formatInr(finances?.unpaid_balance)}</div>
                </div>
              </div>
            </div>

            {/* COD Reconciliation Box */}
            <div className="bg-amber-50 border border-amber-200 rounded-2xl p-4 sm:p-5 space-y-2">
              <div className="flex items-center gap-2 text-sm font-black text-amber-950">
                <Banknote className="w-5 h-5 text-amber-700" />
                {isHi ? 'COD नकद हिसाब (शाम 7 बजे तक हब में जमा करें)' : 'COD Cash Reconciliation (Deposit at Hub by 7 PM)'}
              </div>
              <div className="grid grid-cols-3 gap-3 text-xs pt-1">
                <div><span className="text-amber-700">{isHi ? 'कुल एकत्रित:' : 'Collected:'}</span> <strong className="block text-sm">{formatInr(finances?.cod_collected_total)}</strong></div>
                <div><span className="text-amber-700">{isHi ? 'जमा किया:' : 'Deposited:'}</span> <strong className="block text-sm">{formatInr(finances?.cod_remitted_total)}</strong></div>
                <div><span className="text-red-700 font-bold">{isHi ? 'जमा शेष:' : 'Due in Hand:'}</span> <strong className="block text-sm text-red-700">{formatInr(finances?.cash_collected_to_remit)}</strong></div>
              </div>
            </div>

            <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
              <h3 className="text-sm font-extrabold text-slate-900">
                {isHi ? 'हाल की डिलीवरी ट्रिप्स' : 'Recent Delivered Trips'}
              </h3>
              {(finances?.trips || []).length === 0 ? (
                <p className="text-xs text-slate-500">{isHi ? 'अभी कोई ट्रिप पूरी नहीं हुई।' : 'No completed deliveries yet.'}</p>
              ) : (
                <div className="divide-y divide-slate-100">
                  {finances!.trips.map((tr) => (
                    <div key={tr.order_id} className="py-2.5 flex items-center justify-between text-xs">
                      <div>
                        <div className="font-extrabold text-slate-900">{tr.store_name} → {tr.customer_village}</div>
                        <div className="text-[11px] text-slate-500">
                          #{tr.order_id.slice(0, 8)} • {tr.distance_km != null ? `${tr.distance_km.toFixed(1)} km` : ''} • {tr.customer_payment_status}
                        </div>
                      </div>
                      <div className="text-right font-black text-emerald-700">+{formatInr(tr.runner_payout)}</div>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        )}

        {/* TAB 4: PROFILE */}
        {tab === 'profile' && (
          <div className="max-w-3xl mx-auto space-y-4">
            {/* Vehicle Update Card (No Driving Licence!) */}
            <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
              <h3 className="text-sm font-extrabold text-slate-900 flex items-center gap-2">
                <Bike className="w-4 h-4 text-blue-600" />
                {isHi ? 'वाहन विवरण अपडेट करें' : 'Vehicle Information'}
              </h3>
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                <select value={editVehicleType} onChange={(e) => setEditVehicleType(e.target.value)} className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-bold">
                  {VEHICLE_OPTIONS.map((v) => (
                    <option key={v.id} value={v.id}>{isHi ? v.hi : v.en}</option>
                  ))}
                </select>
                {selectedEditVehicleMeta.needsReg && (
                  <input
                    type="text"
                    value={editVehicleNum}
                    onChange={(e) => setEditVehicleNum(e.target.value.toUpperCase())}
                    placeholder="BR06AB1234"
                    className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-extrabold uppercase"
                  />
                )}
              </div>
              <button
                type="button"
                onClick={async () => {
                  try {
                    await apiFetch('runner', '/runner/update-vehicle', {
                      method: 'POST',
                      body: JSON.stringify({
                        vehicle_type: editVehicleType,
                        vehicle_number: selectedEditVehicleMeta.needsReg ? editVehicleNum.trim() : null,
                      }),
                    });
                    showToast(isHi ? 'वाहन विवरण अपडेट हुआ ✓' : 'Vehicle details updated ✓');
                    void refreshRunnerState();
                  } catch (e) {
                    showToast(e instanceof Error ? e.message : 'Vehicle update failed');
                  }
                }}
                className="px-4 py-2 rounded-xl bg-blue-600 text-white text-xs font-extrabold"
              >
                {isHi ? 'वाहन सहेजें' : 'Save Vehicle'}
              </button>
            </div>

            {/* 8 km Service Area Editor */}
            <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
              <h3 className="text-sm font-extrabold text-slate-900 flex items-center gap-2">
                <MapPin className="w-4 h-4 text-blue-600" />
                {isHi ? '8 किमी डिलीवरी क्षेत्र केंद्र' : 'Update 8 km Service Area Center'}
              </h3>
              <LeafletMap
                center={serviceCoords}
                radiusKm={MAX_DELIVERY_RADIUS_KM}
                interactive
                onSelectPosition={(lat, lng) => setServiceCoords([lat, lng])}
                className="h-48 w-full rounded-2xl overflow-hidden border border-slate-200"
              />
              <button
                type="button"
                onClick={async () => {
                  try {
                    const geo = await reverseGeocodeCoords('runner', serviceCoords[0], serviceCoords[1]).catch(() => null);
                    await apiFetch('runner', '/runner/service-area', {
                      method: 'PUT',
                      body: JSON.stringify({
                        latitude: serviceCoords[0],
                        longitude: serviceCoords[1],
                        village: geo?.village || profile.service_area_village,
                        block: geo?.block || profile.service_area_block,
                        district: geo?.district || profile.service_area_district,
                      }),
                    });
                    showToast(isHi ? '8 किमी सेवा क्षेत्र सहेजा गया ✓' : 'Service area updated ✓');
                    void refreshRunnerState();
                  } catch (e) {
                    showToast(e instanceof Error ? e.message : 'Failed to update service area');
                  }
                }}
                className="px-4 py-2 rounded-xl bg-blue-600 text-white text-xs font-extrabold"
              >
                {isHi ? 'सेवा क्षेत्र सहेजें' : 'Save 8 km Service Area'}
              </button>
            </div>

            {/* Payout Settings */}
            <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
              <h3 className="text-sm font-extrabold text-slate-900">{isHi ? 'बैंक / UPI पेआउट' : 'Payout Settings'}</h3>
              <PayoutStep
                role="runner"
                lang={lang}
                draft={payoutDraft}
                onChange={setPayoutDraft}
                defaultHolderName={profile.full_name || ''}
                standaloneSave
                onSaved={() => void refreshRunnerState()}
              />
            </div>

            {/* Support Tickets */}
            <form
              onSubmit={async (e) => {
                e.preventDefault();
                if (!ticketSub.trim() || !ticketMsg.trim()) return;
                try {
                  const t = await apiFetch<SupportTicketItem>('runner', '/support/tickets', {
                    method: 'POST',
                    body: JSON.stringify({ subject: ticketSub.trim(), message: ticketMsg.trim(), category: 'RUNNER_SUPPORT' }),
                  });
                  setTickets((p) => [t, ...p]);
                  setTicketSub('');
                  setTicketMsg('');
                  showToast(isHi ? 'सहायता टिकट भेजा गया ✓' : 'Ticket submitted ✓');
                } catch (err) {
                  showToast(err instanceof Error ? err.message : 'Ticket failed');
                }
              }}
              className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-2.5"
            >
              <h3 className="text-sm font-extrabold text-slate-900">{isHi ? 'रनर सहायता टिकट' : 'Runner Support'}</h3>
              <input type="text" required value={ticketSub} onChange={(e) => setTicketSub(e.target.value)} placeholder="Subject" className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
              <textarea rows={2} required value={ticketMsg} onChange={(e) => setTicketMsg(e.target.value)} placeholder="Describe issue..." className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs" />
              <button type="submit" className="px-4 py-2 rounded-xl bg-slate-900 text-white text-xs font-extrabold">
                {isHi ? 'टिकट सबमिट करें' : 'Submit Ticket'}
              </button>
              {tickets.slice(0, 3).map((t) => (
                <div key={t.id} className="p-2.5 rounded-xl bg-slate-50 border border-slate-200 flex justify-between text-xs">
                  <span className="font-bold">{t.subject}</span>
                  <StatusBadge status={t.status} />
                </div>
              ))}
            </form>

            {/* Sign out & Delete */}
            <div className="bg-white rounded-2xl border border-red-200 p-4 sm:p-5 flex flex-wrap items-center justify-between gap-3">
              <button
                type="button"
                onClick={async () => {
                  await logoutRoleSession('runner');
                  setUser(null);
                  setStage('login');
                }}
                className="px-4 py-2 rounded-xl border border-slate-300 text-xs font-extrabold flex items-center gap-1.5"
              >
                <LogOut className="w-4 h-4" />
                {isHi ? 'लॉग आउट' : 'Sign Out'}
              </button>
              <button type="button" onClick={() => setDeleteOpen(true)} className="px-4 py-2 rounded-xl bg-red-600 text-white text-xs font-extrabold">
                {isHi ? 'खाता निष्क्रिय / हटाएँ' : 'Deactivate / Delete Account'}
              </button>
            </div>
            <LegalFooter lang={lang} />
          </div>
        )}
      </main>

      {/* Mobile Bottom Nav */}
      <nav className="md:hidden fixed bottom-0 inset-x-0 z-30 bg-white border-t border-slate-200 grid grid-cols-4 py-1.5 px-1">
        {[
          { id: 'missions' as const, label: isHi ? 'मिशन' : 'Missions', Icon: Package },
          { id: 'active' as const, label: isHi ? 'सक्रिय' : 'Active', Icon: Navigation },
          { id: 'ledger' as const, label: isHi ? 'कमाई' : 'Ledger', Icon: IndianRupee },
          { id: 'profile' as const, label: isHi ? 'प्रोफ़ाइल' : 'Profile', Icon: User },
        ].map((item) => (
          <button
            key={item.id}
            type="button"
            onClick={() => setTab(item.id)}
            className={`flex flex-col items-center py-1 text-[10px] font-extrabold ${
              tab === item.id ? 'text-blue-600' : 'text-slate-500'
            }`}
          >
            <item.Icon className="w-5 h-5" />
            <span>{item.label}</span>
          </button>
        ))}
      </nav>

      {/* Order Chat Modal */}
      {chatOrder && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-3xl max-w-md w-full p-5 space-y-3 shadow-2xl">
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-extrabold text-slate-900">
                Order #{chatOrder.order_id || chatOrder.id.slice(0, 8)} Chat
              </h3>
              <button type="button" onClick={() => setChatOrder(null)} className="p-1 text-slate-400">
                <X className="w-5 h-5" />
              </button>
            </div>
            <div className="max-h-56 overflow-y-auto space-y-1.5 p-2.5 rounded-xl bg-slate-50 border border-slate-200">
              {chatMessages.length === 0 ? (
                <p className="text-xs text-slate-400 text-center py-4">No messages yet.</p>
              ) : (
                chatMessages.map((m) => (
                  <div key={m.id} className={`text-xs px-3 py-1.5 rounded-xl max-w-[85%] ${m.sender_role === 'runner' ? 'ml-auto bg-blue-600 text-white' : 'bg-white border border-slate-200'}`}>
                    <div className="text-[10px] opacity-75 font-bold uppercase">{m.sender_role}</div>
                    <div>{m.message}</div>
                  </div>
                ))
              )}
            </div>
            <form onSubmit={sendOrderChat} className="flex gap-2">
              <input type="text" value={chatText} onChange={(e) => setChatText(e.target.value)} placeholder="Write message..." className="flex-1 px-3 py-2 rounded-xl border border-slate-300 text-xs" />
              <button type="submit" className="px-3.5 py-2 rounded-xl bg-blue-600 text-white">
                <Send className="w-4 h-4" />
              </button>
            </form>
          </div>
        </div>
      )}

      <DeleteAccountModal
        open={deleteOpen}
        role="runner"
        lang={lang}
        onClose={() => setDeleteOpen(false)}
        onDone={() => {
          setDeleteOpen(false);
          setUser(null);
          setStage('login');
        }}
      />

      {toast && (
        <div className="fixed bottom-20 md:bottom-6 left-1/2 -translate-x-1/2 z-50 px-4 py-2.5 rounded-2xl bg-slate-900 text-white text-xs font-extrabold shadow-xl">
          {toast}
        </div>
      )}
    </div>
  );
};

export default RunnerApp;
