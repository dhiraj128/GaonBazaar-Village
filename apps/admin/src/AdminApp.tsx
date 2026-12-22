import React, { useState, useEffect, useCallback } from 'react';
import { Sidebar } from './components/Sidebar';
import type { NavTab } from './components/Sidebar';
import { Header } from './components/Header';
import { LoginView } from './components/LoginView';
import { UnauthorizedScreen } from './components/UnauthorizedScreen';
import { DashboardView } from './components/DashboardView';
import { KycUsersView } from './components/KycUsersView';
import { OrdersGodModeView } from './components/OrdersGodModeView';
import { LiveMapView } from './components/LiveMapView';
import { FinancialsLedgerView } from './components/FinancialsLedgerView';
import { CatalogSettingsView } from './components/CatalogSettingsView';
import { TicketsView } from './components/TicketsView';
import { RefundsView } from './components/RefundsView';
import { AuditLogsView } from './components/AuditLogsView';
import { ErrorBoundary } from './components/ErrorBoundary';

import { adminApi } from './api';
import type { Language } from './i18n';
import type {
  AdminOverview,
  ExceptionAlert,
  HourlyTrendsData,
  PendingKycApplicant,
  KycApplicationsResponse,
  DirectoryUser,
  OrderItemRecord,
  RiderMapPin,
  DemandHeatmapZone,
  CodReconciliationItem,
  SettlementLedger,
  CatalogItem,
  CategoryRecord,
  PendingVendorProduct,
  CatalogImageIssuesReport,
  PromoCodeItem,
  PlatformSettings,
  SupportTicketItem,
  AuditLogItem,
  AdminUser,
  AdminRole,
  AdminDataScope,
  AdminVendorStorePin,
} from './types';

export function AdminApp() {
  const [lang, setLang] = useState<Language>(() => {
    try {
      return (localStorage.getItem('gaonbazaar_admin_lang') as Language) || 'en';
    } catch {
      return 'en';
    }
  });

  const [isAuthenticated, setIsAuthenticated] = useState<boolean>(() => adminApi.isAuthenticated());
  const [currentUser, setCurrentUser] = useState<AdminUser | null>(() => adminApi.getCurrentUser());
  const [currentTab, setCurrentTab] = useState<NavTab>('dashboard');
  const [isSidebarCollapsed, setIsSidebarCollapsed] = useState<boolean>(false);
  const [isMobileMenuOpen, setIsMobileMenuOpen] = useState<boolean>(false);
  const [isLoading, setIsLoading] = useState<boolean>(false);

  // Unauthorized Gatekeeper State
  const [isUnauthorized, setIsUnauthorized] = useState<boolean>(false);
  const [unauthorizedRole, setUnauthorizedRole] = useState<string>('customer');
  const [unauthorizedPhone, setUnauthorizedPhone] = useState<string>('');
  const [sessionNotice, setSessionNotice] = useState<string | null>(null);

  // Core Data States
  const [overview, setOverview] = useState<AdminOverview | null>(null);
  const [alerts, setAlerts] = useState<ExceptionAlert[]>([]);
  const [trends, setTrends] = useState<HourlyTrendsData | null>(null);
  const [pendingKyc, setPendingKyc] = useState<PendingKycApplicant[]>([]);
  const [kycApplications, setKycApplications] = useState<KycApplicationsResponse | null>(null);
  const [directoryUsers, setDirectoryUsers] = useState<DirectoryUser[]>([]);
  const [orders, setOrders] = useState<OrderItemRecord[]>([]);
  const [riders, setRiders] = useState<RiderMapPin[]>([]);
  const [heatmaps, setHeatmaps] = useState<DemandHeatmapZone[]>([]);
  const [codReconciliation, setCodReconciliation] = useState<CodReconciliationItem[]>([]);
  const [settlements, setSettlements] = useState<SettlementLedger | null>(null);
  const [catalog, setCatalog] = useState<CatalogItem[]>([]);
  const [categories, setCategories] = useState<CategoryRecord[]>([]);
  const [pendingVendorProducts, setPendingVendorProducts] = useState<PendingVendorProduct[]>([]);
  const [imageIssues, setImageIssues] = useState<CatalogImageIssuesReport | null>(null);
  const [settings, setSettings] = useState<PlatformSettings | null>(null);
  const [promos, setPromos] = useState<PromoCodeItem[]>([]);
  const [tickets, setTickets] = useState<SupportTicketItem[]>([]);
  const [auditLogs, setAuditLogs] = useState<AuditLogItem[]>([]);
  const [dataScope, setDataScope] = useState<AdminDataScope>('production');
  const [stores, setStores] = useState<AdminVendorStorePin[]>([]);

  useEffect(() => {
    document.title = 'GaonBazaar Super Admin | कमांड सेंटर';
    // Strict RBAC gate check on mount:
    // Allow only super_admin, admin, or hub_manager sessions.
    const user = adminApi.getCurrentUser();
    if (user && user.role !== 'super_admin' && user.role !== 'admin' && user.role !== 'hub_manager') {
      adminApi.logout();
      setIsAuthenticated(false);
      setCurrentUser(null);
      setIsUnauthorized(true);
      setUnauthorizedRole(user.role || 'customer');
      setUnauthorizedPhone(user.phone || '');
    }

    const handleSessionInvalidated = (evt?: Event) => {
      const reason = (evt as CustomEvent | undefined)?.detail?.reason;
      adminApi.logout();
      setIsAuthenticated(false);
      setCurrentUser(null);
      if (reason === 'expired') {
        setSessionNotice(
          lang === 'hi'
            ? 'आपका एडमिन सत्र समाप्त हो गया है। लंबित आवेदन देखने के लिए कृपया पुनः साइन इन करें।'
            : 'Your admin session expired. Please sign in again to view pending applications.'
        );
      }
    };
    window.addEventListener('gb-admin-unauthorized', handleSessionInvalidated);
    return () => {
      window.removeEventListener('gb-admin-unauthorized', handleSessionInvalidated);
    };
  }, []);

  const handleToggleLang = () => {
    setLang((prev) => {
      const next: Language = prev === 'en' ? 'hi' : 'en';
      try {
        localStorage.setItem('gaonbazaar_admin_lang', next);
      } catch {}
      return next;
    });
  };

  const fetchAllData = useCallback(async () => {
    if (!adminApi.isAuthenticated()) return;
    setIsLoading(true);
    try {
      const [
        ov,
        al,
        tr,
        kyc,
        dir,
        ord,
        mapRiders,
        mapHeat,
        cod,
        sett,
        cat,
        settRules,
        prm,
        tck,
        logs,
        cats,
        pendProds,
        imgIss,
        vendorsRes,
        kycAppsRes,
      ] = await Promise.allSettled([
        adminApi.getOverview(dataScope),
        adminApi.getCriticalAlerts(dataScope),
        adminApi.getHourlyTrends(dataScope),
        adminApi.getPendingKyc(dataScope),
        adminApi.getActiveDirectory(undefined, undefined, dataScope),
        adminApi.getOrders(dataScope),
        adminApi.getMapRiders(dataScope),
        adminApi.getDemandHeatmaps(dataScope),
        adminApi.getCodReconciliation(dataScope),
        adminApi.getSettlements(dataScope),
        adminApi.getCatalog(),
        adminApi.getSettings(),
        adminApi.getPromos(),
        adminApi.getTickets(undefined, undefined, dataScope),
        adminApi.getAuditLogs(undefined, dataScope),
        adminApi.getCategories(),
        adminApi.getPendingVendorProducts('ALL', dataScope),
        adminApi.getCatalogImageIssues(dataScope),
        adminApi.getVendors(dataScope),
        adminApi.getKycApplications({ scope: dataScope }),
      ]);

      if (ov.status === 'fulfilled') setOverview(ov.value);
      if (al.status === 'fulfilled') setAlerts(al.value);
      if (tr.status === 'fulfilled') setTrends(tr.value);
      if (kyc.status === 'fulfilled') setPendingKyc(kyc.value);
      if (dir.status === 'fulfilled') setDirectoryUsers(dir.value);
      if (ord.status === 'fulfilled') setOrders(ord.value);
      if (mapRiders.status === 'fulfilled') setRiders(mapRiders.value);
      if (mapHeat.status === 'fulfilled') setHeatmaps(mapHeat.value);
      if (cod.status === 'fulfilled') setCodReconciliation(cod.value);
      if (sett.status === 'fulfilled') setSettlements(sett.value);
      if (cat.status === 'fulfilled') setCatalog(cat.value);
      if (settRules.status === 'fulfilled') setSettings(settRules.value);
      if (prm.status === 'fulfilled') setPromos(prm.value);
      if (tck.status === 'fulfilled') setTickets(tck.value);
      if (logs.status === 'fulfilled') setAuditLogs(logs.value);
      if (cats.status === 'fulfilled') setCategories(cats.value);
      if (pendProds.status === 'fulfilled') setPendingVendorProducts(pendProds.value);
      if (imgIss.status === 'fulfilled') setImageIssues(imgIss.value);
      if (vendorsRes.status === 'fulfilled') setStores(Array.isArray(vendorsRes.value) ? vendorsRes.value : []);
      if (kycAppsRes.status === 'fulfilled') setKycApplications(kycAppsRes.value);
    } catch (err) {
      console.error('Failed to sync admin data', err);
    } finally {
      setIsLoading(false);
    }
  }, [dataScope]);

  // Connect to Real-Time WebSocket for Live Updates
  useEffect(() => {
    if (!isAuthenticated) return;

    fetchAllData();

    const cleanupWs = adminApi.connectOperationsWebSocket(
      (event) => {
        if (event.type === 'ORDER_STATUS_UPDATED' || event.type === 'ORDER_CANCELLED') {
          adminApi.getOrders(dataScope).then(setOrders).catch(() => {});
          adminApi.getOverview(dataScope).then(setOverview).catch(() => {});
        } else if (event.type === 'RIDER_LOCATION') {
          setRiders((prev) =>
            prev.map((r) =>
              r.runner_id === event.data.runner_id
                ? { ...r, latitude: event.data.latitude, longitude: event.data.longitude, battery_level: event.data.battery_level }
                : r
            )
          );
        } else if (event.type === 'EXCEPTION_ALERT') {
          setAlerts((prev) => [event.data, ...prev.filter((a) => a.id !== event.data.id)]);
        } else if (event.type === 'KYC_STATUS_UPDATED') {
          adminApi.getPendingKyc(dataScope).then(setPendingKyc).catch(() => {});
          adminApi.getKycApplications({ scope: dataScope }).then(setKycApplications).catch(() => {});
          adminApi.getActiveDirectory(undefined, undefined, dataScope).then(setDirectoryUsers).catch(() => {});
          adminApi.getOverview(dataScope).then(setOverview).catch(() => {});
          adminApi.getAuditLogs(undefined, dataScope).then(setAuditLogs).catch(() => {});
        }
      },
      (err) => {
        console.warn('WebSocket notification notice', err);
      }
    );

    const interval = setInterval(fetchAllData, 15000);

    return () => {
      cleanupWs();
      clearInterval(interval);
    };
  }, [isAuthenticated, fetchAllData, dataScope]);

  const handleLoginSuccess = (user: AdminUser) => {
    // Database enforcement: Allow super_admin, admin, or hub_manager
    if (user.role !== 'super_admin' && user.role !== 'admin' && user.role !== 'hub_manager') {
      adminApi.logout();
      setIsAuthenticated(false);
      setCurrentUser(null);
      setUnauthorizedRole(user.role || 'customer');
      setUnauthorizedPhone(user.phone || '');
      setIsUnauthorized(true);
      return;
    }
    setCurrentUser(user);
    setIsAuthenticated(true);
    setIsUnauthorized(false);
    setSessionNotice(null);
  };

  const handleUnauthorizedRole = (role: string, phone: string) => {
    adminApi.logout();
    setIsAuthenticated(false);
    setCurrentUser(null);
    setUnauthorizedRole(role);
    setUnauthorizedPhone(phone);
    setIsUnauthorized(true);
  };

  const handleLogout = () => {
    adminApi.logout();
    setIsAuthenticated(false);
    setCurrentUser(null);
    setIsUnauthorized(false);
  };

  // Module 1 Alert Handlers
  const handleResolveAlert = async (alertId: string) => {
    await adminApi.resolveAlert(alertId);
    setAlerts((prev) => prev.filter((a) => a.id !== alertId));
  };

  // Module 2 KYC Handlers
  const handleOpenSideBySide = async (type: 'vendor' | 'runner', id: string) => {
    return adminApi.getKycSideBySide(type, id);
  };

  const handleApproveKyc = async (type: 'vendor' | 'runner', id: string, remarks?: string) => {
    await adminApi.approveKyc(type, id, remarks);
    await fetchAllData();
  };

  const handleRejectKyc = async (type: 'vendor' | 'runner', id: string, reason: string, remarks?: string) => {
    await adminApi.rejectKyc(type, id, reason, remarks);
    await fetchAllData();
  };

  const handleRequestCorrection = async (type: 'vendor' | 'runner', id: string, reason: string, remarks?: string) => {
    await adminApi.requestKycCorrection(type, id, reason, remarks);
    await fetchAllData();
  };

  const handleToggleUserStatus = async (userId: string, isActive: boolean, reason?: string) => {
    await adminApi.toggleUserSuspension(userId, isActive, reason);
    await fetchAllData();
  };

  // Module 3 Orders God Mode Handlers
  const handleUpdateOrderStatus = async (orderId: string, status: string, cashCollected?: boolean) => {
    await adminApi.updateOrderStatus(orderId, status, cashCollected);
    await fetchAllData();
  };

  const handleGodModeCancel = async (
    orderId: string,
    reason?: string,
    autoRefund?: boolean,
    responsibility?: string,
    markAbusive?: boolean
  ) => {
    await adminApi.godModeCancelOrder(orderId, reason, autoRefund, responsibility, markAbusive);
    await fetchAllData();
  };

  const handleGodModeRefund = async (orderId: string, amount: number, reason?: string) => {
    await adminApi.godModeIssueRefund(orderId, amount, reason);
    await fetchAllData();
  };

  const handleGodModeReassignRunner = async (orderId: string, runnerId: string, notes?: string) => {
    await adminApi.godModeReassignRunner(orderId, runnerId, notes);
    await fetchAllData();
  };

  const handleGodModeOverrideStock = async (orderId: string, productId: string, isAvailable: boolean) => {
    await adminApi.godModeOverrideStock(orderId, productId, isAvailable);
    await fetchAllData();
  };

  // Module 4 Live Map Handlers
  const handlePingRider = async (runnerId: string, lat: number, lng: number) => {
    await adminApi.pingRiderLocation(runnerId, lat, lng);
  };

  const handleNotifyRedZone = async (zoneName: string, lat: number, lng: number, message?: string) => {
    await adminApi.notifyRidersToRedZone(zoneName, lat, lng, message);
  };

  const handleUpdateStoreRadius = async (storeId: string, radiusKm: number) => {
    await adminApi.updateStoreDeliveryRadius(storeId, radiusKm);
    await fetchAllData();
  };

  // Module 5 Financials Handlers
  const handleRecordCodDeposit = async (runnerId: string, amount: number, receiptReference?: string, notes?: string) => {
    await adminApi.recordCodDeposit(runnerId, amount, receiptReference, notes);
    await fetchAllData();
  };

  const handleDownloadVendorCsv = async () => {
    try {
      const blob = await adminApi.downloadVendorPayoutsCsv(dataScope);
      const url = window.URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `gaonbazaar_vendor_payouts_${dataScope}_${new Date().toISOString().slice(0, 10)}.csv`;
      document.body.appendChild(a);
      a.click();
      a.remove();
    } catch (err: any) {
      alert(`Download failed: ${err.message}`);
    }
  };

  const handleDownloadRunnerCsv = async () => {
    try {
      const blob = await adminApi.downloadRunnerPayoutsCsv(dataScope);
      const url = window.URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `gaonbazaar_runner_payouts_${dataScope}_${new Date().toISOString().slice(0, 10)}.csv`;
      document.body.appendChild(a);
      a.click();
      a.remove();
    } catch (err: any) {
      alert(`Download failed: ${err.message}`);
    }
  };

  // Module 6 Catalog & Pricing Handlers
  const handleAddCatalogItem = async (item: CatalogItem) => {
    await adminApi.addCatalogItem(item);
    await fetchAllData();
  };

  const handleUpdateCatalogItem = async (id: string, item: Partial<CatalogItem>) => {
    await adminApi.updateCatalogItem(id, item);
    await fetchAllData();
  };

  const handleDeleteCatalogItem = async (id: string) => {
    await adminApi.deleteCatalogItem(id);
    await fetchAllData();
  };

  const handleCreateCategory = async (cat: Partial<CategoryRecord> & { id: string; name_en: string; name_hi: string }) => {
    await adminApi.createCategory(cat);
    await fetchAllData();
  };

  const handleUpdateCategory = async (id: string, cat: Partial<CategoryRecord>) => {
    await adminApi.updateCategory(id, cat);
    await fetchAllData();
  };

  const handleDeleteCategory = async (id: string) => {
    await adminApi.deleteCategory(id);
    await fetchAllData();
  };

  const handleReviewVendorProduct = async (
    productId: string,
    payload: {
      status: 'approved' | 'rejected' | 'pending_review' | 'APPROVED' | 'REJECTED' | 'PENDING_APPROVAL';
      notes?: string;
      rejection_reason?: string;
      admin_markup_override?: number;
      clear_admin_markup_override?: boolean;
      mrp?: number;
      image_url?: string;
      image_verified?: boolean;
      promote_to_catalog?: boolean;
      category?: string;
      brand?: string;
    }
  ) => {
    await adminApi.reviewVendorProduct(productId, payload);
    await fetchAllData();
  };

  const handleUpdateSettings = async (newSettings: Partial<PlatformSettings>) => {
    await adminApi.updateSettings(newSettings);
    await fetchAllData();
  };

  const handleCreatePromo = async (code: string, discountPct: number, minOrder: number, maxDiscount: number) => {
    await adminApi.createPromo(code, discountPct, minOrder, maxDiscount);
    await fetchAllData();
  };

  const handleUpdateTicketStatus = async (id: string, status: 'OPEN' | 'RESOLVED' | 'CLOSED', notes?: string) => {
    await adminApi.updateTicketStatus(id, status, notes);
    await fetchAllData();
  };

  // 1. Unauthorized Screen Guard (Requirement 2)
  if (isUnauthorized) {
    return (
      <UnauthorizedScreen
        lang={lang}
        onReturnToLogin={() => setIsUnauthorized(false)}
        detectedRole={unauthorizedRole}
        userPhone={unauthorizedPhone}
      />
    );
  }

  // 2. Unauthenticated Login Gate
  if (!isAuthenticated) {
    return (
      <LoginView
        onLoginSuccess={handleLoginSuccess}
        onUnauthorizedRole={handleUnauthorizedRole}
        lang={lang}
        onToggleLang={handleToggleLang}
        sessionNotice={sessionNotice}
      />
    );
  }

  const activeOrdersCount = orders.filter(
    (o) => o.status !== 'DELIVERED' && o.status !== 'CANCELLED'
  ).length;
  const criticalAlertsCount = alerts.filter(
    (a) => a.severity === 'CRITICAL' || a.type === 'SOS_RIDER'
  ).length;
  const openTicketsCount = tickets.filter((t) => t.status === 'OPEN').length;

  return (
    <div className="min-h-screen bg-slate-50 flex font-sans">
      {/* Sidebar (Left, Fixed, Collapsible) */}
      <Sidebar
        currentTab={currentTab}
        onSelectTab={setCurrentTab}
        pendingKycCount={pendingKyc.length}
        activeOrdersCount={activeOrdersCount}
        criticalAlertsCount={criticalAlertsCount}
        openTicketsCount={openTicketsCount}
        isCollapsed={isSidebarCollapsed}
        onToggleCollapse={() => setIsSidebarCollapsed(!isSidebarCollapsed)}
        isMobileOpen={isMobileMenuOpen}
        onCloseMobile={() => setIsMobileMenuOpen(false)}
        lang={lang}
      />

      {/* Main Content Area (Right, Dynamic) */}
      <div
        className={`flex-1 flex flex-col min-w-0 min-h-screen transition-all duration-300 ml-0 ${
          isSidebarCollapsed ? 'lg:ml-20' : 'lg:ml-64'
        }`}
      >
        {/* Sticky Top Nav */}
        <Header
          currentTab={currentTab}
          onRefresh={fetchAllData}
          isLoading={isLoading}
          currentUser={currentUser}
          onLogout={handleLogout}
          alerts={alerts}
          onResolveAlert={handleResolveAlert}
          isSidebarCollapsed={isSidebarCollapsed}
          onOpenMobileMenu={() => setIsMobileMenuOpen(true)}
          lang={lang}
          onToggleLang={handleToggleLang}
          dataScope={dataScope}
          onChangeScope={setDataScope}
        />

        {/* Dynamic View Body */}
        <main className="flex-1 p-4 sm:p-6 lg:p-8 mt-16 max-w-7xl w-full mx-auto overflow-x-hidden">
          <ErrorBoundary key={currentTab} sectionTitle={currentTab}>
            {currentTab === 'dashboard' && (
              <DashboardView
                overview={overview}
                alerts={alerts}
                trends={trends}
                onNavigate={setCurrentTab}
                onResolveAlert={handleResolveAlert}
              />
            )}

            {currentTab === 'users' && (
              <KycUsersView
                pendingApplicants={pendingKyc}
                kycApplications={kycApplications}
                directoryUsers={directoryUsers}
                onOpenSideBySide={handleOpenSideBySide}
                onApprove={handleApproveKyc}
                onReject={handleRejectKyc}
                onRequestCorrection={handleRequestCorrection}
                onToggleUserStatus={handleToggleUserStatus}
                lang={lang}
                scope={dataScope}
              />
            )}

            {currentTab === 'orders' && (
              <OrdersGodModeView
                orders={orders}
                riders={riders}
                onUpdateStatus={handleUpdateOrderStatus}
                onGodModeCancel={handleGodModeCancel}
                onGodModeRefund={handleGodModeRefund}
                onGodModeReassignRunner={handleGodModeReassignRunner}
                onGodModeOverrideStock={handleGodModeOverrideStock}
                lang={lang}
              />
            )}

            {currentTab === 'map' && (
              <LiveMapView
                riders={riders}
                heatmaps={heatmaps}
                stores={stores}
                maxDeliveryRadiusKm={settings?.max_delivery_radius_km || overview?.max_delivery_radius_km || 8}
                onUpdateStoreRadius={handleUpdateStoreRadius}
                onPingRider={handlePingRider}
                onNotifyRedZone={handleNotifyRedZone}
                onRefresh={fetchAllData}
              />
            )}

            {currentTab === 'financials' && (
              <FinancialsLedgerView
                ledger={settlements}
                codItems={codReconciliation}
                onRecordCodDeposit={handleRecordCodDeposit}
                onDownloadVendorCsv={handleDownloadVendorCsv}
                onDownloadRunnerCsv={handleDownloadRunnerCsv}
                onRefresh={fetchAllData}
                lang={lang}
                scope={dataScope}
              />
            )}

            {currentTab === 'catalog' && (
              <CatalogSettingsView
                catalog={catalog}
                categories={categories}
                pendingVendorProducts={pendingVendorProducts}
                imageIssues={imageIssues}
                settings={settings}
                promos={promos}
                onAddCatalogItem={handleAddCatalogItem}
                onUpdateCatalogItem={handleUpdateCatalogItem}
                onDeleteCatalogItem={handleDeleteCatalogItem}
                onCreateCategory={handleCreateCategory}
                onUpdateCategory={handleUpdateCategory}
                onDeleteCategory={handleDeleteCategory}
                onReviewVendorProduct={handleReviewVendorProduct}
                onUpdateSettings={handleUpdateSettings}
                onCreatePromo={handleCreatePromo}
                onRefreshCatalog={fetchAllData}
              />
            )}

            {currentTab === 'tickets' && (
              <TicketsView tickets={tickets} onUpdateStatus={handleUpdateTicketStatus} scope={dataScope} />
            )}

            {currentTab === 'refunds' && <RefundsView scope={dataScope} />}

            {currentTab === 'audit' && <AuditLogsView logs={auditLogs} />}
          </ErrorBoundary>
        </main>
      </div>
    </div>
  );
}

export default AdminApp;
