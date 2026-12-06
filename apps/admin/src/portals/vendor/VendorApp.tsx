import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  Boxes,
  CheckCircle2,
  ClipboardList,
  Clock,
  Globe,
  IndianRupee,
  Loader2,
  LogOut,
  MapPin,
  MessageSquare,
  PackagePlus,
  RefreshCw,
  Send,
  ShieldAlert,
  Store,
  Upload,
  User,
  X,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
  fileToBase64,
  formatInr,
  getRoleLang,
  getRoleToken,
  getRoleUser,
  hasSavedRoleLang,
  logoutRoleSession,
  reverseGeocodeCoords,
  setRoleLang,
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
  LanguageSelectionView,
  LegalFooter,
  PhoneOtpAuthView,
  PortalBrandIcon,
  ProductThumbnail,
  StatusBadge,
} from '../shared/components';
import LeafletMap from '../shared/LeafletMap';
import PayoutStep, { type PayoutDraft } from '../shared/PayoutStep';
import VendorOnboardingWizard from './VendorOnboardingWizard';

type VendorTab = 'orders' | 'inventory' | 'ledger' | 'account';
type OrderSubTab = 'NEW' | 'PREPARING' | 'READY' | 'HISTORY';

export interface VendorAppProps {
  initialStage?: 'auto' | 'language' | 'login' | 'dashboard';
}

export const VendorApp: React.FC<VendorAppProps> = ({ initialStage = 'auto' }) => {
  const [lang, setLang] = useState<PortalLang>(() => getRoleLang('vendor'));
  const [user, setUser] = useState<PortalUser | null>(() => {
    const tok = getRoleToken('vendor');
    return tok ? getRoleUser('vendor') : null;
  });

  const [stage, setStage] = useState<'language' | 'login' | 'app'>(() => {
    if (initialStage === 'language') return 'language';
    if (initialStage === 'login') return 'login';
    if (getRoleToken('vendor')) return 'app';
    if (!hasSavedRoleLang('vendor')) return 'language';
    return 'login';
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

  // Search / inventory filters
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

  // Handover OTP modal & order chat
  const [handoffOrder, setHandoffOrder] = useState<OrderRecord | null>(null);
  const [handoverCode, setHandoverCode] = useState('');
  const [chatOrder, setChatOrder] = useState<OrderRecord | null>(null);
  const [chatMessages, setChatMessages] = useState<OrderMessage[]>([]);
  const [chatText, setChatText] = useState('');

  // Payout & Location edit state in Account tab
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

  const refreshVendorState = useCallback(async () => {
    if (!getRoleToken('vendor')) return;
    setLoading(true);
    setErrorBanner(null);
    try {
      const [me, cats] = await Promise.all([
        apiFetch<PortalUser>('vendor', '/auth/me'),
        apiFetch<CategoryItem[]>('vendor', '/categories', { auth: false }).catch(() => []),
      ]);
      setUser(me);
      setCategories(Array.isArray(cats) ? cats : []);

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
      if (!getRoleToken('vendor')) {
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
    if (stage === 'app' && user) {
      void refreshVendorState();
    }
  }, [stage, user?.id, refreshVendorState]);

  const handleToggleStoreOnline = async () => {
    if (!store) return;
    try {
      const next = !store.is_online;
      await apiFetch('vendor', '/stores/status', {
        method: 'PATCH',
        body: JSON.stringify({ is_online: next }),
      });
      setStore({ ...store, is_online: next });
      showToast(next ? (isHi ? 'दुकान अब खुली है ✓' : 'Store is now ONLINE ✓') : isHi ? 'दुकान बंद की गई' : 'Store is now OFFLINE');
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

  // Stage 1: Language Onboarding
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

  // Stage 2: Phone OTP Login
  if (stage === 'login' || !user) {
    return (
      <PhoneOtpAuthView
        role="vendor"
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
  if (user.is_active === false || store?.is_suspended) {
    return (
      <div className="min-h-screen bg-red-50 flex items-center justify-center p-4">
        <div className="max-w-md w-full bg-white rounded-3xl border border-red-200 p-6 text-center space-y-4 shadow-xl">
          <ShieldAlert className="w-12 h-12 text-red-600 mx-auto" />
          <h1 className="text-lg font-black text-slate-900">
            {isHi ? 'दुकान खाता निलंबित है' : 'Vendor Account Suspended'}
          </h1>
          <p className="text-xs text-slate-600">
            {isHi ? 'कृपया अधिक जानकारी के लिए एडमिन सहायता से संपर्क करें।' : 'Please contact Apna GaonBazaar Support for assistance.'}
          </p>
          <button
            type="button"
            onClick={async () => {
              await logoutRoleSession('vendor');
              setUser(null);
              setStage('login');
            }}
            className="w-full py-3 rounded-xl bg-slate-900 text-white text-xs font-extrabold"
          >
            {isHi ? 'लॉग आउट करें' : 'Sign Out'}
          </button>
          <LegalFooter lang={lang} />
        </div>
      </div>
    );
  }

  // Initial loading
  if (loading && !store && !storeMissing) {
    return (
      <div className="min-h-screen bg-slate-50 flex flex-col items-center justify-center gap-3 p-4">
        <PortalBrandIcon role="vendor" size="lg" />
        <Loader2 className="w-6 h-6 animate-spin text-orange-600" />
        <p className="text-xs font-bold text-slate-600">
          {isHi ? 'गाँव दुकान लोड हो रहा है...' : 'Loading Gaon Dukaan Portal...'}
        </p>
      </div>
    );
  }

  // Needs Onboarding or Editing after Rejection
  const needsOnboarding = storeMissing || !store || !store.onboarding_submitted || editingRejected;
  if (needsOnboarding) {
    return (
      <div className="min-h-screen bg-slate-50 flex flex-col justify-between">
        <header className="bg-white border-b border-slate-200 px-4 py-3 flex items-center justify-between">
          <div className="flex items-center gap-2">
            <PortalBrandIcon role="vendor" size="sm" />
            <span className="text-sm font-black text-slate-900">{isHi ? 'गाँव दुकान' : 'Gaon Dukaan'}</span>
          </div>
          <div className="flex items-center gap-2">
            <button type="button" onClick={toggleLanguage} className="px-3 py-1.5 rounded-xl border border-slate-200 text-xs font-bold">
              {isHi ? 'EN' : 'हिन्दी'}
            </button>
            <button
              type="button"
              onClick={async () => {
                await logoutRoleSession('vendor');
                setUser(null);
                setStage('login');
              }}
              className="px-3 py-1.5 rounded-xl bg-slate-100 text-xs font-bold text-slate-700"
            >
              {isHi ? 'लॉग आउट' : 'Sign Out'}
            </button>
          </div>
        </header>

        <VendorOnboardingWizard
          lang={lang}
          user={user}
          categories={categories}
          existingStore={store}
          onCompleted={(created, updatedUser) => {
            setStore(created);
            setStoreMissing(false);
            setEditingRejected(false);
            if (updatedUser) setUser(updatedUser);
            showToast(isHi ? 'दुकान सत्यापन के लिए जमा की गई ✓' : 'Store submitted for admin review ✓');
          }}
        />
        <LegalFooter lang={lang} />
      </div>
    );
  }

  // Pending / Rejected Approval Screen (ZERO Simulate Approval button!)
  if (!store.is_approved) {
    const isRejected = Boolean(store.rejection_reason?.trim());
    return (
      <div className="min-h-screen bg-slate-50 flex flex-col justify-between p-4">
        <header className="max-w-3xl w-full mx-auto flex items-center justify-between py-2">
          <div className="flex items-center gap-2">
            <PortalBrandIcon role="vendor" size="sm" />
            <span className="text-sm font-black text-slate-900">{store.shop_name}</span>
          </div>
          <div className="flex items-center gap-2">
            <button type="button" onClick={toggleLanguage} className="px-3 py-1.5 rounded-xl bg-white border border-slate-200 text-xs font-bold">
              {isHi ? 'EN' : 'हिन्दी'}
            </button>
            <button
              type="button"
              onClick={async () => {
                await logoutRoleSession('vendor');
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
          <div
            className={`w-16 h-16 mx-auto rounded-2xl flex items-center justify-center ${
              isRejected ? 'bg-red-100 text-red-600' : 'bg-amber-100 text-amber-700'
            }`}
          >
            {isRejected ? <AlertCircle className="w-8 h-8" /> : <Clock className="w-8 h-8" />}
          </div>
          <div className="space-y-1.5">
            <h1 className="text-xl font-black text-slate-900">
              {isRejected
                ? isHi
                  ? 'आवेदन में सुधार आवश्यक है'
                  : 'Application Needs Revision'
                : isHi
                ? 'सुपर एडमिन सत्यापन लंबित है'
                : 'Pending Super Admin Approval'}
            </h1>
            <p className="text-xs sm:text-sm text-slate-600">
              {isRejected
                ? store.rejection_reason
                : isHi
                ? 'आपका आधार KYC, दुकान स्थान और पेआउट विवरण सफलतापूर्वक प्राप्त हो गया है। स्वीकृति मिलते ही आपकी दुकान लाइव हो जाएगी।'
                : 'Your store registration, 18+ Aadhaar KYC, and payout details are under review by our verification team.'}
            </p>
          </div>

          <div className="p-4 rounded-2xl bg-slate-50 border border-slate-200 text-left text-xs space-y-1.5">
            <div className="flex justify-between"><span className="text-slate-500">Shop:</span> <strong>{store.shop_name}</strong></div>
            <div className="flex justify-between"><span className="text-slate-500">Location:</span> <strong>{store.village}, {store.block}</strong></div>
            <div className="flex justify-between"><span className="text-slate-500">KYC Status:</span> <StatusBadge status={store.aadhaar_verified ? 'VERIFIED' : store.kyc_status || 'PENDING'} /></div>
            <div className="flex justify-between"><span className="text-slate-500">Payout:</span> <strong>{store.payout_account_summary || store.upi_id || 'Configured'}</strong></div>
          </div>

          <div className="flex flex-col sm:flex-row gap-2.5">
            <button
              type="button"
              onClick={() => void refreshVendorState()}
              className="flex-1 py-3 rounded-xl bg-orange-600 hover:bg-orange-700 text-white text-xs font-extrabold flex items-center justify-center gap-1.5"
            >
              <RefreshCw className="w-4 h-4" />
              {isHi ? 'स्थिति रीफ्रेश करें' : 'Refresh Approval Status'}
            </button>
            {isRejected && (
              <button
                type="button"
                onClick={() => setEditingRejected(true)}
                className="flex-1 py-3 rounded-xl border border-slate-300 bg-white hover:bg-slate-50 text-slate-900 text-xs font-extrabold"
              >
                {isHi ? 'विवरण सुधारें व पुनः भेजें' : 'Edit & Resubmit'}
              </button>
            )}
          </div>
          <button
            type="button"
            onClick={() => setDeleteOpen(true)}
            className="text-xs font-bold text-red-600 hover:underline"
          >
            {isHi ? 'खाता हटाएँ' : 'Delete Account'}
          </button>
        </div>

        <LegalFooter lang={lang} />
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
      </div>
    );
  }

  // Approved Vendor Dashboard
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

  return (
    <div className="min-h-screen bg-slate-50 text-slate-900 flex flex-col pb-20 md:pb-6">
      <header className="sticky top-0 z-30 bg-white/95 backdrop-blur border-b border-slate-200 shadow-xs">
        <div className="max-w-7xl mx-auto px-3 sm:px-6 py-2.5 flex items-center justify-between gap-3">
          <div className="flex items-center gap-2.5 min-w-0">
            <PortalBrandIcon role="vendor" size="sm" />
            <div className="min-w-0">
              <div className="text-sm sm:text-base font-black text-slate-900 truncate">{store.shop_name}</div>
              <div className="text-[11px] text-slate-500 truncate">
                {store.village}, {store.block} • 0% Commission
              </div>
            </div>
          </div>

          <nav className="hidden md:flex items-center gap-1">
            {[
              { id: 'orders' as const, label: isHi ? `ऑर्डर (${newOrders.length})` : `Orders (${newOrders.length})`, Icon: ClipboardList },
              { id: 'inventory' as const, label: isHi ? 'इन्वेंटरी' : 'Inventory', Icon: Boxes },
              { id: 'ledger' as const, label: isHi ? 'हिसाब-किताब' : 'Ledger', Icon: IndianRupee },
              { id: 'account' as const, label: isHi ? 'खाता' : 'Account', Icon: User },
            ].map((nav) => (
              <button
                key={nav.id}
                type="button"
                onClick={() => setTab(nav.id)}
                className={`px-3 py-1.5 rounded-xl text-xs font-extrabold flex items-center gap-1.5 transition ${
                  tab === nav.id ? 'bg-orange-600 text-white' : 'text-slate-600 hover:bg-slate-100'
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
              onClick={() => void handleToggleStoreOnline()}
              className={`px-3 py-1.5 rounded-full text-xs font-extrabold border transition flex items-center gap-1.5 ${
                store.is_online
                  ? 'bg-emerald-600 text-white border-emerald-600 shadow-xs'
                  : 'bg-slate-200 text-slate-800 border-slate-300'
              }`}
            >
              <span className={`w-2 h-2 rounded-full ${store.is_online ? 'bg-white animate-pulse' : 'bg-slate-500'}`} />
              {store.is_online ? (isHi ? 'दुकान खुली है' : 'OPEN') : isHi ? 'बंद है' : 'CLOSED'}
            </button>

            <button
              type="button"
              onClick={toggleLanguage}
              className="p-2 rounded-xl border border-slate-200 text-xs font-bold hover:bg-slate-50"
              title="Toggle Hindi/English"
            >
              <Globe className="w-4 h-4" />
            </button>
          </div>
        </div>
      </header>

      <main className="max-w-7xl w-full mx-auto px-3 sm:px-6 py-4 sm:py-6 flex-1 space-y-5">
        {errorBanner && (
          <div className="p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700 flex justify-between">
            <span>{errorBanner}</span>
            <button type="button" onClick={() => void refreshVendorState()} className="underline font-bold">
              Retry
            </button>
          </div>
        )}

        {/* KPI Bar */}
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'नए ऑर्डर' : 'New Orders'}</div>
            <div className="text-xl font-black text-orange-600 mt-0.5">{newOrders.length}</div>
          </div>
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'आज की बिक्री' : "Today's Net Sales"}</div>
            <div className="text-xl font-black text-slate-900 mt-0.5">{formatInr(finances?.today_sales)}</div>
          </div>
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'बाकी पेआउट' : 'Unpaid Payout'}</div>
            <div className="text-xl font-black text-emerald-700 mt-0.5">{formatInr(finances?.unpaid_balance)}</div>
          </div>
          <div className="bg-white p-3.5 rounded-2xl border border-slate-200">
            <div className="text-[11px] font-bold text-slate-500">{isHi ? 'कुल प्रोडक्ट' : 'Products Listed'}</div>
            <div className="text-xl font-black text-slate-900 mt-0.5">{products.length}</div>
          </div>
        </div>

        {/* TAB 1: ORDERS */}
        {tab === 'orders' && (
          <div className="space-y-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="flex flex-wrap gap-1.5">
                {[
                  { id: 'NEW' as const, label: isHi ? `नए (${newOrders.length})` : `New (${newOrders.length})` },
                  { id: 'PREPARING' as const, label: isHi ? `पैकिंग (${prepOrders.length})` : `Preparing (${prepOrders.length})` },
                  { id: 'READY' as const, label: isHi ? `तैयार (${readyOrders.length})` : `Ready (${readyOrders.length})` },
                  { id: 'HISTORY' as const, label: isHi ? `इतिहास (${histOrders.length})` : `History (${histOrders.length})` },
                ].map((s) => (
                  <button
                    key={s.id}
                    type="button"
                    onClick={() => setOrderTab(s.id)}
                    className={`px-3.5 py-2 rounded-xl text-xs font-extrabold border transition ${
                      orderTab === s.id
                        ? 'bg-orange-600 text-white border-orange-600'
                        : 'bg-white text-slate-700 border-slate-200 hover:bg-slate-50'
                    }`}
                  >
                    {s.label}
                  </button>
                ))}
              </div>
              <button
                type="button"
                onClick={() => void refreshVendorState()}
                className="px-3 py-1.5 rounded-xl border border-slate-200 bg-white text-xs font-bold flex items-center gap-1.5 hover:bg-slate-50"
              >
                <RefreshCw className="w-3.5 h-3.5" />
                {isHi ? 'रीफ्रेश' : 'Refresh'}
              </button>
            </div>

            {activeOrderList.length === 0 ? (
              <div className="bg-white rounded-3xl border border-slate-200 p-8 text-center text-xs text-slate-500">
                {isHi ? 'इस सूची में अभी कोई ऑर्डर नहीं है।' : 'No orders in this queue right now.'}
              </div>
            ) : (
              <div className="grid grid-cols-1 lg:grid-cols-2 gap-3.5">
                {activeOrderList.map((ord) => {
                  const statusUp = (ord.status || '').toUpperCase();
                  return (
                    <div key={ord.id} className="bg-white rounded-2xl border border-slate-200 p-4 space-y-3 shadow-2xs">
                      <div className="flex items-start justify-between gap-2">
                        <div>
                          <div className="text-sm font-black text-slate-900">
                            #{ord.order_id || ord.id.slice(0, 8)} • {ord.customer_name || 'Customer'}
                          </div>
                          <div className="text-xs text-slate-500 mt-0.5">
                            {ord.delivery_village || ord.delivery_address} • {ord.payment_method} ({ord.payment_status})
                          </div>
                        </div>
                        <StatusBadge status={ord.status} />
                      </div>

                      <div className="p-3 rounded-xl bg-slate-50 border border-slate-200 space-y-1 text-xs">
                        {(ord.items || []).map((it) => (
                          <div key={it.id} className="flex justify-between">
                            <span>
                              {isHi ? it.name_hi : it.name_en} × {it.quantity} ({it.unit})
                            </span>
                            <span className="font-bold">{formatInr(it.total_price)}</span>
                          </div>
                        ))}
                        <div className="border-t border-slate-200 pt-1.5 flex justify-between font-black text-slate-900">
                          <span>{isHi ? 'कुल ऑर्डर राशि' : 'Order Total'}</span>
                          <span>{formatInr(ord.total_amount)}</span>
                        </div>
                      </div>

                      <div className="flex flex-wrap gap-2">
                        {['PLACED', 'PENDING', 'CONFIRMED'].includes(statusUp) && (
                          <>
                            <button
                              type="button"
                              onClick={() => void handleOrderAction(ord.id, 'ACCEPT')}
                              className="flex-1 py-2 px-3 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold"
                            >
                              {isHi ? 'स्वीकार करें (Accept)' : 'Accept Order'}
                            </button>
                            <button
                              type="button"
                              onClick={() => {
                                if (window.confirm(isHi ? 'क्या आप यह ऑर्डर रद्द करना चाहते हैं?' : 'Reject this order?')) {
                                  void handleOrderAction(ord.id, 'REJECT');
                                }
                              }}
                              className="py-2 px-3 rounded-xl border border-red-200 text-red-600 hover:bg-red-50 text-xs font-extrabold"
                            >
                              {isHi ? 'अस्वीकार' : 'Reject'}
                            </button>
                          </>
                        )}

                        {['ACCEPTED', 'PREPARING'].includes(statusUp) && (
                          <button
                            type="button"
                            onClick={() => void handleOrderAction(ord.id, 'PACK')}
                            className="flex-1 py-2 px-3 rounded-xl bg-orange-600 hover:bg-orange-700 text-white text-xs font-extrabold"
                          >
                            {isHi ? 'पैक तैयार करें (Mark Packed)' : 'Mark Packed & Ready'}
                          </button>
                        )}

                        {['PACKED', 'READY_FOR_PICKUP', 'RUNNER_ASSIGNED'].includes(statusUp) && (
                          <button
                            type="button"
                            onClick={() => setHandoffOrder(ord)}
                            className="flex-1 py-2 px-3 rounded-xl bg-blue-600 hover:bg-blue-700 text-white text-xs font-extrabold"
                          >
                            {isHi ? 'रनर को सौंपें (Handover)' : 'Hand Off to Runner'}
                          </button>
                        )}

                        <button
                          type="button"
                          onClick={() => void openOrderChat(ord)}
                          className="py-2 px-3 rounded-xl border border-slate-300 text-slate-700 hover:bg-slate-50 text-xs font-bold flex items-center gap-1"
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
        )}

        {/* TAB 2: INVENTORY */}
        {tab === 'inventory' && (
          <div className="space-y-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <input
                type="text"
                value={prodSearch}
                onChange={(e) => setProdSearch(e.target.value)}
                placeholder={isHi ? 'दुकान के सामान खोजें...' : 'Filter inventory items...'}
                className="flex-1 min-w-[200px] max-w-sm px-3.5 py-2 rounded-xl border border-slate-300 bg-white text-xs font-semibold outline-none focus:ring-2 focus:ring-orange-500"
              />
              <button
                type="button"
                onClick={() => void openAddProductModal()}
                className="px-4 py-2 rounded-xl bg-orange-600 hover:bg-orange-700 text-white text-xs font-extrabold flex items-center gap-1.5 shadow-xs"
              >
                <PackagePlus className="w-4 h-4" />
                {isHi ? '+ नया सामान जोड़ें' : '+ Add Product'}
              </button>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3">
              {filteredProducts.map((p) => (
                <div key={p.id} className="bg-white rounded-2xl border border-slate-200 p-3.5 flex gap-3 items-start">
                  <ProductThumbnail src={p.image_url} alt={p.name_en} className="w-16 h-16 rounded-xl shrink-0" />
                  <div className="flex-1 min-w-0 space-y-1">
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <div className="text-xs sm:text-sm font-extrabold text-slate-900 truncate">
                          {isHi ? p.name_hi : p.name_en}
                        </div>
                        <div className="text-[11px] text-slate-500">
                          {p.unit} • {p.category}
                        </div>
                      </div>
                      <StatusBadge status={p.approval_status || 'APPROVED'} />
                    </div>

                    <div className="text-xs font-bold text-slate-800 flex items-center gap-2 pt-0.5">
                      <span>{isHi ? 'आपका मूल्य:' : 'Your Price:'} {formatInr(p.vendor_price ?? p.price)}</span>
                      {p.customer_price != null && (
                        <span className="text-[11px] text-slate-500">(Cust: {formatInr(p.customer_price)})</span>
                      )}
                    </div>

                    <div className="flex items-center justify-between pt-1.5 gap-2">
                      <span className="text-[11px] font-bold text-slate-600">
                        Stock: <strong>{p.stock_quantity}</strong>
                      </span>
                      <div className="flex items-center gap-1.5">
                        <button
                          type="button"
                          onClick={() => {
                            const nextStr = window.prompt(isHi ? 'नया स्टॉक और मूल्य दर्ज करें? अभी स्टॉक:' : 'Update Stock Quantity:', String(p.stock_quantity));
                            if (nextStr !== null && Number.isFinite(Number(nextStr))) {
                              void handleQuickStockUpdate(p, { stock_quantity: Math.max(0, Math.floor(Number(nextStr))), in_stock: Number(nextStr) > 0 });
                            }
                          }}
                          className="px-2.5 py-1 rounded-lg border border-slate-200 text-[11px] font-bold hover:bg-slate-50"
                        >
                          {isHi ? 'स्टॉक बदलें' : 'Edit Qty'}
                        </button>
                        <button
                          type="button"
                          onClick={() => void handleQuickStockUpdate(p, { in_stock: !p.in_stock })}
                          className={`px-2.5 py-1 rounded-lg text-[11px] font-extrabold ${
                            p.in_stock ? 'bg-emerald-50 text-emerald-700 border border-emerald-200' : 'bg-red-50 text-red-700 border border-red-200'
                          }`}
                        >
                          {p.in_stock ? 'In Stock' : 'Out'}
                        </button>
                      </div>
                    </div>
                  </div>
                </div>
              ))}
            </div>
          </div>
        )}

        {/* TAB 3: LEDGER */}
        {tab === 'ledger' && (
          <div className="max-w-4xl mx-auto space-y-4">
            <div className="bg-gradient-to-r from-orange-600 to-amber-600 text-white rounded-3xl p-5 sm:p-6 shadow-md space-y-2">
              <div className="flex items-center justify-between">
                <span className="text-xs font-extrabold uppercase tracking-wider bg-white/20 px-2.5 py-0.5 rounded-full">
                  0% Platform Commission
                </span>
                <StatusBadge status={finances?.payout_status || 'UNPAID'} />
              </div>
              <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 pt-2">
                <div>
                  <div className="text-[11px] text-orange-100">{isHi ? 'कुल सकल बिक्री' : 'Gross Sales'}</div>
                  <div className="text-lg sm:text-xl font-black">{formatInr(finances?.gross_sales)}</div>
                </div>
                <div>
                  <div className="text-[11px] text-orange-100">{isHi ? 'ऑनलाइन पेमेंट शुल्क (2%+GST)' : 'Online Fee (2%+GST)'}</div>
                  <div className="text-lg sm:text-xl font-black">{formatInr(finances?.total_online_deductions)}</div>
                </div>
                <div>
                  <div className="text-[11px] text-orange-100">{isHi ? 'शुद्ध आय' : 'Net Eligible'}</div>
                  <div className="text-lg sm:text-xl font-black">{formatInr(finances?.total_sales)}</div>
                </div>
                <div>
                  <div className="text-[11px] text-orange-100">{isHi ? 'शेष बकाया पेआउट' : 'Balance Due'}</div>
                  <div className="text-lg sm:text-xl font-black">{formatInr(finances?.unpaid_balance)}</div>
                </div>
              </div>
              <p className="text-[11px] text-orange-100">
                {finances?.fee_label || 'COD orders have ₹0 gateway deductions; 2% + 18% GST applies strictly on Razorpay Online orders.'}
              </p>
            </div>

            <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
              <h3 className="text-sm font-extrabold text-slate-900">
                {isHi ? 'ऑर्डर के अनुसार निपटान विवरण' : 'Recent Order Settlements'}
              </h3>
              {(finances?.recent_settlements || []).length === 0 ? (
                <p className="text-xs text-slate-500">{isHi ? 'अभी तक कोई डिलीवर ऑर्डर नहीं है।' : 'No delivered orders settled yet.'}</p>
              ) : (
                <div className="divide-y divide-slate-100">
                  {finances!.recent_settlements.map((s) => (
                    <div key={s.order_id} className="py-2.5 flex items-center justify-between gap-2 text-xs">
                      <div>
                        <div className="font-extrabold text-slate-900">Order #{s.order_id.slice(0, 8)} • {s.payment_method}</div>
                        <div className="text-[11px] text-slate-500">{s.date} • {s.customer_payment_status}</div>
                      </div>
                      <div className="text-right">
                        <div className="font-black text-emerald-700">{s.net_amount}</div>
                        {s.total_deduction > 0 && (
                          <div className="text-[10px] text-slate-500">Fee: {formatInr(s.total_deduction)}</div>
                        )}
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        )}

        {/* TAB 4: ACCOUNT */}
        {tab === 'account' && (
          <div className="max-w-3xl mx-auto space-y-4">
            <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
              <h3 className="text-sm font-extrabold text-slate-900 flex items-center gap-2">
                <MapPin className="w-4 h-4 text-orange-600" />
                {isHi ? 'दुकान स्थान अपडेट करें' : 'Update Store Location Pin'}
              </h3>
              <LeafletMap
                center={editLocCoords}
                zoom={15}
                interactive
                onSelectPosition={(lat, lng) => setEditLocCoords([lat, lng])}
                className="h-44 w-full rounded-2xl overflow-hidden border border-slate-200"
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
                    showToast(isHi ? 'दुकान लोकेशन सहेजी गई ✓' : 'Store location updated ✓');
                  } catch (e) {
                    showToast(e instanceof Error ? e.message : 'Failed to update store pin');
                  }
                }}
                className="px-4 py-2 rounded-xl bg-orange-600 hover:bg-orange-700 text-white text-xs font-extrabold"
              >
                {isHi ? 'नया स्थान सहेजें' : 'Save Store Location'}
              </button>
            </div>

            <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3">
              <h3 className="text-sm font-extrabold text-slate-900">
                {isHi ? 'बैंक / UPI पेआउट सेटिंग्स' : 'Bank / UPI Payout Settings'}
              </h3>
              <PayoutStep
                role="vendor"
                lang={lang}
                draft={payoutDraft}
                onChange={setPayoutDraft}
                defaultHolderName={store.owner_name}
                shopName={store.shop_name}
                standaloneSave
                onSaved={() => void refreshVendorState()}
              />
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
              className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 space-y-3"
            >
              <h3 className="text-sm font-extrabold text-slate-900">{isHi ? 'सहायता टिकट' : 'Partner Support Tickets'}</h3>
              <input
                type="text"
                required
                value={ticketSubject}
                onChange={(e) => setTicketSubject(e.target.value)}
                placeholder={isHi ? 'विषय लिखें' : 'Subject'}
                className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
              />
              <textarea
                rows={2}
                required
                value={ticketMessage}
                onChange={(e) => setTicketMessage(e.target.value)}
                placeholder={isHi ? 'समस्या लिखें...' : 'Describe issue...'}
                className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs"
              />
              <button type="submit" className="px-4 py-2 rounded-xl bg-slate-900 text-white text-xs font-extrabold">
                {isHi ? 'अनुरोध भेजें' : 'Submit Ticket'}
              </button>
              {tickets.slice(0, 4).map((t) => (
                <div key={t.id} className="p-2.5 rounded-xl bg-slate-50 border border-slate-200 flex justify-between text-xs">
                  <span className="font-bold">{t.subject}</span>
                  <StatusBadge status={t.status} />
                </div>
              ))}
            </form>

            <div className="bg-white rounded-2xl border border-red-200 p-4 sm:p-5 flex flex-wrap items-center justify-between gap-3">
              <button
                type="button"
                onClick={async () => {
                  await logoutRoleSession('vendor');
                  setUser(null);
                  setStage('login');
                }}
                className="px-4 py-2 rounded-xl border border-slate-300 text-xs font-extrabold flex items-center gap-1.5"
              >
                <LogOut className="w-4 h-4" />
                {isHi ? 'लॉग आउट' : 'Sign Out'}
              </button>
              <button
                type="button"
                onClick={() => setDeleteOpen(true)}
                className="px-4 py-2 rounded-xl bg-red-600 text-white text-xs font-extrabold"
              >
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
          { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList },
          { id: 'inventory' as const, label: isHi ? 'सामान' : 'Inventory', Icon: Boxes },
          { id: 'ledger' as const, label: isHi ? 'हिसाब' : 'Ledger', Icon: IndianRupee },
          { id: 'account' as const, label: isHi ? 'खाता' : 'Account', Icon: User },
        ].map((item) => (
          <button
            key={item.id}
            type="button"
            onClick={() => setTab(item.id)}
            className={`flex flex-col items-center py-1 text-[10px] font-extrabold ${
              tab === item.id ? 'text-orange-600' : 'text-slate-500'
            }`}
          >
            <item.Icon className="w-5 h-5" />
            <span>{item.label}</span>
          </button>
        ))}
      </nav>

      {/* Add Product Modal */}
      {addProdOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-3 overflow-y-auto">
          <div className="bg-white rounded-3xl max-w-lg w-full p-5 sm:p-6 shadow-2xl border border-slate-200 max-h-[90vh] overflow-y-auto space-y-4">
            <div className="flex items-center justify-between border-b border-slate-100 pb-3">
              <h3 className="text-base font-extrabold text-slate-900">
                {isHi ? 'दुकान में नया सामान जोड़ें' : 'Add Product to Store'}
              </h3>
              <button type="button" onClick={() => setAddProdOpen(false)} className="p-1.5 rounded-lg text-slate-400">
                <X className="w-5 h-5" />
              </button>
            </div>

            <div className="grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={() => setAddMode('master')}
                className={`py-2 rounded-xl text-xs font-extrabold border ${addMode === 'master' ? 'bg-orange-600 text-white border-orange-600' : 'bg-white border-slate-200'}`}
              >
                {isHi ? 'मास्टर कैटलॉग से चुनें' : 'From Master Catalog'}
              </button>
              <button
                type="button"
                onClick={() => setAddMode('custom')}
                className={`py-2 rounded-xl text-xs font-extrabold border ${addMode === 'custom' ? 'bg-orange-600 text-white border-orange-600' : 'bg-white border-slate-200'}`}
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
                    className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold"
                  />
                  <div className="max-h-36 overflow-y-auto border border-slate-200 rounded-xl divide-y divide-slate-100">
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
                          selectedMaster?.id === m.id ? 'bg-orange-50 font-extrabold text-orange-900' : 'hover:bg-slate-50'
                        }`}
                      >
                        <span>{isHi ? m.name_hi : m.name_en} ({m.default_unit})</span>
                        {selectedMaster?.id === m.id && <CheckCircle2 className="w-4 h-4 text-orange-600" />}
                      </button>
                    ))}
                  </div>
                </div>
              ) : (
                <div className="space-y-2.5">
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                    <input type="text" required value={prodForm.name_en} onChange={(e) => setProdForm({ ...prodForm, name_en: e.target.value })} placeholder="English Name *" className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
                    <input type="text" value={prodForm.name_hi} onChange={(e) => setProdForm({ ...prodForm, name_hi: e.target.value })} placeholder="Hindi Name (हिन्दी)" className="px-3 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
                  </div>
                  <select value={prodForm.category} onChange={(e) => setProdForm({ ...prodForm, category: e.target.value })} className="w-full px-3 py-2 rounded-xl border border-slate-300 text-xs font-bold">
                    {(categories.length > 0 ? categories.map((c) => c.name_en) : ['Grocery', 'Vegetables & Fruits', 'Dairy & Eggs', 'Snacks', 'Household']).map((c) => (
                      <option key={c} value={c}>{c}</option>
                    ))}
                  </select>
                  <label className="flex items-center justify-center gap-2 p-2.5 rounded-xl border border-dashed border-slate-300 bg-slate-50 cursor-pointer text-xs font-bold">
                    {uploadingImg ? <Loader2 className="w-4 h-4 animate-spin" /> : <Upload className="w-4 h-4 text-orange-600" />}
                    <span>{prodForm.image_url ? 'Image uploaded ✓' : 'Upload Product Photo'}</span>
                    <input type="file" accept="image/*" className="hidden" onChange={(e) => e.target.files?.[0] && void handleUploadProductImage(e.target.files[0])} />
                  </label>
                </div>
              )}

              <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
                <div>
                  <label className="block text-[10px] font-bold text-slate-600 mb-1">Unit *</label>
                  <input type="text" required value={prodForm.unit} onChange={(e) => setProdForm({ ...prodForm, unit: e.target.value })} className="w-full px-2.5 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[10px] font-bold text-slate-600 mb-1">Your Price ₹ *</label>
                  <input type="number" required step="0.5" value={prodForm.vendor_price} onChange={(e) => setProdForm({ ...prodForm, vendor_price: e.target.value })} className="w-full px-2.5 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[10px] font-bold text-slate-600 mb-1">MRP ₹</label>
                  <input type="number" step="0.5" value={prodForm.mrp} onChange={(e) => setProdForm({ ...prodForm, mrp: e.target.value })} className="w-full px-2.5 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
                </div>
                <div>
                  <label className="block text-[10px] font-bold text-slate-600 mb-1">Stock Qty *</label>
                  <input type="number" required value={prodForm.stock_quantity} onChange={(e) => setProdForm({ ...prodForm, stock_quantity: e.target.value })} className="w-full px-2.5 py-2 rounded-xl border border-slate-300 text-xs font-semibold" />
                </div>
              </div>

              <button
                type="submit"
                disabled={savingProd || (addMode === 'master' && !selectedMaster)}
                className="w-full py-3 rounded-xl bg-orange-600 hover:bg-orange-700 text-white text-xs font-extrabold disabled:opacity-50"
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
          <div className="bg-white rounded-3xl max-w-sm w-full p-5 space-y-4 shadow-2xl">
            <h3 className="text-base font-extrabold text-slate-900">
              {isHi ? 'रनर हैंडओवर कोड दर्ज करें' : 'Confirm Runner Handover'}
            </h3>
            <p className="text-xs text-slate-600">
              {isHi
                ? 'रनर को सामान सौंपते समय उनके ऐप में दिख रहा 4-अंकीय कोड दर्ज करें (वैकल्पिक यदि रनर अभी तय नहीं है)।'
                : 'Enter the 4-digit Handover Code from the Delivery Runner (leave blank if confirming dispatch pre-assignment).'}
            </p>
            <input
              type="text"
              inputMode="numeric"
              maxLength={4}
              value={handoverCode}
              onChange={(e) => setHandoverCode(e.target.value.replace(/\D/g, '').slice(0, 4))}
              placeholder="4-digit PIN (e.g. 1234)"
              className="w-full px-3 py-2.5 rounded-xl border border-slate-300 text-center text-base font-black tracking-widest"
            />
            <div className="flex gap-2">
              <button type="button" onClick={() => setHandoffOrder(null)} className="flex-1 py-2.5 rounded-xl border border-slate-200 text-xs font-bold">
                Cancel
              </button>
              <button
                type="button"
                onClick={() => void handleOrderAction(handoffOrder.id, 'HANDOFF', handoverCode)}
                className="flex-1 py-2.5 rounded-xl bg-blue-600 text-white text-xs font-extrabold"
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
                  <div key={m.id} className={`text-xs px-3 py-1.5 rounded-xl max-w-[85%] ${m.sender_role === 'vendor' ? 'ml-auto bg-orange-600 text-white' : 'bg-white border border-slate-200'}`}>
                    <div className="text-[10px] opacity-75 font-bold uppercase">{m.sender_role}</div>
                    <div>{m.message}</div>
                  </div>
                ))
              )}
            </div>
            <form onSubmit={sendOrderChat} className="flex gap-2">
              <input type="text" value={chatText} onChange={(e) => setChatText(e.target.value)} placeholder="Write message..." className="flex-1 px-3 py-2 rounded-xl border border-slate-300 text-xs" />
              <button type="submit" className="px-3.5 py-2 rounded-xl bg-orange-600 text-white">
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
        <div className="fixed bottom-20 md:bottom-6 left-1/2 -translate-x-1/2 z-50 px-4 py-2.5 rounded-2xl bg-slate-900 text-white text-xs font-extrabold shadow-xl">
          {toast}
        </div>
      )}
    </div>
  );
};

export default VendorApp;
