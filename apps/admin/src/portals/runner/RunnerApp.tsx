import React, { useCallback, useEffect, useState } from 'react';
import {
  Banknote,
  Bike,
  ClipboardList,
  Compass,
  ExternalLink,
  Globe,
  Headphones,
  Landmark,
  Loader2,
  LogOut,
  MapPin,
  MessageSquare,
  Navigation,
  Phone,
  Power,
  Radar,
  RefreshCw,
  Send,
  Store,
  Truck,
  User,
  Wallet,
  X,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
  fetchDeliveryConfig,
  formatInr,
  getRoleLang,
  getRoleUser,
  hasRoleSession,
  hasSavedRoleLang,
  logoutRoleSession,
  MAX_DELIVERY_RADIUS_KM,
  reverseGeocodeCoords,
  setRoleLang,
  updateRoleUserCache,
  type OrderMessage,
  type OrderRecord,
  type PortalLang,
  type PortalUser,
  type ReturnRequestRecord,
  type RunnerFinances,
  type RunnerProfile,
  type SupportTicketItem,
} from '../shared/apiClient';
import {
  DeleteAccountModal,
  GB_BG_LIGHT,
  LanguageSelectionView,
  LegalFooter,
  NotificationBellButton,
  NotificationSheetModal,
  PartnerPendingApprovalView,
  PhoneOtpAuthView,
  SplashScreenView,
  StatusBadge,
  type NotificationItemData,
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
  initialStage?: 'auto' | 'splash' | 'language' | 'login' | 'dashboard';
}

export const RunnerApp: React.FC<RunnerAppProps> = ({ initialStage = 'auto' }) => {
  const [lang, setLang] = useState<PortalLang>(() => getRoleLang('runner'));
  const [user, setUser] = useState<PortalUser | null>(() =>
    hasRoleSession('runner') ? getRoleUser('runner') : null
  );

  const [stage, setStage] = useState<'splash' | 'language' | 'login' | 'app'>(() => {
    if (initialStage === 'splash') return 'splash';
    if (initialStage === 'language') return 'language';
    if (initialStage === 'login') return 'login';
    if (initialStage === 'dashboard') return 'app';
    return 'splash';
  });

  const [tab, setTab] = useState<RunnerTab>('missions');
  const [loading, setLoading] = useState(false);
  const [profile, setProfile] = useState<RunnerProfile | null>(null);
  const [profileMissing, setProfileMissing] = useState(false);
  const [editingRejected, setEditingRejected] = useState(false);
  const [liveRadiusKm, setLiveRadiusKm] = useState<number>(MAX_DELIVERY_RADIUS_KM);

  useEffect(() => {
    fetchDeliveryConfig('runner')
      .then((cfg) => {
        if (cfg?.default_delivery_radius_km) setLiveRadiusKm(cfg.default_delivery_radius_km);
      })
      .catch(() => null);
  }, []);

  const [jobs, setJobs] = useState<OrderRecord[]>([]);
  const [runnerReturns, setRunnerReturns] = useState<ReturnRequestRecord[]>([]);
  const [finances, setFinances] = useState<RunnerFinances | null>(null);
  const [tickets, setTickets] = useState<SupportTicketItem[]>([]);
  const [notifications, setNotifications] = useState<NotificationItemData[]>([]);
  const [notifOpen, setNotifOpen] = useState(false);

  // Active delivery state
  const [deliveryOtp, setDeliveryOtp] = useState('');
  const [collectionMode, setCollectionMode] = useState<'CASH' | 'ADMIN_QR'>('CASH');
  const [actionBusy, setActionBusy] = useState(false);
  const [returnOtpModal, setReturnOtpModal] = useState<{ ret: ReturnRequestRecord; action: 'PICKUP_COMPLETE' | 'EXCHANGE_DELIVERED' } | null>(null);
  const [returnOtpInput, setReturnOtpInput] = useState('');
  const [chatOrder, setChatOrder] = useState<OrderRecord | null>(null);
  const [chatMessages, setChatMessages] = useState<OrderMessage[]>([]);
  const [chatText, setChatText] = useState('');

  // Profile Editor Modals (preserving clean ListTile screen)
  const [areaModalOpen, setAreaModalOpen] = useState(false);
  const [vehicleModalOpen, setVehicleModalOpen] = useState(false);
  const [bankModalOpen, setBankModalOpen] = useState(false);
  const [supportModalOpen, setSupportModalOpen] = useState(false);
  const [logoutConfirmOpen, setLogoutConfirmOpen] = useState(false);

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

  useEffect(() => {
    const handleRevoked = (ev: Event) => {
      const detail = (ev as CustomEvent<{ role?: string }>).detail;
      if (detail?.role === 'runner') {
        setUser(null);
        setStage((curr) => (curr === 'splash' ? curr : 'login'));
      }
    };
    window.addEventListener('gb-session-revoked', handleRevoked);
    return () => window.removeEventListener('gb-session-revoked', handleRevoked);
  }, []);

  const finishSplash = useCallback(() => {
    if (hasRoleSession('runner')) {
      setStage('app');
    } else if (!hasSavedRoleLang('runner')) {
      setStage('language');
    } else {
      setStage('login');
    }
  }, []);

  const refreshRunnerState = useCallback(async () => {
    if (!hasRoleSession('runner')) return;
    setLoading(true);
    setErrorBanner(null);
    try {
      const [me, notifs] = await Promise.all([
        apiFetch<PortalUser>('runner', '/auth/me'),
        apiFetch<NotificationItemData[]>('runner', '/notifications').catch(() => []),
      ]);
      setUser(me);
      updateRoleUserCache('runner', me);
      setNotifications(Array.isArray(notifs) ? notifs : []);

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
          const [jobList, retList, fin, tks] = await Promise.all([
            apiFetch<OrderRecord[]>('runner', '/runner/jobs').catch(() => []),
            apiFetch<ReturnRequestRecord[]>('runner', '/runner/returns').catch(() => []),
            apiFetch<RunnerFinances>('runner', '/runner/finances').catch(() => null),
            apiFetch<SupportTicketItem[]>('runner', '/support/tickets').catch(() => []),
          ]);
          setJobs(Array.isArray(jobList) ? jobList : []);
          setRunnerReturns(Array.isArray(retList) ? retList : []);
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
      if (!hasRoleSession('runner')) {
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
    if (stage === 'app' && hasRoleSession('runner')) {
      void refreshRunnerState();
    }
  }, [stage, user?.id, refreshRunnerState]);

  // 10s Live GPS heartbeat while ON DUTY tab is open in browser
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

  const markAllNotificationsRead = async () => {
    setNotifications((prev) => prev.map((n) => ({ ...n, is_read: true })));
    try {
      await apiFetch('runner', '/notifications/mark-all-read', { method: 'POST' });
    } catch {
      // non-fatal
    }
  };

  const markSingleNotificationRead = async (id: string) => {
    setNotifications((prev) => prev.map((n) => (n.id === id ? { ...n, is_read: true } : n)));
    try {
      await apiFetch('runner', `/notifications/${encodeURIComponent(id)}/read`, { method: 'PATCH' });
    } catch {
      // non-fatal
    }
  };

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
      showToast(next ? (isHi ? 'आप अब ऑन ड्यूटी हैं ✓' : 'DUTY ON ✓') : isHi ? 'ड्यूटी बंद की गई' : 'DUTY OFF');
      void refreshRunnerState();
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Could not change duty status');
    }
  };

  const handleReturnAction = async (
    returnId: string,
    action: 'ACCEPT_PICKUP' | 'PICKUP_COMPLETE' | 'EXCHANGE_OUT_FOR_DELIVERY' | 'EXCHANGE_DELIVERED',
    otp?: string
  ) => {
    setActionBusy(true);
    try {
      await apiFetch('runner', `/runner/returns/${returnId}/action`, {
        method: 'POST',
        body: JSON.stringify({ action, ...(otp ? { otp } : {}) }),
      });
      setReturnOtpModal(null);
      setReturnOtpInput('');
      showToast(isHi ? `रिटर्न स्थिति अपडेट (${action}) ✓` : `Return mission updated (${action}) ✓`);
      await refreshRunnerState();
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Return action failed');
    } finally {
      setActionBusy(false);
    }
  };

  const handleJobAction = async (
    orderId: string,
    action: 'ACCEPT' | 'PICKUP' | 'OUT_FOR_DELIVERY' | 'DELIVER',
    extra?: { delivery_otp?: string; cash_collected?: boolean; collection_mode?: 'CASH' | 'ADMIN_QR' }
  ) => {
    setActionBusy(true);
    try {
      await apiFetch('runner', `/runner/jobs/${orderId}/action`, {
        method: 'POST',
        body: JSON.stringify({ action, ...extra }),
      });
      if (action === 'ACCEPT') setTab('active');
      if (action === 'DELIVER') {
        setDeliveryOtp('');
        setCollectionMode('CASH');
      }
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

  // Boot Stages matching Android 1:1 (runner_splash.png -> runner_lang.png -> runner_phone.png)
  if (stage === 'splash') {
    return <SplashScreenView role="runner" onFinish={finishSplash} />;
  }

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

  if (stage === 'login' || !user) {
    return (
      <PhoneOtpAuthView
        role="runner"
        lang={lang}
        onToggleLang={toggleLanguage}
        onBackToLanguage={() => setStage('language')}
        onAuthenticated={(res) => {
          setUser(res.user);
          setStage('app');
        }}
      />
    );
  }

  // Initial Loading Spinner
  if (loading && !profile && !profileMissing) {
    return (
      <div className="min-h-screen bg-[#F8F9FA] flex flex-col items-center justify-center gap-3 p-4">
        <Loader2 className="w-8 h-8 animate-spin text-[#0C8346]" />
        <p className="text-xs font-bold text-[#4B5563]">
          {isHi ? 'गाँव मित्र लोड हो रहा है...' : 'Loading Gaon Mitra...'}
        </p>
      </div>
    );
  }

  // Onboarding Wizard
  const needsOnboarding = profileMissing || !profile || !profile.onboarding_submitted || editingRejected;
  if (needsOnboarding) {
    return (
      <RunnerOnboardingWizard
        lang={lang}
        user={user}
        existingProfile={profile}
        onSignOut={async () => {
          await logoutRoleSession('runner');
          setUser(null);
          setStage('login');
        }}
        onCompleted={(created, updatedUser) => {
          setProfile(created);
          setProfileMissing(false);
          setEditingRejected(false);
          if (updatedUser) setUser(updatedUser);
          showToast(isHi ? 'रनर आवेदन जमा हुआ ✓' : 'Registration Submitted Successfully ✓');
        }}
      />
    );
  }

  // Pending / Rejected / Suspended Approval Screen
  const isSuspended = user.is_active === false || Boolean(profile.is_suspended);
  const isRejected = Boolean(profile.rejection_reason?.trim());
  if (!profile.is_approved || isSuspended) {
    const identityText = profile.aadhaar_verified
      ? isHi
        ? 'आधार QR सत्यापित'
        : 'Aadhaar QR Verified'
      : profile.manual_kyc_submitted || user.manual_kyc_submitted
      ? isHi
        ? 'मैनुअल KYC सबमिट'
        : 'Manual KYC Submitted'
      : profile.kyc_status || 'Pending Review';

    const statusText = isSuspended
      ? isHi
        ? 'अकाउंट रोका गया'
        : 'Account Suspended'
      : isRejected
      ? isHi
        ? 'सुधार की ज़रूरत'
        : 'Revision Required'
      : isHi
      ? 'एडमिन जाँच बाकी है'
      : 'Pending Admin Review';

    return (
      <>
        <PartnerPendingApprovalView
          role="runner"
          lang={lang}
          isSuspended={isSuspended}
          isRejected={isRejected}
          rejectionReason={profile.rejection_reason}
          summaryTitle={isHi ? 'भेजी गई जानकारी:' : 'Submitted Partner Summary:'}
          summaryRows={[
            { label: isHi ? 'पक्का नाम' : 'Partner Name', value: profile.verified_identity_name || profile.full_name || user.name || '-' },
            { label: isHi ? 'गाड़ी का प्रकार' : 'Vehicle Type', value: `${profile.vehicle_type}${profile.vehicle_number ? ` (${profile.vehicle_number})` : ''}` },
            { label: isHi ? 'डिलीवरी इलाका' : 'Delivery Zone', value: `${profile.service_area_village || 'Local Hub'} (${profile.service_radius_km || 8} km)` },
            { label: isHi ? 'पहचान जाँच' : 'Identity Status', value: identityText },
            { label: isHi ? 'पेआउट खाता' : 'Payout Account', value: profile.payout_account_summary || profile.upi_id || 'Configured' },
            { label: isHi ? 'मंज़ूरी की स्थिति' : 'Approval Status', value: statusText, highlight: true },
          ]}
          onToggleLang={toggleLanguage}
          onRefresh={refreshRunnerState}
          onEditResubmit={isRejected ? () => setEditingRejected(true) : undefined}
          onOpenDeleteAccount={() => setDeleteOpen(true)}
          onSignOut={async () => {
            await logoutRoleSession('runner');
            setUser(null);
            setStage('login');
          }}
        />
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
      </>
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
  const unreadCount = notifications.filter((n) => !n.is_read).length;

  const isPickupPhase = activeMission
    ? ['RUNNER_ASSIGNED', 'PACKED'].includes((activeMission.status || '').toUpperCase())
    : false;

  return (
    <div style={{ backgroundColor: GB_BG_LIGHT }} className="min-h-screen text-[#111827] flex flex-col md:flex-row pb-16 md:pb-0">
      {/* Persistent Desktop / Tablet Sidebar */}
      <aside className="hidden md:flex md:flex-col md:w-64 lg:w-72 shrink-0 bg-white border-r border-[#E5E7EB] sticky top-0 h-screen">
        <div className="p-5 border-b border-[#E5E7EB] flex items-center gap-3">
          <div className="w-11 h-11 rounded-2xl bg-[#1E3A8A] text-white flex items-center justify-center shadow-xs shrink-0">
            <Truck className="w-6 h-6" />
          </div>
          <div className="min-w-0">
            <div className="text-[15px] font-black text-[#111827] truncate">
              {profile.full_name || user.name || (isHi ? 'गाँव मित्र' : 'Gaon Mitra')}
            </div>
            <div className="text-[11px] font-semibold text-[#4B5563] truncate">
              {profile.service_area_village
                ? `${profile.service_area_village}${profile.service_area_district ? `, ${profile.service_area_district}` : ''}`
                : isHi
                ? 'चालू डिलीवरी इलाका'
                : '8 km Delivery Zone'}
            </div>
          </div>
        </div>

        <nav className="flex-1 p-3.5 space-y-1.5">
          {[
            {
              id: 'missions' as const,
              label: isHi ? 'नए डिलीवरी काम' : 'Missions',
              Icon: Compass,
              badge: availableJobs.length,
            },
            {
              id: 'active' as const,
              label: isHi ? 'चलती डिलीवरी' : 'Active Run',
              Icon: Navigation,
              badge: activeMission ? 1 : 0,
            },
            { id: 'ledger' as const, label: isHi ? 'कमाई और हिसाब' : 'Earnings Ledger', Icon: Wallet },
            { id: 'profile' as const, label: isHi ? 'मेरी प्रोफ़ाइल' : 'Partner Profile', Icon: User },
          ].map((item) => {
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setTab(item.id)}
                className={`w-full px-3.5 py-2.5 rounded-xl flex items-center justify-between gap-2 text-left ${
                  active
                    ? 'bg-[#1E3A8A]/10 text-[#1E3A8A] font-extrabold'
                    : 'text-[#4B5563] hover:bg-slate-50 hover:text-[#111827] font-bold'
                }`}
              >
                <span className="flex items-center gap-2.5 text-sm truncate">
                  <item.Icon className="w-4 h-4 shrink-0" />
                  <span className="truncate">{item.label}</span>
                </span>
                {item.badge != null && item.badge > 0 && (
                  <span
                    className={`px-2 py-0.5 rounded-full text-[10.5px] font-extrabold ${
                      active ? 'bg-[#1E3A8A] text-white' : 'bg-[#F3F4F6] text-[#111827]'
                    }`}
                  >
                    {item.badge}
                  </span>
                )}
              </button>
            );
          })}
        </nav>

        <div className="p-4 border-t border-[#E5E7EB] space-y-3 bg-[#F8F9FA]">
          <div className="p-3 rounded-xl bg-white border border-[#E5E7EB] flex items-center justify-between gap-2">
            <div>
              <div className="text-[11px] font-bold text-[#4B5563]">{isHi ? 'कमाई हिस्सा' : 'Runner Share'}</div>
              <div className="text-xs font-black text-[#1E3A8A]">
                {isHi ? 'डिलीवरी शुल्क का 80%' : '80% Delivery Fee'}
              </div>
            </div>
            <Banknote className="w-5 h-5 text-[#1E3A8A] shrink-0" />
          </div>
          <div className="flex items-center justify-between gap-2">
            <button
              type="button"
              onClick={toggleLanguage}
              className="flex-1 py-2 px-3 rounded-xl border border-[#E5E7EB] bg-white hover:bg-slate-50 text-xs font-bold text-[#111827] flex items-center justify-center gap-1.5"
            >
              <Globe className="w-3.5 h-3.5 text-[#1E3A8A]" />
              {isHi ? 'English' : 'हिंदी'}
            </button>
            <button
              type="button"
              onClick={() => setLogoutConfirmOpen(true)}
              className="py-2 px-3 rounded-xl border border-red-200 bg-white hover:bg-red-50 text-xs font-bold text-[#DC2626]"
              title={isHi ? 'लॉगआउट' : 'Logout'}
            >
              <LogOut className="w-4 h-4" />
            </button>
          </div>
        </div>
      </aside>

      {/* Right Main Workspace */}
      <div className="flex-1 min-w-0 flex flex-col">
        {/* Desktop Header */}
        <header className="hidden md:flex sticky top-0 z-30 bg-white border-b border-[#E5E7EB] h-16 px-6 lg:px-8 items-center justify-between gap-4">
          <h1 className="text-lg font-black text-[#111827] truncate">
            {tab === 'missions'
              ? isHi
                ? 'डिलीवरी मिशन डैशबोर्ड'
                : 'Delivery Missions Dashboard'
              : tab === 'active'
              ? isHi
                ? 'चलती डिलीवरी और रास्ता'
                : 'Active Delivery & Route'
              : tab === 'ledger'
              ? isHi
                ? 'डिलीवरी साथी बहीखाता'
                : 'Delivery Partner Ledger'
              : isHi
              ? 'साथी प्रोफ़ाइल और क्षेत्र'
              : 'Partner Profile & Settings'}
          </h1>

          <div className="flex items-center gap-2.5 shrink-0">
            <button
              type="button"
              onClick={() => void refreshRunnerState()}
              className="px-3 py-1.5 rounded-xl border border-[#E5E7EB] hover:bg-slate-50 text-xs font-bold text-[#111827] flex items-center gap-1.5"
            >
              <RefreshCw className="w-3.5 h-3.5 text-[#1E3A8A]" />
              {isHi ? 'रीफ्रेश' : 'Refresh'}
            </button>

            <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} />

            <button
              type="button"
              onClick={() => void handleToggleDuty()}
              className="flex items-center gap-2 pl-3 pr-2 py-1.5 rounded-full border border-[#E5E7EB] bg-white hover:bg-slate-50"
            >
              <span className="text-xs font-extrabold" style={{ color: profile.is_online ? '#16A34A' : '#4B5563' }}>
                {profile.is_online ? (isHi ? 'ड्यूटी चालू' : 'DUTY ON') : isHi ? 'ड्यूटी बंद' : 'DUTY OFF'}
              </span>
              <span className={`w-9 h-5 rounded-full relative transition ${profile.is_online ? 'bg-[#16A34A]' : 'bg-slate-300'}`}>
                <span
                  className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${
                    profile.is_online ? 'right-0.5' : 'left-0.5'
                  }`}
                />
              </span>
            </button>
          </div>
        </header>

        {/* Mobile AppBar */}
        <header className="md:hidden sticky top-0 z-30 bg-white border-b border-[#E5E7EB]">
          <div className="max-w-5xl mx-auto px-4 py-2.5 flex items-center justify-between gap-2.5">
            <div className="min-w-0">
              <h1 className="text-[16px] font-extrabold text-[#111827] truncate">
                {isHi ? 'गाँव बाज़ार डिलीवरी साथी' : 'GaonBazaar Runner Partner'}
              </h1>
              <p className="text-[11px] text-[#4B5563] truncate">
                {profile.service_area_village
                  ? `${profile.service_area_village}, ${profile.service_area_district || ''}`
                  : isHi
                  ? 'चालू डिलीवरी इलाका'
                  : 'Active Delivery Zone'}
              </p>
            </div>
            <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} />
          </div>
        </header>

        <main className="max-w-[1440px] w-full mx-auto flex-1 md:px-6 lg:px-8 md:py-5">
          {errorBanner && (
            <div className="m-4 md:mx-0 md:mt-0 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-[#DC2626] flex justify-between">
              <span>{errorBanner}</span>
              <button type="button" onClick={() => void refreshRunnerState()} className="underline font-bold">
                Retry
              </button>
            </div>
          )}

          {/* TAB 1: MISSIONS */}
          {tab === 'missions' && (
            <div className="p-4 md:p-0 space-y-5">
              {/* Top Hero Split Row */}
              <div className="lg:grid lg:grid-cols-12 lg:gap-4 items-stretch space-y-3 lg:space-y-0">
                {/* Massive Duty ON/OFF Gradient Header */}
                <div
                  style={{
                    background: profile.is_online
                      ? 'linear-gradient(135deg, #1B5E20 0%, #2E7D32 100%)'
                      : 'linear-gradient(135deg, #374151 0%, #1F2937 100%)',
                  }}
                  className="lg:col-span-7 rounded-2xl p-4 sm:p-5 text-white shadow-md flex items-center justify-between gap-3"
                >
                  <div className="flex items-center gap-3.5 min-w-0">
                    <div className="w-12 h-12 rounded-full bg-white/20 flex items-center justify-center shrink-0">
                      <Power className="w-7 h-7 text-white" />
                    </div>
                    <div className="min-w-0">
                      <div className="text-[17px] font-black">
                        {profile.is_online ? (isHi ? 'ड्यूटी चालू' : 'DUTY ON') : isHi ? 'ड्यूटी बंद' : 'DUTY OFF'}
                      </div>
                      <div className="text-xs text-white/75 truncate">
                        {profile.is_online
                          ? isHi
                            ? '10s लाइव GPS लोकेशन चालू है (टैब खुला रखें)'
                            : '10s Live GPS Active (keep browser tab open)'
                          : isHi
                          ? 'ऑर्डर प्राप्त करने के लिए चालू करें'
                          : 'Toggle to receive nearby orders'}
                      </div>
                    </div>
                  </div>

                  <button
                    type="button"
                    onClick={() => void handleToggleDuty()}
                    aria-label="Toggle Duty"
                    className={`w-12 h-7 rounded-full relative transition shrink-0 ${
                      profile.is_online ? 'bg-white/30' : 'bg-white/15'
                    }`}
                  >
                    <span
                      className={`absolute top-0.5 w-6 h-6 rounded-full shadow transition ${
                        profile.is_online ? 'right-0.5 bg-lime-300' : 'left-0.5 bg-slate-300'
                      }`}
                    />
                  </button>
                </div>

                {/* 2 Metric Tiles */}
                <div className="lg:col-span-5 grid grid-cols-2 gap-3">
                  <div className="p-4 rounded-[14px] bg-white lg:bg-[#0C8346]/8 border border-[#0C8346]/25 flex flex-col justify-center">
                    <div className="text-xs font-semibold text-[#4B5563]">
                      {isHi ? 'आज की कमाई' : "Today's Earnings"}
                    </div>
                    <div className="text-xl lg:text-2xl font-black text-[#0C8346] mt-1">
                      {formatInr(finances?.today_earnings ?? profile.today_earnings)}
                    </div>
                  </div>

                  <div className="p-4 rounded-[14px] bg-amber-50 border border-amber-200 flex flex-col justify-center">
                    <div className="text-xs font-semibold text-amber-800">
                      {isHi ? 'हाथ में COD नकद' : 'Cash in Hand (COD)'}
                    </div>
                    <div className="text-xl lg:text-2xl font-black text-amber-900 mt-1">
                      {formatInr(finances?.cash_collected_to_remit ?? profile.cash_to_remit)}
                    </div>
                  </div>
                </div>
              </div>

            {activeMission && (
              <div className="p-4 rounded-xl bg-teal-50 border-2 border-teal-300 flex flex-wrap items-center justify-between gap-3">
                <div>
                  <div className="text-xs font-extrabold text-teal-900">
                    {isHi ? 'आपका एक सक्रिय ऑर्डर चल रहा है' : 'You have an active delivery run'}
                  </div>
                  <div className="text-xs text-teal-700">
                    #{activeMission.order_id || activeMission.id.slice(0, 8)} • {activeMission.store_name} → {activeMission.delivery_village}
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => setTab('active')}
                  className="px-4 py-2 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                >
                  {isHi ? 'लाइव डिलीवरी खोलें →' : 'Open Active Run →'}
                </button>
              </div>
            )}

            {/* Open Missions List */}
            <div className="space-y-3">
              <div className="flex items-center justify-between">
                <h2 className="text-[15px] font-extrabold text-[#111827]">
                  {isHi ? `उपलब्ध डिलीवरी मिशन (${availableJobs.length})` : `Available Delivery Missions (${availableJobs.length})`}
                </h2>
                <button
                  type="button"
                  onClick={() => void refreshRunnerState()}
                  className="text-xs font-bold text-[#0C8346] flex items-center gap-1 hover:underline"
                >
                  <RefreshCw className="w-3.5 h-3.5" />
                  {isHi ? 'रीफ्रेश' : 'Refresh'}
                </button>
              </div>

              {availableJobs.length === 0 ? (
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center space-y-2">
                  <Truck className="w-10 h-10 text-[#0C8346] mx-auto" />
                  <p className="text-sm font-bold text-[#111827]">
                    {profile.is_online
                      ? isHi
                        ? 'अभी आपके 8 किमी क्षेत्र में कोई नया ऑर्डर उपलब्ध नहीं है।'
                        : 'No pending delivery missions in your 8 km zone right now.'
                      : isHi
                      ? 'मिशन स्वीकार करने के लिए ऊपर "ड्यूटी चालू" करें।'
                      : 'Turn DUTY ON above to receive & accept nearby delivery missions.'}
                  </p>
                </div>
              ) : (
                <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-3.5">
                  {availableJobs.map((job) => {
                    const runnerPay = job.runner_payout ?? Math.round((job.delivery_fee || 15) * 0.8);
                    const hasSerial = (job.items || []).some((it) => Boolean(it.device_serial_masked));
                    return (
                      <div key={job.id} className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 space-y-3">
                        <div className="flex items-start justify-between gap-2">
                          <div>
                            <div className="text-sm font-extrabold text-[#111827]">{job.store_name}</div>
                            <div className="text-xs text-[#4B5563]">
                              {job.store_address || 'Pickup Store'} → <strong>{job.delivery_village || 'Customer'}</strong>
                            </div>
                          </div>
                          <span className="px-2.5 py-1 rounded-lg bg-[#0C8346]/10 text-[#0C8346] text-xs font-extrabold">
                            Earn {formatInr(runnerPay)}
                          </span>
                        </div>
                        <div className="flex flex-wrap gap-2 text-[11px] font-bold text-[#4B5563]">
                          <StatusBadge status={job.status} />
                          {job.food_prep_status && (
                            <span className="px-2 py-0.5 rounded bg-orange-50 text-orange-800 border border-orange-200">
                              Kitchen: {job.food_prep_status}
                              {job.estimated_prep_minutes ? ` (~${job.estimated_prep_minutes}m)` : ''}
                            </span>
                          )}
                          {hasSerial && (
                            <span className="px-2 py-0.5 rounded bg-indigo-50 text-indigo-800 border border-indigo-200">
                              {isHi ? 'सीरियल बॉक्स — सील जांचें' : 'Serial Item — Verify Seal'}
                            </span>
                          )}
                          {job.distance_km != null && <span className="px-2 py-0.5 rounded bg-[#F8F9FA]">{job.distance_km.toFixed(1)} km</span>}
                          <span className="px-2 py-0.5 rounded bg-[#F8F9FA]">
                            {job.payment_method === 'COD' ? `Collect COD ${formatInr(job.total_amount)}` : 'Prepaid Online ✓'}
                          </span>
                        </div>
                        <button
                          type="button"
                          disabled={actionBusy || !profile.is_online}
                          onClick={() => void handleJobAction(job.id, 'ACCEPT')}
                          className="w-full py-2.5 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] disabled:opacity-50 text-white text-xs font-bold"
                        >
                          {!profile.is_online
                            ? isHi
                              ? 'पहले ड्यूटी चालू करें'
                              : 'Turn DUTY ON to Accept'
                            : isHi
                            ? 'डिलीवरी ऑर्डर लें'
                            : 'Accept Delivery Mission'}
                        </button>
                      </div>
                    );
                  })}
                </div>
              )}
            </div>

            {/* Return Pickups & Exchanges Section */}
            {runnerReturns.length > 0 && (
              <div className="space-y-3 pt-2">
                <h2 className="text-[15px] font-extrabold text-[#111827]">
                  {isHi ? `रिटर्न पिकअप व एक्सचेंज (${runnerReturns.length})` : `Return Pickups & Exchanges (${runnerReturns.length})`}
                </h2>
                <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-3.5">
                  {runnerReturns.map((ret) => {
                    const st = (ret.status || '').toUpperCase();
                    const isEx = (ret.request_type || '').toUpperCase() === 'EXCHANGE' || (ret.request_type || '').toUpperCase() === 'REPLACEMENT';
                    const needsAccept = st === 'PICKUP_ASSIGNED' && !ret.runner_id && !ret.no_pickup_required;
                    const canPickupOtp = st === 'PICKUP_ASSIGNED' && !ret.no_pickup_required;
                    const canStartEx = isEx && st === 'PICKED_UP';
                    const canDeliverEx = isEx && st === 'EXCHANGE_OUT_FOR_DELIVERY';
                    return (
                      <div key={ret.id} className="bg-white rounded-[12px] border border-amber-300 p-4 space-y-2.5 shadow-2xs">
                        <div className="flex items-start justify-between gap-2">
                          <div>
                            <div className="text-sm font-extrabold text-[#111827]">
                              {ret.request_type} • #{ret.order_id.slice(0, 8)}
                            </div>
                            <div className="text-xs text-[#4B5563]">
                              {ret.store_name || 'Partner Store'} • {ret.reason}
                              {ret.requested_size ? ` (${ret.requested_size})` : ''}
                            </div>
                          </div>
                          <StatusBadge status={ret.status} lang={lang} />
                        </div>
                        {(ret.runner_compensation_amount || 0) > 0 && (
                          <div className="text-[11px] font-bold text-[#0C8346]">
                            {isHi ? `रिवर्स/एक्सचेंज शुल्क: +${formatInr(ret.runner_compensation_amount)}` : `Return/Exchange Fee: +${formatInr(ret.runner_compensation_amount)}`}
                          </div>
                        )}
                        <div className="flex flex-wrap gap-2">
                          {needsAccept && (
                            <button
                              type="button"
                              disabled={actionBusy}
                              onClick={() => void handleReturnAction(ret.id, 'ACCEPT_PICKUP')}
                              className="flex-1 py-2 px-3 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                            >
                              {isHi ? 'पिकअप स्वीकार करें' : 'Accept Return Pickup'}
                            </button>
                          )}
                          {canPickupOtp && (
                            <button
                              type="button"
                              disabled={actionBusy}
                              onClick={() => {
                                setReturnOtpInput('');
                                setReturnOtpModal({ ret, action: 'PICKUP_COMPLETE' });
                              }}
                              className="flex-1 py-2 px-3 rounded-[10px] bg-amber-600 text-white text-xs font-bold"
                            >
                              {isHi ? 'रिटर्न पिकअप OTP दर्ज करें' : 'Complete Pickup (OTP)'}
                            </button>
                          )}
                          {canStartEx && (
                            <button
                              type="button"
                              disabled={actionBusy}
                              onClick={() => void handleReturnAction(ret.id, 'EXCHANGE_OUT_FOR_DELIVERY')}
                              className="flex-1 py-2 px-3 rounded-[10px] bg-indigo-700 text-white text-xs font-bold"
                            >
                              {isHi ? 'एक्सचेंज डिलीवरी शुरू करें' : 'Start Exchange Delivery'}
                            </button>
                          )}
                          {canDeliverEx && (
                            <button
                              type="button"
                              disabled={actionBusy}
                              onClick={() => {
                                setReturnOtpInput('');
                                setReturnOtpModal({ ret, action: 'EXCHANGE_DELIVERED' });
                              }}
                              className="flex-1 py-2 px-3 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                            >
                              {isHi ? 'एक्सचेंज डिलीवरी OTP' : 'Complete Exchange (OTP)'}
                            </button>
                          )}
                        </div>
                      </div>
                    );
                  })}
                </div>
              </div>
            )}
          </div>
        )}

        {/* TAB 2: ACTIVE RUN */}
        {tab === 'active' && (
          <div className="max-w-6xl mx-auto p-4 md:p-0 space-y-4">
            {!activeMission ? (
              <div className="bg-white rounded-2xl border border-[#E5E7EB] p-10 text-center space-y-3 max-w-lg mx-auto">
                <Truck className="w-12 h-12 text-[#9CA3AF] mx-auto" />
                <div className="text-base font-bold text-[#111827]">
                  {isHi ? 'कोई सक्रिय डिलीवरी नहीं है' : 'No Active Delivery in Progress'}
                </div>
                <p className="text-xs text-[#4B5563]">
                  {isHi ? 'मिशन टैब में उपलब्ध ऑर्डरों को स्वीकार करके डिलीवरी शुरू करें।' : 'Accept an order from the Missions tab to begin active run.'}
                </p>
                <button
                  type="button"
                  onClick={() => setTab('missions')}
                  className="px-5 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                >
                  {isHi ? 'मिशन देखें' : 'Browse Open Missions'}
                </button>
              </div>
            ) : (
              <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start space-y-3.5 lg:space-y-0">
                <div className="lg:col-span-7 space-y-3.5">
                  {/* Indigo / Teal Phase Banner */}
                  <div
                    className={`p-3.5 rounded-[12px] border flex items-center gap-3 ${
                      isPickupPhase ? 'bg-indigo-50 border-indigo-400' : 'bg-teal-50 border-teal-500'
                    }`}
                  >
                    {isPickupPhase ? (
                      <Store className="w-6 h-6 text-indigo-700 shrink-0" />
                    ) : (
                      <MapPin className="w-6 h-6 text-teal-700 shrink-0" />
                    )}
                    <div className="min-w-0 flex-1">
                      <div className={`text-sm font-bold ${isPickupPhase ? 'text-indigo-900' : 'text-teal-900'}`}>
                        {isPickupPhase
                          ? isHi
                            ? 'पहला काम: दुकान से सामान उठाएं'
                            : 'Phase 1: Pickup from Store'
                          : isHi
                          ? 'दूसरा काम: ग्राहक को डिलीवरी करें'
                          : 'Phase 2: Customer Delivery'}
                      </div>
                      <div className="text-[11px] text-[#4B5563]">
                        {isPickupPhase
                          ? isHi
                            ? 'दुकानदार से सामान लेकर 4 अंकों का हैंडओवर कोड बताएं'
                            : 'Reach vendor and provide 4-digit handover code'
                          : isHi
                          ? 'ग्राहक के घर पहुँचकर उनसे 4 अंकों का OTP पूछें'
                          : 'Reach customer coordinates and verify delivery OTP'}
                      </div>
                    </div>
                    <div className="px-2.5 py-1 rounded-lg bg-white border border-[#E5E7EB] text-center shrink-0">
                      <div className="text-[9.5px] font-bold text-[#4B5563]">{isHi ? 'हैंडओवर कोड' : 'Handover'}</div>
                      <div className="text-sm font-black tracking-widest text-[#111827]">{handoverCode}</div>
                    </div>
                  </div>

                  {/* Live Route Map */}
                  {activeRoutePoints.length > 0 && (
                    <LeafletMap
                      center={[activeRoutePoints[0].lat, activeRoutePoints[0].lng]}
                      points={activeRoutePoints}
                      connectRoute={activeRoutePoints.length >= 2}
                      className="h-52 lg:h-80 w-full rounded-[12px] overflow-hidden border border-[#E5E7EB]"
                    />
                  )}

                  {/* Store Pickup & Customer Dropoff Cards */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 space-y-1.5 text-xs">
                      <div className="font-bold text-[#4B5563]">{isHi ? 'दुकान की जानकारी (Pickup):' : 'Pickup Store Details:'}</div>
                      <div className="text-sm font-extrabold text-[#111827]">{activeMission.store_name}</div>
                      <div className="text-[#4B5563]">{activeMission.store_address || 'Local Store'}</div>
                      {activeMission.food_prep_status && (
                        <div className="text-[11px] font-bold text-orange-800 bg-orange-50 px-2 py-0.5 rounded inline-block">
                          Kitchen: {activeMission.food_prep_status}
                          {activeMission.estimated_prep_minutes ? ` (~${activeMission.estimated_prep_minutes}m)` : ''}
                        </div>
                      )}
                      {(activeMission.items || []).some((it) => Boolean(it.device_serial_masked)) && (
                        <div className="text-[11px] font-bold text-indigo-800 bg-indigo-50 px-2 py-0.5 rounded">
                          {isHi ? 'सीरियल-ट्रैक्ड बॉक्स (सील जांचें):' : 'Serial Items:'}{' '}
                          {(activeMission.items || []).map((i) => i.device_serial_masked).filter(Boolean).join(', ')}
                        </div>
                      )}
                      {activeMission.store_phone && (
                        <a href={`tel:${activeMission.store_phone}`} className="inline-flex items-center gap-1 font-bold text-[#0C8346]">
                          <Phone className="w-3.5 h-3.5" /> {activeMission.store_phone}
                        </a>
                      )}
                    </div>

                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 space-y-2 text-xs">
                      <div className="flex items-start justify-between gap-2">
                        <span className="font-bold text-[#4B5563]">{isHi ? 'ग्राहक का पता (Dropoff):' : 'Customer Dropoff:'}</span>
                        <span
                          id="order-payment-badge"
                          className={`px-2 py-0.5 rounded-full text-[10px] font-bold break-words whitespace-normal text-right ${
                            activeMission.payment_method === 'COD'
                              ? 'bg-amber-100 text-amber-900'
                              : 'bg-emerald-100 text-emerald-900'
                          }`}
                        >
                          {activeMission.payment_method === 'COD' ? `COD ${formatInr(activeMission.total_amount)}` : 'PAID ONLINE'}
                        </span>
                      </div>
                      <div className="text-sm font-extrabold text-[#111827]">{activeMission.customer_name || 'Customer'}</div>
                      <div id="order-customer-address" className="text-[#4B5563] break-words">
                        {activeMission.delivery_address}
                      </div>
                    </div>
                  </div>
                </div>

                {/* Delivery Phase Actions (Right Column on Desktop) */}
                <div className="lg:col-span-5 bg-white rounded-[12px] border border-[#E5E7EB] p-4 sm:p-5 space-y-3 lg:sticky lg:top-20 shadow-2xs">
                  {activeMission.status === 'RUNNER_ASSIGNED' && (
                    <button
                      id="btn-confirm-pickup"
                      type="button"
                      disabled={actionBusy}
                      onClick={() => void handleJobAction(activeMission.id, 'PICKUP')}
                      className="w-full min-h-[48px] py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold"
                    >
                      {isHi ? 'दुकान से सामान उठाया (Mark Picked Up)' : 'Confirm Store Pickup'}
                    </button>
                  )}

                  {activeMission.status === 'PICKED_UP' && (
                    <button
                      type="button"
                      disabled={actionBusy}
                      onClick={() => void handleJobAction(activeMission.id, 'OUT_FOR_DELIVERY')}
                      className="w-full min-h-[48px] py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold"
                    >
                      {isHi ? 'डिलीवरी के लिए निकलें (Out for Delivery)' : 'Start Delivery Ride'}
                    </button>
                  )}

                  {activeMission.status === 'OUT_FOR_DELIVERY' && (
                    <div className="space-y-3">
                      {activeMission.payment_method === 'COD' && (
                        <div className="space-y-2">
                          <div className="text-xs font-bold text-[#111827]">
                            {isHi ? 'COD भुगतान संग्रह माध्यम चुनें:' : 'Select COD collection mode:'}
                          </div>
                          <label
                            className={`flex items-start gap-2.5 p-3 rounded-xl border text-xs font-bold cursor-pointer ${
                              collectionMode === 'CASH'
                                ? 'bg-amber-50 border-amber-400 text-amber-950'
                                : 'bg-white border-gray-200 text-gray-700'
                            }`}
                          >
                            <input
                              type="radio"
                              name="runner-cod-collection-mode"
                              checked={collectionMode === 'CASH'}
                              onChange={() => setCollectionMode('CASH')}
                              className="mt-0.5 accent-amber-600"
                            />
                            <span>
                              {isHi
                                ? `ग्राहक से नकद ${formatInr(activeMission.total_amount)} (Cash COD) लिया`
                                : `Collected Cash ${formatInr(activeMission.total_amount)} from Customer (COD)`}
                            </span>
                          </label>
                          <label
                            className={`flex items-start gap-2.5 p-3 rounded-xl border text-xs font-bold cursor-pointer ${
                              collectionMode === 'ADMIN_QR'
                                ? 'bg-emerald-50 border-emerald-500 text-emerald-950'
                                : 'bg-white border-gray-200 text-gray-700'
                            }`}
                          >
                            <input
                              type="radio"
                              name="runner-cod-collection-mode"
                              checked={collectionMode === 'ADMIN_QR'}
                              onChange={() => setCollectionMode('ADMIN_QR')}
                              className="mt-0.5 accent-emerald-600"
                            />
                            <span>
                              {isHi
                                ? `ग्राहक ने Admin QR / UPI से ${formatInr(activeMission.total_amount)} भुगतान किया (डिजिटल COD)`
                                : `Customer Paid via Admin QR ${formatInr(activeMission.total_amount)} (Digital COD — ₹0 cash in hand)`}
                            </span>
                          </label>
                        </div>
                      )}

                      <div>
                        <label className="block text-xs font-bold text-[#111827] mb-1">
                          {isHi ? 'ग्राहक से 4 अंकों का डिलीवरी OTP पूछें *' : 'Enter 4-Digit Customer Delivery OTP *'}
                        </label>
                        <input
                          id="cust-delivery-otp"
                          type="tel"
                          inputMode="numeric"
                          maxLength={4}
                          value={deliveryOtp}
                          onChange={(e) => setDeliveryOtp(e.target.value.replace(/\D/g, '').slice(0, 4))}
                          placeholder="4-digit OTP"
                          className="w-full min-h-[52px] px-4 py-2.5 rounded-[10px] border border-[#E5E7EB] text-center text-lg font-black tracking-[0.3em] outline-none focus:border-[#0C8346]"
                        />
                      </div>

                      <button
                        id="btn-complete-delivery"
                        type="button"
                        disabled={actionBusy || deliveryOtp.length < 4}
                        onClick={() =>
                          void handleJobAction(activeMission.id, 'DELIVER', {
                            delivery_otp: deliveryOtp,
                            cash_collected: activeMission.payment_method === 'COD' ? collectionMode === 'CASH' : undefined,
                            collection_mode: activeMission.payment_method === 'COD' ? collectionMode : undefined,
                          })
                        }
                        className="w-full min-h-[48px] py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] disabled:opacity-50 text-white text-sm font-bold"
                      >
                        {isHi ? 'OTP जाँचें और डिलीवरी पूरी करें' : 'Verify OTP & Complete Delivery'}
                      </button>
                    </div>
                  )}

                  <div className="flex flex-col gap-y-3 w-full pt-1">
                    {activeMission.delivery_latitude != null && activeMission.delivery_longitude != null && (
                      <a
                        id="btn-navigate-customer"
                        href={`https://www.google.com/maps/dir/?api=1&destination=${activeMission.delivery_latitude},${activeMission.delivery_longitude}`}
                        target="_blank"
                        rel="noopener noreferrer"
                        className="w-full min-h-[48px] py-2.5 rounded-[10px] border border-blue-200 bg-blue-50 text-xs font-bold text-[#1E3A8A] flex items-center justify-center gap-1.5 hover:bg-blue-100"
                      >
                        <ExternalLink className="w-4 h-4" />
                        {isHi ? 'ग्राहक के पते पर नेविगेट करें' : 'Navigate to Customer'}
                      </a>
                    )}
                    <button
                      type="button"
                      onClick={() => void openOrderChat(activeMission)}
                      className="w-full min-h-[48px] py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold text-[#111827] flex items-center justify-center gap-1.5 hover:bg-slate-50"
                    >
                      <MessageSquare className="w-4 h-4 text-[#0C8346]" />
                      {isHi ? 'ग्राहक / दुकानदार से चैट करें' : 'Open Order Chat'}
                    </button>
                    {activeMission.customer_phone && (
                      <a
                        id="cust-phone-link"
                        href={`tel:${activeMission.customer_phone}`}
                        className="w-full min-h-[48px] py-2.5 rounded-[10px] border border-emerald-200 bg-emerald-50 text-xs font-bold text-[#0C8346] flex items-center justify-center gap-1.5 hover:bg-emerald-100"
                      >
                        <Phone className="w-4 h-4" />
                        {isHi ? `ग्राहक को कॉल करें (${activeMission.customer_phone})` : `Call Customer (${activeMission.customer_phone})`}
                      </a>
                    )}
                  </div>
                </div>
              </div>
            )}
          </div>
        )}

        {/* TAB 3: LEDGER */}
        {tab === 'ledger' && (
          <div className="max-w-6xl mx-auto p-4 md:p-0 space-y-5">
            <div className="md:hidden">
              <h2 className="text-[18px] font-black text-[#111827]">
                {isHi ? 'कमाई और हिसाब-किताब' : 'Delivery Partner Ledger'}
              </h2>
              <p className="text-xs text-[#4B5563]">
                {isHi
                  ? 'डिलीवरी चार्ज का 80% हिस्सा, एडमिन पेमेंट और हब पर कैश जमा हिसाब।'
                  : '80% delivery fee share, admin disbursements, and hub COD remittance.'}
              </p>
            </div>

            <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start space-y-4 lg:space-y-0">
              <div className="lg:col-span-6 space-y-4">
                {/* Royal Navy -> Blue Earnings Hero Card */}
                <div
                  style={{ background: 'linear-gradient(135deg, #1E3A8A 0%, #1D4ED8 100%)' }}
                  className="rounded-[18px] p-5 text-white shadow-md space-y-3"
                >
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-xs font-bold text-white/80">
                      {isHi ? 'कुल डिलीवरी कमाई (80% हिस्सा)' : 'Eligible Delivery Earnings (80%)'}
                    </span>
                    <span className="px-2.5 py-0.5 rounded-full bg-white/20 text-[10px] font-extrabold text-white">
                      {isHi ? '0% कटौती' : '0% Platform Deduction'}
                    </span>
                  </div>
                  <div className="text-3xl font-black">{formatInr(finances?.total_delivery_earnings)}</div>
                  {(finances?.compensation_earnings ?? 0) > 0 && (
                    <div className="text-[11px] text-blue-100 font-semibold">
                      {isHi
                        ? `डिलीवरी: ${formatInr(finances?.base_delivery_earnings)} • रिवर्स पिकअप / कैंसिलेशन मुआवजा: +${formatInr(finances?.compensation_earnings)}`
                        : `Deliveries: ${formatInr(finances?.base_delivery_earnings)} • Reverse Pickup / Cancel Comp: +${formatInr(finances?.compensation_earnings)}`}
                    </div>
                  )}
                  {(finances?.verified_responsibility_incidents ?? 0) > 0 && (
                    <div className="text-[11px] bg-amber-400/20 border border-amber-200/40 rounded-lg px-2.5 py-1 text-amber-100 font-semibold">
                      {isHi
                        ? `सत्यापित डिलीवरी जिम्मेदारी रिकॉर्ड: ${finances?.verified_responsibility_incidents}${(finances?.verified_damage_deductions ?? 0) > 0 ? ` • समायोजन: -${formatInr(finances?.verified_damage_deductions)}` : ''}`
                        : `Verified Responsibility Records: ${finances?.verified_responsibility_incidents}${(finances?.verified_damage_deductions ?? 0) > 0 ? ` • Deduction: -${formatInr(finances?.verified_damage_deductions)}` : ''}`}
                    </div>
                  )}
                  <div className="border-t border-white/20 pt-3 grid grid-cols-2 gap-3 text-xs">
                    <div>
                      <div className="text-white/75 text-[11px]">{isHi ? 'बैंक में मिला पैसा' : 'Paid to Date'}</div>
                      <div className="text-base font-extrabold">{formatInr(finances?.total_paid)}</div>
                    </div>
                    <div>
                      <div className="text-white/75 text-[11px]">{isHi ? 'बकाया पैसा' : 'Balance Due'}</div>
                      <div className="text-base font-extrabold">
                        {formatInr(finances?.available_for_payout ?? finances?.unpaid_balance)}
                      </div>
                      {(finances?.maturing_amount ?? 0) > 0 && (
                        <div className="text-[11px] font-semibold text-blue-100 mt-0.5">
                          {isHi
                            ? `2 दिन (48h) में तैयार: ${formatInr(finances?.maturing_amount)}`
                            : `Clearing (<48h): ${formatInr(finances?.maturing_amount)}`}
                        </div>
                      )}
                    </div>
                  </div>
                </div>

                {/* COD Remittance Hub Box */}
                <div className="bg-amber-50 border border-amber-200 rounded-[14px] p-4 space-y-2">
                  <div className="flex items-center gap-2 text-sm font-extrabold text-amber-950">
                    <Banknote className="w-5 h-5 text-amber-700" />
                    {isHi ? 'COD नकद हिसाब (शाम 7 बजे तक हब में जमा करें)' : 'COD Cash Reconciliation (Deposit at Hub by 7 PM)'}
                  </div>
                  <div className="grid grid-cols-3 gap-3 text-xs pt-1">
                    <div>
                      <span className="text-amber-700">{isHi ? 'एकत्रित:' : 'Collected:'}</span>
                      <strong className="block text-sm text-[#111827]">{formatInr(finances?.cod_collected_total)}</strong>
                    </div>
                    <div>
                      <span className="text-amber-700">{isHi ? 'जमा किया:' : 'Deposited:'}</span>
                      <strong className="block text-sm text-[#111827]">{formatInr(finances?.cod_remitted_total)}</strong>
                    </div>
                    <div>
                      <span className="text-[#DC2626] font-bold">{isHi ? 'जमा शेष:' : 'Due in Hand:'}</span>
                      <strong className="block text-sm text-[#DC2626]">{formatInr(finances?.cash_collected_to_remit)}</strong>
                    </div>
                  </div>
                </div>
              </div>

              {/* Recent Delivered Trips */}
              <div className="lg:col-span-6 bg-white rounded-[14px] border border-[#E5E7EB] p-4 sm:p-5 space-y-2.5 shadow-2xs">
                <h3 className="text-sm font-extrabold text-[#111827]">
                  {isHi ? 'हाल की डिलीवरी ट्रिप्स' : 'Recent Delivered Trips'}
                </h3>
                {(finances?.trips || []).length === 0 ? (
                  <p className="text-xs text-[#4B5563] py-6 text-center">{isHi ? 'अभी कोई ट्रिप पूरी नहीं हुई।' : 'No completed deliveries yet.'}</p>
                ) : (
                    <div className="divide-y divide-[#E5E7EB]">
                      {finances!.trips.map((tr) => (
                        <div key={tr.order_id} className="py-2.5 flex items-center justify-between text-xs">
                          <div>
                            <div className="font-bold text-[#111827]">{tr.store_name} → {tr.customer_village}</div>
                            <div className="text-[11px] text-[#4B5563]">
                              #{tr.order_id.slice(0, 8)} {tr.distance_km != null ? `• ${tr.distance_km.toFixed(1)} km` : ''}
                            </div>
                          </div>
                          <span className="font-extrabold text-[#0C8346]">+{formatInr(tr.runner_payout)}</span>
                        </div>
                      ))}
                    </div>
                  )}
                {(finances?.adjustments || []).length > 0 && (
                  <div className="pt-3 border-t border-[#E5E7EB] space-y-1.5">
                    <div className="text-xs font-extrabold text-[#111827]">
                      {isHi ? 'मुआवजा व खाता समायोजन' : 'Compensations & Adjustments'}
                    </div>
                    {finances!.adjustments!.map((adj: any) => (
                      <div key={adj.id} className="flex items-center justify-between text-[11px] bg-slate-50 px-2.5 py-1.5 rounded-lg">
                        <div className="min-w-0 pr-2">
                          <div className="font-bold text-[#111827]">{String(adj.adjustment_type || '').replace(/_/g, ' ')}</div>
                          {adj.reason && <div className="text-[#4B5563] truncate">{adj.reason}</div>}
                        </div>
                        <span className={`font-extrabold shrink-0 ${Number(adj.amount) < 0 ? 'text-[#DC2626]' : 'text-[#0C8346]'}`}>
                          {Number(adj.amount) >= 0 ? `+${formatInr(adj.amount)}` : formatInr(adj.amount)}
                        </span>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          </div>
        )}

        {/* TAB 4: PROFILE */}
        {tab === 'profile' && (
          <div className="max-w-5xl mx-auto p-4 md:p-0 space-y-4">
            <div className="md:grid md:grid-cols-12 md:gap-6 items-start space-y-3 md:space-y-0">
              <div className="md:col-span-5 space-y-3">
                {/* Runner Summary Card */}
                <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 flex items-center gap-3.5 shadow-2xs">
                  <div className="w-14 h-14 rounded-full bg-[#1E3A8A] text-white flex items-center justify-center shrink-0">
                    <User className="w-7 h-7" />
                  </div>
                  <div className="min-w-0 flex-1">
                    <div className="text-base font-black text-[#111827] truncate">
                      {profile.full_name || user.name || (isHi ? 'डिलीवरी साथी' : 'Delivery Partner')}
                    </div>
                    <div className="text-xs font-bold text-[#111827]">+91 {user.phone}</div>
                    <div className="text-[11px] text-[#4B5563]">
                      {isHi ? 'वाहन' : 'Vehicle'}: {profile.vehicle_type}
                    </div>
                  </div>
                  <span className="px-2.5 py-1 rounded-lg bg-amber-50 border border-amber-400 text-amber-900 text-xs font-black shrink-0">
                    {(profile.rating ?? 5.0).toFixed(1)} ★
                  </span>
                </div>

                {/* Language ListTile */}
                <div className="bg-white rounded-[10px] border border-[#E5E7EB] p-3.5 flex items-center justify-between gap-3">
                  <div className="flex items-center gap-3">
                    <Globe className="w-5 h-5 text-[#1E3A8A] shrink-0" />
                    <div>
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'ऐप की भाषा बदलें' : 'Change App Language'}</div>
                      <div className="text-xs text-[#4B5563]">
                        {isHi ? 'वर्तमान: हिंदी (हिंदी / English)' : 'Current: English (Hindi / English)'}
                      </div>
                    </div>
                  </div>
                  <button
                    type="button"
                    onClick={toggleLanguage}
                    className="px-3 py-1.5 rounded-lg border border-[#1E3A8A]/40 text-xs font-extrabold text-[#1E3A8A]"
                  >
                    {isHi ? 'English' : 'हिंदी'}
                  </button>
                </div>

                <button
                  type="button"
                  onClick={() => setLogoutConfirmOpen(true)}
                  className="w-full py-3 rounded-[10px] bg-[#DC2626] hover:bg-red-700 text-white text-sm font-bold flex items-center justify-center gap-2"
                >
                  <LogOut className="w-4 h-4" />
                  {isHi ? 'लॉगआउट करें' : 'Logout'}
                </button>

                <button
                  type="button"
                  onClick={() => setDeleteOpen(true)}
                  className="w-full py-2 text-xs font-bold text-[#DC2626] underline"
                >
                  {isHi ? 'अकाउंट बंद / डिलीट करें' : 'Deactivate / Delete Account'}
                </button>
              </div>

              <div className="md:col-span-7 space-y-3">
                {/* Delivery Area (8 km Zone) */}
                <button
                  type="button"
                  onClick={() => setAreaModalOpen(true)}
                  className="w-full bg-white rounded-[10px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-3 text-left hover:bg-slate-50 shadow-2xs"
                >
                  <div className="flex items-center gap-3 min-w-0">
                    <Radar className="w-5 h-5 text-[#1E3A8A] shrink-0" />
                    <div className="min-w-0">
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'डिलीवरी इलाका (8 किमी)' : 'Delivery Area (8 km Zone)'}</div>
                      <div className="text-xs text-[#4B5563] truncate">
                        {profile.service_area_village
                          ? isHi
                            ? `${profile.service_area_village} के 8 किमी दायरे में`
                            : `Deliver within 8 km of ${profile.service_area_village}`
                          : isHi
                          ? 'अपना इलाका चुनें'
                          : 'Choose preferred delivery area'}
                      </div>
                    </div>
                  </div>
                </button>

                {/* Vehicle Information */}
                <button
                  type="button"
                  onClick={() => setVehicleModalOpen(true)}
                  className="w-full bg-white rounded-[10px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-3 text-left hover:bg-slate-50 shadow-2xs"
                >
                  <div className="flex items-center gap-3 min-w-0">
                    <Bike className="w-5 h-5 text-[#1E3A8A] shrink-0" />
                    <div className="min-w-0">
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'गाड़ी की जानकारी बदलें' : 'Vehicle Information'}</div>
                      <div className="text-xs text-[#4B5563]">
                        {profile.vehicle_type} {profile.vehicle_number ? `• ${profile.vehicle_number}` : ''}
                      </div>
                    </div>
                  </div>
                </button>

                {/* Bank & Payout */}
                <button
                  type="button"
                  onClick={() => setBankModalOpen(true)}
                  className="w-full bg-white rounded-[10px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-3 text-left hover:bg-slate-50 shadow-2xs"
                >
                  <div className="flex items-center gap-3 min-w-0">
                    <Landmark className="w-5 h-5 text-[#1E3A8A] shrink-0" />
                    <div className="min-w-0">
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'बैंक / UPI पेआउट खाता' : 'Bank & Payout Details'}</div>
                      <div className="text-xs text-[#4B5563] truncate">
                        {profile.payout_account_summary || profile.upi_id || 'Configured'}
                      </div>
                    </div>
                  </div>
                </button>

                {/* Support */}
                <button
                  type="button"
                  onClick={() => setSupportModalOpen(true)}
                  className="w-full bg-white rounded-[10px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-3 text-left hover:bg-slate-50 shadow-2xs"
                >
                  <div className="flex items-center gap-3 min-w-0">
                    <Headphones className="w-5 h-5 text-[#1E3A8A] shrink-0" />
                    <div className="min-w-0">
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'सहायता टिकट व एडमिन सपोर्ट' : 'Partner Support Tickets'}</div>
                      <div className="text-xs text-[#4B5563]">support@apnagaonbazaar.in</div>
                    </div>
                  </div>
                </button>

                <LegalFooter lang={lang} />
              </div>
            </div>
          </div>
        )}
      </main>

      {/* Mobile Fixed 4-Tab Bottom Navigation Bar */}
      <nav className="md:hidden fixed bottom-0 inset-x-0 z-30 bg-white border-t border-[#E5E7EB] h-16">
        <div className="max-w-5xl mx-auto h-full grid grid-cols-4">
          {[
            { id: 'missions' as const, label: isHi ? 'मिशन' : 'Missions', Icon: Compass },
            { id: 'active' as const, label: isHi ? 'सक्रिय डिलीवरी' : 'Active Run', Icon: Navigation },
            { id: 'ledger' as const, label: isHi ? 'बहीखाता' : 'Ledger', Icon: Wallet },
            { id: 'profile' as const, label: isHi ? 'प्रोफ़ाइल' : 'Profile', Icon: User },
          ].map((item) => {
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setTab(item.id)}
                className={`flex flex-col items-center justify-center gap-0.5 text-[11px] font-bold ${
                  active ? 'text-[#0C8346]' : 'text-[#4B5563]'
                }`}
              >
                <item.Icon className="w-[22px] h-[22px]" />
                <span>{item.label}</span>
              </button>
            );
          })}
        </div>
      </nav>
      </div>

      {/* Notification Sheet */}
      <NotificationSheetModal
        open={notifOpen}
        lang={lang}
        notifications={notifications}
        onClose={() => setNotifOpen(false)}
        onMarkAllRead={() => void markAllNotificationsRead()}
        onMarkOneRead={(id) => void markSingleNotificationRead(id)}
      />

      {/* Delivery Area Modal */}
      {areaModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-3">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">
                {isHi
                  ? `${profile.service_radius_km || liveRadiusKm} किमी डिलीवरी क्षेत्र केंद्र`
                  : `Update ${profile.service_radius_km || liveRadiusKm} km Service Area Center`}
              </h3>
              <button type="button" onClick={() => setAreaModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <LeafletMap
              center={serviceCoords}
              radiusKm={profile.service_radius_km || liveRadiusKm}
              interactive
              onSelectPosition={(lat, lng) => setServiceCoords([lat, lng])}
              className="h-56 w-full rounded-xl overflow-hidden border border-[#E5E7EB]"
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
                  setAreaModalOpen(false);
                  showToast(isHi ? '8 किमी सेवा क्षेत्र सहेजा गया ✓' : 'Service area updated ✓');
                  void refreshRunnerState();
                } catch (e) {
                  showToast(e instanceof Error ? e.message : 'Failed to update service area');
                }
              }}
              className="w-full py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
            >
              {isHi ? 'काम का इलाका सेव करें' : 'Save 8 km Service Area'}
            </button>
          </div>
        </div>
      )}

      {/* Vehicle Info Modal */}
      {vehicleModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'गाड़ी की जानकारी बदलें' : 'Vehicle Information'}</h3>
              <button type="button" onClick={() => setVehicleModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <select value={editVehicleType} onChange={(e) => setEditVehicleType(e.target.value)} className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold bg-white">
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
                className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-extrabold uppercase"
              />
            )}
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
                  setVehicleModalOpen(false);
                  showToast(isHi ? 'गाड़ी की जानकारी सेव हो गई ✓' : 'Vehicle details updated ✓');
                  void refreshRunnerState();
                } catch (e) {
                  showToast(e instanceof Error ? e.message : 'Vehicle update failed');
                }
              }}
              className="w-full py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
            >
              {isHi ? 'गाड़ी सेव करें' : 'Save Vehicle'}
            </button>
          </div>
        </div>
      )}

      {/* Bank / Payout Modal */}
      {bankModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-4 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'बैंक / UPI पेआउट' : 'Bank & Payout Details'}</h3>
              <button type="button" onClick={() => setBankModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <PayoutStep
              role="runner"
              lang={lang}
              draft={payoutDraft}
              onChange={setPayoutDraft}
              defaultHolderName={profile.full_name || ''}
              standaloneSave
              onSaved={() => {
                setBankModalOpen(false);
                void refreshRunnerState();
              }}
            />
          </div>
        </div>
      )}

      {/* Support Modal */}
      {supportModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-3 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'राइडर मदद टिकट' : 'Runner Support'}</h3>
              <button type="button" onClick={() => setSupportModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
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
                  showToast(isHi ? 'मदद टिकट भेज दिया गया ✓' : 'Ticket submitted ✓');
                } catch (err) {
                  showToast(err instanceof Error ? err.message : 'Ticket failed');
                }
              }}
              className="space-y-2.5"
            >
              <input type="text" required value={ticketSub} onChange={(e) => setTicketSub(e.target.value)} placeholder="Subject" className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
              <textarea rows={2} required value={ticketMsg} onChange={(e) => setTicketMsg(e.target.value)} placeholder="Describe issue..." className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs" />
              <button type="submit" className="w-full py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold">
                {isHi ? 'शिकायत भेजें' : 'Submit Ticket'}
              </button>
              {tickets.slice(0, 3).map((t) => (
                <div key={t.id} className="p-2.5 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB] flex justify-between text-xs">
                  <span className="font-bold">{t.subject}</span>
                  <StatusBadge status={t.status} />
                </div>
              ))}
            </form>
          </div>
        </div>
      )}

      {/* Logout Confirm */}
      {logoutConfirmOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-4">
            <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'लॉगआउट पक्का करें' : 'Confirm Logout'}</h3>
            <p className="text-xs text-[#4B5563]">{isHi ? 'क्या आप सच में ऐप से लॉगआउट करना चाहते हैं?' : 'Are you sure you want to logout?'}</p>
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => setLogoutConfirmOpen(false)} className="px-4 py-2 text-xs font-bold text-[#4B5563]">
                {isHi ? 'रद्द करें' : 'Cancel'}
              </button>
              <button
                type="button"
                onClick={async () => {
                  setLogoutConfirmOpen(false);
                  await logoutRoleSession('runner');
                  setUser(null);
                  setStage('login');
                }}
                className="px-4 py-2 rounded-lg bg-[#DC2626] text-white text-xs font-bold"
              >
                {isHi ? 'लॉगआउट' : 'Logout'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Return Pickup / Exchange Delivery OTP Modal */}
      {returnOtpModal && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-3 shadow-2xl">
            <h3 className="text-base font-extrabold text-[#111827]">
              {returnOtpModal.action === 'PICKUP_COMPLETE'
                ? (isHi ? 'रिटर्न पिकअप OTP जाँचें' : 'Verify Return Pickup OTP')
                : (isHi ? 'बदलाव सामान डिलीवरी OTP जाँचें' : 'Verify Exchange Delivery OTP')}
            </h3>
            <p className="text-xs text-[#4B5563]">
              Order #{returnOtpModal.ret.order_id.slice(0, 8)} •{' '}
              {isHi ? 'ग्राहक के फ़ोन पर दिख रहा 4 अंकों का कोड लिखें:' : 'Enter 4-digit OTP shown on customer screen:'}
            </p>
            <input
              type="text"
              inputMode="numeric"
              maxLength={4}
              value={returnOtpInput}
              onChange={(e) => setReturnOtpInput(e.target.value.replace(/\D/g, '').slice(0, 4))}
              placeholder="4-digit OTP"
              className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-center text-base font-black tracking-widest"
            />
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => setReturnOtpModal(null)}
                className="flex-1 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold"
              >
                {isHi ? 'रद्द करें' : 'Cancel'}
              </button>
              <button
                type="button"
                disabled={actionBusy || returnOtpInput.length < 4}
                onClick={() => void handleReturnAction(returnOtpModal.ret.id, returnOtpModal.action, returnOtpInput)}
                className="flex-1 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold disabled:opacity-50"
              >
                {isHi ? 'सत्यापित करें' : 'Verify & Complete'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Order Chat Modal */}
      {chatOrder && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3 shadow-2xl">
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-extrabold text-[#111827]">
                Order #{chatOrder.order_id || chatOrder.id.slice(0, 8)} Chat
              </h3>
              <button type="button" onClick={() => setChatOrder(null)} className="p-1 text-[#4B5563]">
                <X className="w-5 h-5" />
              </button>
            </div>
            <div className="max-h-56 overflow-y-auto space-y-1.5 p-2.5 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB]">
              {chatMessages.length === 0 ? (
                <p className="text-xs text-[#9CA3AF] text-center py-4">No messages yet.</p>
              ) : (
                chatMessages.map((m) => (
                  <div key={m.id} className={`text-xs px-3 py-1.5 rounded-xl max-w-[85%] ${m.sender_role === 'runner' ? 'ml-auto bg-[#0C8346] text-white' : 'bg-white border border-[#E5E7EB]'}`}>
                    <div className="text-[10px] opacity-75 font-bold uppercase">{m.sender_role}</div>
                    <div>{m.message}</div>
                  </div>
                ))
              )}
            </div>
            <form onSubmit={sendOrderChat} className="flex gap-2">
              <input type="text" value={chatText} onChange={(e) => setChatText(e.target.value)} placeholder="Write message..." className="flex-1 px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs" />
              <button type="submit" className="px-3.5 py-2 rounded-[10px] bg-[#0C8346] text-white">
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
        <div className="fixed bottom-20 left-1/2 -translate-x-1/2 z-50 px-4 py-2.5 rounded-xl bg-[#111827] text-white text-xs font-extrabold shadow-xl">
          {toast}
        </div>
      )}
    </div>
  );
};

export default RunnerApp;
