import React, { useCallback, useEffect, useState } from 'react';
import {
  Boxes,
  CheckCircle2,
  ClipboardList,
  Clock,
  Globe,
  Headphones,
  IndianRupee,
  Landmark,
  Loader2,
  LogOut,
  MapPin,
  MessageSquare,
  PackageOpen,
  Plus,
  RefreshCw,
  Search,
  Send,
  ShieldCheck,
  Store,
  Upload,
  User,
  Wallet,
  X,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
  fileToBase64,
  formatInr,
  getRoleLang,
  getRoleUser,
  hasRoleSession,
  hasSavedRoleLang,
  logoutRoleSession,
  reverseGeocodeCoords,
  setRoleLang,
  updateRoleUserCache,
  type CategoryItem,
  type GlobalCatalogProduct,
  type OrderMessage,
  type OrderRecord,
  type PortalLang,
  type PortalUser,
  type ProductItem,
  type StoreItem,
  type SupportTicketItem,
  type VendorFinances,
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
  ProductThumbnail,
  SplashScreenView,
  StatusBadge,
  type NotificationItemData,
} from '../shared/components';
import LeafletMap from '../shared/LeafletMap';
import PayoutStep, { type PayoutDraft } from '../shared/PayoutStep';
import VendorOnboardingWizard from './VendorOnboardingWizard';

type VendorTab = 'orders' | 'inventory' | 'ledger' | 'profile';
type OrderSubTab = 'NEW' | 'PREPARING' | 'READY' | 'HISTORY';

export interface VendorAppProps {
  initialStage?: 'auto' | 'splash' | 'language' | 'login' | 'dashboard';
}

export const VendorApp: React.FC<VendorAppProps> = ({ initialStage = 'auto' }) => {
  const [lang, setLang] = useState<PortalLang>(() => getRoleLang('vendor'));
  const [user, setUser] = useState<PortalUser | null>(() =>
    hasRoleSession('vendor') ? getRoleUser('vendor') : null
  );

  const [stage, setStage] = useState<'splash' | 'language' | 'login' | 'app'>(() => {
    if (initialStage === 'splash') return 'splash';
    if (initialStage === 'language') return 'language';
    if (initialStage === 'login') return 'login';
    if (initialStage === 'dashboard') return 'app';
    return 'splash';
  });

  const [tab, setTab] = useState<VendorTab>('orders');
  const [orderTab, setOrderTab] = useState<OrderSubTab>('NEW');
  const [loading, setLoading] = useState(false);
  const [store, setStore] = useState<StoreItem | null>(null);
  const [storeMissing, setStoreMissing] = useState(false);
  const [editingRejected, setEditingRejected] = useState(false);

  const [categories, setCategories] = useState<CategoryItem[]>([]);
  const [orders, setOrders] = useState<OrderRecord[]>([]);
  const [products, setProducts] = useState<ProductItem[]>([]);
  const [finances, setFinances] = useState<VendorFinances | null>(null);
  const [tickets, setTickets] = useState<SupportTicketItem[]>([]);
  const [notifications, setNotifications] = useState<NotificationItemData[]>([]);
  const [notifOpen, setNotifOpen] = useState(false);

  // Inventory state
  const [prodSearch, setProdSearch] = useState('');
  const [addProdOpen, setAddProdOpen] = useState(false);
  const [addMode, setAddMode] = useState<'master' | 'custom'>('master');
  const [masterCatalog, setMasterCatalog] = useState<GlobalCatalogProduct[]>([]);
  const [masterSearch, setMasterSearch] = useState('');
  const [selectedMaster, setSelectedMaster] = useState<GlobalCatalogProduct | null>(null);
  const [prodForm, setProdForm] = useState({
    name_en: '',
    name_hi: '',
    category: 'Grocery',
    unit: '1 kg',
    vendor_price: '',
    mrp: '',
    stock_quantity: '25',
    image_url: '',
  });
  const [uploadingImg, setUploadingImg] = useState(false);
  const [savingProd, setSavingProd] = useState(false);

  // Modals
  const [handoffOrder, setHandoffOrder] = useState<OrderRecord | null>(null);
  const [handoverCode, setHandoverCode] = useState('');
  const [chatOrder, setChatOrder] = useState<OrderRecord | null>(null);
  const [chatMessages, setChatMessages] = useState<OrderMessage[]>([]);
  const [chatText, setChatText] = useState('');
  const [bankModalOpen, setBankModalOpen] = useState(false);
  const [locationModalOpen, setLocationModalOpen] = useState(false);
  const [supportModalOpen, setSupportModalOpen] = useState(false);
  const [logoutConfirmOpen, setLogoutConfirmOpen] = useState(false);

  // Payout & Location edit state
  const [payoutDraft, setPayoutDraft] = useState<PayoutDraft>({
    payout_method: 'upi',
    upi_id: '',
    confirm_upi_id: '',
    account_holder_name: '',
    account_number: '',
    confirm_account_number: '',
    ifsc_code: '',
  });
  const [editLocCoords, setEditLocCoords] = useState<[number, number]>([DEFAULT_COORDS.lat, DEFAULT_COORDS.lng]);
  const [ticketSubject, setTicketSubject] = useState('');
  const [ticketMessage, setTicketMessage] = useState('');

  const [deleteOpen, setDeleteOpen] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);

  const isHi = lang === 'hi';

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast((curr) => (curr === msg ? null : curr)), 3200);
  };

  const toggleLanguage = () => {
    setLang((prev) => {
      const next: PortalLang = prev === 'hi' ? 'en' : 'hi';
      setRoleLang('vendor', next);
      return next;
    });
  };

  useEffect(() => {
    const handleRevoked = (ev: Event) => {
      const detail = (ev as CustomEvent<{ role?: string }>).detail;
      if (detail?.role === 'vendor') {
        setUser(null);
        setStage((curr) => (curr === 'splash' ? curr : 'login'));
      }
    };
    window.addEventListener('gb-session-revoked', handleRevoked);
    return () => window.removeEventListener('gb-session-revoked', handleRevoked);
  }, []);

  const finishSplash = useCallback(() => {
    if (hasRoleSession('vendor')) {
      setStage('app');
    } else if (!hasSavedRoleLang('vendor')) {
      setStage('language');
    } else {
      setStage('login');
    }
  }, []);

  const refreshVendorState = useCallback(async () => {
    if (!hasRoleSession('vendor')) return;
    setLoading(true);
    setErrorBanner(null);
    try {
      const [me, cats, notifs] = await Promise.all([
        apiFetch<PortalUser>('vendor', '/auth/me'),
        apiFetch<CategoryItem[]>('vendor', '/categories', { auth: false }).catch(() => []),
        apiFetch<NotificationItemData[]>('vendor', '/notifications').catch(() => []),
      ]);
      setUser(me);
      updateRoleUserCache('vendor', me);
      setCategories(Array.isArray(cats) ? cats : []);
      setNotifications(Array.isArray(notifs) ? notifs : []);

      try {
        const myStore = await apiFetch<StoreItem>('vendor', '/stores/me');
        setStore(myStore);
        setStoreMissing(false);
        setEditLocCoords([myStore.latitude || DEFAULT_COORDS.lat, myStore.longitude || DEFAULT_COORDS.lng]);
        setPayoutDraft((p) => ({
          ...p,
          account_holder_name: myStore.owner_name || me.name || '',
          upi_id: myStore.upi_id && myStore.upi_id !== 'NOT_CONFIGURED' ? myStore.upi_id : p.upi_id,
          confirm_upi_id: myStore.upi_id && myStore.upi_id !== 'NOT_CONFIGURED' ? myStore.upi_id : p.confirm_upi_id,
        }));

        if (myStore.is_approved) {
          const [ords, prods, fin, tks] = await Promise.all([
            apiFetch<OrderRecord[]>('vendor', '/vendor/orders').catch(() => []),
            apiFetch<ProductItem[]>('vendor', '/vendor/products').catch(() => []),
            apiFetch<VendorFinances>('vendor', '/vendor/finances').catch(() => null),
            apiFetch<SupportTicketItem[]>('vendor', '/support/tickets').catch(() => []),
          ]);
          setOrders(Array.isArray(ords) ? ords : []);
          setProducts(Array.isArray(prods) ? prods : []);
          if (fin) setFinances(fin);
          setTickets(Array.isArray(tks) ? tks : []);
        }
      } catch (storeErr) {
        if (storeErr instanceof Error && 'status' in storeErr && (storeErr as { status: number }).status === 404) {
          setStore(null);
          setStoreMissing(true);
        } else {
          throw storeErr;
        }
      }
    } catch (err) {
      if (!hasRoleSession('vendor')) {
        setUser(null);
        setStage('login');
      } else {
        setErrorBanner(err instanceof Error ? err.message : 'Unable to sync store status');
      }
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (stage === 'app' && hasRoleSession('vendor')) {
      void refreshVendorState();
    }
  }, [stage, user?.id, refreshVendorState]);

  const markAllNotificationsRead = async () => {
    setNotifications((prev) => prev.map((n) => ({ ...n, is_read: true })));
    try {
      await apiFetch('vendor', '/notifications/mark-all-read', { method: 'POST' });
    } catch {
      // non-fatal
    }
  };

  const handleToggleStoreOnline = async () => {
    if (!store) return;
    try {
      const next = !store.is_online;
      await apiFetch('vendor', '/stores/status', {
        method: 'PATCH',
        body: JSON.stringify({ is_online: next }),
      });
      setStore({ ...store, is_online: next });
      showToast(next ? (isHi ? 'दुकान अब खुली है ✓' : 'Store is now Open ✓') : isHi ? 'दुकान बंद की गई' : 'Store is now Closed');
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Unable to toggle status');
    }
  };

  const handleOrderAction = async (
    orderId: string,
    action: 'ACCEPT' | 'PACK' | 'HANDOFF' | 'REJECT',
    code?: string
  ) => {
    try {
      await apiFetch('vendor', `/vendor/orders/${orderId}/action`, {
        method: 'POST',
        body: JSON.stringify({ action, handover_code: code || undefined }),
      });
      setHandoffOrder(null);
      setHandoverCode('');
      showToast(isHi ? `ऑर्डर अपडेट (${action}) ✓` : `Order updated (${action}) ✓`);
      void refreshVendorState();
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Order action failed');
    }
  };

  const handleQuickStockUpdate = async (p: ProductItem, updates: { in_stock?: boolean; stock_quantity?: number; vendor_price?: number }) => {
    try {
      const res = await apiFetch<Partial<ProductItem>>('vendor', `/stores/products/${p.id}/stock`, {
        method: 'PATCH',
        body: JSON.stringify(updates),
      });
      setProducts((prev) =>
        prev.map((item) =>
          item.id === p.id
            ? {
                ...item,
                in_stock: res.in_stock ?? item.in_stock,
                stock_quantity: res.stock_quantity ?? item.stock_quantity,
                price: res.price ?? item.price,
                customer_price: res.customer_price ?? item.customer_price,
                vendor_price: res.vendor_price ?? item.vendor_price,
                item_margin: res.item_margin ?? item.item_margin,
              }
            : item
        )
      );
      showToast(isHi ? 'स्टॉक अपडेट हुआ ✓' : 'Inventory updated ✓');
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Stock update failed');
    }
  };

  const openAddProductModal = async () => {
    setAddProdOpen(true);
    setSelectedMaster(null);
    if (masterCatalog.length === 0) {
      try {
        const list = await apiFetch<GlobalCatalogProduct[]>('vendor', '/catalog/global');
        setMasterCatalog(Array.isArray(list) ? list : []);
      } catch {
        // Non-fatal
      }
    }
  };

  const handleUploadProductImage = async (file: File) => {
    setUploadingImg(true);
    try {
      const b64 = await fileToBase64(file);
      const res = await apiFetch<{ image_url: string }>('vendor', '/vendor/products/upload-image', {
        method: 'POST',
        body: JSON.stringify({ content_base64: b64, filename: file.name }),
      });
      setProdForm((p) => ({ ...p, image_url: res.image_url }));
      showToast(isHi ? 'फ़ोटो अपलोड हुई ✓' : 'Product image uploaded ✓');
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Image upload failed');
    } finally {
      setUploadingImg(false);
    }
  };

  const handleCreateProduct = async (e: React.FormEvent) => {
    e.preventDefault();
    const vPrice = Number(prodForm.vendor_price);
    const mrp = prodForm.mrp ? Number(prodForm.mrp) : undefined;
    const stockQty = Math.max(0, Number(prodForm.stock_quantity || 10));
    if (!Number.isFinite(vPrice) || vPrice <= 0) {
      showToast(isHi ? 'सही विक्रय मूल्य दर्ज करें।' : 'Enter a valid selling price.');
      return;
    }

    setSavingProd(true);
    try {
      await apiFetch<ProductItem>('vendor', '/vendor/products', {
        method: 'POST',
        body: JSON.stringify(
          addMode === 'master' && selectedMaster
            ? {
                global_product_id: selectedMaster.id,
                category: selectedMaster.category,
                unit: prodForm.unit || selectedMaster.default_unit,
                vendor_price: vPrice,
                mrp,
                stock_quantity: stockQty,
                in_stock: stockQty > 0,
              }
            : {
                custom_name_en: prodForm.name_en.trim(),
                custom_name_hi: prodForm.name_hi.trim() || prodForm.name_en.trim(),
                category: prodForm.category,
                unit: prodForm.unit.trim() || '1 unit',
                vendor_price: vPrice,
                mrp,
                stock_quantity: stockQty,
                in_stock: stockQty > 0,
                image_url: prodForm.image_url || undefined,
                is_new_product: true,
                submit_for_review: true,
              }
        ),
      });
      setAddProdOpen(false);
      setProdForm({ name_en: '', name_hi: '', category: 'Grocery', unit: '1 kg', vendor_price: '', mrp: '', stock_quantity: '25', image_url: '' });
      showToast(isHi ? 'नया उत्पाद जोड़ा गया ✓' : 'Product added to your store ✓');
      void refreshVendorState();
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Failed to add product');
    } finally {
      setSavingProd(false);
    }
  };

  const openOrderChat = async (ord: OrderRecord) => {
    setChatOrder(ord);
    try {
      const msgs = await apiFetch<OrderMessage[]>('vendor', `/orders/${ord.id}/messages`);
      setChatMessages(Array.isArray(msgs) ? msgs : []);
    } catch {
      setChatMessages([]);
    }
  };

  const sendOrderChat = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!chatOrder || !chatText.trim()) return;
    try {
      const sent = await apiFetch<OrderMessage>('vendor', `/orders/${chatOrder.id}/messages`, {
        method: 'POST',
        body: JSON.stringify({ message: chatText.trim() }),
      });
      setChatMessages((prev) => [...prev, sent]);
      setChatText('');
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Could not send message');
    }
  };

  // Boot Stages matching Android 1:1
  if (stage === 'splash') {
    return <SplashScreenView role="vendor" onFinish={finishSplash} />;
  }

  if (stage === 'language') {
    return (
      <LanguageSelectionView
        role="vendor"
        lang={lang}
        onSelectLang={(next) => {
          setLang(next);
          setRoleLang('vendor', next);
        }}
        onContinue={(chosen) => {
          setRoleLang('vendor', chosen);
          setStage(user ? 'app' : 'login');
        }}
      />
    );
  }

  if (stage === 'login' || !user) {
    return (
      <PhoneOtpAuthView
        role="vendor"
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
  if (loading && !store && !storeMissing) {
    return (
      <div className="min-h-screen bg-[#F8F9FA] flex flex-col items-center justify-center gap-3 p-4">
        <Loader2 className="w-8 h-8 animate-spin text-[#0C8346]" />
        <p className="text-xs font-bold text-[#4B5563]">
          {isHi ? 'गाँव दुकान लोड हो रहा है...' : 'Loading Gaon Dukaan...'}
        </p>
      </div>
    );
  }

  // Needs Onboarding OR Editing after Rejection
  const needsOnboarding = storeMissing || !store || !store.onboarding_submitted || editingRejected;
  if (needsOnboarding) {
    return (
      <VendorOnboardingWizard
        lang={lang}
        user={user}
        categories={categories}
        existingStore={store}
        onSignOut={async () => {
          await logoutRoleSession('vendor');
          setUser(null);
          setStage('login');
        }}
        onCompleted={(created, updatedUser) => {
          setStore(created);
          setStoreMissing(false);
          setEditingRejected(false);
          if (updatedUser) setUser(updatedUser);
          showToast(isHi ? 'दुकान सत्यापन के लिए जमा की गई ✓' : 'Registration Submitted Successfully ✓');
        }}
      />
    );
  }

  // Pending / Rejected / Suspended View — exact match to vendor_after_splash.png!
  const isSuspended = user.is_active === false || Boolean(store.is_suspended);
  const isRejected = Boolean(store.rejection_reason?.trim());
  if (!store.is_approved || isSuspended) {
    const identityStatusText = store.aadhaar_verified
      ? isHi
        ? 'आधार QR सत्यापित'
        : 'Aadhaar QR Verified'
      : store.manual_kyc_submitted || user.manual_kyc_submitted
      ? isHi
        ? 'मैनुअल KYC सबमिट'
        : 'Manual KYC Submitted'
      : store.kyc_status || 'Pending Review';

    const approvalText = isSuspended
      ? isHi
        ? 'खाता निलंबित'
        : 'Account Suspended'
      : isRejected
      ? isHi
        ? 'सुधार आवश्यक'
        : 'Revision Required'
      : isHi
      ? 'एडमिन समीक्षा लंबित'
      : 'Pending Admin Review';

    return (
      <>
        <PartnerPendingApprovalView
          role="vendor"
          lang={lang}
          isSuspended={isSuspended}
          isRejected={isRejected}
          rejectionReason={store.rejection_reason}
          summaryTitle={isHi ? 'सबमिट की गई दुकान सारांश:' : 'Submitted Store Summary:'}
          summaryRows={[
            { label: isHi ? 'दुकान का नाम' : 'Shop Name', value: store.shop_name },
            { label: isHi ? 'सत्यापित मालिक' : 'Verified Owner', value: store.owner_name || user.verified_identity_name || user.name || '-' },
            { label: isHi ? 'पहचान स्थिति' : 'Identity Status', value: identityStatusText },
            { label: isHi ? 'श्रेणी' : 'Category', value: store.category || 'Grocery' },
            { label: isHi ? 'गाँव / क्षेत्र' : 'Village / Area', value: `${store.village}${store.block ? `, ${store.block}` : ''}` },
            { label: isHi ? 'पेआउट माध्यम' : 'Payout Method', value: store.payout_account_summary || store.upi_id || 'Configured' },
            { label: isHi ? 'अनुमोदन स्थिति' : 'Approval Status', value: approvalText, highlight: true },
          ]}
          onToggleLang={toggleLanguage}
          onRefresh={refreshVendorState}
          onEditResubmit={isRejected ? () => setEditingRejected(true) : undefined}
          onSignOut={async () => {
            await logoutRoleSession('vendor');
            setUser(null);
            setStage('login');
          }}
          onOpenDeleteAccount={() => setDeleteOpen(true)}
        />
        <DeleteAccountModal
          open={deleteOpen}
          role="vendor"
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

  // Approved Vendor Dashboard (Exact 4 Tabs from vendor_dashboard_screen.dart)
  const newOrders = orders.filter((o) => ['PLACED', 'PENDING', 'CONFIRMED'].includes((o.status || '').toUpperCase()));
  const prepOrders = orders.filter((o) => ['ACCEPTED', 'PREPARING'].includes((o.status || '').toUpperCase()));
  const readyOrders = orders.filter((o) => ['PACKED', 'READY_FOR_PICKUP', 'RUNNER_ASSIGNED'].includes((o.status || '').toUpperCase()));
  const histOrders = orders.filter((o) => ['PICKED_UP', 'OUT_FOR_DELIVERY', 'DELIVERED', 'CANCELLED', 'REJECTED'].includes((o.status || '').toUpperCase()));

  const activeOrderList =
    orderTab === 'NEW' ? newOrders : orderTab === 'PREPARING' ? prepOrders : orderTab === 'READY' ? readyOrders : histOrders;

  const filteredProducts = products.filter((p) => {
    const q = prodSearch.trim().toLowerCase();
    if (!q) return true;
    return `${p.name_en} ${p.name_hi} ${p.category} ${p.unit}`.toLowerCase().includes(q);
  });

  const filteredMaster = masterCatalog.filter((m) => {
    const q = masterSearch.trim().toLowerCase();
    if (!q) return true;
    return `${m.name_en} ${m.name_hi} ${m.category} ${m.brand || ''}`.toLowerCase().includes(q);
  });

  const unreadCount = notifications.filter((n) => !n.is_read).length;

  return (
    <div style={{ backgroundColor: GB_BG_LIGHT }} className="min-h-screen text-[#111827] flex flex-col md:flex-row pb-16 md:pb-0">
      {/* Persistent Desktop / Tablet Sidebar */}
      <aside className="hidden md:flex md:flex-col md:w-64 lg:w-72 shrink-0 bg-white border-r border-[#E5E7EB] sticky top-0 h-screen">
        <div className="p-5 border-b border-[#E5E7EB] flex items-center gap-3">
          <div className="w-11 h-11 rounded-2xl bg-[#B45309] text-white flex items-center justify-center shadow-xs shrink-0">
            <Store className="w-6 h-6" />
          </div>
          <div className="min-w-0">
            <div className="text-[15px] font-black text-[#111827] truncate">
              {store.shop_name || (isHi ? 'गाँव दुकान' : 'Gaon Dukaan')}
            </div>
            <div className="text-[11px] font-semibold text-[#4B5563] truncate">
              {store.village}
              {store.block ? `, ${store.block}` : ''}
            </div>
          </div>
        </div>

        <nav className="flex-1 p-3.5 space-y-1.5">
          {[
            {
              id: 'orders' as const,
              label: isHi ? 'ऑर्डर प्रबंधन' : 'Orders',
              Icon: ClipboardList,
              badge: newOrders.length,
            },
            {
              id: 'inventory' as const,
              label: isHi ? 'उत्पाद व स्टॉक' : 'Inventory',
              Icon: Boxes,
              badge: products.length,
            },
            { id: 'ledger' as const, label: isHi ? 'बहीखाता व पेआउट' : 'Ledger & Payouts', Icon: Wallet },
            { id: 'profile' as const, label: isHi ? 'दुकान प्रोफ़ाइल' : 'Store Profile', Icon: User },
          ].map((item) => {
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setTab(item.id)}
                className={`w-full px-3.5 py-2.5 rounded-xl flex items-center justify-between gap-2 text-left ${
                  active
                    ? 'bg-[#0C8346]/10 text-[#0C8346] font-extrabold'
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
                      active ? 'bg-[#0C8346] text-white' : 'bg-[#F3F4F6] text-[#111827]'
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
              <div className="text-[11px] font-bold text-[#4B5563]">{isHi ? 'कमीशन नीति' : 'Commission'}</div>
              <div className="text-xs font-black text-[#0C8346]">
                {isHi ? '0% प्लेटफ़ॉर्म शुल्क' : '0% Rural Policy'}
              </div>
            </div>
            <ShieldCheck className="w-5 h-5 text-[#16A34A] shrink-0" />
          </div>
          <div className="flex items-center justify-between gap-2">
            <button
              type="button"
              onClick={toggleLanguage}
              className="flex-1 py-2 px-3 rounded-xl border border-[#E5E7EB] bg-white hover:bg-slate-50 text-xs font-bold text-[#111827] flex items-center justify-center gap-1.5"
            >
              <Globe className="w-3.5 h-3.5 text-[#0C8346]" />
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

      {/* Main Workspace Area */}
      <div className="flex-1 min-w-0 flex flex-col">
        {/* Desktop Header */}
        <header className="hidden md:flex sticky top-0 z-30 bg-white border-b border-[#E5E7EB] h-16 px-6 lg:px-8 items-center justify-between gap-4">
          <div className="min-w-0">
            <h1 className="text-lg font-black text-[#111827] truncate">
              {tab === 'orders'
                ? isHi
                  ? 'ऑर्डर डैशबोर्ड'
                  : 'Orders Dashboard'
                : tab === 'inventory'
                ? isHi
                  ? 'दुकान इन्वेंट्री'
                  : 'Store Inventory'
                : tab === 'ledger'
                ? isHi
                  ? 'दुकानदार बहीखाता एवं पेआउट'
                  : 'Shopkeeper Ledger & Payouts'
                : isHi
                ? 'दुकान प्रोफ़ाइल और सेटिंग्स'
                : 'Store Profile & Settings'}
            </h1>
          </div>

          <div className="flex items-center gap-2.5 shrink-0">
            <button
              type="button"
              onClick={() => void refreshVendorState()}
              className="px-3 py-1.5 rounded-xl border border-[#E5E7EB] hover:bg-slate-50 text-xs font-bold text-[#111827] flex items-center gap-1.5"
            >
              <RefreshCw className="w-3.5 h-3.5 text-[#0C8346]" />
              {isHi ? 'रीफ्रेश' : 'Refresh'}
            </button>

            <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} />

            <button
              type="button"
              onClick={() => void handleToggleStoreOnline()}
              className="flex items-center gap-2 pl-3 pr-2 py-1.5 rounded-full border border-[#E5E7EB] bg-white hover:bg-slate-50"
            >
              <span className="text-xs font-bold" style={{ color: store.is_online ? '#16A34A' : '#DC2626' }}>
                {store.is_online ? (isHi ? 'दुकान खुली' : 'Store Open') : isHi ? 'दुकान बंद' : 'Store Closed'}
              </span>
              <span className={`w-9 h-5 rounded-full relative transition ${store.is_online ? 'bg-[#16A34A]' : 'bg-slate-300'}`}>
                <span
                  className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${
                    store.is_online ? 'right-0.5' : 'left-0.5'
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
                {store.shop_name || (isHi ? 'गाँव बाज़ार विक्रेता' : 'GaonBazaar Shopkeeper')}
              </h1>
              <p className="text-[11px] text-[#4B5563] truncate">
                {store.village}
                {store.block ? `, ${store.block}` : ''}
              </p>
            </div>

            <div className="flex items-center gap-2 shrink-0">
              <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} />

              <button
                type="button"
                onClick={() => void handleToggleStoreOnline()}
                className="flex items-center gap-2 pl-2.5 pr-1.5 py-1 rounded-full border border-[#E5E7EB] bg-white hover:bg-slate-50"
              >
                <span
                  className="text-xs font-bold"
                  style={{ color: store.is_online ? '#16A34A' : '#DC2626' }}
                >
                  {store.is_online ? (isHi ? 'दुकान खुली' : 'Open') : isHi ? 'दुकान बंद' : 'Closed'}
                </span>
                <span
                  className={`w-9 h-5 rounded-full relative transition ${
                    store.is_online ? 'bg-[#16A34A]' : 'bg-slate-300'
                  }`}
                >
                  <span
                    className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${
                      store.is_online ? 'right-0.5' : 'left-0.5'
                    }`}
                  />
                </span>
              </button>
            </div>
          </div>
        </header>

        <main className="max-w-[1440px] w-full mx-auto flex-1 md:px-6 lg:px-8 md:py-5">
          {errorBanner && (
            <div className="m-4 md:mx-0 md:mt-0 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-[#DC2626] flex justify-between">
              <span>{errorBanner}</span>
              <button type="button" onClick={() => void refreshVendorState()} className="underline font-bold">
                Retry
              </button>
            </div>
          )}

          {/* TAB 1: ORDERS */}
          {tab === 'orders' && (
            <div className="flex flex-col space-y-3 md:space-y-5">
              {/* Desktop KPI Summary Cards */}
              <div className="hidden md:grid md:grid-cols-4 gap-3.5">
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-4 shadow-2xs">
                  <div className="text-xs font-bold text-[#4B5563]">{isHi ? 'नए ऑर्डर' : 'New Orders'}</div>
                  <div className="text-2xl font-black text-[#B45309] mt-1">{newOrders.length}</div>
                </div>
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-4 shadow-2xs">
                  <div className="text-xs font-bold text-[#4B5563]">{isHi ? 'तैयारी में' : 'Preparing'}</div>
                  <div className="text-2xl font-black text-indigo-700 mt-1">{prepOrders.length}</div>
                </div>
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-4 shadow-2xs">
                  <div className="text-xs font-bold text-[#4B5563]">{isHi ? 'पिकअप तैयार' : 'Ready for Pickup'}</div>
                  <div className="text-2xl font-black text-[#0C8346] mt-1">{readyOrders.length}</div>
                </div>
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-4 shadow-2xs">
                  <div className="text-xs font-bold text-[#4B5563]">{isHi ? 'आज की बिक्री' : "Today's Sales"}</div>
                  <div className="text-2xl font-black text-[#111827] mt-1">{formatInr(finances?.today_sales)}</div>
                </div>
              </div>

              <div className="bg-white border-b md:border md:rounded-2xl border-[#E5E7EB]">
                <div className="grid grid-cols-3 md:max-w-2xl">
                  {[
                    { id: 'NEW' as const, label: isHi ? `नए ऑर्डर (${newOrders.length})` : `New Orders (${newOrders.length})` },
                    { id: 'PREPARING' as const, label: isHi ? `तैयार हो रहे (${prepOrders.length})` : `Preparing (${prepOrders.length})` },
                    { id: 'READY' as const, label: isHi ? `पिकअप तैयार (${readyOrders.length})` : `Ready (${readyOrders.length})` },
                  ].map((s) => (
                    <button
                      key={s.id}
                      type="button"
                      onClick={() => setOrderTab(s.id)}
                      className={`py-3 px-2 text-xs font-extrabold border-b-2 transition truncate ${
                        orderTab === s.id ? 'border-[#0C8346] text-[#0C8346]' : 'border-transparent text-[#4B5563]'
                      }`}
                    >
                      {s.label}
                    </button>
                  ))}
                </div>
              </div>

              <div className="p-4 md:p-0 space-y-3.5">
              <div className="flex items-center justify-between">
                <button
                  type="button"
                  onClick={() => setOrderTab(orderTab === 'HISTORY' ? 'NEW' : 'HISTORY')}
                  className={`px-3 py-1 rounded-full text-xs font-bold border ${
                    orderTab === 'HISTORY'
                      ? 'bg-[#0C8346] text-white border-[#0C8346]'
                      : 'bg-white text-[#4B5563] border-[#E5E7EB]'
                  }`}
                >
                  {isHi ? `पिछले ऑर्डर (${histOrders.length})` : `Completed / History (${histOrders.length})`}
                </button>
                <button
                  type="button"
                  onClick={() => void refreshVendorState()}
                  className="text-xs font-bold text-[#0C8346] flex items-center gap-1 hover:underline"
                >
                  <RefreshCw className="w-3.5 h-3.5" />
                  {isHi ? 'रीफ्रेश' : 'Refresh'}
                </button>
              </div>

              {activeOrderList.length === 0 ? (
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-10 text-center space-y-2">
                  <PackageOpen className="w-12 h-12 text-[#9CA3AF] mx-auto" />
                  <div className="text-sm font-bold text-[#111827]">
                    {isHi ? 'इस सूची में कोई ऑर्डर नहीं है' : 'No orders in this stage'}
                  </div>
                </div>
              ) : (
                <div className="grid grid-cols-1 md:grid-cols-2 2xl:grid-cols-3 gap-3.5">
                  {activeOrderList.map((ord) => {
                    const statusUp = (ord.status || '').toUpperCase();
                    return (
                      <div key={ord.id} className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 space-y-3 shadow-2xs">
                        <div className="flex items-start justify-between gap-2">
                          <div>
                            <div className="text-sm font-extrabold text-[#111827]">
                              #{ord.order_id || ord.id.slice(0, 8)} • {ord.customer_name || 'Customer'}
                            </div>
                            <div className="text-xs text-[#4B5563] mt-0.5">
                              {ord.delivery_village || ord.delivery_address} • {ord.payment_method} ({ord.payment_status})
                            </div>
                          </div>
                          <StatusBadge status={ord.status} />
                        </div>

                        <div className="p-3 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB] space-y-1 text-xs">
                          {(ord.items || []).map((it) => (
                            <div key={it.id} className="flex justify-between">
                              <span>
                                {isHi ? it.name_hi : it.name_en} × {it.quantity} ({it.unit})
                              </span>
                              <span className="font-bold">{formatInr(it.total_price)}</span>
                            </div>
                          ))}
                          <div className="border-t border-[#E5E7EB] pt-1.5 flex justify-between font-extrabold text-[#111827]">
                            <span>{isHi ? 'कुल ऑर्डर राशि' : 'Order Total'}</span>
                            <span className="text-[#0C8346]">{formatInr(ord.total_amount)}</span>
                          </div>
                        </div>

                        <div className="flex flex-wrap gap-2">
                          {['PLACED', 'PENDING', 'CONFIRMED'].includes(statusUp) && (
                            <>
                              <button
                                type="button"
                                onClick={() => void handleOrderAction(ord.id, 'ACCEPT')}
                                className="flex-1 py-2 px-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold"
                              >
                                {isHi ? 'स्वीकार करें' : 'Accept Order'}
                              </button>
                              <button
                                type="button"
                                onClick={() => {
                                  if (window.confirm(isHi ? 'क्या आप यह ऑर्डर अस्वीकार करना चाहते हैं?' : 'Reject this order?')) {
                                    void handleOrderAction(ord.id, 'REJECT');
                                  }
                                }}
                                className="py-2 px-3 rounded-[10px] border border-red-200 text-[#DC2626] hover:bg-red-50 text-xs font-bold"
                              >
                                {isHi ? 'अस्वीकार' : 'Reject'}
                              </button>
                            </>
                          )}

                          {['ACCEPTED', 'PREPARING'].includes(statusUp) && (
                            <button
                              type="button"
                              onClick={() => void handleOrderAction(ord.id, 'PACK')}
                              className="flex-1 py-2 px-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold"
                            >
                              {isHi ? 'पैक तैयार करें' : 'Mark Packed & Ready'}
                            </button>
                          )}

                          {['PACKED', 'READY_FOR_PICKUP', 'RUNNER_ASSIGNED'].includes(statusUp) && (
                            <button
                              type="button"
                              onClick={() => setHandoffOrder(ord)}
                              className="flex-1 py-2 px-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold"
                            >
                              {isHi ? 'रनर को सौंपें (Handover)' : 'Hand Off to Runner'}
                            </button>
                          )}

                          <button
                            type="button"
                            onClick={() => void openOrderChat(ord)}
                            className="py-2 px-3 rounded-[10px] border border-[#E5E7EB] text-[#111827] hover:bg-slate-50 text-xs font-bold flex items-center gap-1"
                          >
                            <MessageSquare className="w-3.5 h-3.5" />
                            {isHi ? 'चैट' : 'Chat'}
                          </button>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}
            </div>
          </div>
        )}

        {/* TAB 2: INVENTORY */}
        {tab === 'inventory' && (
          <div className="p-4 md:p-0 space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div className="relative flex-1 max-w-md">
                <Search className="w-4 h-4 text-[#9CA3AF] absolute left-3.5 top-3" />
                <input
                  type="text"
                  value={prodSearch}
                  onChange={(e) => setProdSearch(e.target.value)}
                  placeholder={isHi ? 'उत्पाद खोजें (उदा: तेल, चीनी, आटा)...' : 'Search store products...'}
                  className="w-full pl-10 pr-4 py-2.5 rounded-[10px] border border-[#E5E7EB] bg-white text-sm outline-none focus:border-[#0C8346]"
                />
              </div>

              <div className="flex items-center justify-between sm:justify-end gap-3">
                <span className="text-xs font-bold text-[#4B5563]">
                  {filteredProducts.length} {isHi ? 'उत्पाद उपलब्ध' : 'Products'}
                </span>
                <button
                  type="button"
                  onClick={() => void openAddProductModal()}
                  className="px-4 py-2 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white flex items-center gap-1.5 text-xs font-extrabold"
                >
                  <Plus className="w-4 h-4" />
                  {isHi ? 'नया उत्पाद जोड़ें' : 'Add Product'}
                </button>
              </div>
            </div>

            {filteredProducts.length === 0 ? (
              <div className="bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center text-xs text-[#4B5563]">
                {isHi ? 'कोई उत्पाद नहीं मिला' : 'No products found'}
              </div>
            ) : (
              <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-3.5">
                {filteredProducts.map((p) => (
                  <div
                    key={p.id}
                    className="bg-white rounded-[12px] border border-[#E5E7EB] p-3.5 flex items-center gap-3 shadow-2xs"
                  >
                    <ProductThumbnail src={p.image_url} alt={p.name_en} className="w-12 h-12 rounded-lg shrink-0" />
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center gap-2">
                        <span className="text-sm font-bold text-[#111827] truncate">
                          {isHi ? p.name_hi : p.name_en}
                        </span>
                        {p.approval_status && p.approval_status !== 'APPROVED' && (
                          <span className="px-1.5 py-0.5 rounded bg-amber-100 text-amber-800 text-[10px] font-bold">
                            {p.approval_status}
                          </span>
                        )}
                      </div>
                      <div className="text-xs text-[#4B5563]">
                        {formatInr(p.vendor_price ?? p.price)} • {p.unit} • {isHi ? 'स्टॉक' : 'Stock'}:{' '}
                        <button
                          type="button"
                          onClick={() => {
                            const nextStr = window.prompt(
                              isHi ? 'नया स्टॉक दर्ज करें:' : 'Update Stock Quantity:',
                              String(p.stock_quantity)
                            );
                            if (nextStr !== null && Number.isFinite(Number(nextStr))) {
                              void handleQuickStockUpdate(p, {
                                stock_quantity: Math.max(0, Math.floor(Number(nextStr))),
                                in_stock: Number(nextStr) > 0,
                              });
                            }
                          }}
                          className="font-bold text-[#0C8346] underline"
                        >
                          {p.stock_quantity}
                        </button>
                      </div>
                    </div>

                    <button
                      type="button"
                      onClick={() => void handleQuickStockUpdate(p, { in_stock: !p.in_stock })}
                      className="flex items-center gap-1.5 shrink-0"
                    >
                      <span
                        className="text-[11px] font-bold"
                        style={{ color: p.in_stock ? '#16A34A' : '#DC2626' }}
                      >
                        {p.in_stock ? (isHi ? 'उपलब्ध' : 'In Stock') : isHi ? 'समाप्त' : 'Out'}
                      </span>
                      <span
                        className={`w-9 h-5 rounded-full relative transition ${
                          p.in_stock ? 'bg-[#16A34A]' : 'bg-slate-300'
                        }`}
                      >
                        <span
                          className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${
                            p.in_stock ? 'right-0.5' : 'left-0.5'
                          }`}
                        />
                      </span>
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}

        {/* TAB 3: LEDGER */}
        {tab === 'ledger' && (
          <div className="max-w-6xl mx-auto p-4 md:p-0 space-y-5">
            <div className="md:hidden">
              <h2 className="text-[18px] font-black text-[#111827]">
                {isHi ? 'दुकानदार बहीखाता एवं बैंक पेआउट' : 'Shopkeeper Ledger & Payouts'}
              </h2>
              <p className="text-xs text-[#4B5563]">
                {isHi ? 'दैनिक बिक्री, साप्ताहिक आय एवं भुगतान निपटान इतिहास।' : 'Daily sales, weekly totals, and payout history.'}
              </p>
            </div>

            <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start space-y-4 lg:space-y-0">
              <div className="lg:col-span-6 space-y-3.5">
                {/* Daily Sales & Weekly Sales Cards */}
                <div className="grid grid-cols-2 gap-3">
                  <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 shadow-2xs">
                    <div className="text-xs font-bold text-[#4B5563]">{isHi ? 'आज की बिक्री' : 'Daily Sales'}</div>
                    <div className="text-xl font-black text-[#0C8346] mt-1">{formatInr(finances?.today_sales)}</div>
                  </div>
                  <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 shadow-2xs">
                    <div className="text-xs font-bold text-[#4B5563]">{isHi ? 'साप्ताहिक बिक्री' : 'Weekly Sales'}</div>
                    <div className="text-xl font-black text-indigo-700 mt-1">{formatInr(finances?.weekly_sales ?? finances?.total_sales)}</div>
                  </div>
                </div>

                {/* Commission Deduction Tile (0%) */}
                <div className="p-3.5 rounded-[12px] bg-[#0C8346]/8 border border-[#0C8346]/30 flex items-center justify-between gap-2">
                  <div className="flex items-center gap-2.5">
                    <ShieldCheck className="w-5 h-5 text-[#16A34A] shrink-0" />
                    <div>
                      <div className="text-[13px] font-bold text-[#111827]">
                        {isHi ? 'प्लेटफ़ॉर्म कमीशन कटौती (0%)' : 'Platform Commission Deductions (0%)'}
                      </div>
                      <div className="text-[11px] text-[#4B5563]">
                        {isHi ? 'गाँव बाज़ार शून्य-कमीशन ग्रामीण नीति' : 'GaonBazaar 0% Rural Introductory Policy'}
                      </div>
                    </div>
                  </div>
                  <span className="text-[15px] font-black text-[#16A34A]">₹0</span>
                </div>

                {/* Razorpay Online Processing Deduction Card */}
                <div className="p-3.5 rounded-[12px] bg-amber-50 border border-amber-200 space-y-2 text-xs">
                  <div className="font-bold text-[#111827]">
                    {isHi
                      ? 'Razorpay ऑनलाइन कटौती (केवल ऑनलाइन भुगतान पर; COD ₹0)'
                      : 'Razorpay Processing Deductions (Online Orders Only; ₹0 on COD)'}
                  </div>
                  <div className="flex justify-between">
                    <span className="text-[#4B5563]">{isHi ? 'सकल वस्तु बिक्री:' : 'Gross Item Sales:'}</span>
                    <span className="font-bold text-[#111827]">{formatInr(finances?.gross_sales)}</span>
                  </div>
                  <div className="flex justify-between">
                    <span className="text-[#4B5563]">{isHi ? 'ऑनलाइन शुल्क व GST:' : 'Online Deductions (2%+GST):'}</span>
                    <span className="font-bold text-amber-800">- {formatInr(finances?.total_online_deductions)}</span>
                  </div>
                </div>

                {/* Net Unpaid Balance Green Gradient Card */}
                <div
                  style={{ background: 'linear-gradient(135deg, #1B5E20 0%, #2E7D32 100%)' }}
                  className="rounded-[14px] p-4 text-white flex items-center justify-between gap-3 shadow-xs"
                >
                  <div>
                    <div className="text-xs text-white/75">
                      {isHi ? 'बैंक में बकाया शुद्ध पेआउट:' : 'Net Unpaid Bank Balance:'}
                    </div>
                    <div className="text-2xl font-black mt-0.5">{formatInr(finances?.unpaid_balance)}</div>
                  </div>
                  <button
                    type="button"
                    onClick={() => setBankModalOpen(true)}
                    className="px-3.5 py-2 rounded-lg bg-white text-[#0C8346] text-xs font-extrabold"
                  >
                    {isHi ? 'बैंक खाता जांचें' : 'View Bank'}
                  </button>
                </div>
              </div>

              {/* Right: Payout & Order Settlements History */}
              <div className="lg:col-span-6 bg-white rounded-[14px] border border-[#E5E7EB] p-4 sm:p-5 space-y-2.5 shadow-2xs">
                <h3 className="text-sm font-extrabold text-[#111827]">
                  {isHi ? 'ऑर्डर के अनुसार निपटान विवरण' : 'Net Payout & Order Settlements'}
                </h3>
                {(finances?.recent_settlements || []).length === 0 ? (
                  <p className="text-xs text-[#4B5563] py-6 text-center">{isHi ? 'अभी तक कोई डिलीवर ऑर्डर नहीं है।' : 'No delivered orders settled yet.'}</p>
                ) : (
                  <div className="divide-y divide-[#E5E7EB]">
                    {finances!.recent_settlements.map((s) => (
                      <div key={s.order_id} className="py-2.5 flex items-center justify-between gap-2 text-xs">
                        <div>
                          <div className="font-bold text-[#111827]">Order #{s.order_id.slice(0, 8)} • {s.payment_method}</div>
                          <div className="text-[11px] text-[#4B5563]">{s.date} • {s.customer_payment_status}</div>
                        </div>
                        <span className="font-extrabold text-[#0C8346]">{s.net_amount}</span>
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
                {/* Store Summary Card */}
                <div className="bg-white rounded-[14px] border border-[#E5E7EB] p-4 flex items-center gap-3.5 shadow-2xs">
                  <div className="w-14 h-14 rounded-full bg-[#0C8346] text-white flex items-center justify-center shrink-0">
                    <Store className="w-7 h-7" />
                  </div>
                  <div className="min-w-0 flex-1">
                    <div className="text-base font-black text-[#111827] truncate">{store.shop_name}</div>
                    <div className="text-xs text-[#4B5563] truncate">{store.owner_name || user.name || 'Shopkeeper'}</div>
                    <div className="text-xs font-bold text-[#111827]">+91 {user.phone}</div>
                  </div>
                  <span className="px-2.5 py-1 rounded-lg bg-emerald-50 border border-[#0C8346]/40 text-[#0C8346] text-[11px] font-bold shrink-0">
                    {isHi ? 'स्वीकृत दुकान' : 'Approved Store'}
                  </span>
                </div>

                {/* Change Language Card */}
                <div className="bg-white rounded-[10px] border border-[#E5E7EB] p-3.5 flex items-center justify-between gap-3">
                  <div className="flex items-center gap-3">
                    <Globe className="w-5 h-5 text-[#0C8346] shrink-0" />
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
                    className="px-3 py-1.5 rounded-lg border border-[#0C8346]/40 text-xs font-extrabold text-[#0C8346]"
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
                  {isHi ? 'खाता निष्क्रिय / हटाएँ' : 'Deactivate / Delete Account'}
                </button>
              </div>

              <div className="md:col-span-7 space-y-3">
                {/* Bank & Payout Card */}
                <div className="bg-white rounded-[10px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-3 shadow-2xs">
                  <div className="flex items-center gap-3 min-w-0">
                    <Landmark className="w-5 h-5 text-[#0C8346] shrink-0" />
                    <div className="min-w-0">
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'बैंक / यूपीआई पेआउट विवरण' : 'Bank & Payout Details'}</div>
                      <div className="text-xs text-[#4B5563] truncate">
                        {store.payout_account_summary || store.upi_id || 'Configured'}
                      </div>
                    </div>
                  </div>
                  <button
                    type="button"
                    onClick={() => setBankModalOpen(true)}
                    className="px-3 py-1.5 rounded-lg bg-[#0C8346] text-white text-xs font-bold shrink-0"
                  >
                    {isHi ? 'अपडेट' : 'Update'}
                  </button>
                </div>

                {/* Store Location Card */}
                <button
                  type="button"
                  onClick={() => setLocationModalOpen(true)}
                  className="w-full bg-white rounded-[10px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-3 text-left hover:bg-slate-50 shadow-2xs"
                >
                  <div className="flex items-center gap-3 min-w-0">
                    <MapPin className="w-5 h-5 text-[#0C8346] shrink-0" />
                    <div className="min-w-0">
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'स्थान व लैंडमार्क अपडेट' : 'Landmark & Location Updates'}</div>
                      <div className="text-xs text-[#4B5563] truncate">
                        {store.village}, {store.district}
                      </div>
                    </div>
                  </div>
                </button>

                {/* Support Tickets Card */}
                <button
                  type="button"
                  onClick={() => setSupportModalOpen(true)}
                  className="w-full bg-white rounded-[10px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-3 text-left hover:bg-slate-50 shadow-2xs"
                >
                  <div className="flex items-center gap-3 min-w-0">
                    <Headphones className="w-5 h-5 text-[#0C8346] shrink-0" />
                    <div className="min-w-0">
                      <div className="text-sm font-bold text-[#111827]">{isHi ? 'सहायता टिकट व एडमिन सपोर्ट' : 'Contact Admin / Support Tickets'}</div>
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

      {/* Fixed 4-Tab Bottom Navigation Bar on Mobile */}
      <nav className="md:hidden fixed bottom-0 inset-x-0 z-30 bg-white border-t border-[#E5E7EB] h-16">
        <div className="max-w-5xl mx-auto h-full grid grid-cols-4">
          {[
            { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList },
            { id: 'inventory' as const, label: isHi ? 'इन्वेंटरी' : 'Inventory', Icon: Boxes },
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

      {/* Notifications Sheet */}
      <NotificationSheetModal
        open={notifOpen}
        lang={lang}
        notifications={notifications}
        onClose={() => setNotifOpen(false)}
        onMarkAllRead={() => void markAllNotificationsRead()}
      />

      {/* Bank / Payout Modal */}
      {bankModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-4 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'बैंक / UPI पेआउट विवरण' : 'Bank & Payout Details'}</h3>
              <button type="button" onClick={() => setBankModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <PayoutStep
              role="vendor"
              lang={lang}
              draft={payoutDraft}
              onChange={setPayoutDraft}
              defaultHolderName={store.owner_name}
              shopName={store.shop_name}
              standaloneSave
              onSaved={() => {
                setBankModalOpen(false);
                void refreshVendorState();
              }}
            />
          </div>
        </div>
      )}

      {/* Store Location Modal */}
      {locationModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-3">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'दुकान स्थान अपडेट करें' : 'Update Store Location Pin'}</h3>
              <button type="button" onClick={() => setLocationModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <LeafletMap
              center={editLocCoords}
              zoom={15}
              interactive
              onSelectPosition={(lat, lng) => setEditLocCoords([lat, lng])}
              className="h-56 w-full rounded-xl overflow-hidden border border-[#E5E7EB]"
            />
            <button
              type="button"
              onClick={async () => {
                try {
                  const geo = await reverseGeocodeCoords('vendor', editLocCoords[0], editLocCoords[1]).catch(() => null);
                  const updated = await apiFetch<StoreItem>('vendor', '/stores/location', {
                    method: 'PUT',
                    body: JSON.stringify({
                      latitude: editLocCoords[0],
                      longitude: editLocCoords[1],
                      village: geo?.village || store.village,
                      block: geo?.block || store.block,
                      district: geo?.district || store.district,
                    }),
                  });
                  setStore(updated);
                  setLocationModalOpen(false);
                  showToast(isHi ? 'दुकान लोकेशन सहेजी गई ✓' : 'Store location updated ✓');
                } catch (e) {
                  showToast(e instanceof Error ? e.message : 'Failed to update store pin');
                }
              }}
              className="w-full py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
            >
              {isHi ? 'नया स्थान सहेजें' : 'Save Store Location'}
            </button>
          </div>
        </div>
      )}

      {/* Support Tickets Modal */}
      {supportModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-3 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'पार्टनर सहायता टिकट' : 'Partner Support Tickets'}</h3>
              <button type="button" onClick={() => setSupportModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <form
              onSubmit={async (e) => {
                e.preventDefault();
                if (!ticketSubject.trim() || !ticketMessage.trim()) return;
                try {
                  const t = await apiFetch<SupportTicketItem>('vendor', '/support/tickets', {
                    method: 'POST',
                    body: JSON.stringify({ subject: ticketSubject.trim(), message: ticketMessage.trim(), category: 'VENDOR_SUPPORT' }),
                  });
                  setTickets((p) => [t, ...p]);
                  setTicketSubject('');
                  setTicketMessage('');
                  showToast(isHi ? 'टिकट सबमिट हुआ ✓' : 'Support ticket raised ✓');
                } catch (err) {
                  showToast(err instanceof Error ? err.message : 'Ticket error');
                }
              }}
              className="space-y-2.5"
            >
              <input
                type="text"
                required
                value={ticketSubject}
                onChange={(e) => setTicketSubject(e.target.value)}
                placeholder={isHi ? 'विषय लिखें' : 'Subject'}
                className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
              />
              <textarea
                rows={2}
                required
                value={ticketMessage}
                onChange={(e) => setTicketMessage(e.target.value)}
                placeholder={isHi ? 'समस्या लिखें...' : 'Describe issue...'}
                className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs"
              />
              <button type="submit" className="w-full py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold">
                {isHi ? 'अनुरोध भेजें' : 'Submit Ticket'}
              </button>
              {tickets.slice(0, 4).map((t) => (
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
            <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'लॉगआउट की पुष्टि' : 'Confirm Logout'}</h3>
            <p className="text-xs text-[#4B5563]">{isHi ? 'क्या आप वाकई ऐप से बाहर निकलना चाहते हैं?' : 'Are you sure you want to logout?'}</p>
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => setLogoutConfirmOpen(false)} className="px-4 py-2 text-xs font-bold text-[#4B5563]">
                {isHi ? 'रद्द करें' : 'Cancel'}
              </button>
              <button
                type="button"
                onClick={async () => {
                  setLogoutConfirmOpen(false);
                  await logoutRoleSession('vendor');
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

      {/* Add Product Modal */}
      {addProdOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-3 overflow-y-auto">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 shadow-2xl border border-[#E5E7EB] max-h-[90vh] overflow-y-auto space-y-4">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-3">
              <h3 className="text-base font-extrabold text-[#111827]">
                {isHi ? 'दुकान में नया सामान जोड़ें' : 'Add Product to Store'}
              </h3>
              <button type="button" onClick={() => setAddProdOpen(false)} className="p-1.5 rounded-lg text-[#4B5563]">
                <X className="w-5 h-5" />
              </button>
            </div>

            <div className="grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={() => setAddMode('master')}
                className={`py-2 rounded-[10px] text-xs font-bold border ${addMode === 'master' ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-white border-[#E5E7EB]'}`}
              >
                {isHi ? 'मास्टर कैटलॉग से चुनें' : 'From Master Catalog'}
              </button>
              <button
                type="button"
                onClick={() => setAddMode('custom')}
                className={`py-2 rounded-[10px] text-xs font-bold border ${addMode === 'custom' ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-white border-[#E5E7EB]'}`}
              >
                {isHi ? 'नया कस्टम उत्पाद' : 'New Custom Item'}
              </button>
            </div>

            <form onSubmit={handleCreateProduct} className="space-y-3">
              {addMode === 'master' ? (
                <div className="space-y-2">
                  <input
                    type="text"
                    value={masterSearch}
                    onChange={(e) => setMasterSearch(e.target.value)}
                    placeholder={isHi ? 'मास्टर कैटलॉग में खोजें (जैसे आटा, दूध)...' : 'Search verified catalog items...'}
                    className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                  />
                  <div className="max-h-36 overflow-y-auto border border-[#E5E7EB] rounded-xl divide-y divide-[#E5E7EB]">
                    {filteredMaster.slice(0, 20).map((m) => (
                      <button
                        key={m.id}
                        type="button"
                        onClick={() => {
                          setSelectedMaster(m);
                          setProdForm((p) => ({
                            ...p,
                            unit: m.default_unit || '1 unit',
                            mrp: m.mrp ? String(m.mrp) : '',
                            vendor_price: m.reference_price ? String(m.reference_price) : p.vendor_price,
                          }));
                        }}
                        className={`w-full text-left px-3 py-2 text-xs flex justify-between ${
                          selectedMaster?.id === m.id ? 'bg-[#0C8346]/10 font-bold text-[#0C8346]' : 'hover:bg-slate-50'
                        }`}
                      >
                        <span>{isHi ? m.name_hi : m.name_en} ({m.default_unit})</span>
                        {selectedMaster?.id === m.id && <CheckCircle2 className="w-4 h-4 text-[#0C8346]" />}
                      </button>
                    ))}
                  </div>
                </div>
              ) : (
                <div className="space-y-2.5">
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                    <input type="text" required value={prodForm.name_en} onChange={(e) => setProdForm({ ...prodForm, name_en: e.target.value })} placeholder="English Name *" className="px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                    <input type="text" value={prodForm.name_hi} onChange={(e) => setProdForm({ ...prodForm, name_hi: e.target.value })} placeholder="Hindi Name (हिन्दी)" className="px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                  </div>
                  <select value={prodForm.category} onChange={(e) => setProdForm({ ...prodForm, category: e.target.value })} className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-bold bg-white">
                    {(categories.length > 0 ? categories.map((c) => c.name_en) : ['Grocery', 'Vegetables & Fruits', 'Dairy & Eggs', 'Snacks', 'Household']).map((c) => (
                      <option key={c} value={c}>{c}</option>
                    ))}
                  </select>
                  <label className="flex items-center justify-center gap-2 p-2.5 rounded-[10px] border border-dashed border-[#E5E7EB] bg-[#F8F9FA] cursor-pointer text-xs font-bold">
                    {uploadingImg ? <Loader2 className="w-4 h-4 animate-spin" /> : <Upload className="w-4 h-4 text-[#0C8346]" />}
                    <span>{prodForm.image_url ? 'Image uploaded ✓' : 'Upload Product Photo'}</span>
                    <input type="file" accept="image/*" className="hidden" onChange={(e) => e.target.files?.[0] && void handleUploadProductImage(e.target.files[0])} />
                  </label>
                </div>
              )}

              <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
                <div>
                  <label className="block text-[10px] font-bold text-[#4B5563] mb-1">Unit *</label>
                  <input type="text" required value={prodForm.unit} onChange={(e) => setProdForm({ ...prodForm, unit: e.target.value })} className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[10px] font-bold text-[#4B5563] mb-1">Your Price ₹ *</label>
                  <input type="number" required step="0.5" value={prodForm.vendor_price} onChange={(e) => setProdForm({ ...prodForm, vendor_price: e.target.value })} className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[10px] font-bold text-[#4B5563] mb-1">MRP ₹</label>
                  <input type="number" step="0.5" value={prodForm.mrp} onChange={(e) => setProdForm({ ...prodForm, mrp: e.target.value })} className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[10px] font-bold text-[#4B5563] mb-1">Stock Qty *</label>
                  <input type="number" required value={prodForm.stock_quantity} onChange={(e) => setProdForm({ ...prodForm, stock_quantity: e.target.value })} className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold" />
                </div>
              </div>

              <button
                type="submit"
                disabled={savingProd || (addMode === 'master' && !selectedMaster)}
                className="w-full py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold disabled:opacity-50"
              >
                {savingProd ? 'Saving...' : isHi ? 'उत्पाद जोड़ें' : 'Add to Store Inventory'}
              </button>
            </form>
          </div>
        </div>
      )}

      {/* Runner Handover OTP Modal */}
      {handoffOrder && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-4 shadow-2xl">
            <h3 className="text-base font-extrabold text-[#111827]">
              {isHi ? 'रनर हैंडओवर कोड दर्ज करें' : 'Confirm Runner Handover'}
            </h3>
            <p className="text-xs text-[#4B5563]">
              {isHi
                ? 'रनर को सामान सौंपते समय उनके ऐप में दिख रहा 4-अंकीय कोड दर्ज करें।'
                : 'Enter the 4-digit Handover Code from the Delivery Runner (leave blank pre-assignment).'}
            </p>
            <input
              type="text"
              inputMode="numeric"
              maxLength={4}
              value={handoverCode}
              onChange={(e) => setHandoverCode(e.target.value.replace(/\D/g, '').slice(0, 4))}
              placeholder="4-digit PIN (e.g. 1234)"
              className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-center text-base font-black tracking-widest"
            />
            <div className="flex gap-2">
              <button type="button" onClick={() => setHandoffOrder(null)} className="flex-1 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold">
                Cancel
              </button>
              <button
                type="button"
                onClick={() => void handleOrderAction(handoffOrder.id, 'HANDOFF', handoverCode)}
                className="flex-1 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
              >
                Confirm Handover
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
                  <div key={m.id} className={`text-xs px-3 py-1.5 rounded-xl max-w-[85%] ${m.sender_role === 'vendor' ? 'ml-auto bg-[#0C8346] text-white' : 'bg-white border border-[#E5E7EB]'}`}>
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
        role="vendor"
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

export default VendorApp;
