import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  AlertTriangle,
  Banknote,
  Bike,
  ChevronRight,
  Clock,
  Compass,
  Crosshair,
  ExternalLink,
  Gavel,
  Globe,
  Headphones,
  Info,
  Loader2,
  LogOut,
  MapPin,
  MessageSquare,
  Navigation,
  Phone,
  Radar,
  RefreshCw,
  Route,
  Send,
  ShieldCheck,
  SlidersHorizontal,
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
  type OrderTrackingInfo,
  type PortalLang,
  type PortalUser,
  type ReturnRequestRecord,
  type RunnerFinances,
  type RunnerProfile,
  type SupportTicketItem,
} from '../shared/apiClient';
import {
  DeleteAccountModal,
  LanguageSelectionView,
  NotificationBellButton,
  NotificationSheetModal,
  PartnerPendingApprovalView,
  PhoneOtpAuthView,
  SplashScreenView,
  StatusBadge,
  type NotificationItemData,
} from '../shared/components';
import GoogleOrderMap from '../shared/GoogleOrderMap';
import type { MapMarkerPoint } from '../shared/LeafletMap';
import type { PayoutDraft } from '../shared/PayoutStep';
import RunnerDashboardBanner from './RunnerDashboardBanner';
import RunnerOnboardingWizard from './RunnerOnboardingWizard';
import RunnerProfileModals, {
  DEFAULT_RUNNER_NOTIF_PREFS,
  playRunnerWebAlertCue,
  RUNNER_WEB_VERSION,
  type ActiveProfileModal,
  type RunnerNotificationPrefs,
  type RunnerThemeMode,
} from './RunnerProfileModals';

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
  const [chatLocPreview, setChatLocPreview] = useState<{ lat: number; lng: number; address: string } | null>(null);
  const [chatDetectingLoc, setChatDetectingLoc] = useState(false);

  const [trackingInfo, setTrackingInfo] = useState<OrderTrackingInfo | null>(null);
  const [liveGpsLabel, setLiveGpsLabel] = useState<string>('');
  const [liveCoords, setLiveCoords] = useState<{ lat: number; lng: number; updatedAt: number } | null>(null);
  const [themeMode, setThemeMode] = useState<RunnerThemeMode>(() => {
    try {
      const saved = localStorage.getItem('gb_runner_theme');
      if (saved === 'light' || saved === 'dark' || saved === 'system') return saved;
    } catch {
      // ignore
    }
    return 'light';
  });
  const [systemDark, setSystemDark] = useState<boolean>(() =>
    typeof window !== 'undefined' && typeof window.matchMedia === 'function'
      ? window.matchMedia('(prefers-color-scheme: dark)').matches
      : false
  );
  const [notifPrefs, setNotifPrefs] = useState<RunnerNotificationPrefs>(() => {
    try {
      const raw = localStorage.getItem('gb_runner_notif_prefs');
      if (raw) return { ...DEFAULT_RUNNER_NOTIF_PREFS, ...JSON.parse(raw) };
    } catch {
      // ignore
    }
    return DEFAULT_RUNNER_NOTIF_PREFS;
  });

  // 9 Profile Modals + Auth confirmation dialogs
  const [profileModal, setProfileModal] = useState<ActiveProfileModal>(null);
  const [logoutConfirmOpen, setLogoutConfirmOpen] = useState(false);
  const knownJobIdsRef = useRef<Set<string>>(new Set());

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

  const [deleteOpen, setDeleteOpen] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);

  const isHi = lang === 'hi';
  const isDark = themeMode === 'dark' || (themeMode === 'system' && systemDark);

  useEffect(() => {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return;
    const mq = window.matchMedia('(prefers-color-scheme: dark)');
    const handler = (e: MediaQueryListEvent) => setSystemDark(e.matches);
    mq.addEventListener('change', handler);
    return () => mq.removeEventListener('change', handler);
  }, []);

  const updateThemeMode = (mode: RunnerThemeMode) => {
    setThemeMode(mode);
    try {
      localStorage.setItem('gb_runner_theme', mode);
    } catch {
      // ignore
    }
  };

  const updateNotifPrefs = (next: RunnerNotificationPrefs) => {
    setNotifPrefs(next);
    try {
      localStorage.setItem('gb_runner_notif_prefs', JSON.stringify(next));
    } catch {
      // ignore
    }
  };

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
          const list = Array.isArray(jobList) ? jobList : [];
          if (knownJobIdsRef.current.size > 0 && rp.is_online && notifPrefs.newDeliveryAlerts) {
            const newlyArrived = list.some(
              (o) => !o.runner_id && !knownJobIdsRef.current.has(o.id)
            );
            if (newlyArrived) playRunnerWebAlertCue(notifPrefs);
          }
          knownJobIdsRef.current = new Set(list.map((o) => o.id));
          setJobs(list);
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
          const lat = Number(pos.coords.latitude.toFixed(6));
          const lng = Number(pos.coords.longitude.toFixed(6));
          setLiveCoords({ lat, lng, updatedAt: Date.now() });
          void apiFetch('runner', '/runner/location', {
            method: 'PUT',
            body: JSON.stringify({ latitude: lat, longitude: lng }),
          }).catch(() => null);
          void reverseGeocodeCoords('runner', lat, lng)
            .then((g) => {
              const parts = [g.landmark || g.tola, g.village || g.block, g.district].filter(Boolean);
              const fallback = (g.display_name || '').split(',').slice(0, 2).map((s) => s.trim()).filter(Boolean);
              const chosen = parts.length > 0 ? Array.from(new Set(parts)).slice(0, 2) : fallback;
              if (chosen.length > 0) {
                setLiveGpsLabel(chosen.join(', '));
              }
            })
            .catch(() => null);
        },
        () => null,
        { enableHighAccuracy: true, timeout: 5000 }
      );
    };
    sendLoc();
    const id = window.setInterval(sendLoc, 10000);
    return () => window.clearInterval(id);
  }, [profile?.is_approved, profile?.is_online]);

  // Active Run live route tracking poll
  const activeMissionId = jobs.find((o) =>
    ['RUNNER_ASSIGNED', 'PICKED_UP', 'OUT_FOR_DELIVERY'].includes((o.status || '').toUpperCase())
  )?.id;

  useEffect(() => {
    if (!activeMissionId || !hasRoleSession('runner')) {
      setTrackingInfo(null);
      return;
    }
    let cancelled = false;
    const fetchTracking = () => {
      void apiFetch<OrderTrackingInfo>('runner', `/orders/${activeMissionId}/tracking`)
        .then((res) => {
          if (!cancelled && res) setTrackingInfo(res);
        })
        .catch(() => null);
    };
    fetchTracking();
    const tid = window.setInterval(fetchTracking, 12000);
    return () => {
      cancelled = true;
      window.clearInterval(tid);
    };
  }, [activeMissionId]);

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

  useEffect(() => {
    if (!chatOrder || !hasRoleSession('runner')) return;
    let cancelled = false;
    const poll = () => {
      void apiFetch<OrderMessage[]>('runner', `/orders/${chatOrder.id}/messages`)
        .then((msgs) => {
          if (!cancelled && Array.isArray(msgs)) setChatMessages(msgs);
        })
        .catch(() => null);
    };
    const cid = window.setInterval(poll, 4500);
    return () => {
      cancelled = true;
      window.clearInterval(cid);
    };
  }, [chatOrder]);

  const sendOrderChat = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!chatOrder || !chatText.trim()) return;
    try {
      const sent = await apiFetch<OrderMessage>('runner', `/orders/${chatOrder.id}/messages`, {
        method: 'POST',
        body: JSON.stringify({ message_type: 'TEXT', content: chatText.trim() }),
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
  const isPickupPhase = activeMission
    ? ['RUNNER_ASSIGNED', 'ASSIGNED', 'PACKED'].includes((activeMission.status || '').toUpperCase())
    : false;

  const isLocalGpsFresh = Boolean(liveCoords && Date.now() - liveCoords.updatedAt <= 120_000);
  const effectiveGpsStatus = trackingInfo?.gps_status
    ? trackingInfo.gps_status.toUpperCase()
    : isLocalGpsFresh
    ? 'LIVE'
    : profile.current_latitude != null && profile.current_longitude != null
    ? 'STALE'
    : 'UNAVAILABLE';
  const liveRunnerPin =
    effectiveGpsStatus === 'LIVE' && trackingInfo?.runner_latitude != null && trackingInfo?.runner_longitude != null
      ? { lat: trackingInfo.runner_latitude, lng: trackingInfo.runner_longitude }
      : effectiveGpsStatus === 'LIVE' && liveCoords
      ? { lat: liveCoords.lat, lng: liveCoords.lng }
      : null;

  const activeRoutePoints: MapMarkerPoint[] = [];
  if (activeMission) {
    if (liveRunnerPin) {
      activeRoutePoints.push({
        lat: liveRunnerPin.lat,
        lng: liveRunnerPin.lng,
        label: isHi ? 'आप (लाइव GPS)' : 'You (Live GPS)',
        kind: 'runner',
      });
    }
    if (isPickupPhase && activeMission.store_latitude != null && activeMission.store_longitude != null) {
      activeRoutePoints.push({
        lat: activeMission.store_latitude,
        lng: activeMission.store_longitude,
        label: activeMission.store_name,
        kind: 'store',
      });
    } else if (!isPickupPhase && activeMission.delivery_latitude != null && activeMission.delivery_longitude != null) {
      activeRoutePoints.push({
        lat: activeMission.delivery_latitude,
        lng: activeMission.delivery_longitude,
        label: activeMission.delivery_village || activeMission.customer_name || 'Customer',
        kind: 'customer',
      });
    }
  }

  const handoverCode = computeRunnerHandoverCode(profile.id);
  const unreadCount = notifications.filter((n) => !n.is_read).length;
  const locationDisplay = liveGpsLabel ||
    (profile.service_area_village
      ? `${profile.service_area_village}${profile.service_area_district ? `, ${profile.service_area_district}` : ''}`
      : isHi
      ? 'डिलीवरी क्षेत्र चुनें'
      : 'Select Delivery Area');
  const hasAuthorizedLocation = Boolean(liveGpsLabel || (profile.service_area_latitude && profile.service_area_longitude));

  return (
    <div className={isDark ? 'dark' : ''}>
      <div className="min-h-screen bg-white dark:bg-[#090F1E] text-[#0F172A] dark:text-[#F8FAFC] flex flex-col md:flex-row pb-16 md:pb-0">
      {/* Persistent Desktop / Tablet Sidebar */}
      <aside className="hidden md:flex md:flex-col md:w-64 lg:w-72 shrink-0 bg-white dark:bg-[#131C31] border-r border-[#E2E8F0] dark:border-[#283757] sticky top-0 h-screen">
        <div className="p-5 bg-gradient-to-br from-[#0A1D45] to-[#132E6B] text-white flex items-center gap-3">
          <div className="w-11 h-11 rounded-2xl bg-[#1D4ED8] text-white flex items-center justify-center shadow-md shrink-0 border border-white/20">
            <Bike className="w-6 h-6" />
          </div>
          <div className="min-w-0">
            <div className="text-[15px] font-black text-white truncate">
              {isHi ? 'गाँव मित्र' : 'Gaon Mitra'}
            </div>
            <div className="text-[11px] font-semibold text-blue-200 truncate">
              {profile.full_name || user.name || (isHi ? 'डिलीवरी साथी' : 'Delivery Partner')}
            </div>
          </div>
        </div>

        <nav className="flex-1 p-3.5 space-y-1.5">
          {[
            {
              id: 'missions' as const,
              label: isHi ? 'मिशन' : 'Missions',
              Icon: Compass,
              badge: availableJobs.length,
            },
            {
              id: 'active' as const,
              label: isHi ? 'सक्रिय डिलीवरी' : 'Active Run',
              Icon: Navigation,
              badge: activeMission ? 1 : 0,
            },
            { id: 'ledger' as const, label: isHi ? 'हिसाब-किताब' : 'Ledger', Icon: Wallet },
            { id: 'profile' as const, label: isHi ? 'प्रोफाइल' : 'Profile', Icon: User },
          ].map((item) => {
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setTab(item.id)}
                className={`w-full px-3.5 py-2.5 rounded-xl flex items-center justify-between gap-2 text-left transition ${
                  active
                    ? 'bg-[#EFF4FF] dark:bg-[#1B2742] text-[#1D4ED8] dark:text-[#93C5FD] font-extrabold'
                    : 'text-[#475569] dark:text-[#CBD5E1] hover:bg-slate-50 dark:hover:bg-slate-800/50 font-bold'
                }`}
              >
                <span className="flex items-center gap-2.5 text-sm truncate">
                  <item.Icon className="w-4 h-4 shrink-0" />
                  <span className="truncate">{item.label}</span>
                </span>
                {item.badge != null && item.badge > 0 && (
                  <span
                    className={`px-2 py-0.5 rounded-full text-[10.5px] font-extrabold ${
                      active ? 'bg-[#1D4ED8] text-white' : 'bg-[#F1F5F9] dark:bg-[#1B2742] text-[#0F172A] dark:text-white'
                    }`}
                  >
                    {item.badge}
                  </span>
                )}
              </button>
            );
          })}
        </nav>

        <div className="p-4 border-t border-[#E2E8F0] dark:border-[#283757] space-y-3 bg-[#F8FAFC] dark:bg-[#090F1E]">
          <div className="p-3 rounded-xl bg-white dark:bg-[#131C31] border border-[#E2E8F0] dark:border-[#283757] flex items-center justify-between gap-2">
            <div>
              <div className="text-[11px] font-bold text-[#475569] dark:text-[#CBD5E1]">{isHi ? 'राइडर हिस्सा' : 'Runner Share'}</div>
              <div className="text-xs font-black text-[#1D4ED8] dark:text-[#93C5FD]">
                {isHi ? 'डिलीवरी शुल्क का 80%' : '80% Delivery Fee'}
              </div>
            </div>
            <Banknote className="w-5 h-5 text-[#1D4ED8] shrink-0" />
          </div>
          <div className="flex items-center justify-between gap-2">
            <button
              type="button"
              onClick={toggleLanguage}
              className="flex-1 py-2 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#283757] bg-white dark:bg-[#131C31] text-xs font-bold flex items-center justify-center gap-1.5"
            >
              <Globe className="w-3.5 h-3.5 text-[#1D4ED8]" />
              {isHi ? 'English' : 'हिंदी'}
            </button>
            <button
              type="button"
              onClick={() => setLogoutConfirmOpen(true)}
              className="py-2 px-3 rounded-xl border border-red-200 bg-white dark:bg-[#131C31] hover:bg-red-50 text-xs font-bold text-[#DC2626]"
              title={isHi ? 'लॉगआउट' : 'Logout'}
            >
              <LogOut className="w-4 h-4" />
            </button>
          </div>
        </div>
      </aside>

      {/* Right Main Workspace */}
      <div className="flex-1 min-w-0 flex flex-col">
        {/* Desktop Navy Header */}
        <header className="hidden md:flex sticky top-0 z-30 bg-gradient-to-r from-[#0A1D45] to-[#132E6B] text-white h-16 px-6 lg:px-8 items-center justify-between gap-4 shadow-sm">
          <h1 className="text-lg font-black text-white truncate">
            {tab === 'missions'
              ? isHi
                ? 'गाँव मित्र • मिशन'
                : 'Gaon Mitra • Missions'
              : tab === 'active'
              ? isHi
                ? 'सक्रिय डिलीवरी और रास्ता'
                : 'Active Run & Route'
              : tab === 'ledger'
              ? isHi
                ? 'हिसाब-किताब और कमाई'
                : 'Earnings & Ledger'
              : isHi
              ? 'प्रोफाइल और सेटिंग्स'
              : 'Profile & Settings'}
          </h1>

          <div className="flex items-center gap-2.5 shrink-0">
            <button
              type="button"
              onClick={() => void refreshRunnerState()}
              className="px-3 py-1.5 rounded-xl bg-white/10 border border-white/20 hover:bg-white/20 text-xs font-bold text-white flex items-center gap-1.5"
            >
              <RefreshCw className="w-3.5 h-3.5" />
              {isHi ? 'रीफ्रेश' : 'Refresh'}
            </button>

            <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} className="text-white hover:bg-white/15" />

            <button
              type="button"
              onClick={() => void handleToggleDuty()}
              className="flex items-center gap-2 pl-3 pr-2 py-1.5 rounded-full border border-white/25 bg-white/10 hover:bg-white/20 text-white"
            >
              <span className="text-xs font-extrabold">
                {profile.is_online ? (isHi ? 'ड्यूटी चालू' : 'On Duty') : isHi ? 'ड्यूटी बंद' : 'Off Duty'}
              </span>
              <span className={`w-9 h-5 rounded-full relative transition ${profile.is_online ? 'bg-emerald-500' : 'bg-slate-400'}`}>
                <span
                  className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${
                    profile.is_online ? 'right-0.5' : 'left-0.5'
                  }`}
                />
              </span>
            </button>
          </div>
        </header>

        {/* Mobile Deep Navy AppBar */}
        <header className="md:hidden sticky top-0 z-30 bg-gradient-to-r from-[#0A1D45] to-[#132E6B] text-white shadow-sm">
          <div className="max-w-5xl mx-auto px-4 py-2.5 flex items-center justify-between gap-2.5">
            <div className="flex items-center gap-2.5 min-w-0">
              <div className="w-9 h-9 rounded-xl bg-[#1D4ED8] flex items-center justify-center border border-white/20 shrink-0">
                <Bike className="w-5 h-5 text-white" />
              </div>
              <div className="min-w-0">
                <h1 className="text-[16px] font-black text-white truncate">
                  {isHi ? 'गाँव मित्र' : 'Gaon Mitra'}
                </h1>
                <p className="text-[11px] font-semibold text-blue-200 truncate">
                  {isHi ? 'अपना गाँव बाज़ार राइडर' : 'Delivery Partner'}
                </p>
              </div>
            </div>
            <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} className="text-white hover:bg-white/15" />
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
              {/* ONE Horizontal 4-Scene Looping Animated Dashboard Banner */}
              <RunnerDashboardBanner
                isOnline={profile.is_online}
                isHindi={isHi}
                isVisible={tab === 'missions'}
                locationLabel={locationDisplay}
                hasAuthorizedLocation={hasAuthorizedLocation}
                onToggleDuty={() => void handleToggleDuty()}
                onTapLocation={() => {
                  setTab('profile');
                  setProfileModal('delivery_area');
                }}
              />

              {/* 2 Metric Tiles: Today's Earnings & Cash in Hand (COD Amber Highlight) */}
              <div className="grid grid-cols-2 gap-3">
                <div className="p-4 rounded-2xl bg-[#EFF4FF] dark:bg-[#131C31] border border-[#BFDBFE] dark:border-[#283757] flex flex-col justify-center">
                  <div className="text-xs font-bold text-[#475569] dark:text-[#CBD5E1]">
                    {isHi ? 'आज की कमाई' : "Today's Earnings"}
                  </div>
                  <div className="text-xl lg:text-2xl font-black text-[#132E6B] dark:text-white mt-1">
                    {formatInr(finances?.today_earnings ?? profile.today_earnings)}
                  </div>
                </div>

                <div className="p-4 rounded-2xl bg-[#FEF3C7] dark:bg-[#2B2110] border border-[#F59E0B] flex flex-col justify-center">
                  <div className="text-xs font-bold text-[#92400E] dark:text-[#FDE68A]">
                    {isHi ? 'पास में कैश' : 'Cash in Hand'}
                  </div>
                  <div className="text-xl lg:text-2xl font-black text-[#92400E] dark:text-[#FBBF24] mt-1">
                    {formatInr(finances?.cash_collected_to_remit ?? profile.cash_to_remit)}
                  </div>
                </div>
              </div>

              {activeMission && (
                <div className="p-4 rounded-2xl bg-[#EFF4FF] dark:bg-[#131C31] border-2 border-[#1D4ED8] flex flex-wrap items-center justify-between gap-3">
                  <div>
                    <div className="text-xs font-extrabold text-[#0A1D45] dark:text-white">
                      {isHi ? 'आपका एक सक्रिय ऑर्डर चल रहा है' : 'You have an active delivery run'}
                    </div>
                    <div className="text-xs text-[#475569] dark:text-[#CBD5E1]">
                      #{activeMission.order_id || activeMission.id.slice(0, 8)} • {activeMission.store_name} → {activeMission.delivery_village || 'Customer'}
                    </div>
                  </div>
                  <button
                    type="button"
                    onClick={() => setTab('active')}
                    className="px-4 py-2 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-xs font-extrabold"
                  >
                    {isHi ? 'सक्रिय डिलीवरी खोलें →' : 'Open Active Run →'}
                  </button>
                </div>
              )}

              {/* Open Missions List */}
              <div className="space-y-3">
                <div className="flex items-center justify-between">
                  <h2 className="text-[16px] font-black">
                    {isHi ? `उपलब्ध डिलीवरी मिशन (${availableJobs.length})` : `Available Delivery Missions (${availableJobs.length})`}
                  </h2>
                  <button
                    type="button"
                    onClick={() => void refreshRunnerState()}
                    className="text-xs font-extrabold text-[#1D4ED8] flex items-center gap-1 hover:underline"
                  >
                    <RefreshCw className="w-3.5 h-3.5" />
                    {isHi ? 'रीफ्रेश' : 'Refresh'}
                  </button>
                </div>

                {availableJobs.length === 0 ? (
                  <div className="bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-8 text-center space-y-2">
                    <Truck className="w-10 h-10 text-[#1D4ED8] mx-auto" />
                    <p className="text-sm font-bold">
                      {profile.is_online
                        ? isHi
                          ? `अभी आपके ${profile.service_radius_km || liveRadiusKm} किमी क्षेत्र में कोई नया ऑर्डर उपलब्ध नहीं है।`
                          : `No pending delivery missions in your ${profile.service_radius_km || liveRadiusKm} km zone right now.`
                        : isHi
                        ? 'डिलीवरी ऑर्डर पाने के लिए ऊपर ड्यूटी चालू करें।'
                        : 'Turn On Duty above to receive & accept nearby delivery missions.'}
                    </p>
                  </div>
                ) : (
                  <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-3.5">
                    {availableJobs.map((job) => {
                      const runnerPay = job.runner_payout ?? Math.round((job.delivery_fee || 15) * 0.8);
                      const hasSerial = (job.items || []).some((it) => Boolean(it.device_serial_masked));
                      const isCod = job.payment_method === 'COD';
                      return (
                        <div key={job.id} className="bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-4 space-y-3 shadow-2xs">
                          <div className="flex items-start justify-between gap-2">
                            <div className="min-w-0">
                              <div className="text-sm font-extrabold truncate">{job.store_name}</div>
                              <div className="text-xs text-[#475569] dark:text-[#CBD5E1] truncate">
                                {job.store_address || (isHi ? 'पिकअप स्टोर' : 'Pickup Store')} → <strong>{job.delivery_village || (isHi ? 'ग्राहक' : 'Customer')}</strong>
                              </div>
                            </div>
                            <span className="px-2.5 py-1 rounded-lg bg-[#EFF4FF] dark:bg-[#1B2742] text-[#132E6B] dark:text-[#93C5FD] text-xs font-black shrink-0 border border-[#BFDBFE] dark:border-[#283757]">
                              {isHi ? `कमाई: ${formatInr(runnerPay)}` : `Earn: ${formatInr(runnerPay)}`}
                            </span>
                          </div>
                          <div className="flex flex-wrap gap-2 text-[11px] font-bold">
                            <StatusBadge status={job.status} lang={lang} />
                            {job.food_prep_status && (
                              <span className="px-2 py-0.5 rounded bg-orange-50 text-orange-800 border border-orange-200">
                                {isHi ? 'रसोई' : 'Kitchen'}: {job.food_prep_status}
                                {job.estimated_prep_minutes ? ` (~${job.estimated_prep_minutes}m)` : ''}
                              </span>
                            )}
                            {hasSerial && (
                              <span className="px-2 py-0.5 rounded bg-[#EFF4FF] text-[#132E6B] border border-[#BFDBFE]">
                                {isHi ? 'सीरियल बॉक्स — सील जांचें' : 'Serial Item — Verify Seal'}
                              </span>
                            )}
                            {job.distance_km != null && (
                              <span className="px-2 py-0.5 rounded bg-[#F8FAFC] dark:bg-[#090F1E] border border-[#E2E8F0] dark:border-[#283757]">
                                {job.distance_km.toFixed(1)} km
                              </span>
                            )}
                            <span
                              className={`px-2 py-0.5 rounded border ${
                                isCod
                                  ? 'bg-[#FEF3C7] border-[#F59E0B] text-[#92400E]'
                                  : 'bg-emerald-50 border-emerald-200 text-emerald-800'
                              }`}
                            >
                              {isCod ? `COD ${formatInr(job.total_amount)}` : isHi ? 'ऑनलाइन पेड ✓' : 'Prepaid ✓'}
                            </span>
                          </div>
                          <button
                            type="button"
                            disabled={actionBusy || !profile.is_online}
                            onClick={() => void handleJobAction(job.id, 'ACCEPT')}
                            className="w-full py-2.5 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] disabled:opacity-50 text-white text-xs font-extrabold"
                          >
                            {!profile.is_online
                              ? isHi
                                ? 'पहले ड्यूटी चालू करें'
                                : 'Turn On Duty to Accept'
                              : isHi
                              ? 'मिशन स्वीकार करें'
                              : 'Accept Mission'}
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
                  <h2 className="text-[16px] font-black">
                    {isHi ? `रिटर्न पिकअप और एक्सचेंज (${runnerReturns.length})` : `Return Pickups & Exchanges (${runnerReturns.length})`}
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
                        <div key={ret.id} className="bg-white dark:bg-[#131C31] rounded-2xl border border-[#F59E0B] p-4 space-y-2.5 shadow-2xs">
                          <div className="flex items-start justify-between gap-2">
                            <div>
                              <div className="text-sm font-extrabold">
                                {ret.request_type} • #{ret.order_id.slice(0, 8)}
                              </div>
                              <div className="text-xs text-[#475569] dark:text-[#CBD5E1]">
                                {ret.store_name || (isHi ? 'पार्टनर स्टोर' : 'Partner Store')} • {ret.reason}
                                {ret.requested_size ? ` (${ret.requested_size})` : ''}
                              </div>
                            </div>
                            <StatusBadge status={ret.status} lang={lang} />
                          </div>
                          {(ret.runner_compensation_amount || 0) > 0 && (
                            <div className="text-[11px] font-bold text-[#1D4ED8] dark:text-[#93C5FD]">
                              {isHi ? `रिटर्न/एक्सचेंज कमाई: +${formatInr(ret.runner_compensation_amount)}` : `Return/Exchange Fee: +${formatInr(ret.runner_compensation_amount)}`}
                            </div>
                          )}
                          <div className="flex flex-wrap gap-2">
                            {needsAccept && (
                              <button
                                type="button"
                                disabled={actionBusy}
                                onClick={() => void handleReturnAction(ret.id, 'ACCEPT_PICKUP')}
                                className="flex-1 py-2 px-3 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-xs font-extrabold"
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
                                className="flex-1 py-2 px-3 rounded-xl bg-amber-600 text-white text-xs font-extrabold"
                              >
                                {isHi ? 'रिटर्न पिकअप OTP' : 'Complete Pickup (OTP)'}
                              </button>
                            )}
                            {canStartEx && (
                              <button
                                type="button"
                                disabled={actionBusy}
                                onClick={() => void handleReturnAction(ret.id, 'EXCHANGE_OUT_FOR_DELIVERY')}
                                className="flex-1 py-2 px-3 rounded-xl bg-[#132E6B] text-white text-xs font-extrabold"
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
                                className="flex-1 py-2 px-3 rounded-xl bg-[#1D4ED8] text-white text-xs font-extrabold"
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
                <div className="bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-10 text-center space-y-3 max-w-lg mx-auto">
                  <Truck className="w-12 h-12 text-[#94A3B8] mx-auto" />
                  <div className="text-base font-bold">
                    {isHi ? 'अभी कोई सक्रिय डिलीवरी नहीं है' : 'No Active Delivery in Progress'}
                  </div>
                  <p className="text-xs text-[#475569] dark:text-[#CBD5E1]">
                    {isHi ? 'डिलीवरी शुरू करने के लिए मिशन टैब से ऑर्डर स्वीकार करें।' : 'Accept an order from the Missions tab to begin active run.'}
                  </p>
                  <button
                    type="button"
                    onClick={() => setTab('missions')}
                    className="px-5 py-2.5 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-xs font-extrabold"
                  >
                    {isHi ? 'मिशन देखें' : 'Browse Open Missions'}
                  </button>
                </div>
              ) : (
                <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start space-y-3.5 lg:space-y-0">
                  <div className="lg:col-span-7 space-y-3.5">
                    {/* Stage Banner + Handover PIN + Direct Emergency SOS */}
                    <div className="p-3.5 rounded-2xl border border-[#BFDBFE] dark:border-[#283757] bg-[#EFF4FF] dark:bg-[#131C31] flex flex-wrap items-center gap-3">
                      {isPickupPhase ? (
                        <Store className="w-6 h-6 text-[#1D4ED8] shrink-0" />
                      ) : (
                        <MapPin className="w-6 h-6 text-[#132E6B] dark:text-[#93C5FD] shrink-0" />
                      )}
                      <div className="min-w-0 flex-1">
                        <div className="text-sm font-black text-[#0A1D45] dark:text-white">
                          {isPickupPhase
                            ? isHi
                              ? 'चरण 1: दुकान से पिकअप'
                              : 'Stage 1: Pickup from Store'
                            : isHi
                            ? 'चरण 2: ग्राहक डिलीवरी'
                            : 'Stage 2: Customer Delivery'}
                        </div>
                        <div className="text-[11px] text-[#475569] dark:text-[#CBD5E1]">
                          {isPickupPhase
                            ? isHi
                              ? 'दुकान पर पहुँचकर 4-अंकीय हैंडओवर पिन बताएं'
                              : 'Reach store and share 4-digit handover PIN'
                            : isHi
                            ? 'ग्राहक पते पर पहुँचकर 4-अंकीय डिलीवरी पिन दर्ज करें'
                            : 'Reach customer address and verify 4-digit delivery PIN'}
                        </div>
                      </div>
                      <div className="px-2.5 py-1 rounded-xl bg-[#FEF3C7] border border-[#F59E0B] text-center shrink-0">
                        <div className="text-[9.5px] font-bold text-[#92400E]">{isHi ? 'हैंडओवर पिन' : 'Handover'}</div>
                        <div className="text-sm font-black tracking-widest text-[#92400E]">{handoverCode}</div>
                      </div>
                      <button
                        type="button"
                        onClick={() => {
                          setTab('profile');
                          setProfileModal('help_support');
                        }}
                        className="px-2.5 py-1.5 rounded-xl bg-red-50 border border-red-200 text-red-700 text-[11px] font-black flex items-center gap-1"
                      >
                        <AlertTriangle className="w-3.5 h-3.5" />
                        SOS
                      </button>
                    </div>

                    {/* Compact Horizontal ETA & Remaining Distance Strip */}
                    <div className="px-3.5 py-2.5 rounded-xl bg-[#F8FAFC] dark:bg-[#131C31] border border-[#E2E8F0] dark:border-[#283757] flex items-center justify-between gap-3 text-xs">
                      <span className="inline-flex items-center gap-1.5 font-extrabold">
                        <Clock className="w-4 h-4 text-[#1D4ED8]" />
                        {trackingInfo?.estimated_arrival_minutes != null
                          ? isHi
                            ? `समय: ~${trackingInfo.estimated_arrival_minutes} मिनट`
                            : `ETA: ~${trackingInfo.estimated_arrival_minutes} min`
                          : isHi
                          ? 'समय: प्रतीक्षारत'
                          : 'ETA: Pending'}
                      </span>
                      <span className="inline-flex items-center gap-1.5 font-extrabold">
                        <Route className="w-4 h-4 text-[#132E6B] dark:text-[#93C5FD]" />
                        {(trackingInfo?.remaining_distance_km ?? (!isPickupPhase ? activeMission.distance_km : null)) != null
                          ? `${(trackingInfo?.remaining_distance_km ?? (!isPickupPhase ? activeMission.distance_km : null))!.toFixed(1)} ${isHi ? 'किमी शेष' : 'km left'}`
                          : isHi
                          ? 'दूरी: --'
                          : 'Dist: --'}
                      </span>
                      <span
                        className={`px-2 py-0.5 rounded-full text-[10.5px] font-extrabold ${
                          effectiveGpsStatus === 'LIVE'
                            ? 'bg-emerald-100 text-emerald-800'
                            : effectiveGpsStatus === 'STALE'
                            ? 'bg-[#FEF3C7] text-[#92400E]'
                            : 'bg-slate-200 text-slate-700'
                        }`}
                      >
                        {effectiveGpsStatus === 'LIVE'
                          ? 'GPS Live'
                          : effectiveGpsStatus === 'STALE'
                          ? isHi
                            ? 'पुराना GPS'
                            : 'GPS Stale'
                          : isHi
                          ? 'GPS प्रतीक्षारत'
                          : 'GPS Waiting'}
                      </span>
                    </div>

                    {/* Interactive Google Maps / Road Route View */}
                    {activeRoutePoints.length > 0 && (
                      <GoogleOrderMap
                        center={[activeRoutePoints[0].lat, activeRoutePoints[0].lng]}
                        points={activeRoutePoints}
                        routePoints={trackingInfo?.route_points}
                        connectRoute={activeRoutePoints.length >= 2 || (trackingInfo?.route_points?.length ?? 0) >= 2}
                        strokeColor="#1D4ED8"
                        className="h-56 lg:h-80 w-full rounded-2xl overflow-hidden border border-[#E2E8F0] dark:border-[#283757]"
                      />
                    )}

                    {/* Stage-Aware Primary Location Card */}
                    <div className="grid grid-cols-1 gap-3">
                      {isPickupPhase ? (
                        <div className="bg-white dark:bg-[#131C31] rounded-2xl border-2 border-[#BFDBFE] dark:border-[#283757] p-4 space-y-2 text-xs">
                          <div className="flex items-center justify-between gap-2">
                            <span className="font-bold text-[#1D4ED8]">{isHi ? 'पिकअप स्टोर विवरण:' : 'Pickup Store Details:'}</span>
                            <span
                              id="order-payment-badge"
                              className={`px-2 py-0.5 rounded-full text-[10px] font-bold break-words whitespace-normal text-right ${
                                activeMission.payment_method === 'COD'
                                  ? 'bg-[#FEF3C7] border border-[#F59E0B] text-[#92400E]'
                                  : 'bg-emerald-100 text-emerald-900'
                              }`}
                            >
                              {activeMission.payment_method === 'COD' ? `COD ${formatInr(activeMission.total_amount)}` : isHi ? 'ऑनलाइन पेड' : 'PAID ONLINE'}
                            </span>
                          </div>
                          <div className="text-sm font-extrabold">{activeMission.store_name}</div>
                          <div id="order-customer-address" className="text-[#475569] dark:text-[#CBD5E1] break-words">
                            {activeMission.store_address || (isHi ? 'नज़दीकी दुकान' : 'Local Store')}
                          </div>
                          {activeMission.food_prep_status && (
                            <div className="text-[11px] font-bold text-orange-800 bg-orange-50 px-2 py-0.5 rounded inline-block">
                              {isHi ? 'रसोई' : 'Kitchen'}: {activeMission.food_prep_status}
                              {activeMission.estimated_prep_minutes ? ` (~${activeMission.estimated_prep_minutes}m)` : ''}
                            </div>
                          )}
                          {(activeMission.items || []).some((it) => Boolean(it.device_serial_masked)) && (
                            <div className="text-[11px] font-bold text-[#132E6B] bg-[#EFF4FF] px-2 py-0.5 rounded">
                              {isHi ? 'सीरियल बॉक्स:' : 'Serial Items:'}{' '}
                              {(activeMission.items || []).map((i) => i.device_serial_masked).filter(Boolean).join(', ')}
                            </div>
                          )}
                        </div>
                      ) : (
                        <div className="bg-white dark:bg-[#131C31] rounded-2xl border-2 border-[#BFDBFE] dark:border-[#283757] p-4 space-y-2 text-xs">
                          <div className="flex items-start justify-between gap-2">
                            <span className="font-bold text-[#1D4ED8]">{isHi ? 'ग्राहक डिलीवरी पता:' : 'Customer Delivery Address:'}</span>
                            <span
                              id="order-payment-badge"
                              className={`px-2 py-0.5 rounded-full text-[10px] font-bold break-words whitespace-normal text-right ${
                                activeMission.payment_method === 'COD'
                                  ? 'bg-[#FEF3C7] border border-[#F59E0B] text-[#92400E]'
                                  : 'bg-emerald-100 text-emerald-900'
                              }`}
                            >
                              {activeMission.payment_method === 'COD' ? `COD ${formatInr(activeMission.total_amount)}` : isHi ? 'ऑनलाइन पेड' : 'PAID ONLINE'}
                            </span>
                          </div>
                          <div className="text-sm font-extrabold">{activeMission.customer_name || (isHi ? 'ग्राहक' : 'Customer')}</div>
                          <div id="order-customer-address" className="text-[#475569] dark:text-[#CBD5E1] break-words">
                            {activeMission.delivery_address}
                          </div>
                        </div>
                      )}
                    </div>
                  </div>

                  {/* Delivery Phase Actions (Right Column on Desktop) */}
                  <div className="lg:col-span-5 bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-4 sm:p-5 space-y-3 lg:sticky lg:top-20 shadow-2xs">
                    {activeMission.status === 'RUNNER_ASSIGNED' && (
                      <button
                        id="btn-confirm-pickup"
                        type="button"
                        disabled={actionBusy}
                        onClick={() => void handleJobAction(activeMission.id, 'PICKUP')}
                        className="w-full min-h-[48px] py-3 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-sm font-extrabold"
                      >
                        {isHi ? 'पिकअप कन्फर्म करें' : 'Confirm Pickup'}
                      </button>
                    )}

                    {activeMission.status === 'PICKED_UP' && (
                      <button
                        type="button"
                        disabled={actionBusy}
                        onClick={() => void handleJobAction(activeMission.id, 'OUT_FOR_DELIVERY')}
                        className="w-full min-h-[48px] py-3 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] text-white text-sm font-extrabold"
                      >
                        {isHi ? 'डिलीवरी के लिए निकलें' : 'Start Delivery Ride'}
                      </button>
                    )}

                    {activeMission.status === 'OUT_FOR_DELIVERY' && (
                      <div className="space-y-3">
                        {activeMission.payment_method === 'COD' && (
                          <div className="space-y-2">
                            <div className="text-xs font-bold">
                              {isHi ? 'COD पेमेंट लेने का तरीका चुनें:' : 'Select COD collection mode:'}
                            </div>
                            <label
                              className={`flex items-start gap-2.5 p-3 rounded-xl border text-xs font-bold cursor-pointer ${
                                collectionMode === 'CASH'
                                  ? 'bg-[#FEF3C7] border-[#F59E0B] text-[#92400E]'
                                  : 'bg-white dark:bg-[#090F1E] border-[#E2E8F0] dark:border-[#283757]'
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
                                  ? `ग्राहक से नकद ${formatInr(activeMission.total_amount)} (Cash) लिया`
                                  : `Collected Cash ${formatInr(activeMission.total_amount)} from Customer (COD)`}
                              </span>
                            </label>
                            <label
                              className={`flex items-start gap-2.5 p-3 rounded-xl border text-xs font-bold cursor-pointer ${
                                collectionMode === 'ADMIN_QR'
                                  ? 'bg-[#EFF4FF] border-[#1D4ED8] text-[#0A1D45]'
                                  : 'bg-white dark:bg-[#090F1E] border-[#E2E8F0] dark:border-[#283757]'
                              }`}
                            >
                              <input
                                type="radio"
                                name="runner-cod-collection-mode"
                                checked={collectionMode === 'ADMIN_QR'}
                                onChange={() => setCollectionMode('ADMIN_QR')}
                                className="mt-0.5 accent-[#1D4ED8]"
                              />
                              <span>
                                {isHi
                                  ? `ग्राहक ने Admin QR / UPI से ${formatInr(activeMission.total_amount)} पेमेंट किया (डिजिटल COD)`
                                  : `Customer Paid via Admin QR ${formatInr(activeMission.total_amount)} (₹0 cash in hand)`}
                              </span>
                            </label>
                          </div>
                        )}

                        <div>
                          <label className="block text-xs font-bold mb-1">
                            {isHi ? 'ग्राहक से 4 अंकों का डिलीवरी OTP लिखें *' : 'Enter 4-Digit Customer Delivery OTP *'}
                          </label>
                          <input
                            id="cust-delivery-otp"
                            type="tel"
                            inputMode="numeric"
                            maxLength={4}
                            value={deliveryOtp}
                            onChange={(e) => setDeliveryOtp(e.target.value.replace(/\D/g, '').slice(0, 4))}
                            placeholder="4-digit OTP"
                            className="w-full min-h-[52px] px-4 py-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#283757] bg-white dark:bg-[#090F1E] text-center text-lg font-black tracking-[0.3em] outline-none focus:border-[#1D4ED8]"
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
                          className="w-full min-h-[48px] py-3 rounded-xl bg-[#1D4ED8] hover:bg-[#1E3A8A] disabled:opacity-50 text-white text-sm font-extrabold"
                        >
                          {isHi ? 'OTP जांचें और डिलीवरी पूरी करें' : 'Complete Delivery'}
                        </button>
                      </div>
                    )}

                    <div className="flex flex-col gap-y-3 w-full pt-1">
                      {isPickupPhase ? (
                        activeMission.store_latitude != null && activeMission.store_longitude != null && (
                          <a
                            href={`https://www.google.com/maps/dir/?api=1&destination=${activeMission.store_latitude},${activeMission.store_longitude}&travelmode=driving&dir_action=navigate`}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="w-full min-h-[48px] py-2.5 rounded-xl border border-[#BFDBFE] bg-[#EFF4FF] text-xs font-extrabold text-[#132E6B] flex items-center justify-center gap-1.5 hover:bg-blue-100"
                          >
                            <ExternalLink className="w-4 h-4" />
                            {isHi ? 'दुकान तक रास्ता देखें' : 'Navigate to Store'}
                          </a>
                        )
                      ) : (
                        activeMission.delivery_latitude != null && activeMission.delivery_longitude != null && (
                          <a
                            id="btn-navigate-customer"
                            href={`https://www.google.com/maps/dir/?api=1&destination=${activeMission.delivery_latitude},${activeMission.delivery_longitude}&travelmode=driving&dir_action=navigate`}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="w-full min-h-[48px] py-2.5 rounded-xl border border-[#BFDBFE] bg-[#EFF4FF] text-xs font-extrabold text-[#132E6B] flex items-center justify-center gap-1.5 hover:bg-blue-100"
                          >
                            <ExternalLink className="w-4 h-4" />
                            {isHi ? 'ग्राहक तक रास्ता देखें' : 'Navigate to Customer'}
                          </a>
                        )
                      )}
                      <div className="grid grid-cols-2 gap-2.5 w-full">
                        <button
                          type="button"
                          onClick={() => void openOrderChat(activeMission)}
                          className="w-full min-h-[48px] py-2.5 px-3 rounded-xl border border-[#E2E8F0] dark:border-[#283757] text-xs font-bold flex items-center justify-center gap-1.5 hover:bg-slate-50 dark:hover:bg-slate-800/50"
                        >
                          <MessageSquare className="w-4 h-4 text-[#1D4ED8] shrink-0" />
                          <span className="truncate">{isHi ? 'चैट' : 'Chat'}</span>
                        </button>
                        {isPickupPhase ? (
                          <a
                            href={activeMission.store_phone ? `tel:${activeMission.store_phone}` : undefined}
                            onClick={(e) => {
                              if (!activeMission.store_phone) {
                                e.preventDefault();
                                showToast(isHi ? 'दुकानदार का नंबर उपलब्ध नहीं' : 'Store phone unavailable');
                              }
                            }}
                            className="w-full min-h-[48px] py-2.5 px-3 rounded-xl border border-[#BFDBFE] bg-[#F8FAFC] dark:bg-[#090F1E] text-xs font-bold text-[#1D4ED8] flex items-center justify-center gap-1.5 hover:bg-[#EFF4FF]"
                          >
                            <Phone className="w-4 h-4 shrink-0" />
                            <span className="truncate">{isHi ? 'कॉल' : 'Call'}</span>
                          </a>
                        ) : (
                          <a
                            id="cust-phone-link"
                            href={activeMission.customer_phone ? `tel:${activeMission.customer_phone}` : undefined}
                            onClick={(e) => {
                              if (!activeMission.customer_phone) {
                                e.preventDefault();
                                showToast(isHi ? 'ग्राहक का नंबर उपलब्ध नहीं' : 'Customer phone unavailable');
                              }
                            }}
                            className="w-full min-h-[48px] py-2.5 px-3 rounded-xl border border-[#BFDBFE] bg-[#F8FAFC] dark:bg-[#090F1E] text-xs font-bold text-[#1D4ED8] flex items-center justify-center gap-1.5 hover:bg-[#EFF4FF]"
                          >
                            <Phone className="w-4 h-4 shrink-0" />
                            <span className="truncate">{isHi ? 'कॉल' : 'Call'}</span>
                          </a>
                        )}
                      </div>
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
                <h2 className="text-[18px] font-black">
                  {isHi ? 'हिसाब-किताब और कमाई' : 'Delivery Partner Ledger'}
                </h2>
                <p className="text-xs text-[#475569] dark:text-[#CBD5E1]">
                  {isHi
                    ? 'डिलीवरी कमाई (80% हिस्सा), बैंक पेआउट और पास में कैश का पूरा हिसाब।'
                    : '80% delivery fee share, bank payouts, and COD cash reconciliation.'}
                </p>
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div className="p-3.5 rounded-2xl bg-[#EFF4FF] dark:bg-[#131C31] border border-[#BFDBFE] dark:border-[#283757]">
                  <div className="text-[11px] font-bold text-[#475569] dark:text-[#CBD5E1]">{isHi ? 'आज की कमाई' : 'Today'}</div>
                  <div className="text-xl font-black text-[#0A1D45] dark:text-white mt-0.5">{formatInr(finances?.today_earnings ?? 0)}</div>
                </div>
                <div className="p-3.5 rounded-2xl bg-[#F8FAFC] dark:bg-[#131C31] border border-[#E2E8F0] dark:border-[#283757]">
                  <div className="text-[11px] font-bold text-[#475569] dark:text-[#CBD5E1]">{isHi ? 'इस सप्ताह' : 'This Week'}</div>
                  <div className="text-xl font-black text-[#0A1D45] dark:text-white mt-0.5">{formatInr(finances?.weekly_earnings ?? 0)}</div>
                </div>
              </div>

              <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start space-y-4 lg:space-y-0">
                <div className="lg:col-span-6 space-y-4">
                  {/* Deep Navy -> Royal Blue Earnings Hero Card */}
                  <div
                    style={{ background: 'linear-gradient(135deg, #0A1D45 0%, #1D4ED8 100%)' }}
                    className="rounded-2xl p-5 text-white shadow-md space-y-3"
                  >
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-xs font-bold text-white/80">
                        {isHi ? 'कुल डिलीवरी कमाई (80% हिस्सा)' : 'Total Earnings (80% Share)'}
                      </span>
                      <span className="px-2.5 py-0.5 rounded-full bg-white/20 text-[10px] font-extrabold text-white">
                        {isHi ? '0% कटौती' : '0% Deduction'}
                      </span>
                    </div>
                    <div className="text-3xl font-black">{formatInr(finances?.total_delivery_earnings)}</div>
                    {(finances?.compensation_earnings ?? 0) > 0 && (
                      <div className="text-[11px] text-blue-100 font-semibold">
                        {isHi
                          ? `डिलीवरी: ${formatInr(finances?.base_delivery_earnings)} • रिटर्न / मुआवजा: +${formatInr(finances?.compensation_earnings)}`
                          : `Deliveries: ${formatInr(finances?.base_delivery_earnings)} • Return/Cancel Comp: +${formatInr(finances?.compensation_earnings)}`}
                      </div>
                    )}
                    <div className="border-t border-white/20 pt-3 grid grid-cols-2 gap-3 text-xs">
                      <div>
                        <div className="text-white/75 text-[11px]">{isHi ? 'बैंक में मिला पैसा' : 'Paid to Date'}</div>
                        <div className="text-base font-extrabold">{formatInr(finances?.total_paid)}</div>
                      </div>
                      <div>
                        <div className="text-white/75 text-[11px]">{isHi ? 'उपलब्ध पेआउट' : 'Available Payout'}</div>
                        <div className="text-base font-extrabold text-amber-300">
                          {formatInr(finances?.available_for_payout ?? finances?.unpaid_balance)}
                        </div>
                        {(finances?.maturing_amount ?? 0) > 0 && (
                          <div className="text-[11px] font-semibold text-blue-100 mt-0.5">
                            {isHi
                              ? `48h में तैयार: ${formatInr(finances?.maturing_amount)}`
                              : `Clearing (<48h): ${formatInr(finances?.maturing_amount)}`}
                          </div>
                        )}
                      </div>
                    </div>
                  </div>

                  {/* COD Cash Reconciliation Card (Amber Highlighting) */}
                  <div className="bg-[#FEF3C7] dark:bg-[#2B2110] border border-[#F59E0B] rounded-2xl p-4 space-y-2">
                    <div className="flex items-center gap-2 text-sm font-extrabold text-[#92400E] dark:text-[#FCD34D]">
                      <Banknote className="w-5 h-5" />
                      {isHi ? 'पास में कैश हिसाब (शाम 7 बजे तक जमा करें)' : 'COD Cash Reconciliation (Remit by 7 PM)'}
                    </div>
                    <div className="grid grid-cols-3 gap-3 text-xs pt-1">
                      <div>
                        <span className="text-[#92400E]/80 dark:text-[#FDE68A]">{isHi ? 'कुल कैश:' : 'Collected:'}</span>
                        <strong className="block text-sm text-[#0F172A] dark:text-white">{formatInr(finances?.cod_collected_total)}</strong>
                      </div>
                      <div>
                        <span className="text-[#92400E]/80 dark:text-[#FDE68A]">{isHi ? 'जमा किया:' : 'Deposited:'}</span>
                        <strong className="block text-sm text-emerald-700 dark:text-emerald-400">{formatInr(finances?.cod_remitted_total)}</strong>
                      </div>
                      <div>
                        <span className="text-[#DC2626] font-bold">{isHi ? 'जमा शेष:' : 'Due in Hand:'}</span>
                        <strong className="block text-sm text-[#DC2626]">{formatInr(finances?.cash_collected_to_remit)}</strong>
                      </div>
                    </div>
                  </div>

                  {/* Bank Payout History & Hub COD Deposit History */}
                  {(finances?.payout_history || []).length > 0 && (
                    <div className="bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-4 space-y-2">
                      <h3 className="text-xs font-black uppercase tracking-wide text-[#475569] dark:text-[#CBD5E1]">
                        {isHi ? 'बैंक पेआउट इतिहास' : 'Payout History'}
                      </h3>
                      {finances!.payout_history.map((p) => (
                        <div key={p.id} className="flex justify-between text-xs py-1.5 border-b last:border-0 border-slate-100 dark:border-slate-800">
                          <div>
                            <div className="font-bold">{p.transaction_reference || 'UTR'}</div>
                            <div className="text-[10.5px] text-slate-500">{p.payment_date?.split('T')[0] || 'Recorded'} • {p.payment_method || 'UPI'}</div>
                          </div>
                          <span className="font-extrabold text-emerald-700">{formatInr(p.amount)}</span>
                        </div>
                      ))}
                    </div>
                  )}

                  {(finances?.deposit_history || []).length > 0 && (
                    <div className="bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-4 space-y-2">
                      <h3 className="text-xs font-black uppercase tracking-wide text-[#475569] dark:text-[#CBD5E1]">
                        {isHi ? 'हब कैश जमा इतिहास' : 'Hub Deposit History'}
                      </h3>
                      {finances!.deposit_history.map((d) => (
                        <div key={d.id} className="flex justify-between text-xs py-1.5 border-b last:border-0 border-slate-100 dark:border-slate-800">
                          <div>
                            <div className="font-bold">{d.receipt_reference || 'HUB-REC'}</div>
                            <div className="text-[10.5px] text-slate-500">{d.deposited_at?.split('T')[0] || 'Recorded'}</div>
                          </div>
                          <span className="font-extrabold text-[#1D4ED8]">{formatInr(d.amount)}</span>
                        </div>
                      ))}
                    </div>
                  )}
                </div>

                {/* Delivery-wise Trips & Adjustments */}
                <div className="lg:col-span-6 bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-4 sm:p-5 space-y-2.5 shadow-2xs">
                  <h3 className="text-sm font-extrabold">
                    {isHi ? 'डिलीवरी-वार कमाई विवरण' : 'Delivery-Wise Earnings'}
                  </h3>
                  {(finances?.trips || []).length === 0 ? (
                    <p className="text-xs text-[#475569] dark:text-[#CBD5E1] py-6 text-center">{isHi ? 'अभी कोई डिलीवरी पूरी नहीं हुई।' : 'No completed deliveries yet.'}</p>
                  ) : (
                    <div className="divide-y divide-[#E2E8F0] dark:divide-[#283757]">
                      {finances!.trips.map((tr) => (
                        <div key={tr.order_id} className="py-2.5 flex items-center justify-between text-xs">
                          <div>
                            <div className="font-bold">{tr.store_name} → {tr.customer_village || (isHi ? 'ग्राहक' : 'Customer')}</div>
                            <div className="text-[11px] text-[#475569] dark:text-[#CBD5E1]">
                              #{tr.order_id.slice(0, 8)} {tr.distance_km != null ? `• ${tr.distance_km.toFixed(1)} km` : ''} • {tr.payment_method === 'COD' ? 'COD' : isHi ? 'ऑनलाइन' : 'PREPAID'}
                            </div>
                          </div>
                          <span className="font-extrabold text-[#1D4ED8] dark:text-[#93C5FD]">+{formatInr(tr.runner_payout)}</span>
                        </div>
                      ))}
                    </div>
                  )}
                  {(finances?.adjustments || []).length > 0 && (
                    <div className="pt-3 border-t border-[#E2E8F0] dark:border-[#283757] space-y-1.5">
                      <div className="text-xs font-extrabold">
                        {isHi ? 'मुआवजा और लेजर समायोजन' : 'Compensations & Adjustments'}
                      </div>
                      {finances!.adjustments!.map((adj: any) => (
                        <div key={adj.id} className="flex items-center justify-between text-[11px] bg-[#F8FAFC] dark:bg-[#090F1E] px-2.5 py-1.5 rounded-lg">
                          <div className="min-w-0 pr-2">
                            <div className="font-bold">{String(adj.adjustment_type || '').replace(/_/g, ' ')}</div>
                            {adj.reason && <div className="text-[#475569] dark:text-[#CBD5E1] truncate">{adj.reason}</div>}
                          </div>
                          <span className={`font-extrabold shrink-0 ${Number(adj.amount) < 0 ? 'text-[#DC2626]' : 'text-[#1D4ED8]'}`}>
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

          {/* TAB 4: PROFILE (9 Clean Unnumbered Options Opening Dedicated Modals) */}
          {tab === 'profile' && (
            <div className="max-w-4xl mx-auto p-4 md:p-0 space-y-4">
              {/* Rider Header Card */}
              <div className="bg-white dark:bg-[#131C31] rounded-2xl border border-[#BFDBFE] dark:border-[#283757] p-4 flex items-center gap-3.5 shadow-2xs">
                <div className="w-14 h-14 rounded-full bg-[#132E6B] text-white flex items-center justify-center shrink-0">
                  <User className="w-7 h-7" />
                </div>
                <div className="min-w-0 flex-1">
                  <div className="text-base font-black truncate">
                    {profile.full_name || user.name || (isHi ? 'डिलीवरी साथी' : 'Delivery Partner')}
                  </div>
                  <div className="text-xs font-bold">+91 {user.phone}</div>
                  <div className="text-[11px] text-[#475569] dark:text-[#CBD5E1]">
                    {isHi ? 'वाहन' : 'Vehicle'}: {profile.vehicle_type}
                  </div>
                </div>
                <span className="px-2.5 py-1 rounded-lg bg-[#FEF3C7] border border-[#F59E0B] text-[#92400E] text-xs font-black shrink-0">
                  {(profile.rating ?? 5.0).toFixed(1)} ★
                </span>
              </div>

              {/* Exactly 9 Unnumbered Options */}
              <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
                {[
                  {
                    key: 'my_profile' as const,
                    Icon: User,
                    title: isHi ? 'मेरी प्रोफाइल' : 'My Profile',
                    sub: isHi ? 'नाम, मोबाइल और ईमेल देखें या बदलें' : 'View and update personal details',
                  },
                  {
                    key: 'vehicle' as const,
                    Icon: Bike,
                    title: isHi ? 'वाहन विवरण' : 'Vehicle Details',
                    sub: `${profile.vehicle_type}${profile.vehicle_number ? ` • ${profile.vehicle_number}` : ''}`,
                  },
                  {
                    key: 'delivery_area' as const,
                    Icon: Radar,
                    title: isHi ? 'डिलीवरी क्षेत्र' : 'Delivery Area',
                    sub: profile.service_area_village
                      ? `${profile.service_radius_km || liveRadiusKm} km • ${profile.service_area_village}`
                      : isHi ? 'अपना क्षेत्र चुनें' : 'Choose preferred delivery area',
                  },
                  {
                    key: 'kyc_payouts' as const,
                    Icon: ShieldCheck,
                    title: isHi ? 'केवाईसी और पेआउट' : 'KYC & Payouts',
                    sub: profile.payout_account_summary || profile.upi_id || (isHi ? 'बैंक और आधार केवाईसी' : 'Aadhaar KYC & Bank/UPI'),
                  },
                  {
                    key: 'app_preferences' as const,
                    Icon: SlidersHorizontal,
                    title: isHi ? 'ऐप सेटिंग्स' : 'App Preferences',
                    sub: isHi ? 'भाषा (हिंदी/EN), थीम और सूचनाएं' : 'Language (EN/HI), theme & alerts',
                  },
                  {
                    key: 'help_support' as const,
                    Icon: Headphones,
                    title: isHi ? 'मदद और सहायता' : 'Help & Support',
                    sub: 'contact@apnagaonbazaar.in',
                  },
                  {
                    key: 'legal_policies' as const,
                    Icon: Gavel,
                    title: isHi ? 'नियम और नीतियां' : 'Legal & Policies',
                    sub: isHi ? 'नियम, गोपनीयता और डिलीवरी नीतियां' : 'Terms, Privacy & Partner Policies',
                  },
                  {
                    key: 'account_settings' as const,
                    Icon: LogOut,
                    title: isHi ? 'अकाउंट सेटिंग्स' : 'Account Settings',
                    sub: isHi ? 'लॉगआउट और खाता हटाने के विकल्प' : 'Logout & Delete Account options',
                  },
                  {
                    key: 'about' as const,
                    Icon: Info,
                    title: isHi ? 'गाँव मित्र के बारे में' : 'About Gaon Mitra',
                    sub: `v${RUNNER_WEB_VERSION} • ${isHi ? 'गाँव मित्र गाइड' : 'Platform guide & version'}`,
                  },
                ].map((opt) => (
                  <button
                    key={opt.key}
                    type="button"
                    onClick={() => setProfileModal(opt.key)}
                    className="w-full bg-white dark:bg-[#131C31] rounded-2xl border border-[#E2E8F0] dark:border-[#283757] p-4 flex items-center justify-between gap-3 text-left hover:bg-[#F8FAFC] dark:hover:bg-[#1B2742] transition"
                  >
                    <div className="flex items-center gap-3 min-w-0">
                      <div className="w-10 h-10 rounded-full bg-[#EFF4FF] dark:bg-[#1B2742] text-[#1D4ED8] dark:text-[#93C5FD] flex items-center justify-center shrink-0">
                        <opt.Icon className="w-5 h-5" />
                      </div>
                      <div className="min-w-0">
                        <div className="text-sm font-extrabold truncate">{opt.title}</div>
                        <div className="text-xs text-[#475569] dark:text-[#CBD5E1] truncate">{opt.sub}</div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-slate-400 shrink-0" />
                  </button>
                ))}
              </div>
            </div>
          )}
        </main>

        {/* Mobile Fixed 4-Tab Bottom Navigation Bar */}
        <nav className="md:hidden fixed bottom-0 inset-x-0 z-30 bg-white dark:bg-[#131C31] border-t border-[#E2E8F0] dark:border-[#283757] h-16">
          <div className="max-w-5xl mx-auto h-full grid grid-cols-4">
            {[
              { id: 'missions' as const, label: isHi ? 'मिशन' : 'Missions', Icon: Compass },
              { id: 'active' as const, label: isHi ? 'सक्रिय डिलीवरी' : 'Active Run', Icon: Navigation },
              { id: 'ledger' as const, label: isHi ? 'हिसाब-किताब' : 'Ledger', Icon: Wallet },
              { id: 'profile' as const, label: isHi ? 'प्रोफाइल' : 'Profile', Icon: User },
            ].map((item) => {
              const active = tab === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setTab(item.id)}
                  className={`flex flex-col items-center justify-center gap-0.5 text-[11px] font-bold ${
                    active ? 'text-[#1D4ED8] dark:text-[#93C5FD]' : 'text-[#475569] dark:text-[#CBD5E1]'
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

      {/* 9 Dedicated Profile Sub-Modals */}
      <RunnerProfileModals
        activeModal={profileModal}
        onClose={() => setProfileModal(null)}
        lang={lang}
        onSetLang={(l) => {
          setLang(l);
          setRoleLang('runner', l);
        }}
        themeMode={themeMode}
        onSetThemeMode={updateThemeMode}
        isDark={isDark}
        notifPrefs={notifPrefs}
        onSetNotifPrefs={updateNotifPrefs}
        user={user}
        profile={profile}
        liveRadiusKm={liveRadiusKm}
        serviceCoords={serviceCoords}
        onChangeServiceCoords={setServiceCoords}
        payoutDraft={payoutDraft}
        onChangePayoutDraft={setPayoutDraft}
        tickets={tickets}
        onTicketCreated={(t) => setTickets((p) => [t, ...p])}
        onRefreshState={refreshRunnerState}
        onShowToast={showToast}
        onRequestLogout={() => setLogoutConfirmOpen(true)}
        onRequestDeleteAccount={() => setDeleteOpen(true)}
      />

      {/* Logout Confirm */}
      {logoutConfirmOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/50 flex items-center justify-center p-4">
          <div className="bg-white dark:bg-[#131C31] rounded-2xl max-w-sm w-full p-5 space-y-4">
            <h3 className="text-base font-extrabold">{isHi ? 'लॉगआउट पक्का करें' : 'Confirm Logout'}</h3>
            <p className="text-xs text-[#475569] dark:text-[#CBD5E1]">{isHi ? 'क्या आप वाकई ऐप से लॉगआउट करना चाहते हैं?' : 'Are you sure you want to logout?'}</p>
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => setLogoutConfirmOpen(false)} className="px-4 py-2 text-xs font-bold text-[#475569]">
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
          <div className="bg-white dark:bg-[#131C31] rounded-2xl max-w-sm w-full p-5 space-y-3 shadow-2xl">
            <h3 className="text-base font-extrabold">
              {returnOtpModal.action === 'PICKUP_COMPLETE'
                ? (isHi ? 'रिटर्न पिकअप OTP जाँचें' : 'Verify Return Pickup OTP')
                : (isHi ? 'एक्सचेंज डिलीवरी OTP जाँचें' : 'Verify Exchange Delivery OTP')}
            </h3>
            <p className="text-xs text-[#475569] dark:text-[#CBD5E1]">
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
              className="w-full px-3 py-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#283757] text-center text-base font-black tracking-widest"
            />
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => setReturnOtpModal(null)}
                className="flex-1 py-2.5 rounded-xl border border-[#E2E8F0] dark:border-[#283757] text-xs font-bold"
              >
                {isHi ? 'रद्द करें' : 'Cancel'}
              </button>
              <button
                type="button"
                disabled={actionBusy || returnOtpInput.length < 4}
                onClick={() => void handleReturnAction(returnOtpModal.ret.id, returnOtpModal.action, returnOtpInput)}
                className="flex-1 py-2.5 rounded-xl bg-[#1D4ED8] text-white text-xs font-extrabold disabled:opacity-50"
              >
                {isHi ? 'सत्यापित करें' : 'Verify & Complete'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Order Chat Modal with Live Location Pin outside input + Preview Confirm */}
      {chatOrder && (() => {
        const chatIsPickup = ['RUNNER_ASSIGNED', 'ASSIGNED', 'PACKED'].includes((chatOrder.status || '').toUpperCase());
        const chatPartnerName = chatIsPickup
          ? chatOrder.store_name || (isHi ? 'दुकान' : 'Store')
          : chatOrder.customer_name || (isHi ? 'ग्राहक' : 'Customer');
        const chatPartnerPhone = chatIsPickup ? chatOrder.store_phone : chatOrder.customer_phone;
        return (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white dark:bg-[#131C31] rounded-2xl max-w-md w-full p-5 space-y-3 shadow-2xl">
            <div className="flex items-center justify-between gap-2">
              <div className="min-w-0">
                <h3 className="text-sm font-extrabold truncate">
                  {chatPartnerName}
                </h3>
                <div className="text-[11px] font-semibold text-[#475569] dark:text-[#CBD5E1]">
                  #{chatOrder.order_id || chatOrder.id.slice(0, 8)} • {chatIsPickup ? (isHi ? 'दुकानदार' : 'Store Pickup') : (isHi ? 'ग्राहक' : 'Customer')}
                </div>
              </div>
              <div className="flex items-center gap-1.5 shrink-0">
                {chatPartnerPhone && (
                  <a href={`tel:${chatPartnerPhone}`} className="p-1.5 rounded-lg bg-[#EFF4FF] text-[#1D4ED8]" title={isHi ? 'कॉल करें' : 'Call'}>
                    <Phone className="w-4 h-4" />
                  </a>
                )}
                <button type="button" onClick={() => { setChatOrder(null); setChatLocPreview(null); }} className="p-1 text-[#475569]">
                  <X className="w-5 h-5" />
                </button>
              </div>
            </div>
            <div className="max-h-60 overflow-y-auto space-y-2 p-2.5 rounded-xl bg-[#F8FAFC] dark:bg-[#090F1E] border border-[#E2E8F0] dark:border-[#283757]">
              {chatMessages.length === 0 ? (
                <p className="text-xs text-[#94A3B8] text-center py-4">{isHi ? 'अभी कोई संदेश नहीं है।' : 'No messages yet.'}</p>
              ) : (
                chatMessages.map((m) => {
                  const rawBody = (m.content ?? m.message ?? '').trim();
                  const msgType = (m.message_type || 'TEXT').toUpperCase();
                  let cardLat = m.latitude;
                  let cardLng = m.longitude;
                  let cardTitle = (m.location_title || rawBody || '').trim();
                  if ((cardLat == null || cardLng == null) && rawBody.startsWith('LIVE_LOCATION_START:')) {
                    const parts = rawBody.slice('LIVE_LOCATION_START:'.length).split('|');
                    const coords = (parts[0] || '').split(',');
                    if (coords.length === 2) {
                      const pLat = Number(coords[0]);
                      const pLng = Number(coords[1]);
                      if (Number.isFinite(pLat) && Number.isFinite(pLng)) {
                        cardLat = pLat;
                        cardLng = pLng;
                        cardTitle = (parts[1] || '').trim() || 'Live Location';
                      }
                    }
                  }
                  const isLocationCard =
                    msgType === 'LOCATION_PIN' ||
                    msgType === 'LIVE_LOCATION' ||
                    msgType === 'LIVE_LOCATION_START' ||
                    (cardLat != null && cardLng != null);
                  const isMe = m.sender_role === 'runner';
                  if (isLocationCard && cardLat != null && cardLng != null) {
                    return (
                      <div key={m.id} className={`text-xs p-3 rounded-xl max-w-[88%] border border-[#93C5FD] ${isMe ? 'ml-auto bg-[#EFF4FF] text-[#0A1D45]' : 'bg-white dark:bg-[#131C31]'}`}>
                        <div className="flex items-start gap-1.5 font-extrabold">
                          <MapPin className="w-4 h-4 text-[#1D4ED8] shrink-0 mt-0.5" />
                          <span>{cardTitle || (isHi ? 'साझा किया गया स्थान' : 'Shared Location Pin')}</span>
                        </div>
                        <a
                          href={`https://www.google.com/maps/search/?api=1&query=${cardLat},${cardLng}`}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="mt-2 w-full py-1.5 px-2.5 rounded-lg bg-[#1D4ED8] text-white text-[11px] font-bold inline-flex items-center justify-center gap-1 hover:bg-[#1E3A8A]"
                        >
                          <Navigation className="w-3.5 h-3.5" />
                          {isHi ? 'Google Maps में खोलें' : 'Open in Google Maps'}
                        </a>
                      </div>
                    );
                  }
                  return (
                    <div key={m.id} className={`text-xs px-3 py-1.5 rounded-xl max-w-[85%] ${isMe ? 'ml-auto bg-[#1D4ED8] text-white' : 'bg-white dark:bg-[#131C31] border border-[#E2E8F0] dark:border-[#283757]'}`}>
                      <div className="text-[10px] opacity-75 font-bold uppercase">{m.sender_name || m.sender_role}</div>
                      <div>{rawBody}</div>
                    </div>
                  );
                })
              )}
            </div>
            {chatLocPreview && (
              <div className="p-3 rounded-xl bg-[#EFF4FF] dark:bg-[#1B2742] border border-[#BFDBFE] space-y-2 text-xs">
                <div className="font-extrabold text-[#132E6B] dark:text-white flex items-center gap-1.5">
                  <MapPin className="w-4 h-4 text-[#1D4ED8]" />
                  {isHi ? 'लाइव लोकेशन भेजें?' : 'Share live location?'}
                </div>
                <div className="text-[#475569] dark:text-[#CBD5E1]">{chatLocPreview.address}</div>
                <div className="flex gap-2">
                  <button
                    type="button"
                    onClick={() => setChatLocPreview(null)}
                    className="flex-1 py-1.5 rounded-lg border border-slate-300 text-xs font-bold"
                  >
                    {isHi ? 'रद्द करें' : 'Cancel'}
                  </button>
                  <button
                    type="button"
                    onClick={async () => {
                      if (!chatOrder) return;
                      try {
                        const sent = await apiFetch<OrderMessage>('runner', `/orders/${chatOrder.id}/messages`, {
                          method: 'POST',
                          body: JSON.stringify({
                            message_type: 'LIVE_LOCATION',
                            content: chatLocPreview.address,
                            latitude: chatLocPreview.lat,
                            longitude: chatLocPreview.lng,
                            location_title: chatLocPreview.address,
                          }),
                        });
                        setChatMessages((p) => [...p, sent]);
                        setChatLocPreview(null);
                      } catch (err) {
                        showToast(err instanceof Error ? err.message : 'Failed to send location');
                      }
                    }}
                    className="flex-1 py-1.5 rounded-lg bg-[#1D4ED8] text-white text-xs font-extrabold"
                  >
                    {isHi ? 'लोकेशन भेजें' : 'Share Live Location'}
                  </button>
                </div>
              </div>
            )}
            <form onSubmit={sendOrderChat} className="flex items-center gap-2">
              <button
                type="button"
                disabled={chatDetectingLoc}
                title={isHi ? 'लाइव लोकेशन भेजें' : 'Share Live Location'}
                onClick={() => {
                  if (!navigator.geolocation) {
                    showToast(isHi ? 'लोकेशन उपलब्ध नहीं है' : 'Geolocation unavailable');
                    return;
                  }
                  setChatDetectingLoc(true);
                  navigator.geolocation.getCurrentPosition(
                    async (pos) => {
                      const lat = pos.coords.latitude;
                      const lng = pos.coords.longitude;
                      const geo = await reverseGeocodeCoords('runner', lat, lng).catch(() => null);
                      const placeParts = [geo?.landmark || geo?.tola, geo?.village || geo?.block, geo?.district].filter(Boolean);
                      const fallbackParts = (geo?.display_name || '').split(',').slice(0, 2).map((s) => s.trim()).filter(Boolean);
                      const chosen = placeParts.length > 0 ? Array.from(new Set(placeParts)).slice(0, 2) : fallbackParts;
                      const placeName = chosen.join(', ') || (isHi ? 'वर्तमान स्थान' : 'Current Location');
                      setChatLocPreview({ lat, lng, address: placeName });
                      setChatDetectingLoc(false);
                    },
                    () => {
                      setChatDetectingLoc(false);
                      showToast(isHi ? 'लोकेशन नहीं मिल सकी' : 'Could not detect location');
                    },
                    { enableHighAccuracy: true, timeout: 6000 }
                  );
                }}
                className="p-2.5 rounded-xl bg-[#EFF4FF] border border-[#BFDBFE] text-[#1D4ED8] shrink-0"
              >
                <Crosshair className="w-4 h-4" />
              </button>
              <input type="text" value={chatText} onChange={(e) => setChatText(e.target.value)} placeholder={isHi ? 'संदेश लिखें...' : 'Write message...'} className="flex-1 px-3 py-2 rounded-xl border border-[#E2E8F0] dark:border-[#283757] bg-white dark:bg-[#090F1E] text-xs" />
              <button type="submit" className="px-3.5 py-2 rounded-xl bg-[#1D4ED8] text-white shrink-0">
                <Send className="w-4 h-4" />
              </button>
            </form>
          </div>
        </div>
        );
      })()}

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
        <div className="fixed bottom-20 left-1/2 -translate-x-1/2 z-50 px-4 py-2.5 rounded-xl bg-[#0A1D45] text-white text-xs font-extrabold shadow-xl">
          {toast}
        </div>
      )}
      </div>
    </div>
  );
};

export default RunnerApp;
