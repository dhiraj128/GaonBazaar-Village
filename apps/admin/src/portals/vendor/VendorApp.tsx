import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  Bell,
  Boxes,
  Camera,
  CheckCircle2,
  ChevronRight,
  ClipboardList,
  Clock,
  Edit3,
  Globe,
  Headphones,
  History,
  Info,
  Landmark,
  Loader2,
  LogOut,
  MapPin,
  MessageSquare,
  Mic,
  Minus,
  PackageOpen,
  Palette,
  Plus,
  QrCode,
  RefreshCw,
  Search,
  Send,
  ShieldCheck,
  Store,
  Trash2,
  Upload,
  User,
  UserCog,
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
  resolveMediaUrl,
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
  type ProductVariantItem,
  type ReturnRequestRecord,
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
import VendorDashboardBanner from './VendorDashboardBanner';
import VendorOnboardingWizard from './VendorOnboardingWizard';
import {
  VendorBarcodeScannerModal,
  VendorChooseLanguageModal,
  VendorCropRotateModal,
  VendorVoiceSearchModal,
} from './VendorMediaTools';

type VendorTab = 'orders' | 'inventory' | 'ledger' | 'profile';
type OrderSubTab = 'NEW' | 'PREPARING' | 'READY' | 'HISTORY' | 'RETURNS';
type InventoryFilter = 'all' | 'in_stock' | 'low_stock' | 'out_of_stock' | 'pending';

const VENDOR_CATEGORIES = [
  { id: 'Grocery', en: 'Grocery & Ration', hi: 'किराना व राशन' },
  { id: 'Vegetables', en: 'Fresh Vegetables', hi: 'ताज़ी सब्ज़ी' },
  { id: 'Fruits', en: 'Fresh Fruits', hi: 'ताज़े फल' },
  { id: 'Dairy', en: 'Dairy & Milk', hi: 'दूध व डेयरी' },
  { id: 'Food', en: 'Prepared Food & Restaurants', hi: 'ताज़ा भोजन व रेस्तरां' },
  { id: 'Snacks', en: 'Food & Snacks', hi: 'नाश्ता व स्नैक्स' },
  { id: 'Fashion', en: 'Fashion & Clothing', hi: 'कपड़े व फ़ैशन' },
  { id: 'Footwear', en: 'Footwear & Shoes', hi: 'जूते व चप्पल' },
  { id: 'Mobiles', en: 'Mobiles & Tablets', hi: 'मोबाइल व टैबलेट' },
  { id: 'Laptops', en: 'Laptops & Computers', hi: 'लैपटॉप व कंप्यूटर' },
  { id: 'Electronics', en: 'Electronics & TVs', hi: 'इलेक्ट्रॉनिक्स व टीवी' },
  { id: 'MobileAccessories', en: 'Mobile Accessories', hi: 'मोबाइल एक्सेसरीज़' },
  { id: 'HomeAppliances', en: 'Home Appliances', hi: 'घरेलू उपकरण' },
  { id: 'Beauty', en: 'Beauty & Personal Care', hi: 'ब्यूटी व पर्सनल केयर' },
  { id: 'Pooja', en: 'Puja & Religious Items', hi: 'पूजा सामग्री' },
  { id: 'Electrical', en: 'Electricals', hi: 'बिजली का सामान' },
  { id: 'PersonalCare', en: 'Personal Care', hi: 'पर्सनल केयर' },
  { id: 'Cleaning', en: 'Cleaning Products', hi: 'सफ़ाई सामग्री' },
  { id: 'Household', en: 'Household Essentials', hi: 'घरेलू सामान' },
  { id: 'Kitchen', en: 'Home & Kitchen', hi: 'घर व रसोई' },
  { id: 'Stationery', en: 'Stationery & School Supplies', hi: 'स्टेशनरी व पढ़ाई' },
];

const QUICK_PACK_CHIPS = ['250 g', '500 g', '1 kg', '2 kg', '5 kg', '250 ml', '500 ml', '1 L', '1 piece', '1 packet', '1 dozen'];
const UNIT_TYPES = ['kg', 'g', 'L', 'ml', 'piece', 'packet', 'bottle', 'jar', 'box', 'pouch', 'dozen', 'bundle'];
const WEEK_DAYS = [
  { id: 'Mon', en: 'Mon', hi: 'सोम' },
  { id: 'Tue', en: 'Tue', hi: 'मंगल' },
  { id: 'Wed', en: 'Wed', hi: 'बुध' },
  { id: 'Thu', en: 'Thu', hi: 'गुरु' },
  { id: 'Fri', en: 'Fri', hi: 'शुक्र' },
  { id: 'Sat', en: 'Sat', hi: 'शनि' },
  { id: 'Sun', en: 'Sun', hi: 'रवि' },
];

export const VendorApp: React.FC = () => {
  const [stage, setStage] = useState<'splash' | 'language' | 'login' | 'app'>('splash');
  const [lang, setLang] = useState<PortalLang>(() => getRoleLang('vendor'));
  const [user, setUser] = useState<PortalUser | null>(() => getRoleUser('vendor'));
  const [store, setStore] = useState<StoreItem | null>(null);
  const [storeMissing, setStoreMissing] = useState(false);
  const [editingRejected, setEditingRejected] = useState(false);
  const [loading, setLoading] = useState(false);

  const [tab, setTab] = useState<VendorTab>('orders');
  const [orderTab, setOrderTab] = useState<OrderSubTab>('NEW');
  const [orders, setOrders] = useState<OrderRecord[]>([]);
  const [products, setProducts] = useState<ProductItem[]>([]);
  const [categories, setCategories] = useState<CategoryItem[]>([]);
  const [finances, setFinances] = useState<VendorFinances | null>(null);
  const [vendorReturns, setVendorReturns] = useState<ReturnRequestRecord[]>([]);
  const [tickets, setTickets] = useState<SupportTicketItem[]>([]);
  const [notifications, setNotifications] = useState<NotificationItemData[]>([]);
  const [notifOpen, setNotifOpen] = useState(false);

  // Inventory & Filters
  const [prodSearch, setProdSearch] = useState('');
  const [invFilter, setInvFilter] = useState<InventoryFilter>('all');

  // Add / Edit Product Modal State (NO forced 1 kg / 25 / fabricated MRP)
  const [addProdOpen, setAddProdOpen] = useState(false);
  const [editingProduct, setEditingProduct] = useState<ProductItem | null>(null);
  const [addMode, setAddMode] = useState<'master' | 'custom'>('master');
  const [showRecentQuick, setShowRecentQuick] = useState(false);
  const [masterCatalog, setMasterCatalog] = useState<GlobalCatalogProduct[]>([]);
  const [masterSearch, setMasterSearch] = useState('');
  const [selectedMaster, setSelectedMaster] = useState<GlobalCatalogProduct | null>(null);
  const [duplicateBanner, setDuplicateBanner] = useState<string | null>(null);
  const [unitQtyInput, setUnitQtyInput] = useState('');
  const [unitTypeSelect, setUnitTypeSelect] = useState('kg');
  const [prodForm, setProdForm] = useState({
    name_en: '',
    name_hi: '',
    category: 'Grocery',
    brand: '',
    sku_barcode: '',
    unit: '',
    vendor_price: '',
    mrp: '',
    stock_quantity: '',
    image_url: '',
    warranty_info: '',
    requires_serial_tracking: false,
    fabric: '',
    fit: '',
    ram: '',
    storage: '',
    processor: '',
    screen_size: '',
    battery: '',
    wattage: '',
    connector_type: '',
    compatibility: '',
    box_contents: '',
    skin_hair_type: '',
    dietary: 'Veg',
    prep_minutes: '',
    allergens: '',
  });
  const [galleryUrls, setGalleryUrls] = useState<string[]>([]);
  const [variantsList, setVariantsList] = useState<Array<{
    id?: string;
    label: string;
    size: string;
    colour: string;
    ram: string;
    storage: string;
    portion: string;
    vendor_price: string;
    mrp: string;
    stock_quantity: string;
    image_url: string;
  }>>([]);
  const [addonsList, setAddonsList] = useState<Array<{ name: string; vendor_price: string }>>([]);
  const [manualEnEdited, setManualEnEdited] = useState(false);
  const [manualHiEdited, setManualHiEdited] = useState(false);
  const [translatingName, setTranslatingName] = useState(false);
  const [savingProd, setSavingProd] = useState(false);

  // Media Tools (Crop/Rotate, Voice, Barcode, Camera/Gallery)
  const [cropVariantIdx, setCropVariantIdx] = useState<number | null>(null);
  const [cropFile, setCropFile] = useState<File | null>(null);
  const [cropTargetMode, setCropTargetMode] = useState<'product' | 'productGallery' | 'storeBanner' | 'variant'>('product');
  const [voiceOpen, setVoiceOpen] = useState(false);
  const [voiceTarget, setVoiceTarget] = useState<'inventory' | 'modal'>('modal');
  const [barcodeOpen, setBarcodeOpen] = useState(false);
  const cameraInputRef = useRef<HTMLInputElement | null>(null);
  const galleryInputRef = useRef<HTMLInputElement | null>(null);
  const masterSearchRef = useRef<HTMLInputElement | null>(null);
  const translateTimerRef = useRef<number | null>(null);

  // Orders & Chats Modals
  const [handoffOrder, setHandoffOrder] = useState<OrderRecord | null>(null);
  const [handoverCode, setHandoverCode] = useState('');
  const [serialPackOrder, setSerialPackOrder] = useState<OrderRecord | null>(null);
  const [serialPackMap, setSerialPackMap] = useState<Record<string, string>>({});
  const [flagReturnModal, setFlagReturnModal] = useState<ReturnRequestRecord | null>(null);
  const [flagReturnNote, setFlagReturnNote] = useState('');
  const [chatOrder, setChatOrder] = useState<OrderRecord | null>(null);
  const [chatMessages, setChatMessages] = useState<OrderMessage[]>([]);
  const [chatText, setChatText] = useState('');

  // 13-Section Profile & Settings Modals
  const [profileEditOpen, setProfileEditOpen] = useState(false);
  const [ownerNameInput, setOwnerNameInput] = useState('');
  const [ownerEmailInput, setOwnerEmailInput] = useState('');

  const [storeEditOpen, setStoreEditOpen] = useState(false);
  const [shopNameInput, setShopNameInput] = useState('');
  const [shopCatInput, setShopCatInput] = useState('Grocery');
  const [shopBannerInput, setShopBannerInput] = useState('');
  const [storeSupportsFood, setStoreSupportsFood] = useState(false);
  const [storePrepMins, setStorePrepMins] = useState('20');
  const [storeFssai, setStoreFssai] = useState('');

  const [openTimeInput, setOpenTimeInput] = useState('07:00');
  const [closeTimeInput, setCloseTimeInput] = useState('21:00');
  const [weeklyHolidaysInput, setWeeklyHolidaysInput] = useState<string[]>([]);

  const [kycModalOpen, setKycModalOpen] = useState(false);
  const [gstInput, setGstInput] = useState('');
  const [savingGst, setSavingGst] = useState(false);

  const [bankModalOpen, setBankModalOpen] = useState(false);
  const [locationModalOpen, setLocationModalOpen] = useState(false);
  const [langModalOpen, setLangModalOpen] = useState(false);
  const [supportModalOpen, setSupportModalOpen] = useState(false);
  const [appPrefsOpen, setAppPrefsOpen] = useState(false);
  const [legalModalOpen, setLegalModalOpen] = useState(false);
  const [accountSettingsOpen, setAccountSettingsOpen] = useState(false);
  const [aboutModalOpen, setAboutModalOpen] = useState(false);
  const [logoutConfirmOpen, setLogoutConfirmOpen] = useState(false);
  const [deleteOpen, setDeleteOpen] = useState(false);
  const [actingOrderIds, setActingOrderIds] = useState<string[]>([]);
  const categoriesRef = useRef<CategoryItem[]>([]);

  // Notification & Appearance local preferences
  const [notifPrefs, setNotifPrefs] = useState(() => {
    try {
      const raw = window.localStorage.getItem('gb_v_web_notif_prefs');
      if (raw) {
        const parsed = JSON.parse(raw) as Record<string, boolean>;
        return {
          newOrders: parsed.newOrders ?? parsed.orders ?? true,
          cancellations: parsed.cancellations ?? true,
          returns: parsed.returns ?? true,
          handover: parsed.handover ?? true,
          settlements: parsed.settlements ?? parsed.payout ?? true,
          sound: parsed.sound ?? true,
          vibration: parsed.vibration ?? true,
        };
      }
    } catch {
      // ignore
    }
    return {
      newOrders: true,
      cancellations: true,
      returns: true,
      handover: true,
      settlements: true,
      sound: true,
      vibration: true,
    };
  });
  const [appearanceMode, setAppearanceMode] = useState<'light' | 'dark' | 'system'>(() => {
    const saved = window.localStorage.getItem('gb_v_web_appearance');
    if (saved === 'dark' || saved === 'light' || saved === 'system') return saved;
    return 'light';
  });
  const isDarkTheme =
    appearanceMode === 'dark' ||
    (appearanceMode === 'system' &&
      typeof window !== 'undefined' &&
      window.matchMedia?.('(prefers-color-scheme: dark)')?.matches);

  // Support Tickets State
  const [ticketCategory, setTicketCategory] = useState('Order Issue');
  const [ticketOrderId, setTicketOrderId] = useState('');
  const [ticketSubject, setTicketSubject] = useState('');
  const [ticketMessage, setTicketMessage] = useState('');
  const [ticketAttachment, setTicketAttachment] = useState<string | null>(null);
  const [uploadingTicketImg, setUploadingTicketImg] = useState(false);
  const [selectedTicketDetail, setSelectedTicketDetail] = useState<(SupportTicketItem & { messages?: any[] }) | null>(null);
  const [ticketReplyText, setTicketReplyText] = useState('');

  // Payout & Location State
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

  const [toast, setToast] = useState<string | null>(null);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);

  const isHi = lang === 'hi';

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast((curr) => (curr === msg ? null : curr)), 3400);
  };

  const applyNewLanguage = async (next: PortalLang) => {
    setLang(next);
    setRoleLang('vendor', next);
    if (hasRoleSession('vendor')) {
      try {
        const updated = await apiFetch<PortalUser>('vendor', '/auth/me', {
          method: 'PATCH',
          body: JSON.stringify({ preferred_language: next }),
        });
        setUser(updated);
        updateRoleUserCache('vendor', updated);
      } catch {
        // local preference already applied
      }
    }
  };

  const toggleLanguageQuick = () => {
    void applyNewLanguage(lang === 'hi' ? 'en' : 'hi');
  };

  // Back button / history navigation cleanly returns sub-tabs to Home ('orders')
  const switchTab = (next: VendorTab) => {
    setTab(next);
    if (next !== 'orders' && typeof window !== 'undefined') {
      window.history.pushState({ gbTab: next }, '');
    }
  };

  useEffect(() => {
    const onPop = () => {
      setTab((curr) => (curr !== 'orders' ? 'orders' : curr));
    };
    window.addEventListener('popstate', onPop);
    return () => window.removeEventListener('popstate', onPop);
  }, []);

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

  const refreshVendorState = useCallback(async (silent = false) => {
    if (!hasRoleSession('vendor')) return;
    if (!silent) setLoading(true);
    setErrorBanner(null);
    try {
      const [me, cats, notifs] = await Promise.all([
        apiFetch<PortalUser>('vendor', '/auth/me'),
        silent && categoriesRef.current.length > 0
          ? Promise.resolve(categoriesRef.current)
          : apiFetch<CategoryItem[]>('vendor', '/categories', { auth: false }).catch(() => []),
        apiFetch<NotificationItemData[]>('vendor', '/notifications').catch(() => []),
      ]);
      setUser(me);
      updateRoleUserCache('vendor', me);
      const nextCats = Array.isArray(cats) ? cats : [];
      categoriesRef.current = nextCats;
      setCategories(nextCats);
      setNotifications(Array.isArray(notifs) ? notifs : []);

      try {
        const myStore = await apiFetch<StoreItem>('vendor', '/stores/me');
        setStore(myStore);
        setStoreMissing(false);
        setEditLocCoords([myStore.latitude || DEFAULT_COORDS.lat, myStore.longitude || DEFAULT_COORDS.lng]);
        setGstInput(myStore.gst_number || '');
        setPayoutDraft((p) => ({
          ...p,
          account_holder_name: myStore.owner_name || me.name || '',
          upi_id: myStore.upi_id && myStore.upi_id !== 'NOT_CONFIGURED' ? myStore.upi_id : p.upi_id,
          confirm_upi_id: myStore.upi_id && myStore.upi_id !== 'NOT_CONFIGURED' ? myStore.upi_id : p.confirm_upi_id,
        }));

        if (myStore.is_approved) {
          const [ords, prods, fin, rets, tks] = await Promise.all([
            apiFetch<OrderRecord[]>('vendor', '/vendor/orders').catch(() => []),
            apiFetch<ProductItem[]>('vendor', '/vendor/products').catch(() => []),
            apiFetch<VendorFinances>('vendor', '/vendor/finances').catch(() => null),
            apiFetch<ReturnRequestRecord[]>('vendor', '/vendor/returns').catch(() => []),
            apiFetch<SupportTicketItem[]>('vendor', '/support/tickets').catch(() => []),
          ]);
          setOrders(Array.isArray(ords) ? ords : []);
          setProducts(Array.isArray(prods) ? prods : []);
          if (fin) setFinances(fin);
          setVendorReturns(Array.isArray(rets) ? rets : []);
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
      } else if (!silent) {
        setErrorBanner(err instanceof Error ? err.message : 'Unable to sync store status');
      }
    } finally {
      if (!silent) setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (stage === 'app' && hasRoleSession('vendor')) {
      void refreshVendorState(false);
      const timer = window.setInterval(() => {
        if (document.visibilityState === 'visible') {
          void refreshVendorState(true);
        }
      }, 20000);
      return () => window.clearInterval(timer);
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

  const markSingleNotificationRead = async (id: string) => {
    setNotifications((prev) => prev.map((n) => (n.id === id ? { ...n, is_read: true } : n)));
    try {
      await apiFetch('vendor', `/notifications/${encodeURIComponent(id)}/read`, { method: 'PATCH' });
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
    action: 'ACCEPT' | 'PACK' | 'FOOD_READY' | 'HANDOFF' | 'REJECT',
    code?: string,
    extra?: { food_prep_status?: string; item_serials?: Record<string, string> }
  ) => {
    if (actingOrderIds.includes(orderId)) return;
    setActingOrderIds((prev) => [...prev, orderId]);
    try {
      await apiFetch('vendor', `/vendor/orders/${orderId}/action`, {
        method: 'POST',
        body: JSON.stringify({
          action,
          handover_code: code || undefined,
          food_prep_status: extra?.food_prep_status || (action === 'FOOD_READY' ? 'READY_FOR_PICKUP' : undefined),
          item_serials: extra?.item_serials,
        }),
      });
      setHandoffOrder(null);
      setHandoverCode('');
      setSerialPackOrder(null);
      setSerialPackMap({});
      showToast(isHi ? `ऑर्डर अपडेट (${action}) ✓` : `Order updated (${action}) ✓`);
      void refreshVendorState(true);
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Order action failed');
    } finally {
      setActingOrderIds((prev) => prev.filter((id) => id !== orderId));
    }
  };

  const handleReviewReturn = async (returnId: string, decision: 'APPROVED' | 'FLAGGED', notes?: string) => {
    try {
      await apiFetch('vendor', `/vendor/returns/${returnId}/review`, {
        method: 'POST',
        body: JSON.stringify({ status: decision, ...(notes?.trim() ? { vendor_notes: notes.trim() } : {}) }),
      });
      setFlagReturnModal(null);
      setFlagReturnNote('');
      showToast(
        decision === 'APPROVED'
          ? (isHi ? 'रिटर्न अनुरोध स्वीकृत ✓' : 'Return approved ✓')
          : (isHi ? 'विवाद एडमिन समीक्षा को भेजा गया ✓' : 'Return flagged for Admin review ✓')
      );
      void refreshVendorState(true);
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Return review failed');
    }
  };

  const handleQuickStockUpdate = async (
    p: ProductItem,
    updates: { in_stock?: boolean; stock_quantity?: number; vendor_price?: number }
  ) => {
    try {
      const res = await apiFetch<Partial<ProductItem>>('vendor', `/vendor/products/${p.id}`, {
        method: 'PATCH',
        body: JSON.stringify(updates),
      });
      setProducts((prev) =>
        prev.map((item) => (item.id === p.id ? { ...item, ...res } : item))
      );
      showToast(isHi ? 'स्टॉक अपडेट हो गया ✓' : 'Inventory updated ✓');
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Stock update failed');
    }
  };

  const handleDeleteProduct = async (p: ProductItem) => {
    if (!window.confirm(isHi ? `क्या "${p.name_hi}" को अपनी दुकान से हटाना है?` : `Remove "${p.name_en}" from your store?`)) {
      return;
    }
    try {
      await apiFetch('vendor', `/vendor/products/${p.id}`, { method: 'DELETE' });
      setProducts((prev) => prev.filter((item) => item.id !== p.id));
      setAddProdOpen(false);
      setEditingProduct(null);
      showToast(isHi ? 'प्रोडक्ट हटाया गया ✓' : 'Product deleted from store ✓');
    } catch (e) {
      showToast(e instanceof Error ? e.message : 'Delete failed');
    }
  };

  const triggerAutoTranslate = async (text: string, sourceLang: 'en' | 'hi') => {
    const clean = text.trim();
    if (clean.length < 2) return;
    setTranslatingName(true);
    try {
      const res = await apiFetch<{ name_en: string; name_hi: string }>(
        'vendor',
        `/catalog/translate?text=${encodeURIComponent(clean)}&source_lang=${sourceLang}`
      );
      setProdForm((prev) => ({
        ...prev,
        name_en: sourceLang === 'hi' && !manualEnEdited && !prev.name_en.trim() ? res.name_en : prev.name_en,
        name_hi: sourceLang === 'en' && !manualHiEdited && !prev.name_hi.trim() ? res.name_hi : prev.name_hi,
      }));
    } catch {
      // non-blocking
    } finally {
      setTranslatingName(false);
    }
  };

  const scheduleAutoTranslate = (text: string, sourceLang: 'en' | 'hi') => {
    if (translateTimerRef.current) window.clearTimeout(translateTimerRef.current);
    translateTimerRef.current = window.setTimeout(() => {
      void triggerAutoTranslate(text, sourceLang);
    }, 450);
  };

  const loadMasterCatalog = async (q = '') => {
    try {
      const qs = q.trim() ? `?q=${encodeURIComponent(q.trim())}` : '';
      const list = await apiFetch<GlobalCatalogProduct[]>('vendor', `/catalog/global${qs}`);
      setMasterCatalog(Array.isArray(list) ? list : []);
    } catch {
      // Non-fatal
    }
  };

  const EMPTY_PROD_FORM = {
    name_en: '',
    name_hi: '',
    category: 'Grocery',
    brand: '',
    sku_barcode: '',
    unit: '',
    vendor_price: '',
    mrp: '',
    stock_quantity: '',
    image_url: '',
    warranty_info: '',
    requires_serial_tracking: false,
    fabric: '',
    fit: '',
    ram: '',
    storage: '',
    processor: '',
    screen_size: '',
    battery: '',
    wattage: '',
    connector_type: '',
    compatibility: '',
    box_contents: '',
    skin_hair_type: '',
    dietary: 'Veg',
    prep_minutes: '',
    allergens: '',
  };

  const resetProdForm = () => {
    setEditingProduct(null);
    setSelectedMaster(null);
    setDuplicateBanner(null);
    setUnitQtyInput('');
    setManualEnEdited(false);
    setManualHiEdited(false);
    setGalleryUrls([]);
    setVariantsList([]);
    setAddonsList([]);
    setProdForm({ ...EMPTY_PROD_FORM });
  };

  const openAddProductModal = async (options?: {
    editItem?: ProductItem;
    initialMode?: 'master' | 'custom';
    openBarcode?: boolean;
    openVoice?: boolean;
    openPhoto?: 'camera' | 'gallery';
  }) => {
    resetProdForm();
    setShowRecentQuick(false);
    if (options?.editItem) {
      const item = options.editItem;
      const specs = (item.specifications || {}) as Record<string, unknown>;
      const rawAddons = Array.isArray(specs.addons) ? specs.addons : [];
      setEditingProduct(item);
      setAddMode('custom');
      setManualEnEdited(true);
      setManualHiEdited(true);
      setGalleryUrls(Array.isArray(item.gallery_urls) ? item.gallery_urls : []);
      setVariantsList(
        Array.isArray(item.variants)
          ? item.variants.map((v: ProductVariantItem) => ({
              id: v.id,
              label: v.label || '',
              size: v.size || '',
              colour: v.colour || '',
              ram: v.ram || '',
              storage: v.storage || '',
              portion: v.portion || '',
              vendor_price: String(v.vendor_price ?? v.price ?? ''),
              mrp: v.mrp && v.mrp > 0 ? String(v.mrp) : '',
              stock_quantity: String(v.stock_quantity ?? 0),
              image_url: v.image_url || '',
            }))
          : []
      );
      setAddonsList(
        rawAddons
          .filter((a): a is Record<string, unknown> => Boolean(a && typeof a === 'object'))
          .map((a) => ({
            name: String(a.name || ''),
            vendor_price: String(a.vendor_price ?? a.price ?? 0),
          }))
      );
      setProdForm({
        ...EMPTY_PROD_FORM,
        name_en: item.name_en,
        name_hi: item.name_hi,
        category: item.category || 'Grocery',
        brand: item.brand || '',
        sku_barcode: item.sku_barcode || '',
        unit: item.unit || '',
        vendor_price: String(item.vendor_price ?? item.price),
        mrp: item.mrp && item.mrp > 0 ? String(item.mrp) : '',
        stock_quantity: String(item.stock_quantity),
        image_url: item.image_url || '',
        warranty_info: item.warranty_info || '',
        requires_serial_tracking: Boolean(item.requires_serial_tracking),
        fabric: String(specs.fabric || specs.material || ''),
        fit: String(specs.fit || specs.occasion || ''),
        ram: String(specs.ram || ''),
        storage: String(specs.storage || ''),
        processor: String(specs.processor || ''),
        screen_size: String(specs.screen_size || specs.display || ''),
        battery: String(specs.battery || ''),
        wattage: String(specs.wattage || ''),
        connector_type: String(specs.connector_type || ''),
        compatibility: String(specs.compatibility || ''),
        box_contents: String(specs.box_contents || ''),
        skin_hair_type: String(specs.skin_hair_type || specs.shade || ''),
        dietary: String(specs.dietary || 'Veg'),
        prep_minutes: specs.prep_minutes ? String(specs.prep_minutes) : '',
        allergens: String(specs.allergens || ''),
      });
    } else {
      setAddMode(options?.initialMode || 'master');
    }
    setAddProdOpen(true);
    if (masterCatalog.length === 0) {
      void loadMasterCatalog();
    }
    if (options?.openBarcode) setBarcodeOpen(true);
    if (options?.openVoice) {
      setVoiceTarget('modal');
      setVoiceOpen(true);
    }
    if (options?.openPhoto === 'camera') {
      window.setTimeout(() => cameraInputRef.current?.click(), 80);
    } else if (options?.openPhoto === 'gallery') {
      window.setTimeout(() => galleryInputRef.current?.click(), 80);
    }
  };

  const selectMasterItem = (m: GlobalCatalogProduct) => {
    const brand = (m.brand || '').trim();
    const variants = Array.isArray(m.permitted_variants) ? m.permitted_variants.filter(Boolean) : [];
    const singleBrandedPack = Boolean(brand && variants.length <= 1 && m.default_unit);
    const mrpCandidate = m.suggested_mrp ?? m.mrp;
    const catLower = (m.category || '').toLowerCase();

    setEditingProduct(null);
    setDuplicateBanner(null);
    setSelectedMaster(m);
    setManualEnEdited(true);
    setManualHiEdited(true);
    setUnitQtyInput('');
    setGalleryUrls([]);
    setVariantsList([]);
    setAddonsList([]);
    setProdForm({
      ...EMPTY_PROD_FORM,
      name_en: m.name_en,
      name_hi: m.name_hi,
      category: m.category || 'Grocery',
      brand,
      sku_barcode: m.sku_barcode || '',
      // Remove forced default weight (1 kg) on generic multi-variant items
      unit: singleBrandedPack ? m.default_unit : '',
      vendor_price: '',
      mrp: brand && mrpCandidate && mrpCandidate > 0 ? String(mrpCandidate) : '',
      stock_quantity: '',
      image_url: m.image_url || '',
      requires_serial_tracking: ['mobiles', 'laptops', 'electronics', 'homeappliances'].includes(catLower),
    });
  };

  const handleBarcodeLookup = async (barcode: string) => {
    const code = barcode.trim();
    if (!code) return;
    const localDup = products.find((p) => (p.sku_barcode || '').trim().toLowerCase() === code.toLowerCase());
    if (localDup) {
      setAddProdOpen(true);
      await openAddProductModal({ editItem: localDup });
      setDuplicateBanner(
        isHi
          ? `बारकोड ${code} आपकी दुकान में पहले से है (${localDup.name_hi})। स्टॉक/कीमत अपडेट करें।`
          : `Barcode ${code} already exists in your store (${localDup.name_en}). Update stock/price below.`
      );
      return;
    }

    try {
      const res = await apiFetch<{
        found: boolean;
        in_store: boolean;
        store_product?: ProductItem;
        catalog_item?: GlobalCatalogProduct;
        global_item?: GlobalCatalogProduct;
        external_item?: GlobalCatalogProduct;
      }>('vendor', `/catalog/barcode/${encodeURIComponent(code)}`);
      setAddProdOpen(true);
      if (res.in_store && res.store_product) {
        await openAddProductModal({ editItem: res.store_product });
        setDuplicateBanner(
          isHi
            ? `बारकोड ${code} पहले से जुड़ा है — स्टॉक/कीमत बदलें।`
            : `Barcode ${code} is already in your inventory — edit below.`
        );
      } else if (res.found && (res.catalog_item || (res.global_item && res.global_item.id))) {
        const master = res.catalog_item || res.global_item!;
        setAddMode('master');
        selectMasterItem(master);
        setProdForm((p) => ({ ...p, sku_barcode: p.sku_barcode || code }));
        showToast(isHi ? 'बारकोड से जानकारी मिल गई ✓' : 'Loaded catalog details from barcode ✓');
      } else if (res.found && res.external_item) {
        const ext = res.external_item;
        setAddMode('custom');
        setSelectedMaster(null);
        setProdForm({
          ...EMPTY_PROD_FORM,
          name_en: ext.name_en || '',
          name_hi: ext.name_hi || ext.name_en || '',
          category: ext.category || 'Grocery',
          brand: ext.brand || '',
          unit: ext.default_unit || '1 unit',
          sku_barcode: code,
          image_url: ext.image_url || '',
        });
        showToast(isHi ? 'बारकोड से उत्पाद विवरण मिल गया ✓' : 'Product details loaded from barcode ✓');
      } else {
        setAddMode('custom');
        setSelectedMaster(null);
        setProdForm((p) => ({ ...p, sku_barcode: code }));
        showToast(isHi ? `बारकोड ${code} नया है — विवरण भरें` : `New barcode ${code} — enter product details`);
      }
    } catch {
      setAddProdOpen(true);
      setAddMode('custom');
      setProdForm((p) => ({ ...p, sku_barcode: code }));
    }
  };

  const _canonVendorCat = (cat?: string) => (cat || 'grocery').trim().toLowerCase().replace(/[^a-z0-9]/g, '');

  const handleSaveProductSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const nameEn = prodForm.name_en.trim();
    const nameHi = prodForm.name_hi.trim();
    const unit = prodForm.unit.trim();
    let vPrice = Number(prodForm.vendor_price);
    const mrpVal = prodForm.mrp.trim() ? Number(prodForm.mrp) : null;
    let stockQty = prodForm.stock_quantity.trim() === '' ? NaN : Number(prodForm.stock_quantity);

    const parsedVariants = variantsList
      .map((v) => {
        const label = v.label.trim() || [v.size, v.colour, v.ram, v.storage, v.portion].map((s) => s.trim()).filter(Boolean).join(' / ');
        const vp = v.vendor_price.trim() ? Number(v.vendor_price) : vPrice;
        const vm = v.mrp.trim() ? Number(v.mrp) : mrpVal;
        const st = v.stock_quantity.trim() ? Math.max(0, Math.floor(Number(v.stock_quantity))) : 0;
        if (!label) return null;
        return {
          ...(v.id ? { id: v.id } : {}),
          label,
          ...(v.size.trim() ? { size: v.size.trim() } : {}),
          ...(v.colour.trim() ? { colour: v.colour.trim() } : {}),
          ...(v.ram.trim() ? { ram: v.ram.trim() } : {}),
          ...(v.storage.trim() ? { storage: v.storage.trim() } : {}),
          ...(v.portion.trim() ? { portion: v.portion.trim() } : {}),
          vendor_price: vp,
          ...(vm != null && Number.isFinite(vm) && vm > 0 ? { mrp: vm } : {}),
          stock_quantity: st,
          in_stock: st > 0,
          ...(v.image_url.trim() ? { image_url: v.image_url.trim() } : {}),
        };
      })
      .filter((x): x is NonNullable<typeof x> => x !== null);

    if ((!Number.isFinite(vPrice) || vPrice <= 0) && parsedVariants.length > 0) {
      vPrice = Math.min(...parsedVariants.map((v) => v.vendor_price));
    }
    if (!Number.isFinite(stockQty) && parsedVariants.length > 0) {
      stockQty = parsedVariants.reduce((sum, v) => sum + v.stock_quantity, 0);
    }

    if (!nameEn && !nameHi) {
      showToast(isHi ? 'अंग्रेज़ी या हिंदी में कम से कम एक नाम लिखें' : 'Enter product name in English or Hindi');
      return;
    }
    if (!unit) {
      showToast(isHi ? 'कृपया सही मात्रा व इकाई चुनें (जैसे 500 g, 1 L)' : 'Please choose or enter quantity & unit (e.g. 500 g, 1 L)');
      return;
    }
    if (!Number.isFinite(vPrice) || vPrice <= 0) {
      showToast(isHi ? 'कृपया सही बिक्री मूल्य (₹) लिखें' : 'Enter a valid selling price');
      return;
    }
    const activeRuleOnSubmit = categories.find((c) => c.id.toLowerCase() === prodForm.category.toLowerCase()) || null;
    const isBarcodePackaged = /^\d{8,14}$/.test(prodForm.sku_barcode.trim()) && Boolean(selectedMaster?.id || editingProduct?.global_product_id);
    const submitMrpMode: 'required' | 'optional' | 'hidden' = isBarcodePackaged
      ? 'required'
      : activeRuleOnSubmit?.mrp_mode === 'required' || activeRuleOnSubmit?.mrp_mode === 'hidden'
      ? activeRuleOnSubmit.mrp_mode
      : 'optional';
    const effMrpVal = submitMrpMode === 'hidden' ? null : mrpVal;
    if (submitMrpMode === 'required' && (effMrpVal == null || !Number.isFinite(effMrpVal) || effMrpVal <= 0)) {
      showToast(isHi ? 'इस श्रेणी में छपी MRP दर्ज करना आवश्यक है।' : 'Printed MRP is required for this category.');
      return;
    }
    if (effMrpVal != null && (!Number.isFinite(effMrpVal) || effMrpVal <= 0 || vPrice > effMrpVal)) {
      showToast(isHi ? 'बिक्री मूल्य छपी MRP से ज़्यादा नहीं हो सकता' : 'Selling price cannot exceed printed MRP');
      return;
    }
    if (!Number.isFinite(stockQty) || stockQty < 0) {
      showToast(isHi ? 'कृपया सही स्टॉक संख्या लिखें (0 या उससे ज़्यादा)' : 'Enter actual stock quantity (0 or more)');
      return;
    }

    const effectiveStock = parsedVariants.length > 0 ? parsedVariants.reduce((sum, v) => sum + v.stock_quantity, 0) : Math.floor(stockQty);
    const ck = _canonVendorCat(prodForm.category);
    const specsPayload: Record<string, unknown> = {};
    if (['fashion', 'clothing', 'fashionandclothing', 'footwear', 'shoes'].includes(ck)) {
      if (prodForm.fabric.trim()) specsPayload.fabric = prodForm.fabric.trim();
      if (prodForm.fit.trim()) specsPayload.fit = prodForm.fit.trim();
    } else if (['mobiles', 'smartphones', 'laptops', 'electronics', 'mobileaccessories', 'homeappliances', 'electrical'].includes(ck)) {
      if (prodForm.ram.trim()) specsPayload.ram = prodForm.ram.trim();
      if (prodForm.storage.trim()) specsPayload.storage = prodForm.storage.trim();
      if (prodForm.processor.trim()) specsPayload.processor = prodForm.processor.trim();
      if (prodForm.screen_size.trim()) specsPayload.screen_size = prodForm.screen_size.trim();
      if (prodForm.battery.trim()) specsPayload.battery = prodForm.battery.trim();
      if (prodForm.wattage.trim()) specsPayload.wattage = prodForm.wattage.trim();
      if (prodForm.connector_type.trim()) specsPayload.connector_type = prodForm.connector_type.trim();
      if (prodForm.compatibility.trim()) specsPayload.compatibility = prodForm.compatibility.trim();
      if (prodForm.box_contents.trim()) specsPayload.box_contents = prodForm.box_contents.trim();
    } else if (['food', 'preparedfood', 'restaurant', 'restaurants', 'foodandrestaurants'].includes(ck)) {
      specsPayload.dietary = prodForm.dietary;
      const pm = Number(prodForm.prep_minutes);
      if (Number.isFinite(pm) && pm > 0) specsPayload.prep_minutes = Math.floor(pm);
      if (prodForm.allergens.trim()) specsPayload.allergens = prodForm.allergens.trim();
      const addons = addonsList
        .map((a) => ({ name: a.name.trim(), vendor_price: Number(a.vendor_price) }))
        .filter((a) => a.name && Number.isFinite(a.vendor_price) && a.vendor_price >= 0);
      if (addons.length > 0) specsPayload.addons = addons;
    } else if (['beauty', 'beautyproducts', 'beautyandpersonalcare'].includes(ck)) {
      if (prodForm.skin_hair_type.trim()) specsPayload.skin_hair_type = prodForm.skin_hair_type.trim();
    }

    const cleanGallery = [
      ...(prodForm.image_url.trim() ? [prodForm.image_url.trim()] : []),
      ...galleryUrls.map((g) => g.trim()).filter((g) => g && g !== prodForm.image_url.trim()),
    ];

    setSavingProd(true);
    try {
      if (editingProduct) {
        await apiFetch<ProductItem>('vendor', `/vendor/products/${editingProduct.id}`, {
          method: 'PATCH',
          body: JSON.stringify({
            custom_name_en: nameEn || undefined,
            custom_name_hi: nameHi || undefined,
            category: prodForm.category,
            brand: prodForm.brand.trim() || '',
            sku_barcode: prodForm.sku_barcode.trim() || '',
            unit,
            variant: unit,
            price: vPrice,
            vendor_price: vPrice,
            ...(submitMrpMode !== 'hidden' && effMrpVal != null ? { mrp: effMrpVal } : {}),
            ...(submitMrpMode === 'optional' && effMrpVal == null && editingProduct.mrp != null ? { clear_mrp: true } : {}),
            image_url: prodForm.image_url.trim() || undefined,
            gallery_urls: cleanGallery,
            specifications: specsPayload,
            variants: parsedVariants,
            ...(prodForm.warranty_info.trim() ? { warranty_info: prodForm.warranty_info.trim() } : {}),
            requires_serial_tracking: prodForm.requires_serial_tracking,
            stock_quantity: effectiveStock,
            in_stock: effectiveStock > 0,
          }),
        });
        showToast(isHi ? 'प्रोडक्ट अपडेट हो गया ✓' : 'Product updated ✓');
      } else {
        await apiFetch<ProductItem>('vendor', '/vendor/products', {
          method: 'POST',
          body: JSON.stringify({
            ...(addMode === 'master' && selectedMaster ? { global_product_id: selectedMaster.id } : { is_new_product: true, submit_for_review: true }),
            ...(nameEn ? { custom_name_en: nameEn } : {}),
            ...(nameHi ? { custom_name_hi: nameHi } : {}),
            category: prodForm.category,
            ...(prodForm.brand.trim() ? { brand: prodForm.brand.trim() } : {}),
            ...(prodForm.sku_barcode.trim() ? { sku_barcode: prodForm.sku_barcode.trim() } : {}),
            unit,
            variant: unit,
            vendor_price: vPrice,
            price: vPrice,
            ...(submitMrpMode !== 'hidden' && effMrpVal != null ? { mrp: effMrpVal } : {}),
            stock_quantity: effectiveStock,
            in_stock: effectiveStock > 0,
            ...(prodForm.image_url.trim() ? { image_url: prodForm.image_url.trim() } : {}),
            ...(cleanGallery.length > 0 ? { gallery_urls: cleanGallery } : {}),
            ...(Object.keys(specsPayload).length > 0 ? { specifications: specsPayload } : {}),
            ...(parsedVariants.length > 0 ? { variants: parsedVariants } : {}),
            ...(prodForm.warranty_info.trim() ? { warranty_info: prodForm.warranty_info.trim() } : {}),
            requires_serial_tracking: prodForm.requires_serial_tracking,
          }),
        });
        showToast(isHi ? 'प्रोडक्ट सफलतापूर्वक जोड़ा गया ✓' : 'Product added to store ✓');
      }
      setAddProdOpen(false);
      resetProdForm();
      void refreshVendorState(true);
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Failed to save product');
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

  const openSupportTicketThread = async (ticketId: string) => {
    try {
      const detail = await apiFetch<SupportTicketItem & { messages?: any[] }>('vendor', `/support/tickets/${ticketId}`);
      setSelectedTicketDetail(detail);
      setTicketReplyText('');
    } catch {
      showToast('Failed to load ticket conversation');
    }
  };

  // Boot Stages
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
        onToggleLang={toggleLanguageQuick}
        onBackToLanguage={() => setStage('language')}
        onAuthenticated={(res) => {
          setUser(res.user);
          setStage('app');
        }}
      />
    );
  }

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
          showToast(isHi ? 'दुकान जाँच के लिए भेज दी गई ✓' : 'Registration Submitted Successfully ✓');
          void refreshVendorState(false);
        }}
      />
    );
  }

  const isSuspended = user.is_active === false || Boolean(store.is_suspended);
  const isRejected = Boolean(store.rejection_reason?.trim());
  if (!store.is_approved || isSuspended) {
    const identityStatusText = store.aadhaar_verified
      ? isHi
        ? 'आधार QR से जाँच हो गई'
        : 'Aadhaar QR Verified'
      : store.manual_kyc_submitted || user.manual_kyc_submitted
      ? isHi
        ? 'मैनुअल KYC सबमिट'
        : 'Manual KYC Submitted'
      : store.kyc_status || 'Pending Review';

    const approvalText = isSuspended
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
          role="vendor"
          lang={lang}
          isSuspended={isSuspended}
          isRejected={isRejected}
          rejectionReason={store.rejection_reason}
          summaryTitle={isHi ? 'भेजी गई दुकान की जानकारी:' : 'Submitted Store Summary:'}
          summaryRows={[
            { label: isHi ? 'दुकान का नाम' : 'Shop Name', value: store.shop_name },
            { label: isHi ? 'दुकान के मालिक' : 'Verified Owner', value: store.owner_name || user.verified_identity_name || user.name || '-' },
            { label: isHi ? 'पहचान की जाँच' : 'Identity Status', value: identityStatusText },
            { label: isHi ? 'श्रेणी' : 'Category', value: store.category || 'Grocery' },
            { label: isHi ? 'गाँव / क्षेत्र' : 'Village / Area', value: `${store.village}${store.block ? `, ${store.block}` : ''}` },
            { label: isHi ? 'पेआउट माध्यम' : 'Payout Method', value: store.payout_account_summary || store.upi_id || 'Configured' },
            { label: isHi ? 'मंज़ूरी की स्थिति' : 'Approval Status', value: approvalText, highlight: true },
          ]}
          onToggleLang={toggleLanguageQuick}
          onRefresh={() => refreshVendorState(false)}
          onEditResubmit={isRejected ? () => setEditingRejected(true) : undefined}
          onOpenDeleteAccount={() => setDeleteOpen(true)}
          onSignOut={async () => {
            await logoutRoleSession('vendor');
            setUser(null);
            setStage('login');
          }}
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

  // Approved Vendor Dashboard
  const newOrders = orders.filter((o) => ['PLACED', 'PENDING', 'CONFIRMED'].includes((o.status || '').toUpperCase()));
  const prepOrders = orders.filter((o) => ['ACCEPTED', 'PREPARING'].includes((o.status || '').toUpperCase()));
  const readyOrders = orders.filter((o) => ['PACKED', 'READY_FOR_PICKUP', 'RUNNER_ASSIGNED'].includes((o.status || '').toUpperCase()));
  const histOrders = orders.filter((o) => ['PICKED_UP', 'OUT_FOR_DELIVERY', 'DELIVERED', 'CANCELLED', 'REJECTED'].includes((o.status || '').toUpperCase()));
  const activeOrdersExist = orders.some((o) => !['DELIVERED', 'CANCELLED', 'REJECTED', 'REFUNDED'].includes((o.status || '').toUpperCase()));

  const activeOrderList =
    orderTab === 'NEW' ? newOrders : orderTab === 'PREPARING' ? prepOrders : orderTab === 'READY' ? readyOrders : histOrders;

  const filteredProducts = products.filter((p) => {
    const q = prodSearch.trim().toLowerCase();
    if (q) {
      const hit = `${p.name_en} ${p.name_hi} ${p.category} ${p.brand || ''} ${p.sku_barcode || ''} ${p.unit}`
        .toLowerCase()
        .includes(q);
      if (!hit) return false;
    }
    if (invFilter === 'in_stock') return p.in_stock && p.stock_quantity > 0;
    if (invFilter === 'low_stock') return p.in_stock && p.stock_quantity > 0 && p.stock_quantity <= 5;
    if (invFilter === 'out_of_stock') return !p.in_stock || p.stock_quantity <= 0;
    if (invFilter === 'pending') return p.approval_status === 'PENDING_APPROVAL';
    return true;
  });

  const filteredMaster = masterCatalog.filter((m) => {
    const q = masterSearch.trim().toLowerCase();
    if (!q) return true;
    return `${m.name_en} ${m.name_hi} ${m.category} ${m.brand || ''} ${m.tags || ''} ${m.sku_barcode || ''}`
      .toLowerCase()
      .includes(q);
  });

  const unreadCount = notifications.filter((n) => !n.is_read).length;

  const hasPayoutConfigured = Boolean(
    store.payout_method ||
      (store.upi_id && store.upi_id.trim() && store.upi_id.trim().toUpperCase() !== 'NOT_CONFIGURED')
  );
  const payoutStatusUp = (store.payout_verification_status || '').toUpperCase();
  const isPayoutApproved = Boolean(store.is_payout_verified || payoutStatusUp === 'VERIFIED' || payoutStatusUp === 'APPROVED');
  const gstVal = (store.gst_number || '').trim();
  const gstStatusUp = (store.gst_verification_status || '').toUpperCase();
  const gstApproved = Boolean(gstVal && (gstStatusUp === 'VERIFIED' || gstStatusUp === 'APPROVED'));
  const activeCatRule = categories.find((c) => c.id.toLowerCase() === prodForm.category.toLowerCase()) || null;
  const isBarcodeMatchedWeb = /^\d{8,14}$/.test(prodForm.sku_barcode.trim()) && Boolean(selectedMaster?.id || editingProduct?.global_product_id);
  const effectiveMrpMode: 'required' | 'optional' | 'hidden' = isBarcodeMatchedWeb
    ? 'required'
    : activeCatRule?.mrp_mode === 'required' || activeCatRule?.mrp_mode === 'hidden'
    ? activeCatRule.mrp_mode
    : 'optional';

  return (
    <div
      style={{
        backgroundColor: isDarkTheme ? '#0A1712' : '#F6EFE0',
        backgroundImage: isDarkTheme
          ? 'repeating-linear-gradient(to bottom, transparent 0 31px, rgba(255,255,255,0.03) 31px 32px)'
          : 'repeating-linear-gradient(to bottom, transparent 0 31px, rgba(123,107,70,0.055) 31px 32px)',
      }}
      className={`min-h-screen flex flex-col md:flex-row pb-16 md:pb-0 ${isDarkTheme ? 'text-[#F4EFE4]' : 'text-[#13241C]'}`}
    >
      {/* Hidden file inputs for Camera & Gallery */}
      <input
        ref={cameraInputRef}
        type="file"
        accept="image/*"
        capture="environment"
        className="hidden"
        onChange={(e) => {
          const f = e.target.files?.[0];
          e.target.value = '';
          if (f) {
            setCropTargetMode('product');
            setCropFile(f);
            setAddMode('custom');
            setAddProdOpen(true);
          }
        }}
      />
      <input
        ref={galleryInputRef}
        type="file"
        accept="image/*"
        className="hidden"
        onChange={(e) => {
          const f = e.target.files?.[0];
          e.target.value = '';
          if (f) {
            setCropTargetMode('product');
            setCropFile(f);
            setAddMode('custom');
            setAddProdOpen(true);
          }
        }}
      />

      {/* Persistent Desktop / Tablet Sidebar */}
      <aside
        className={`hidden md:flex md:flex-col md:w-64 lg:w-72 shrink-0 border-r sticky top-0 h-screen ${
          isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'
        }`}
      >
        <div
          style={{ background: 'linear-gradient(135deg, #0D3829 0%, #134B37 65%, #1D654B 100%)' }}
          className="p-5 flex items-center gap-3 text-white relative overflow-hidden"
        >
          <div className="w-11 h-11 rounded-2xl bg-[#0D3829] border border-[#D49A1A]/70 text-[#D49A1A] flex items-center justify-center shadow-xs shrink-0 overflow-hidden">
            {store.banner_url ? (
              <ProductThumbnail src={store.banner_url} alt={store.shop_name} className="w-11 h-11" />
            ) : (
              <Store className="w-6 h-6" />
            )}
          </div>
          <div className="min-w-0">
            <div className="text-[15px] font-black text-white truncate">
              {store.shop_name || (isHi ? 'गाँव दुकान' : 'Gaon Dukaan')}
            </div>
            <div className="text-[11px] font-semibold text-white/75 truncate">
              {store.village}
              {store.block ? `, ${store.block}` : ''}
            </div>
          </div>
        </div>

        <nav className="flex-1 p-3.5 space-y-1.5">
          {[
            { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList, badge: newOrders.length },
            { id: 'inventory' as const, label: isHi ? 'इन्वेंट्री' : 'Inventory', Icon: Boxes, badge: products.length },
            { id: 'ledger' as const, label: isHi ? 'बहीखाता' : 'Ledger', Icon: Wallet },
            { id: 'profile' as const, label: isHi ? 'प्रोफ़ाइल' : 'Profile', Icon: User },
          ].map((item) => {
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => switchTab(item.id)}
                className={`w-full px-3.5 py-2.5 rounded-xl flex items-center justify-between gap-2 text-left transition ${
                  active
                    ? isDarkTheme
                      ? 'bg-[#D49A1A]/20 text-[#FCD34D] border border-[#D49A1A]/40 font-extrabold'
                      : 'bg-[#E6F3EB] text-[#0E5A52] border border-[#D49A1A]/60 font-extrabold'
                    : isDarkTheme
                    ? 'text-[#B3C3B9] hover:bg-white/5 font-bold'
                    : 'text-[#52635A] hover:bg-[#E6F3EB]/50 hover:text-[#13241C] font-bold'
                }`}
              >
                <span className="flex items-center gap-2.5 text-sm truncate">
                  <item.Icon className={`w-4 h-4 shrink-0 ${active ? 'text-[#D49A1A]' : ''}`} />
                  <span className="truncate">{item.label}</span>
                </span>
                {item.badge != null && item.badge > 0 && (
                  <span className={`px-2 py-0.5 rounded-full text-[10.5px] font-extrabold ${active ? 'bg-[#0E5A52] text-white' : isDarkTheme ? 'bg-[#193227] text-[#F4EFE4]' : 'bg-[#FAF0D4] text-[#13241C]'}`}>
                    {item.badge}
                  </span>
                )}
              </button>
            );
          })}
        </nav>

        <div className={`p-4 border-t space-y-3 ${isDarkTheme ? 'border-[#284B3C] bg-[#0A1712]/60' : 'border-[#E0D5BC] bg-[#F6EFE0]/70'}`}>
          <div className={`p-3 rounded-xl border flex items-center justify-between gap-2 ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
            <div>
              <div className={`text-[11px] font-bold ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{isHi ? 'कमीशन नियम' : 'Commission'}</div>
              <div className="text-xs font-black text-[#15803D]">{isHi ? '0% दुकानदार कमीशन' : '0% Rural Policy'}</div>
            </div>
            <ShieldCheck className="w-5 h-5 text-[#15803D] shrink-0" />
          </div>
          <button
            type="button"
            onClick={() => setAppPrefsOpen(true)}
            className={`w-full py-2 px-3 rounded-xl border text-xs font-bold flex items-center justify-center gap-1.5 ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C] text-[#F4EFE4]' : 'bg-[#FFFCF5] border-[#E0D5BC] text-[#13241C] hover:bg-[#E6F3EB]'}`}
          >
            <Globe className="w-3.5 h-3.5 text-[#0E5A52]" />
            {isHi ? 'भाषा और थीम (हिंदी / EN)' : 'Language & Theme (EN / HI)'}
          </button>
        </div>
      </aside>

      {/* Main Workspace */}
      <div className="flex-1 min-w-0 flex flex-col">
        {/* Desktop Header — Deep Forest Green + Notification Bell & Store Switch ONLY on Orders tab */}
        <header
          style={{ background: 'linear-gradient(90deg, #0D3829 0%, #134B37 60%, #1D654B 100%)' }}
          className="hidden md:flex sticky top-0 z-30 border-b border-[#0D3829] h-16 px-6 lg:px-8 items-center justify-between gap-4 text-white"
        >
          <div className="min-w-0">
            <h1 className="text-lg font-black text-white truncate">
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
                  ? 'दुकानदार बहीखाता व पेआउट'
                  : 'Shopkeeper Ledger & Payouts'
                : isHi
                ? 'प्रोफ़ाइल और सेटिंग्स'
                : 'Profile & Settings'}
            </h1>
          </div>

          <div className="flex items-center gap-2.5 shrink-0">
            <button
              type="button"
              onClick={() => void refreshVendorState(false)}
              className="px-3 py-1.5 rounded-xl border border-white/25 bg-white/10 hover:bg-white/20 text-xs font-bold text-white flex items-center gap-1.5"
            >
              <RefreshCw className="w-3.5 h-3.5 text-[#FCD34D]" />
              {isHi ? 'रीफ्रेश' : 'Refresh'}
            </button>

            {tab === 'orders' && (
              <>
                <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} className="text-white hover:bg-white/15" />
                <button
                  type="button"
                  onClick={() => void handleToggleStoreOnline()}
                  className="flex items-center gap-2 pl-3 pr-2 py-1.5 rounded-full border border-white/25 bg-black/20 hover:bg-black/30"
                >
                  <span className="text-xs font-bold" style={{ color: store.is_online ? '#86EFAC' : '#FCA5A5' }}>
                    {store.is_online ? (isHi ? 'दुकान खुली' : 'Open') : isHi ? 'दुकान बंद' : 'Closed'}
                  </span>
                  <span className={`w-9 h-5 rounded-full relative transition ${store.is_online ? 'bg-[#16A34A]' : 'bg-[#DC2626]'}`}>
                    <span className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${store.is_online ? 'right-0.5' : 'left-0.5'}`} />
                  </span>
                </button>
              </>
            )}
          </div>
        </header>

        {/* Mobile AppBar — Deep Forest Green + Bell & Open/Closed Switch ONLY on Orders tab */}
        <header
          style={{ background: 'linear-gradient(135deg, #0D3829 0%, #134B37 65%, #1D654B 100%)' }}
          className="md:hidden sticky top-0 z-30 border-b border-[#0D3829] text-white"
        >
          <div className="max-w-5xl mx-auto px-4 py-2.5 flex items-center justify-between gap-2.5">
            <div className="flex items-center gap-2.5 min-w-0">
              <div className="w-9 h-9 rounded-xl bg-[#0D3829] border border-[#D49A1A]/75 text-[#D49A1A] flex items-center justify-center shrink-0">
                <Store className="w-5 h-5" />
              </div>
              <div className="min-w-0">
                <h1 className="text-[15.5px] font-extrabold text-white truncate">
                  {store.shop_name || (isHi ? 'गाँव दुकान — दुकानदार' : 'Gaon Dukaan Vendor')}
                </h1>
                <p className="text-[11px] text-white/75 truncate">
                  {store.village}
                  {store.block ? `, ${store.block}` : ''}
                </p>
              </div>
            </div>

            {tab === 'orders' && (
              <div className="flex items-center gap-2 shrink-0">
                <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} className="text-white hover:bg-white/15" />
                <button
                  type="button"
                  onClick={() => void handleToggleStoreOnline()}
                  className="flex items-center gap-2 pl-2.5 pr-1.5 py-1 rounded-full border border-white/25 bg-black/25"
                >
                  <span className="text-xs font-bold" style={{ color: store.is_online ? '#86EFAC' : '#FCA5A5' }}>
                    {store.is_online ? (isHi ? 'खुली' : 'Open') : isHi ? 'बंद' : 'Closed'}
                  </span>
                  <span className={`w-9 h-5 rounded-full relative transition ${store.is_online ? 'bg-[#16A34A]' : 'bg-[#DC2626]'}`}>
                    <span className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${store.is_online ? 'right-0.5' : 'left-0.5'}`} />
                  </span>
                </button>
              </div>
            )}
          </div>
        </header>

        <main className="max-w-[1440px] w-full mx-auto flex-1 md:px-6 lg:px-8 md:py-5">
          {errorBanner && (
            <div className="m-4 md:mx-0 md:mt-0 p-3 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-[#DC2626] flex justify-between">
              <span>{errorBanner}</span>
              <button type="button" onClick={() => void refreshVendorState(false)} className="underline font-bold">
                Retry
              </button>
            </div>
          )}

          {/* TAB 1: ORDERS (HOME) */}
          {tab === 'orders' && (
            <div className="flex flex-col space-y-3 md:space-y-5">
              {/* ONE Continuous 4-Scene Animated Village Shop Banner */}
              <VendorDashboardBanner
                isStoreOnline={Boolean(store.is_online)}
                isHindi={isHi}
                isVisible={tab === 'orders'}
              />

              {/* Mobile + Desktop Shop KPI Strip */}
              <div className="px-3 pt-2.5 md:px-0 md:pt-0 grid grid-cols-3 md:grid-cols-4 gap-2 md:gap-3.5">
                <div className={`rounded-2xl border p-3 md:p-4 shadow-2xs ${isDarkTheme ? 'bg-[#193227] border-[#284B3C]' : 'bg-[#E6F3EB] border-[#E0D5BC]'}`}>
                  <div className={`text-[10.5px] md:text-xs font-bold ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{isHi ? 'आज की शुद्ध कमाई' : "Today's Net Earnings"}</div>
                  <div className="text-base md:text-2xl font-black text-[#0E5A52] dark:text-[#6EE7B7] mt-0.5">{formatInr(finances?.today_sales)}</div>
                </div>
                <div className={`rounded-2xl border p-3 md:p-4 shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
                  <div className={`text-[10.5px] md:text-xs font-bold ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{isHi ? 'पूरे ऑर्डर' : 'Completed Orders'}</div>
                  <div className="text-base md:text-2xl font-black mt-0.5">{finances?.completed_orders ?? finances?.total_delivered_orders ?? 0}</div>
                </div>
                <div className={`rounded-2xl border p-3 md:p-4 shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
                  <div className={`text-[10.5px] md:text-xs font-bold ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{isHi ? 'दुकान स्थिति' : 'Store Status'}</div>
                  <div className="mt-1">
                    <span className={`inline-block px-2 py-0.5 rounded-full text-[11px] font-extrabold ${store.is_online ? 'bg-[#DCFCE7] text-[#15803D]' : 'bg-[#FEE2E2] text-[#B91C1C]'}`}>
                      {store.is_online ? (isHi ? 'खुली है' : 'Open') : (isHi ? 'बंद है' : 'Closed')}
                    </span>
                  </div>
                </div>
                <div className={`hidden md:block rounded-2xl border p-4 shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
                  <div className={`text-xs font-bold ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{isHi ? 'नए • पैकिंग • तैयार' : 'New • Prep • Ready'}</div>
                  <div className="text-xl font-black text-[#B45309] mt-0.5">{newOrders.length} • {prepOrders.length} • {readyOrders.length}</div>
                </div>
              </div>

              <div className={`border-b md:border md:rounded-2xl ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
                <div className="grid grid-cols-3 md:max-w-2xl">
                  {[
                    { id: 'NEW' as const, label: isHi ? `नए ऑर्डर (${newOrders.length})` : `New (${newOrders.length})` },
                    { id: 'PREPARING' as const, label: isHi ? `पैकिंग (${prepOrders.length})` : `Preparing (${prepOrders.length})` },
                    { id: 'READY' as const, label: isHi ? `तैयार (${readyOrders.length})` : `Ready (${readyOrders.length})` },
                  ].map((s) => (
                    <button
                      key={s.id}
                      type="button"
                      onClick={() => setOrderTab(s.id)}
                      className={`py-3 px-2 text-xs font-extrabold border-b-2 transition truncate ${
                        orderTab === s.id
                          ? 'border-[#D49A1A] text-[#0E5A52]'
                          : isDarkTheme
                          ? 'border-transparent text-[#B3C3B9]'
                          : 'border-transparent text-[#52635A]'
                      }`}
                    >
                      {s.label}
                    </button>
                  ))}
                </div>
              </div>

              <div className="p-4 md:p-0 space-y-3.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div className="flex flex-wrap gap-2">
                    <button
                      type="button"
                      onClick={() => setOrderTab(orderTab === 'HISTORY' ? 'NEW' : 'HISTORY')}
                      className={`px-3 py-1 rounded-full text-xs font-bold border ${
                        orderTab === 'HISTORY' ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-white text-[#4B5563] border-[#E5E7EB]'
                      }`}
                    >
                      {isHi ? `पिछले ऑर्डर (${histOrders.length})` : `Completed / History (${histOrders.length})`}
                    </button>
                    <button
                      type="button"
                      onClick={() => setOrderTab(orderTab === 'RETURNS' ? 'NEW' : 'RETURNS')}
                      className={`px-3 py-1 rounded-full text-xs font-bold border ${
                        orderTab === 'RETURNS' ? 'bg-amber-600 text-white border-amber-600' : 'bg-amber-50 text-amber-800 border-amber-200'
                      }`}
                    >
                      {isHi ? `रिटर्न / बदलाव (${vendorReturns.length})` : `Returns & Exchanges (${vendorReturns.length})`}
                    </button>
                  </div>
                  <button
                    type="button"
                    onClick={() => void refreshVendorState(false)}
                    className="text-xs font-bold text-[#0C8346] flex items-center gap-1 hover:underline"
                  >
                    <RefreshCw className="w-3.5 h-3.5" />
                    {isHi ? 'रीफ्रेश' : 'Refresh'}
                  </button>
                </div>

                {orderTab === 'RETURNS' ? (
                  vendorReturns.length === 0 ? (
                    <div className="bg-white rounded-2xl border border-[#E5E7EB] p-10 text-center space-y-2">
                      <PackageOpen className="w-12 h-12 text-[#9CA3AF] mx-auto" />
                      <div className="text-sm font-bold text-[#111827]">
                        {isHi ? 'कोई रिटर्न या बदलाव अनुरोध नहीं है' : 'No return or exchange requests'}
                      </div>
                    </div>
                  ) : (
                    <div className="grid grid-cols-1 md:grid-cols-2 2xl:grid-cols-3 gap-3.5">
                      {vendorReturns.map((ret) => {
                        const canReview =
                          (ret.vendor_status || '').toUpperCase() === 'PENDING' ||
                          (ret.status || '').toUpperCase() === 'REQUESTED';
                        return (
                          <div key={ret.id} className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 space-y-2.5 shadow-2xs">
                            <div className="flex items-start justify-between gap-2">
                              <div>
                                <div className="text-sm font-extrabold text-[#111827]">
                                  {ret.request_type} • {(ret.complaint_subtype || ret.reason).replace(/_/g, ' ')} • #{ret.order_id.slice(0, 8)}
                                </div>
                                <div className="text-xs text-[#4B5563]">
                                  {isHi ? 'मात्रा:' : 'Qty:'} {ret.quantity}
                                  {ret.requested_size ? ` • Size: ${ret.requested_size}` : ''}
                                  {ret.requested_colour ? ` • ${ret.requested_colour}` : ''}
                                  {ret.responsibility ? ` • ${isHi ? 'जिम्मेदारी' : 'Responsibility'}: ${ret.responsibility}` : ''}
                                </div>
                              </div>
                              <StatusBadge status={ret.status} lang={lang} />
                            </div>
                            {ret.notes && <p className="text-xs text-[#4B5563] bg-slate-50 p-2 rounded-lg">{ret.notes}</p>}
                            {ret.evidence_urls && ret.evidence_urls.length > 0 && (
                              <div className="flex flex-wrap gap-1.5">
                                {ret.evidence_urls.map((u, idx) => (
                                  <a key={idx} href={resolveMediaUrl(u)} target="_blank" rel="noopener noreferrer">
                                    <img src={resolveMediaUrl(u)} alt="Customer evidence" className="w-12 h-12 rounded-lg object-cover border border-[#E5E7EB]" />
                                  </a>
                                ))}
                              </div>
                            )}
                            {(ret.held_vendor_amount || 0) > 0 && (
                              <div className="text-[11px] font-bold text-amber-800 bg-amber-50 border border-amber-200 px-2.5 py-1 rounded-lg">
                                {isHi ? `पेआउट होल्ड: ${formatInr(ret.held_vendor_amount)}` : `Payout Hold: ${formatInr(ret.held_vendor_amount)} (until resolved)`}
                              </div>
                            )}
                            {canReview && (
                              <div className="flex gap-2 pt-1">
                                <button
                                  type="button"
                                  onClick={() => void handleReviewReturn(ret.id, 'APPROVED')}
                                  className="flex-1 py-2 px-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold"
                                >
                                  {isHi ? 'स्वीकार करें' : 'Approve Return'}
                                </button>
                                <button
                                  type="button"
                                  onClick={() => {
                                    setFlagReturnModal(ret);
                                    setFlagReturnNote('');
                                  }}
                                  className="py-2 px-3 rounded-[10px] border border-amber-300 text-amber-800 hover:bg-amber-50 text-xs font-bold"
                                >
                                  {isHi ? 'विवाद (Flag)' : 'Flag Dispute'}
                                </button>
                              </div>
                            )}
                          </div>
                        );
                      })}
                    </div>
                  )
                ) : activeOrderList.length === 0 ? (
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
                      const isFoodOrder = Boolean(ord.food_prep_status) ||
                        (ord.items || []).some((it) => (it.category || '').toLowerCase() === 'food');
                      const hasSerialItem = (ord.items || []).some((it) => {
                        const catL = (it.category || '').toLowerCase();
                        const matchedProd = products.find((p) => p.id === it.product_id);
                        return (
                          Boolean(matchedProd?.requires_serial_tracking) ||
                          ['mobiles', 'laptops', 'electronics', 'homeappliances', 'electrical'].includes(catL)
                        );
                      });
                      return (
                        <div
                          key={ord.id}
                          className={`rounded-[14px] border p-4 space-y-3 shadow-2xs ${
                            isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'
                          }`}
                        >
                          <div className="flex items-start justify-between gap-2">
                            <div>
                              <div className="text-sm font-extrabold flex items-center gap-1.5 flex-wrap">
                                <span>#{ord.order_id || ord.id.slice(0, 8)} • {ord.customer_name || 'Customer'}</span>
                                <span
                                  className={`px-2 py-0.5 rounded text-[10px] font-extrabold ${
                                    ord.payment_method === 'COD' ? 'bg-[#FEF3C7] text-[#B45309]' : 'bg-[#DCFCE7] text-[#15803D]'
                                  }`}
                                >
                                  {ord.payment_method} • {ord.payment_status}
                                </span>
                                {ord.food_prep_status && (
                                  <span className="px-2 py-0.5 rounded bg-orange-50 text-orange-800 border border-orange-200 text-[10px] font-bold">
                                    Kitchen: {ord.food_prep_status}
                                  </span>
                                )}
                              </div>
                              <div className={`text-xs mt-0.5 ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>
                                {ord.delivery_village || ord.delivery_address}
                                {ord.placed_at ? ` • ${new Date(ord.placed_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}` : ''}
                              </div>
                            </div>
                            <StatusBadge status={ord.status} />
                          </div>

                          <div className={`p-3 rounded-xl border space-y-2 text-xs ${isDarkTheme ? 'bg-[#0A1712] border-[#284B3C]' : 'bg-[#E6F3EB]/45 border-[#E0D5BC]'}`}>
                            {(ord.items || []).map((it) => (
                              <div key={it.id} className="flex items-center justify-between gap-2">
                                <div className="flex items-center gap-2 min-w-0">
                                  <ProductThumbnail
                                    src={it.image_url}
                                    alt={isHi ? it.name_hi : it.name_en}
                                    className="w-9 h-9 rounded-lg shrink-0"
                                  />
                                  <div className="min-w-0">
                                    <div className="font-bold truncate">
                                      {isHi ? it.name_hi : it.name_en}
                                      {it.selected_variant_label ? ` [${it.selected_variant_label}]` : ''}
                                    </div>
                                    <div className={`text-[11px] ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>
                                      {it.unit} • ₹{Math.round(Number(it.unit_price || 0))} × {it.quantity}
                                      {it.selected_addons && it.selected_addons.length > 0
                                        ? ` + ${it.selected_addons.map((a) => a.name).join(', ')}`
                                        : ''}
                                      {it.device_serial_masked ? ` • SN: ${it.device_serial_masked}` : ''}
                                    </div>
                                  </div>
                                </div>
                                <span className="font-bold shrink-0">{formatInr(it.total_price)}</span>
                              </div>
                            ))}
                            <div className={`border-t pt-1.5 flex justify-between font-extrabold ${isDarkTheme ? 'border-[#284B3C]' : 'border-[#E0D5BC]'}`}>
                              <span>{isHi ? 'कुल ऑर्डर राशि' : 'Order Total'}</span>
                              <span className="text-[#0E5A52]">{formatInr(ord.total_amount)}</span>
                            </div>
                          </div>

                          <div className="flex flex-wrap gap-2">
                            {['PLACED', 'PENDING', 'CONFIRMED'].includes(statusUp) && (
                              <>
                                <button
                                  type="button"
                                  disabled={actingOrderIds.includes(ord.id)}
                                  onClick={() => void handleOrderAction(ord.id, 'ACCEPT')}
                                  className="flex-1 py-2 px-3 rounded-[10px] bg-[#0E5A52] hover:bg-[#0D3829] disabled:opacity-50 text-white text-xs font-bold"
                                >
                                  {isHi ? 'स्वीकार करें' : 'Accept Order'}
                                </button>
                                <button
                                  type="button"
                                  disabled={actingOrderIds.includes(ord.id)}
                                  onClick={() => {
                                    if (window.confirm(isHi ? 'क्या आप यह ऑर्डर अस्वीकार करना चाहते हैं?' : 'Reject this order?')) {
                                      void handleOrderAction(ord.id, 'REJECT');
                                    }
                                  }}
                                  className="py-2 px-3 rounded-[10px] border border-red-200 text-[#DC2626] hover:bg-red-50 disabled:opacity-50 text-xs font-bold"
                                >
                                  {isHi ? 'अस्वीकार' : 'Reject'}
                                </button>
                              </>
                            )}
                            {['ACCEPTED', 'PREPARING'].includes(statusUp) && (
                              <>
                                {isFoodOrder && ord.food_prep_status !== 'READY_FOR_PICKUP' && (
                                  <button
                                    type="button"
                                    onClick={() => void handleOrderAction(ord.id, 'FOOD_READY', undefined, { food_prep_status: 'READY_FOR_PICKUP' })}
                                    className="py-2 px-3 rounded-[10px] border border-orange-300 bg-orange-50 text-orange-800 hover:bg-orange-100 text-xs font-bold"
                                  >
                                    {isHi ? 'खाना तैयार' : 'Food Ready'}
                                  </button>
                                )}
                                <button
                                  type="button"
                                  onClick={() => {
                                    if (hasSerialItem) {
                                      setSerialPackOrder(ord);
                                      setSerialPackMap({});
                                    } else {
                                      void handleOrderAction(ord.id, 'PACK');
                                    }
                                  }}
                                  className="flex-1 min-h-[48px] py-2 px-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold"
                                >
                                  {isHi ? 'पैक तैयार करें' : 'Mark Packed & Ready'}
                                </button>
                              </>
                            )}
                            {['PACKED', 'READY_FOR_PICKUP', 'RUNNER_ASSIGNED'].includes(statusUp) && (
                              <button
                                type="button"
                                onClick={() => setHandoffOrder(ord)}
                                className="flex-1 min-h-[48px] py-2 px-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold"
                              >
                                {isHi ? 'रनर को सौंपें' : 'Hand Off to Runner'}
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
                <div className="relative flex-1 max-w-xl flex items-center gap-1.5">
                  <div className="relative flex-1">
                    <Search className="w-4 h-4 text-[#9CA3AF] absolute left-3.5 top-3" />
                    <input
                      type="text"
                      value={prodSearch}
                      onChange={(e) => setProdSearch(e.target.value)}
                      placeholder={isHi ? 'नाम, ब्रांड या बारकोड से खोजें...' : 'Search item, brand, or barcode...'}
                      className="w-full pl-10 pr-8 py-2.5 rounded-[10px] border border-[#E5E7EB] bg-white text-sm outline-none focus:border-[#0C8346]"
                    />
                    {prodSearch && (
                      <button
                        type="button"
                        onClick={() => setProdSearch('')}
                        className="absolute right-2.5 top-2.5 text-[#9CA3AF] hover:text-[#111827]"
                      >
                        <X className="w-4 h-4" />
                      </button>
                    )}
                  </div>
                  <button
                    type="button"
                    title={isHi ? 'बोलकर खोजें' : 'Voice Search'}
                    onClick={() => {
                      setVoiceTarget('inventory');
                      setVoiceOpen(true);
                    }}
                    className="p-2.5 rounded-[10px] border border-[#E5E7EB] bg-white hover:bg-slate-50 text-[#0C8346]"
                  >
                    <Mic className="w-4 h-4" />
                  </button>
                  <button
                    type="button"
                    title={isHi ? 'बारकोड स्कैन' : 'Scan Barcode'}
                    onClick={() => setBarcodeOpen(true)}
                    className="p-2.5 rounded-[10px] border border-[#E5E7EB] bg-white hover:bg-slate-50 text-[#0C8346]"
                  >
                    <QrCode className="w-4 h-4" />
                  </button>
                  <button
                    type="button"
                    title={isHi ? 'फोटो से जोड़ें' : 'Add via Photo'}
                    onClick={() => void openAddProductModal({ openPhoto: 'camera' })}
                    className="p-2.5 rounded-[10px] border border-[#E5E7EB] bg-white hover:bg-slate-50 text-[#0C8346]"
                  >
                    <Camera className="w-4 h-4" />
                  </button>
                </div>

                <div className="flex items-center justify-between sm:justify-end gap-3">
                  <span className="text-xs font-bold text-[#4B5563]">
                    {filteredProducts.length} {isHi ? 'प्रोडक्ट' : 'Products'}
                  </span>
                  <button
                    type="button"
                    onClick={() => void openAddProductModal()}
                    className="px-4 py-2.5 rounded-[10px] bg-[#0E5A52] hover:bg-[#0D3829] text-white flex items-center gap-1.5 text-xs font-extrabold shadow-xs"
                  >
                    <Plus className="w-4 h-4" />
                    {isHi ? '+ प्रोडक्ट जोड़ें' : 'Add Product'}
                  </button>
                </div>
              </div>

              {/* Inventory Filter Chips */}
              <div className="flex flex-wrap gap-2">
                {[
                  { id: 'all' as const, en: `All (${products.length})`, hi: `सभी (${products.length})` },
                  { id: 'in_stock' as const, en: 'In Stock', hi: 'स्टॉक में' },
                  { id: 'low_stock' as const, en: 'Low Stock (≤5)', hi: 'कम स्टॉक (≤5)' },
                  { id: 'out_of_stock' as const, en: 'Out of Stock', hi: 'खत्म' },
                  { id: 'pending' as const, en: 'Pending Review', hi: 'समीक्षा में' },
                ].map((f) => (
                  <button
                    key={f.id}
                    type="button"
                    onClick={() => setInvFilter(f.id)}
                    className={`px-3 py-1.5 rounded-full text-xs font-bold border ${
                      invFilter === f.id
                        ? 'bg-[#0C8346] text-white border-[#0C8346]'
                        : 'bg-white text-[#4B5563] border-[#E5E7EB] hover:bg-slate-50'
                    }`}
                  >
                    {isHi ? f.hi : f.en}
                  </button>
                ))}
              </div>

              {filteredProducts.length === 0 ? (
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center space-y-3">
                  <div className="text-xs font-bold text-[#4B5563]">
                    {isHi ? 'कोई प्रोडक्ट नहीं मिला' : 'No matching products found'}
                  </div>
                  <button
                    type="button"
                    onClick={() => void openAddProductModal()}
                    className="px-4 py-2 rounded-xl bg-[#0C8346] text-white text-xs font-extrabold"
                  >
                    {isHi ? '+ नया प्रोडक्ट जोड़ें' : '+ Add Product'}
                  </button>
                </div>
              ) : (
                <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-3.5">
                  {filteredProducts.map((p) => {
                    const outOfStock = !p.in_stock || p.stock_quantity <= 0;
                    const lowStock = !outOfStock && p.stock_quantity <= 5;
                    const stockLabel = outOfStock
                      ? isHi ? 'खत्म' : 'Out of Stock'
                      : lowStock
                      ? isHi ? 'कम स्टॉक' : 'Low Stock'
                      : isHi ? 'उपलब्ध' : 'Available';
                    const stockPillClass = outOfStock
                      ? 'bg-[#FEE2E2] text-[#B91C1C]'
                      : lowStock
                      ? 'bg-[#FEF3C7] text-[#B45309]'
                      : 'bg-[#DCFCE7] text-[#15803D]';
                    const stockDotClass = outOfStock ? 'bg-[#B91C1C]' : lowStock ? 'bg-[#B45309]' : 'bg-[#15803D]';
                    return (
                      <div
                        key={p.id}
                        className={`rounded-[12px] border p-3.5 flex flex-col gap-3 shadow-2xs ${
                          isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'
                        }`}
                      >
                        <div className="flex items-start gap-3">
                          <ProductThumbnail
                            src={p.thumbnail_url || p.image_url}
                            alt={p.name_en}
                            className="w-14 h-14 rounded-lg shrink-0"
                          />
                          <div className="min-w-0 flex-1">
                            <div className="flex items-center gap-2">
                              <span className="text-sm font-extrabold truncate">
                                {isHi ? p.name_hi : p.name_en}
                              </span>
                              {p.approval_status && p.approval_status !== 'APPROVED' && (
                                <span className="px-1.5 py-0.5 rounded bg-amber-100 text-amber-800 text-[10px] font-bold shrink-0">
                                  {p.approval_status}
                                </span>
                              )}
                            </div>
                            <div className="flex items-center gap-2 mt-0.5 text-xs">
                              <span className="font-black text-[#0E5A52]">{formatInr(p.vendor_price ?? p.price)}</span>
                              {p.mrp != null && p.mrp > (p.vendor_price ?? p.price) && (
                                <span className="line-through text-[#9CA3AF]">MRP ₹{p.mrp}</span>
                              )}
                              <span className={isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}>• {p.unit}</span>
                            </div>
                            <div className="mt-1">
                              <span className={`inline-flex items-center gap-1.5 px-2 py-0.5 rounded-full text-[11px] font-extrabold ${stockPillClass}`}>
                                <span className={`w-1.5 h-1.5 rounded-full ${stockDotClass}`} />
                                {stockLabel} ({p.stock_quantity})
                              </span>
                            </div>
                          </div>

                          <button
                            type="button"
                            onClick={() => void handleQuickStockUpdate(p, { in_stock: !p.in_stock })}
                            className="shrink-0"
                            title={p.in_stock ? (isHi ? 'उपलब्ध' : 'In Stock') : isHi ? 'समाप्त' : 'Out of Stock'}
                          >
                            <span className={`inline-block w-9 h-5 rounded-full relative transition ${p.in_stock ? 'bg-[#16A34A]' : 'bg-slate-300'}`}>
                              <span className={`absolute top-0.5 w-4 h-4 rounded-full bg-white shadow transition ${p.in_stock ? 'right-0.5' : 'left-0.5'}`} />
                            </span>
                          </button>
                        </div>

                        <div className="pt-2 border-t border-[#E5E7EB] flex items-center justify-between gap-2">
                          <div className="inline-flex items-center border border-[#E5E7EB] rounded-lg overflow-hidden">
                            <button
                              type="button"
                              onClick={() =>
                                void handleQuickStockUpdate(p, {
                                  stock_quantity: Math.max(0, p.stock_quantity - 1),
                                  in_stock: Math.max(0, p.stock_quantity - 1) > 0,
                                })
                              }
                              className="px-2.5 py-1 hover:bg-slate-100 text-[#111827]"
                            >
                              <Minus className="w-3.5 h-3.5" />
                            </button>
                            <span className="px-2.5 text-xs font-extrabold">{p.stock_quantity}</span>
                            <button
                              type="button"
                              onClick={() =>
                                void handleQuickStockUpdate(p, {
                                  stock_quantity: p.stock_quantity + 1,
                                  in_stock: true,
                                })
                              }
                              className="px-2.5 py-1 hover:bg-slate-100 text-[#111827]"
                            >
                              <Plus className="w-3.5 h-3.5" />
                            </button>
                          </div>

                          <div className="flex items-center gap-2">
                            <button
                              type="button"
                              onClick={() => void openAddProductModal({ editItem: p })}
                              className="px-2.5 py-1 rounded-lg border border-[#E5E7EB] hover:bg-slate-50 text-xs font-bold flex items-center gap-1"
                            >
                              <Edit3 className="w-3.5 h-3.5 text-[#0C8346]" />
                              {isHi ? 'बदलें' : 'Edit'}
                            </button>
                            <button
                              type="button"
                              onClick={() => void handleDeleteProduct(p)}
                              className="px-2.5 py-1 rounded-lg border border-red-200 text-[#DC2626] hover:bg-red-50 text-xs font-bold flex items-center gap-1"
                            >
                              <Trash2 className="w-3.5 h-3.5" />
                              {isHi ? 'हटाएँ' : 'Delete'}
                            </button>
                          </div>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}
            </div>
          )}

          {/* TAB 3: LEDGER */}
          {tab === 'ledger' && (
            <div className="max-w-6xl mx-auto p-4 md:p-0 space-y-5">
              <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start space-y-4 lg:space-y-0">
                <div className="lg:col-span-6 space-y-3.5">
                  <div className="grid grid-cols-3 gap-3">
                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-3.5 shadow-2xs">
                      <div className="text-[11px] font-bold text-[#4B5563]">{isHi ? 'आज की कमाई' : 'Today Net'}</div>
                      <div className="text-lg font-black text-[#0C8346] mt-1">{formatInr(finances?.today_sales)}</div>
                    </div>
                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-3.5 shadow-2xs">
                      <div className="text-[11px] font-bold text-[#4B5563]">{isHi ? 'सप्ताह की कमाई' : 'Weekly Net'}</div>
                      <div className="text-lg font-black text-indigo-700 mt-1">{formatInr(finances?.weekly_sales ?? finances?.total_sales)}</div>
                    </div>
                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-3.5 shadow-2xs">
                      <div className="text-[11px] font-bold text-[#4B5563]">{isHi ? 'पूरे ऑर्डर' : 'Completed'}</div>
                      <div className="text-lg font-black text-[#111827] mt-1">{finances?.completed_orders ?? finances?.total_delivered_orders ?? 0}</div>
                    </div>
                  </div>

                  <div className="p-3.5 rounded-[12px] bg-[#0C8346]/8 border border-[#0C8346]/30 flex items-center justify-between gap-2">
                    <div className="flex items-center gap-2.5">
                      <ShieldCheck className="w-5 h-5 text-[#16A34A] shrink-0" />
                      <div>
                        <div className="text-[13px] font-bold text-[#111827]">{isHi ? '0% दुकानदार कमीशन' : 'Vendor Commission (0%)'}</div>
                        <div className="text-[11px] text-[#4B5563]">{isHi ? '0% कमीशन • ग्राहक चार्ज ₹3/ऑर्डर' : '0% Commission • ₹3 Customer Platform Fee'}</div>
                      </div>
                    </div>
                    <span className="text-[15px] font-black text-[#16A34A]">₹0</span>
                  </div>

                  <div className="p-4 rounded-[12px] bg-amber-50 border border-amber-200 space-y-2 text-xs">
                    <div className="font-extrabold text-[#111827]">
                      {isHi ? 'बिक्री, कटौती और रिफंड का हिसाब (COD ₹0 कटौती)' : 'Sales, Deductions & Refunds Breakdown (₹0 on COD)'}
                    </div>
                    <div className="flex justify-between">
                      <span className="text-[#4B5563]">{isHi ? 'कुल बिक्री (Gross Sales):' : 'Gross Item Sales:'}</span>
                      <span className="font-bold">{formatInr(finances?.gross_sales)}</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-[#4B5563]">{isHi ? 'ऑनलाइन बिक्री (Razorpay):' : 'Online Sales (Razorpay):'}</span>
                      <span className="font-bold">{formatInr(finances?.online_gross_sales)}</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-[#4B5563]">{isHi ? 'कैश ऑन डिलीवरी (COD) बिक्री:' : 'Cash on Delivery (COD) Sales:'}</span>
                      <span className="font-bold">{formatInr(finances?.cod_gross_sales)}</span>
                    </div>
                    <div className="flex justify-between border-t border-amber-200 pt-1.5">
                      <span className="text-[#4B5563]">{isHi ? 'ऑनलाइन गेटवे फीस (+ 18% GST):' : 'Online Gateway Fee (+ 18% GST):'}</span>
                      <span className="font-bold text-amber-800">- {formatInr(finances?.total_online_deductions)}</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-[#4B5563]">{isHi ? 'रिफंड कटौती:' : 'Refund Adjustments:'}</span>
                      <span className="font-bold text-[#DC2626]">- {formatInr(finances?.refund_adjustments)}</span>
                    </div>
                    {(finances?.held_amount ?? finances?.held_vendor_amount ?? 0) > 0 && (
                      <div className="flex justify-between text-amber-900 font-bold">
                        <span>{isHi ? 'रिटर्न/शिकायत जाँच में रुका पैसा:' : 'Held under Return Review:'}</span>
                        <span>{formatInr(finances?.held_amount ?? finances?.held_vendor_amount)}</span>
                      </div>
                    )}
                    {(finances?.recovery_pending_amount ?? 0) > 0 && (
                      <div className="flex justify-between text-[#DC2626] font-bold">
                        <span>{isHi ? 'बकाया रिफंड रिकवरी (आगामी पेआउट से कटेगा):' : 'Pending Refund Recovery (Future Offset):'}</span>
                        <span>-{formatInr(finances?.recovery_pending_amount)}</span>
                      </div>
                    )}
                    {(finances?.adjustments_net ?? 0) !== 0 && (
                      <div className="flex justify-between text-indigo-800 font-bold">
                        <span>{isHi ? 'एडमिन समायोजन:' : 'Settlement Adjustments:'}</span>
                        <span>{(finances?.adjustments_net ?? 0) > 0 ? `+${formatInr(finances?.adjustments_net)}` : formatInr(finances?.adjustments_net)}</span>
                      </div>
                    )}
                    <div className="flex justify-between border-t border-amber-200 pt-1.5 font-extrabold">
                      <span>{isHi ? 'शुद्ध पक्की कमाई:' : 'Net Eligible Earnings:'}</span>
                      <span>{formatInr(finances?.total_eligible_earnings ?? finances?.total_sales)}</span>
                    </div>
                    <div className="flex justify-between font-bold text-[#16A34A]">
                      <span>{isHi ? 'बैंक में प्राप्त (Settled):' : 'Settled Amount:'}</span>
                      <span>{formatInr(finances?.settled_amount ?? finances?.total_paid)}</span>
                    </div>
                  </div>

                  <div
                    style={{ background: 'linear-gradient(135deg, #0D3829 0%, #1D654B 100%)' }}
                    className="rounded-[14px] p-4 text-white shadow-xs"
                  >
                    <div>
                      <div className="text-xs text-white/75">{isHi ? 'उपलब्ध बैंक पेआउट (Available Payout):' : 'Available for Bank Payout:'}</div>
                      <div className="text-2xl font-black mt-0.5">
                        {formatInr(
                          finances?.available_for_payout ??
                            Math.max(0, (finances?.pending_payout ?? finances?.unpaid_balance ?? 0) - (finances?.held_amount ?? 0))
                        )}
                      </div>
                      {(finances?.held_amount ?? 0) > 0 && (
                        <div className="text-[11px] text-amber-200 font-bold mt-0.5">
                          {isHi
                            ? `कुल बकाया: ${formatInr(finances?.pending_payout ?? finances?.unpaid_balance)} • होल्ड: ${formatInr(finances?.held_amount)}`
                            : `Total Pending: ${formatInr(finances?.pending_payout ?? finances?.unpaid_balance)} • Held: ${formatInr(finances?.held_amount)}`}
                        </div>
                      )}
                      {(finances?.maturing_amount ?? 0) > 0 && (
                        <div className="text-[11px] text-emerald-100 font-semibold mt-0.5">
                          {isHi
                            ? `2 दिन (48h) में तैयार: ${formatInr(finances?.maturing_amount)}`
                            : `Clearing (<48h T+2): ${formatInr(finances?.maturing_amount)}`}
                        </div>
                      )}
                    </div>
                  </div>
                </div>

                <div className="lg:col-span-6 space-y-4">
                  {/* Payment History */}
                  <div className={`rounded-[14px] border p-4 space-y-2.5 shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
                    <h3 className="text-sm font-extrabold">{isHi ? 'भुगतान इतिहास' : 'Payment History'}</h3>
                    {(finances?.payout_history || []).length === 0 ? (
                      <p className={`text-xs py-4 text-center ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>
                        {isHi ? 'अभी तक कोई भुगतान इतिहास दर्ज नहीं हुआ।' : 'No payment disbursements recorded yet.'}
                      </p>
                    ) : (
                      <div className="divide-y divide-[#E5E7EB]">
                        {finances!.payout_history.map((h) => (
                          <div key={h.id} className="py-2 flex items-center justify-between text-xs">
                            <div>
                              <div className="font-bold">{formatInr(h.amount)} ({h.payment_method || 'UPI'})</div>
                              <div className={`text-[11px] ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{h.payment_date?.split('T')[0] || 'Recent'} • Ref: {h.transaction_reference || 'UTR'}</div>
                            </div>
                            <span className="px-2 py-0.5 rounded bg-emerald-50 text-[#15803D] font-bold">SETTLED</span>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>

                  {/* Order-wise Earnings */}
                  <div className={`rounded-[14px] border p-4 space-y-2.5 shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
                    <h3 className="text-sm font-extrabold">{isHi ? 'ऑर्डर-वार कमाई' : 'Order-wise Earnings'}</h3>
                    {(finances?.recent_settlements || []).length === 0 ? (
                      <p className="text-xs text-[#4B5563] py-4 text-center">{isHi ? 'डिलीवर किए गए ऑर्डर यहाँ दिखेंगे।' : 'Delivered orders will appear here.'}</p>
                    ) : (
                      <div className="divide-y divide-[#E5E7EB]">
                        {finances!.recent_settlements.map((s) => (
                          <div key={s.order_id} className="py-2.5 flex items-center justify-between gap-2 text-xs">
                            <div>
                              <div className="font-bold text-[#111827]">#{s.order_id.slice(0, 10)} • {s.payment_method}</div>
                              <div className="text-[11px] text-[#4B5563]">{s.date} • {s.status}</div>
                            </div>
                            <span className="font-extrabold text-[#0C8346]">{s.net_amount}</span>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                </div>
              </div>
            </div>
          )}

          {/* TAB 4: PROFILE — Clean Unnumbered 8-Option Navigation */}
          {tab === 'profile' && (
            <div className="max-w-5xl mx-auto p-4 md:p-0 space-y-5">
              {/* Store Profile Summary Header (NO inline Logout/Delete here!) */}
              <div className={`rounded-[14px] border p-4 flex items-center gap-3.5 shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
                <div className="w-14 h-14 rounded-full bg-[#0D3829] border-2 border-[#D49A1A]/75 text-[#D49A1A] flex items-center justify-center shrink-0 overflow-hidden">
                  {store.banner_url ? (
                    <ProductThumbnail src={store.banner_url} alt={store.shop_name} className="w-14 h-14" />
                  ) : (
                    <Store className="w-7 h-7" />
                  )}
                </div>
                <div className="min-w-0 flex-1">
                  <div className="text-base font-black truncate">{store.shop_name}</div>
                  <div className={`text-xs truncate ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{store.owner_name || user.name || 'Shopkeeper'}</div>
                  <div className="text-xs font-bold">+91 {user.phone}</div>
                </div>
                <span className="px-2.5 py-1 rounded-lg bg-[#DCFCE7] border border-[#15803D]/30 text-[#15803D] text-[11px] font-bold shrink-0">
                  {store.is_approved ? (isHi ? 'मंज़ूर (Approved)' : 'Approved') : isHi ? 'समीक्षाधीन' : 'Pending Review'}
                </span>
              </div>

              <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div className={`rounded-[14px] border divide-y overflow-hidden shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C] divide-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC] divide-[#E0D5BC]'}`}>
                  <button
                    type="button"
                    onClick={() => {
                      setOwnerNameInput(store.owner_name || user.name || '');
                      setOwnerEmailInput(user.email || '');
                      setProfileEditOpen(true);
                    }}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3">
                      <User className="w-5 h-5 text-[#0E5A52]" />
                      <div>
                        <div className="text-sm font-bold">{isHi ? 'मेरी प्रोफ़ाइल' : 'My Profile'}</div>
                        <div className={`text-xs ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{store.owner_name || user.name}</div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF]" />
                  </button>

                  <button
                    type="button"
                    onClick={() => {
                      setShopNameInput(store.shop_name || '');
                      setShopCatInput(store.category || 'Grocery');
                      setShopBannerInput(store.banner_url || '');
                      setStoreSupportsFood(Boolean(store.supports_prepared_food || (store.category || '').toLowerCase() === 'food'));
                      setStorePrepMins(String(store.default_prep_minutes || 20));
                      setStoreFssai(store.fssai_license || '');
                      setOpenTimeInput(store.open_time || '07:00');
                      setCloseTimeInput(store.close_time || '21:00');
                      setWeeklyHolidaysInput(store.weekly_holidays || []);
                      setStoreEditOpen(true);
                    }}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3">
                      <Store className="w-5 h-5 text-[#0E5A52]" />
                      <div>
                        <div className="text-sm font-bold">{isHi ? 'दुकान का विवरण' : 'Store Details'}</div>
                        <div className={`text-xs ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>
                          {store.shop_name} • {store.open_time || '07:00'}–{store.close_time || '21:00'}
                        </div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF]" />
                  </button>

                  <button
                    type="button"
                    onClick={() => setKycModalOpen(true)}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3 min-w-0">
                      <ShieldCheck className="w-5 h-5 text-[#0E5A52] shrink-0" />
                      <div className="min-w-0">
                        <div className="text-sm font-bold">{isHi ? 'केवाईसी और पेआउट' : 'KYC & Payouts'}</div>
                        <div className={`text-xs truncate font-semibold ${isPayoutApproved ? 'text-[#15803D]' : isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>
                          {hasPayoutConfigured
                            ? `${store.payout_account_summary || store.upi_id} • ${isPayoutApproved ? (isHi ? 'मंज़ूर' : 'Approved') : isHi ? 'जाँच बाकी' : 'Pending Verification'}`
                            : isHi ? 'आधार, GST व बैंक/UPI जोड़ें' : 'Aadhaar, GST & Bank/UPI Payout'}
                        </div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF] shrink-0" />
                  </button>

                  <button
                    type="button"
                    onClick={() => setAppPrefsOpen(true)}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3">
                      <Palette className="w-5 h-5 text-[#0E5A52]" />
                      <div>
                        <div className="text-sm font-bold">{isHi ? 'ऐप प्राथमिकताएँ' : 'App Preferences'}</div>
                        <div className={`text-xs ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>
                          {isHi ? 'भाषा, थीम व नोटिफिकेशन' : 'Language, Appearance & Notifications'}
                        </div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF]" />
                  </button>
                </div>

                <div className={`rounded-[14px] border divide-y overflow-hidden shadow-2xs ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C] divide-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC] divide-[#E0D5BC]'}`}>
                  <button
                    type="button"
                    onClick={() => setSupportModalOpen(true)}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3">
                      <Headphones className="w-5 h-5 text-[#0E5A52]" />
                      <div>
                        <div className="text-sm font-bold">{isHi ? 'मदद और सहायता' : 'Help & Support'}</div>
                        <div className={`text-xs ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>contact@apnagaonbazaar.in</div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF]" />
                  </button>

                  <button
                    type="button"
                    onClick={() => setLegalModalOpen(true)}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3">
                      <ShieldCheck className="w-5 h-5 text-[#0E5A52]" />
                      <div>
                        <div className="text-sm font-bold">{isHi ? 'नियम एवं नीतियाँ' : 'Legal & Policies'}</div>
                        <div className={`text-xs ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{isHi ? 'प्राइवेसी पॉलिसी और विक्रेता शर्तें' : 'Privacy Policy & Seller Terms'}</div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF]" />
                  </button>

                  <button
                    type="button"
                    onClick={() => setAccountSettingsOpen(true)}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3">
                      <UserCog className="w-5 h-5 text-[#0E5A52]" />
                      <div>
                        <div className="text-sm font-bold">{isHi ? 'खाता सेटिंग्स' : 'Account Settings'}</div>
                        <div className={`text-xs ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>{isHi ? 'सुरक्षा, लॉगआउट और अकाउंट डिलीट' : 'Security, Logout & Delete Account'}</div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF]" />
                  </button>

                  <button
                    type="button"
                    onClick={() => setAboutModalOpen(true)}
                    className="w-full p-3.5 flex items-center justify-between gap-3 text-left hover:bg-black/5"
                  >
                    <div className="flex items-center gap-3">
                      <Info className="w-5 h-5 text-[#0E5A52]" />
                      <div>
                        <div className="text-sm font-bold">{isHi ? 'ऐप के बारे में' : 'About Application'}</div>
                        <div className={`text-xs ${isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'}`}>Gaon Dukaan v1.0.6 • contact@apnagaonbazaar.in</div>
                      </div>
                    </div>
                    <ChevronRight className="w-4 h-4 text-[#9CA3AF]" />
                  </button>
                </div>
              </div>
            </div>
          )}
        </main>

        {/* Mobile Bottom Navigation Bar */}
        <nav className={`md:hidden fixed bottom-0 inset-x-0 z-30 border-t h-16 ${isDarkTheme ? 'bg-[#12241C] border-[#284B3C]' : 'bg-[#FFFCF5] border-[#E0D5BC]'}`}>
          <div className="max-w-5xl mx-auto h-full grid grid-cols-4">
            {[
              { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList },
              { id: 'inventory' as const, label: isHi ? 'इन्वेंट्री' : 'Inventory', Icon: Boxes },
              { id: 'ledger' as const, label: isHi ? 'बहीखाता' : 'Ledger', Icon: Wallet },
              { id: 'profile' as const, label: isHi ? 'प्रोफ़ाइल' : 'Profile', Icon: User },
            ].map((item) => {
              const active = tab === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => switchTab(item.id)}
                  className={`flex flex-col items-center justify-center gap-0.5 text-[11px] font-bold ${
                    active
                      ? isDarkTheme ? 'text-[#D49A1A]' : 'text-[#0D3829]'
                      : isDarkTheme ? 'text-[#B3C3B9]' : 'text-[#52635A]'
                  }`}
                >
                  <span className={`px-3 py-0.5 rounded-full ${active ? 'bg-[#D49A1A]/20' : ''}`}>
                    <item.Icon className="w-[20px] h-[20px]" />
                  </span>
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
        onMarkOneRead={(id) => void markSingleNotificationRead(id)}
      />

      {/* ADD / EDIT PRODUCT MODAL (Top 7 Shortcuts + Crop/Rotate + Voice + Barcode + Auto-Translate + Live Pricing) */}
      {addProdOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-3 overflow-y-auto">
          <div className="bg-white rounded-2xl max-w-2xl w-full p-5 shadow-2xl border border-[#E5E7EB] max-h-[92vh] overflow-y-auto space-y-4">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-3">
              <h3 className="text-base font-black text-[#111827]">
                {editingProduct ? (isHi ? 'प्रोडक्ट बदलें' : 'Edit Product') : isHi ? 'दुकान में प्रोडक्ट जोड़ें' : 'Add Product to Store'}
              </h3>
              <button type="button" onClick={() => setAddProdOpen(false)} className="p-1.5 rounded-lg text-[#4B5563]">
                <X className="w-5 h-5" />
              </button>
            </div>

            {!editingProduct && (
              <div className="flex flex-wrap gap-2">
                <button
                  type="button"
                  onClick={() => {
                    setAddMode('master');
                    setSelectedMaster(null);
                    window.setTimeout(() => masterSearchRef.current?.focus(), 50);
                  }}
                  className={`px-3 py-1.5 rounded-lg text-xs font-bold border flex items-center gap-1.5 ${
                    addMode === 'master' && !selectedMaster ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-[#0C8346]/8 text-[#0C8346] border-[#0C8346]/30'
                  }`}
                >
                  <Search className="w-3.5 h-3.5" />
                  {isHi ? 'कैटलॉग खोजें' : 'Search Catalog'}
                </button>
                <button
                  type="button"
                  onClick={() => setBarcodeOpen(true)}
                  className="px-3 py-1.5 rounded-lg text-xs font-bold border bg-[#0C8346]/8 text-[#0C8346] border-[#0C8346]/30 flex items-center gap-1.5"
                >
                  <QrCode className="w-3.5 h-3.5" />
                  {isHi ? 'बारकोड स्कैन' : 'Scan Barcode'}
                </button>
                <button
                  type="button"
                  onClick={() => cameraInputRef.current?.click()}
                  className="px-3 py-1.5 rounded-lg text-xs font-bold border bg-[#0C8346]/8 text-[#0C8346] border-[#0C8346]/30 flex items-center gap-1.5"
                >
                  <Camera className="w-3.5 h-3.5" />
                  {isHi ? 'कैमरा फोटो' : 'Take Photo'}
                </button>
                <button
                  type="button"
                  onClick={() => galleryInputRef.current?.click()}
                  className="px-3 py-1.5 rounded-lg text-xs font-bold border bg-[#0C8346]/8 text-[#0C8346] border-[#0C8346]/30 flex items-center gap-1.5"
                >
                  <Upload className="w-3.5 h-3.5" />
                  {isHi ? 'गैलरी फोटो' : 'Upload Gallery'}
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setVoiceTarget('modal');
                    setVoiceOpen(true);
                  }}
                  className="px-3 py-1.5 rounded-lg text-xs font-bold border bg-[#0C8346]/8 text-[#0C8346] border-[#0C8346]/30 flex items-center gap-1.5"
                >
                  <Mic className="w-3.5 h-3.5" />
                  {isHi ? 'बोलकर खोजें' : 'Voice Search'}
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setSelectedMaster(null);
                    setAddMode('custom');
                  }}
                  className={`px-3 py-1.5 rounded-lg text-xs font-bold border flex items-center gap-1.5 ${
                    addMode === 'custom' && !selectedMaster ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-[#0C8346]/8 text-[#0C8346] border-[#0C8346]/30'
                  }`}
                >
                  <Plus className="w-3.5 h-3.5" />
                  {isHi ? 'नया जोड़ें' : 'Add Manually'}
                </button>
                {products.length > 0 && (
                  <button
                    type="button"
                    onClick={() => setShowRecentQuick((r) => !r)}
                    className={`px-3 py-1.5 rounded-lg text-xs font-bold border flex items-center gap-1.5 ${
                      showRecentQuick ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-[#0C8346]/8 text-[#0C8346] border-[#0C8346]/30'
                    }`}
                  >
                    <History className="w-3.5 h-3.5" />
                    {isHi ? `हाल के (${Math.min(5, products.length)})` : `Recently Added (${Math.min(5, products.length)})`}
                  </button>
                )}
              </div>
            )}

            {showRecentQuick && !editingProduct && products.length > 0 && (
              <div className="p-3 rounded-xl bg-slate-50 border border-[#E5E7EB] space-y-1.5">
                <div className="text-[11px] font-bold text-[#4B5563]">{isHi ? 'हाल के प्रोडक्ट (टैप करके बदलें)' : 'Recent Store Products (Click to Edit)'}</div>
                {[...products].reverse().slice(0, 5).map((p) => (
                  <button
                    key={p.id}
                    type="button"
                    onClick={() => {
                      setShowRecentQuick(false);
                      void openAddProductModal({ editItem: p });
                    }}
                    className="w-full text-left p-2 rounded-lg bg-white border border-[#E5E7EB] hover:bg-emerald-50 flex items-center justify-between text-xs"
                  >
                    <span className="font-bold">{isHi ? p.name_hi : p.name_en} ({p.unit})</span>
                    <span className="text-[#0C8346] font-extrabold">{formatInr(p.vendor_price ?? p.price)}</span>
                  </button>
                ))}
              </div>
            )}

            {duplicateBanner && (
              <div className="p-2.5 rounded-xl bg-blue-50 border border-blue-200 text-xs font-semibold text-blue-900">
                {duplicateBanner}
              </div>
            )}

            <form onSubmit={handleSaveProductSubmit} className="space-y-3">
              {addMode === 'master' && !selectedMaster && !editingProduct && (
                <div className="space-y-2">
                  <input
                    ref={masterSearchRef}
                    type="text"
                    value={masterSearch}
                    onChange={(e) => {
                      setMasterSearch(e.target.value);
                      void loadMasterCatalog(e.target.value);
                    }}
                    placeholder={isHi ? 'लिखें: आलू, aalu, mirchi, tel, Colgate, barcode...' : 'Search onion, aalu, mirch, tel, Maggi, barcode...'}
                    className="w-full px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                  />
                  <div className="max-h-52 overflow-y-auto border border-[#E5E7EB] rounded-xl divide-y divide-[#E5E7EB]">
                    {filteredMaster.slice(0, 20).map((m) => (
                      <button
                        key={m.id}
                        type="button"
                        onClick={() => selectMasterItem(m)}
                        className="w-full text-left px-3 py-2.5 text-xs flex items-center gap-2.5 hover:bg-slate-50"
                      >
                        <ProductThumbnail src={m.thumbnail_url || m.image_url} alt={m.name_en} className="w-9 h-9 rounded shrink-0" />
                        <div className="flex-1 min-w-0">
                          <div className="font-bold truncate">{isHi ? m.name_hi : m.name_en}</div>
                          <div className="text-[11px] text-[#4B5563] truncate">
                            {[m.brand, m.category, m.brand ? m.default_unit : ''].filter(Boolean).join(' • ')}
                          </div>
                        </div>
                        <Plus className="w-4 h-4 text-[#0C8346] shrink-0" />
                      </button>
                    ))}
                  </div>
                </div>
              )}

              {(editingProduct || selectedMaster || addMode === 'custom') && (
                <>
                  <div className="p-3 rounded-xl bg-slate-50 border border-[#E5E7EB] space-y-2">
                    <div className="flex items-center gap-3">
                      <ProductThumbnail src={prodForm.image_url} alt={prodForm.name_en || 'Product'} className="w-16 h-16 rounded-xl shrink-0" />
                      <div className="flex-1 space-y-1.5">
                        <div className="text-xs font-bold text-[#111827]">
                          {prodForm.image_url ? (isHi ? 'प्रोडक्ट फोटो तैयार है ✓' : 'Product photo ready ✓') : isHi ? 'प्रोडक्ट फोटो डालें (क्रॉप/रोटेट विकल्प सहित)' : 'Upload product photo (Crop & Rotate)'}
                        </div>
                        <div className="flex flex-wrap gap-2">
                          <button
                            type="button"
                            onClick={() => {
                              setCropTargetMode('product');
                              cameraInputRef.current?.click();
                            }}
                            className="px-2.5 py-1 rounded-lg border border-[#E5E7EB] bg-white text-xs font-bold flex items-center gap-1"
                          >
                            <Camera className="w-3.5 h-3.5 text-[#0C8346]" />
                            {isHi ? 'कैमरा' : 'Camera'}
                          </button>
                          <button
                            type="button"
                            onClick={() => {
                              setCropTargetMode('product');
                              galleryInputRef.current?.click();
                            }}
                            className="px-2.5 py-1 rounded-lg border border-[#E5E7EB] bg-white text-xs font-bold flex items-center gap-1"
                          >
                            <Upload className="w-3.5 h-3.5 text-[#0C8346]" />
                            {isHi ? 'गैलरी' : 'Gallery'}
                          </button>
                          {prodForm.image_url && (
                            <button
                              type="button"
                              onClick={() => {
                                setCropTargetMode('productGallery');
                                galleryInputRef.current?.click();
                              }}
                              className="px-2.5 py-1 rounded-lg border border-[#0C8346]/40 bg-emerald-50 text-[#0C8346] text-xs font-bold flex items-center gap-1"
                            >
                              <Plus className="w-3.5 h-3.5" />
                              {isHi ? 'अतिरिक्त फोटो' : 'More Photo'}
                            </button>
                          )}
                        </div>
                      </div>
                      {selectedMaster && (
                        <button type="button" onClick={() => setSelectedMaster(null)} className="text-xs font-bold text-[#0C8346] underline">
                          {isHi ? 'बदलें' : 'Change'}
                        </button>
                      )}
                    </div>
                    {galleryUrls.length > 0 && (
                      <div className="flex flex-wrap gap-2 pt-1">
                        {galleryUrls.map((gUrl, gIdx) => (
                          <div key={`${gUrl}-${gIdx}`} className="relative">
                            <ProductThumbnail src={gUrl} alt={`Gallery ${gIdx + 1}`} className="w-11 h-11 rounded-lg border" />
                            <button
                              type="button"
                              onClick={() => setGalleryUrls((prev) => prev.filter((_, idx) => idx !== gIdx))}
                              className="absolute -top-1.5 -right-1.5 w-4 h-4 rounded-full bg-red-600 text-white text-[10px] flex items-center justify-center font-bold"
                            >
                              ×
                            </button>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>

                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                    <div>
                      <label className="block text-[11px] font-bold text-[#4B5563] mb-1">
                        {isHi ? 'नाम (English - किसी एक में लिखें)' : 'Product Name (English)'}
                      </label>
                      <input
                        type="text"
                        readOnly={Boolean(selectedMaster)}
                        value={prodForm.name_en}
                        onChange={(e) => {
                          const v = e.target.value;
                          setManualEnEdited(v.trim().length > 0);
                          setProdForm((p) => ({ ...p, name_en: v }));
                          if (!selectedMaster) scheduleAutoTranslate(v, 'en');
                        }}
                        placeholder="e.g. Mustard Oil"
                        className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                      />
                    </div>
                    <div>
                      <label className="block text-[11px] font-bold text-[#4B5563] mb-1 flex justify-between">
                        <span>{isHi ? 'नाम (हिंदी)' : 'Product Name (Hindi)'}</span>
                        {translatingName && <span className="text-[#0C8346]">translating...</span>}
                      </label>
                      <input
                        type="text"
                        readOnly={Boolean(selectedMaster)}
                        value={prodForm.name_hi}
                        onChange={(e) => {
                          const v = e.target.value;
                          setManualHiEdited(v.trim().length > 0);
                          setProdForm((p) => ({ ...p, name_hi: v }));
                          if (!selectedMaster) scheduleAutoTranslate(v, 'hi');
                        }}
                        placeholder="जैसे: सरसों का तेल"
                        className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                      />
                    </div>
                  </div>

                  <div className="grid grid-cols-1 sm:grid-cols-3 gap-2">
                    <div>
                      <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'श्रेणी *' : 'Category *'}</label>
                      <select
                        value={prodForm.category}
                        onChange={(e) => setProdForm({ ...prodForm, category: e.target.value })}
                        className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-bold bg-white"
                      >
                        {(categories.length > 0
                          ? categories.map((c) => ({ id: c.id, label: isHi ? c.name_hi : c.name_en }))
                          : VENDOR_CATEGORIES.map((c) => ({ id: c.id, label: isHi ? c.hi : c.en }))
                        ).map((c) => (
                          <option key={c.id} value={c.id}>{c.label}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'ब्रांड (वैकल्पिक)' : 'Brand (Optional)'}</label>
                      <input
                        type="text"
                        value={prodForm.brand}
                        onChange={(e) => setProdForm({ ...prodForm, brand: e.target.value })}
                        className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                      />
                    </div>
                    <div>
                      <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'बारकोड / SKU' : 'Barcode / SKU'}</label>
                      <input
                        type="text"
                        value={prodForm.sku_barcode}
                        onChange={(e) => setProdForm({ ...prodForm, sku_barcode: e.target.value })}
                        className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                      />
                    </div>
                  </div>

                  {/* Quantity & Unit Selector */}
                  <div className="space-y-1.5">
                    <label className="block text-[11px] font-bold text-[#4B5563]">{isHi ? 'मात्रा व इकाई (Unit) *' : 'Quantity / Unit *'}</label>
                    <div className="flex flex-wrap gap-1.5">
                      {(selectedMaster?.permitted_variants && selectedMaster.permitted_variants.length > 1
                        ? selectedMaster.permitted_variants
                        : QUICK_PACK_CHIPS
                      ).map((pack) => (
                        <button
                          key={pack}
                          type="button"
                          onClick={() => setProdForm((p) => ({ ...p, unit: pack }))}
                          className={`px-2.5 py-1 rounded-full text-[11px] font-bold border ${
                            prodForm.unit === pack ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-white text-[#4B5563] border-[#E5E7EB]'
                          }`}
                        >
                          {pack}
                        </button>
                      ))}
                    </div>
                    <div className="grid grid-cols-3 gap-2">
                      <input
                        type="number"
                        step="any"
                        placeholder={isHi ? 'मात्रा (जैसे 500)' : 'Qty (e.g. 500)'}
                        value={unitQtyInput}
                        onChange={(e) => {
                          const q = e.target.value;
                          setUnitQtyInput(q);
                          if (q.trim()) setProdForm((p) => ({ ...p, unit: `${q.trim()} ${unitTypeSelect}` }));
                        }}
                        className="px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                      />
                      <select
                        value={unitTypeSelect}
                        onChange={(e) => {
                          const u = e.target.value;
                          setUnitTypeSelect(u);
                          if (unitQtyInput.trim()) setProdForm((p) => ({ ...p, unit: `${unitQtyInput.trim()} ${u}` }));
                        }}
                        className="px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-bold bg-white"
                      >
                        {UNIT_TYPES.map((u) => (
                          <option key={u} value={u}>{u}</option>
                        ))}
                      </select>
                      <input
                        type="text"
                        required
                        placeholder="Final unit *"
                        value={prodForm.unit}
                        onChange={(e) => setProdForm({ ...prodForm, unit: e.target.value })}
                        className="px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-bold"
                      />
                    </div>
                  </div>

                  {/* Price, MRP (driven by category mrp_mode — no toggle) & Stock */}
                  <div className={`grid gap-2 ${effectiveMrpMode === 'hidden' ? 'grid-cols-2' : 'grid-cols-3'}`}>
                    {effectiveMrpMode === 'required' && (
                      <div>
                        <label className="block text-[11px] font-bold text-[#4B5563] mb-1">
                          {isHi ? 'छपी MRP (₹) *' : 'Printed MRP (₹) *'}
                        </label>
                        <input
                          type="number"
                          required
                          step="0.5"
                          value={prodForm.mrp}
                          onChange={(e) => {
                            const v = e.target.value;
                            setProdForm((prev) => ({
                              ...prev,
                              mrp: v,
                              vendor_price: !editingProduct && (!prev.vendor_price || prev.vendor_price === prev.mrp) ? v : prev.vendor_price,
                            }));
                          }}
                          className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                        />
                      </div>
                    )}
                    <div>
                      <label className="block text-[11px] font-bold text-[#4B5563] mb-1">
                        {effectiveMrpMode === 'hidden'
                          ? isHi ? 'आपकी कीमत (₹) *' : 'Your Price (₹) *'
                          : isHi ? 'आपका बिक्री मूल्य (₹) *' : 'Your Selling Price (₹) *'}
                      </label>
                      <input
                        type="number"
                        required
                        step="0.5"
                        value={prodForm.vendor_price}
                        onChange={(e) => setProdForm({ ...prodForm, vendor_price: e.target.value })}
                        className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-bold"
                      />
                    </div>
                    {effectiveMrpMode === 'optional' && (
                      <div>
                        <label className="block text-[11px] font-bold text-[#4B5563] mb-1">
                          {isHi ? 'MRP (वैकल्पिक)' : 'MRP (Optional)'}
                        </label>
                        <input
                          type="number"
                          step="0.5"
                          value={prodForm.mrp}
                          onChange={(e) => setProdForm({ ...prodForm, mrp: e.target.value })}
                          className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                        />
                      </div>
                    )}
                    <div>
                      <label className="block text-[11px] font-bold text-[#4B5563] mb-1">{isHi ? 'स्टॉक संख्या *' : 'Stock Qty *'}</label>
                      <input
                        type="number"
                        required
                        min={0}
                        value={prodForm.stock_quantity}
                        onChange={(e) => setProdForm({ ...prodForm, stock_quantity: e.target.value })}
                        className="w-full px-2.5 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-bold"
                      />
                    </div>
                  </div>

                  <div className="flex items-center gap-1.5">
                    <span className="text-[11px] font-semibold text-[#4B5563]">{isHi ? 'जल्दी स्टॉक:' : 'Quick stock:'}</span>
                    {[5, 10, 20, 50].map((q) => (
                      <button
                        key={q}
                        type="button"
                        onClick={() => setProdForm((p) => ({ ...p, stock_quantity: String(q) }))}
                        className="px-2 py-0.5 rounded border border-[#E5E7EB] text-[11px] font-bold hover:bg-slate-50"
                      >
                        {q}
                      </button>
                    ))}
                  </div>

                  {/* Category-Specific Dynamic Details (Food, Fashion/Footwear, Mobiles/Laptops/Electronics, Beauty) */}
                  {(() => {
                    const ck = _canonVendorCat(prodForm.category);
                    const isFood = ['food', 'preparedfood', 'restaurant', 'restaurants', 'foodandrestaurants'].includes(ck);
                    const isFashion = ['fashion', 'clothing', 'fashionandclothing', 'footwear', 'shoes'].includes(ck);
                    const isElec = ['mobiles', 'smartphones', 'laptops', 'electronics', 'mobileaccessories', 'homeappliances', 'electrical'].includes(ck);
                    const isBeauty = ['beauty', 'beautyproducts', 'beautyandpersonalcare'].includes(ck);
                    if (!isFood && !isFashion && !isElec && !isBeauty) return null;
                    return (
                      <div className="p-3 rounded-xl bg-slate-50 border border-[#0C8346]/25 space-y-2.5 text-xs">
                        <div className="flex items-center justify-between font-extrabold text-[#111827]">
                          <span>
                            {isFood
                              ? (isHi ? 'ताज़ा भोजन व एड-ऑन विवरण' : 'Prepared Food Menu & Add-ons')
                              : isFashion
                                ? (isHi ? 'साइज, रंग व कपड़ा विवरण' : 'Sizes, Colours & Material')
                                : isElec
                                  ? (isHi ? 'तकनीकी विवरण, वॉरंटी व IMEI ट्रैकिंग' : 'Specs, Warranty & IMEI/Serial')
                                  : (isHi ? 'ब्यूटी व उपयोग विवरण' : 'Beauty & Usage Details')}
                          </span>
                          {activeCatRule && (
                            <span className="text-[10px] px-2 py-0.5 rounded bg-emerald-50 text-[#0C8346]">
                              {activeCatRule.return_window_hours}h Return
                            </span>
                          )}
                        </div>

                        {isFood && (
                          <div className="space-y-2">
                            <div className="flex flex-wrap gap-1.5">
                              {['Veg', 'Non-Veg', 'Egg'].map((d) => (
                                <button
                                  key={d}
                                  type="button"
                                  onClick={() => setProdForm((p) => ({ ...p, dietary: d }))}
                                  className={`px-2.5 py-1 rounded-full border text-[11px] font-bold ${
                                    prodForm.dietary === d ? 'bg-[#0C8346] text-white border-[#0C8346]' : 'bg-white text-[#4B5563] border-[#E5E7EB]'
                                  }`}
                                >
                                  {d}
                                </button>
                              ))}
                            </div>
                            <div className="grid grid-cols-2 gap-2">
                              <input
                                type="number"
                                placeholder={isHi ? 'तैयारी समय (मिनट)' : 'Prep mins (e.g. 20)'}
                                value={prodForm.prep_minutes}
                                onChange={(e) => setProdForm((p) => ({ ...p, prep_minutes: e.target.value }))}
                                className="px-2.5 py-1.5 rounded-lg border border-[#E5E7EB] bg-white text-xs"
                              />
                              <input
                                type="text"
                                placeholder={isHi ? 'एलर्जी / नोट (वैकल्पिक)' : 'Allergens (Optional)'}
                                value={prodForm.allergens}
                                onChange={(e) => setProdForm((p) => ({ ...p, allergens: e.target.value }))}
                                className="px-2.5 py-1.5 rounded-lg border border-[#E5E7EB] bg-white text-xs"
                              />
                            </div>
                            <div className="space-y-1">
                              <div className="flex items-center justify-between">
                                <span className="text-[11px] font-bold text-[#4B5563]">{isHi ? 'एड-ऑन (वैकल्पिक)' : 'Food Add-ons (Optional)'}</span>
                                <button
                                  type="button"
                                  onClick={() => setAddonsList((prev) => [...prev, { name: '', vendor_price: '' }])}
                                  className="text-[11px] font-bold text-[#0C8346] hover:underline"
                                >
                                  + {isHi ? 'एड-ऑन जोड़ें' : 'Add Add-on'}
                                </button>
                              </div>
                              {addonsList.map((ad, idx) => (
                                <div key={idx} className="grid grid-cols-5 gap-1.5 items-center">
                                  <input
                                    type="text"
                                    placeholder={isHi ? 'नाम (Extra Cheese)' : 'Name'}
                                    value={ad.name}
                                    onChange={(e) => setAddonsList((p) => p.map((x, i) => (i === idx ? { ...x, name: e.target.value } : x)))}
                                    className="col-span-3 px-2 py-1.5 rounded-lg border bg-white text-xs"
                                  />
                                  <input
                                    type="number"
                                    placeholder="₹"
                                    value={ad.vendor_price}
                                    onChange={(e) => setAddonsList((p) => p.map((x, i) => (i === idx ? { ...x, vendor_price: e.target.value } : x)))}
                                    className="px-2 py-1.5 rounded-lg border bg-white text-xs"
                                  />
                                  <button
                                    type="button"
                                    onClick={() => setAddonsList((p) => p.filter((_, i) => i !== idx))}
                                    className="text-red-600 text-xs font-bold"
                                  >
                                    ×
                                  </button>
                                </div>
                              ))}
                            </div>
                          </div>
                        )}

                        {isFashion && (
                          <div className="grid grid-cols-2 gap-2">
                            <input
                              type="text"
                              placeholder={isHi ? 'कपड़ा / मटेरियल (Cotton/Mesh)' : 'Fabric / Material'}
                              value={prodForm.fabric}
                              onChange={(e) => setProdForm((p) => ({ ...p, fabric: e.target.value }))}
                              className="px-2.5 py-1.5 rounded-lg border bg-white text-xs"
                            />
                            <input
                              type="text"
                              placeholder={isHi ? 'फिट / अवसर (Casual/Regular)' : 'Fit / Occasion'}
                              value={prodForm.fit}
                              onChange={(e) => setProdForm((p) => ({ ...p, fit: e.target.value }))}
                              className="px-2.5 py-1.5 rounded-lg border bg-white text-xs"
                            />
                          </div>
                        )}

                        {isElec && (
                          <div className="space-y-2">
                            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2">
                              <input type="text" placeholder="RAM / Memory" value={prodForm.ram} onChange={(e) => setProdForm((p) => ({ ...p, ram: e.target.value }))} className="px-2.5 py-1.5 rounded-lg border bg-white text-xs" />
                              <input type="text" placeholder="Storage / Capacity" value={prodForm.storage} onChange={(e) => setProdForm((p) => ({ ...p, storage: e.target.value }))} className="px-2.5 py-1.5 rounded-lg border bg-white text-xs" />
                              <input type="text" placeholder="Processor / Model" value={prodForm.processor} onChange={(e) => setProdForm((p) => ({ ...p, processor: e.target.value }))} className="px-2.5 py-1.5 rounded-lg border bg-white text-xs" />
                              <input type="text" placeholder="Display / Screen" value={prodForm.screen_size} onChange={(e) => setProdForm((p) => ({ ...p, screen_size: e.target.value }))} className="px-2.5 py-1.5 rounded-lg border bg-white text-xs" />
                              <input type="text" placeholder="Battery (mAh)" value={prodForm.battery} onChange={(e) => setProdForm((p) => ({ ...p, battery: e.target.value }))} className="px-2.5 py-1.5 rounded-lg border bg-white text-xs" />
                              <input type="text" placeholder="Wattage / Port" value={prodForm.wattage} onChange={(e) => setProdForm((p) => ({ ...p, wattage: e.target.value }))} className="px-2.5 py-1.5 rounded-lg border bg-white text-xs" />
                            </div>
                            <input
                              type="text"
                              placeholder={isHi ? 'बॉक्स में सामग्री (In the box)' : 'In the Box'}
                              value={prodForm.box_contents}
                              onChange={(e) => setProdForm((p) => ({ ...p, box_contents: e.target.value }))}
                              className="w-full px-2.5 py-1.5 rounded-lg border bg-white text-xs"
                            />
                            <input
                              type="text"
                              placeholder={isHi ? 'ब्रांड वॉरंटी (उदा. 1 Year Warranty)' : 'Brand Warranty (e.g. 1 Year Warranty)'}
                              value={prodForm.warranty_info}
                              onChange={(e) => setProdForm((p) => ({ ...p, warranty_info: e.target.value }))}
                              className="w-full px-2.5 py-1.5 rounded-lg border bg-white text-xs"
                            />
                            <label className="flex items-center gap-2 text-[11px] font-bold text-[#111827] cursor-pointer">
                              <input
                                type="checkbox"
                                checked={prodForm.requires_serial_tracking}
                                onChange={(e) => setProdForm((p) => ({ ...p, requires_serial_tracking: e.target.checked }))}
                              />
                              {isHi ? 'पैकिंग के समय IMEI / सीरियल नंबर दर्ज करना आवश्यक है' : 'Capture IMEI / Serial Number when packing'}
                            </label>
                          </div>
                        )}

                        {isBeauty && (
                          <input
                            type="text"
                            placeholder={isHi ? 'त्वचा / बालों का प्रकार व मुख्य सामग्री' : 'Skin / Hair Type & Key Ingredients'}
                            value={prodForm.skin_hair_type}
                            onChange={(e) => setProdForm((p) => ({ ...p, skin_hair_type: e.target.value }))}
                            className="w-full px-2.5 py-1.5 rounded-lg border bg-white text-xs"
                          />
                        )}

                        {(isFashion || isElec || isFood) && (
                          <div className="space-y-1.5 pt-1 border-t border-[#E5E7EB]">
                            <div className="flex items-center justify-between">
                              <span className="text-[11px] font-bold text-[#4B5563]">
                                {isFood ? (isHi ? 'पोर्शन वेरिएंट (Half / Full)' : 'Portion Variants') : (isHi ? 'वेरिएंट व अलग स्टॉक (Size / RAM / Colour)' : 'Variants & Per-Option Stock')}
                              </span>
                              <button
                                type="button"
                                onClick={() =>
                                  setVariantsList((prev) => [
                                    ...prev,
                                    {
                                      label: '',
                                      size: '',
                                      colour: '',
                                      ram: '',
                                      storage: '',
                                      portion: '',
                                      vendor_price: prodForm.vendor_price || '',
                                      mrp: prodForm.mrp || '',
                                      stock_quantity: '5',
                                      image_url: '',
                                    },
                                  ])
                                }
                                className="text-[11px] font-bold text-[#0C8346] hover:underline"
                              >
                                + {isHi ? 'वेरिएंट जोड़ें' : 'Add Variant'}
                              </button>
                            </div>
                            {variantsList.map((vr, idx) => (
                              <div key={idx} className="p-2 rounded-lg bg-white border border-[#E5E7EB] space-y-1.5">
                                <div className="flex gap-1.5 items-center">
                                  {isFashion && (
                                    <>
                                      <input
                                        type="text"
                                        placeholder="Size (M/9)"
                                        value={vr.size}
                                        onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, size: e.target.value } : x)))}
                                        className="flex-1 px-2 py-1 rounded border text-xs"
                                      />
                                      <input
                                        type="text"
                                        placeholder="Colour"
                                        value={vr.colour}
                                        onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, colour: e.target.value } : x)))}
                                        className="flex-1 px-2 py-1 rounded border text-xs"
                                      />
                                    </>
                                  )}
                                  {isElec && (
                                    <>
                                      <input
                                        type="text"
                                        placeholder="RAM"
                                        value={vr.ram}
                                        onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, ram: e.target.value } : x)))}
                                        className="flex-1 px-2 py-1 rounded border text-xs"
                                      />
                                      <input
                                        type="text"
                                        placeholder="Storage"
                                        value={vr.storage}
                                        onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, storage: e.target.value } : x)))}
                                        className="flex-1 px-2 py-1 rounded border text-xs"
                                      />
                                    </>
                                  )}
                                  {isFood && (
                                    <input
                                      type="text"
                                      placeholder="Portion (Half/Full)"
                                      value={vr.portion}
                                      onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, portion: e.target.value } : x)))}
                                      className="flex-1 px-2 py-1 rounded border text-xs"
                                    />
                                  )}
                                  <button
                                    type="button"
                                    onClick={() => setVariantsList((p) => p.filter((_, i) => i !== idx))}
                                    className="px-1.5 text-red-600 font-bold"
                                  >
                                    ×
                                  </button>
                                </div>
                                <div className="grid grid-cols-3 gap-1.5">
                                  <input
                                    type="number"
                                    placeholder="Price ₹"
                                    value={vr.vendor_price}
                                    onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, vendor_price: e.target.value } : x)))}
                                    className="px-2 py-1 rounded border text-xs"
                                  />
                                  <input
                                    type="number"
                                    placeholder="MRP ₹"
                                    value={vr.mrp}
                                    onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, mrp: e.target.value } : x)))}
                                    className="px-2 py-1 rounded border text-xs"
                                  />
                                  <input
                                    type="number"
                                    placeholder="Stock"
                                    value={vr.stock_quantity}
                                    onChange={(e) => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, stock_quantity: e.target.value } : x)))}
                                    className="px-2 py-1 rounded border text-xs"
                                  />
                                </div>
                                <div className="mt-1.5 flex items-center gap-2">
                                  {vr.image_url ? (
                                    <ProductThumbnail src={vr.image_url} alt={vr.label || 'Variant'} className="w-8 h-8 rounded object-cover border shrink-0" />
                                  ) : (
                                    <div className="w-8 h-8 rounded border border-dashed border-stone-300 bg-white flex items-center justify-center text-[10px] text-stone-400 shrink-0">
                                      IMG
                                    </div>
                                  )}
                                  <label className="px-2 py-1 rounded border border-stone-300 bg-white hover:bg-stone-50 text-[11px] font-medium text-stone-700 cursor-pointer inline-flex items-center gap-1">
                                    <Camera className="w-3 h-3" />
                                    {vr.image_url ? (lang === 'hi' ? 'फोटो बदलें' : 'Change photo') : (lang === 'hi' ? 'वेरिएंट फोटो' : 'Variant photo')}
                                    <input
                                      type="file"
                                      accept="image/*"
                                      className="hidden"
                                      onChange={(e) => {
                                        const f = e.target.files?.[0];
                                        if (f) {
                                          setCropVariantIdx(idx);
                                          setCropTargetMode('variant');
                                          setCropFile(f);
                                        }
                                        e.target.value = '';
                                      }}
                                    />
                                  </label>
                                  {vr.image_url && (
                                    <button
                                      type="button"
                                      onClick={() => setVariantsList((p) => p.map((x, i) => (i === idx ? { ...x, image_url: '' } : x)))}
                                      className="px-2 py-1 rounded border border-rose-200 text-[11px] text-rose-600 hover:bg-rose-50 inline-flex items-center gap-0.5"
                                    >
                                      <X className="w-3 h-3" />
                                      {lang === 'hi' ? 'हटाएं' : 'Clear'}
                                    </button>
                                  )}
                                </div>
                              </div>
                            ))}
                          </div>
                        )}
                      </div>
                    );
                  })()}

                  <div className="flex flex-wrap gap-2 pt-2">
                    <button
                      type="submit"
                      disabled={savingProd}
                      className="flex-1 py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-extrabold disabled:opacity-50"
                    >
                      {savingProd ? (isHi ? 'सहेज रहे हैं...' : 'Saving...') : editingProduct ? (isHi ? 'बदलाव सहेजें' : 'Save Changes') : isHi ? 'दुकान में जोड़ें' : 'Save Product'}
                    </button>
                    {editingProduct && (
                      <button
                        type="button"
                        onClick={() => void handleDeleteProduct(editingProduct)}
                        className="px-4 py-3 rounded-[10px] border border-red-200 text-[#DC2626] hover:bg-red-50 text-xs font-extrabold"
                      >
                        {isHi ? 'हटाएँ' : 'Delete'}
                      </button>
                    )}
                  </div>
                </>
              )}
            </form>
          </div>
        </div>
      )}

      {/* Crop & Rotate Dialog */}
      <VendorCropRotateModal
        file={cropFile}
        lang={lang}
        onCancel={() => setCropFile(null)}
        onConfirm={async (payload) => {
          const res = await apiFetch<{ image_url: string }>('vendor', '/vendor/products/upload-image', {
            method: 'POST',
            body: JSON.stringify(payload),
          });
          if (cropTargetMode === 'storeBanner') {
            setShopBannerInput(res.image_url);
          } else if (cropTargetMode === 'variant' && cropVariantIdx !== null) {
            const targetIdx = cropVariantIdx;
            setVariantsList((prev) => prev.map((v, i) => (i === targetIdx ? { ...v, image_url: res.image_url } : v)));
            setCropVariantIdx(null);
          } else if (cropTargetMode === 'productGallery' && prodForm.image_url.trim()) {
            setGalleryUrls((prev) => (prev.includes(res.image_url) ? prev : [...prev, res.image_url]));
          } else {
            setProdForm((p) => ({ ...p, image_url: res.image_url }));
          }
          setCropFile(null);
          showToast(isHi ? 'फ़ोटो अपलोड हो गई ✓' : 'Photo uploaded & optimized ✓');
        }}
      />

      {/* Voice Search Modal */}
      <VendorVoiceSearchModal
        open={voiceOpen}
        lang={lang}
        onClose={() => setVoiceOpen(false)}
        onResult={(res) => {
          if (voiceTarget === 'inventory') {
            setProdSearch(res.productQuery);
          } else {
            setMasterSearch(res.productQuery);
            void loadMasterCatalog(res.productQuery);
            if (res.suggestedUnit) {
              setProdForm((p) => ({ ...p, unit: res.suggestedUnit! }));
            }
          }
        }}
      />

      {/* Barcode Scanner Modal */}
      <VendorBarcodeScannerModal
        open={barcodeOpen}
        lang={lang}
        onClose={() => setBarcodeOpen(false)}
        onDetected={(code) => void handleBarcodeLookup(code)}
      />

      {/* Choose Language Radio Modal */}
      <VendorChooseLanguageModal
        open={langModalOpen}
        currentLang={lang}
        onClose={() => setLangModalOpen(false)}
        onSave={(chosen) => void applyNewLanguage(chosen)}
      />

      {/* 1. My Profile Modal */}
      {profileEditOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3">
            <div className="flex justify-between items-center border-b pb-2">
              <h3 className="font-extrabold text-sm">{isHi ? 'मेरी प्रोफ़ाइल बदलें' : 'Edit My Profile'}</h3>
              <button type="button" onClick={() => setProfileEditOpen(false)}><X className="w-5 h-5" /></button>
            </div>
            <input type="text" value={ownerNameInput} onChange={(e) => setOwnerNameInput(e.target.value)} placeholder={isHi ? 'दुकान मालिक का नाम' : 'Owner Full Name'} className="w-full px-3 py-2 rounded-xl border text-xs font-semibold" />
            <input type="email" value={ownerEmailInput} onChange={(e) => setOwnerEmailInput(e.target.value)} placeholder={isHi ? 'ईमेल (वैकल्पिक)' : 'Email (Optional)'} className="w-full px-3 py-2 rounded-xl border text-xs font-semibold" />
            <button
              type="button"
              onClick={async () => {
                try {
                  await apiFetch('vendor', '/auth/me', { method: 'PATCH', body: JSON.stringify({ name: ownerNameInput.trim(), email: ownerEmailInput.trim() || undefined }) });
                  await apiFetch('vendor', '/stores/me/profile', { method: 'PATCH', body: JSON.stringify({ owner_name: ownerNameInput.trim() }) });
                  setProfileEditOpen(false);
                  void refreshVendorState(true);
                  showToast(isHi ? 'प्रोफ़ाइल सहेजी गई ✓' : 'Profile updated ✓');
                } catch (err) {
                  showToast(err instanceof Error ? err.message : 'Update failed');
                }
              }}
              className="w-full py-2.5 rounded-xl bg-[#0C8346] text-white text-xs font-extrabold"
            >
              {isHi ? 'सहेजें' : 'Save Profile'}
            </button>
          </div>
        </div>
      )}

      {/* 2. Store Details Modal */}
      {storeEditOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3">
            <div className="flex justify-between items-center border-b pb-2">
              <h3 className="font-extrabold text-sm">{isHi ? 'दुकान का विवरण' : 'Store Details'}</h3>
              <button type="button" onClick={() => setStoreEditOpen(false)}><X className="w-5 h-5" /></button>
            </div>
            <div className="flex items-center gap-3 p-2.5 rounded-xl bg-slate-50 border">
              <ProductThumbnail src={shopBannerInput} alt={shopNameInput} className="w-14 h-14 rounded-lg shrink-0" />
              <label className="text-xs font-bold text-[#0C8346] cursor-pointer underline">
                {isHi ? 'दुकान की फोटो चुनें (वैकल्पिक)' : 'Upload Store Photo (Optional)'}
                <input
                  type="file"
                  accept="image/*"
                  className="hidden"
                  onChange={(e) => {
                    const f = e.target.files?.[0];
                    if (f) {
                      setCropTargetMode('storeBanner');
                      setCropFile(f);
                    }
                  }}
                />
              </label>
            </div>
            <input type="text" value={shopNameInput} onChange={(e) => setShopNameInput(e.target.value)} placeholder={isHi ? 'दुकान का नाम *' : 'Shop Name *'} className="w-full px-3 py-2 rounded-xl border text-xs font-semibold" />
            <select
              value={shopCatInput}
              onChange={(e) => {
                const v = e.target.value;
                setShopCatInput(v);
                if (v.toLowerCase() === 'food') setStoreSupportsFood(true);
              }}
              className="w-full px-3 py-2 rounded-xl border text-xs font-bold bg-white"
            >
              {VENDOR_CATEGORIES.map((c) => <option key={c.id} value={c.id}>{isHi ? c.hi : c.en}</option>)}
            </select>
            <label className="flex items-center gap-2 text-xs font-bold text-[#111827] cursor-pointer pt-1">
              <input
                type="checkbox"
                checked={storeSupportsFood}
                onChange={(e) => setStoreSupportsFood(e.target.checked)}
              />
              {isHi ? 'ताज़ा भोजन / रेस्तरां मेन्यू सक्षम करें' : 'Serve Prepared Food / Restaurant Menu'}
            </label>
            {(storeSupportsFood || shopCatInput.toLowerCase() === 'food') && (
              <div className="grid grid-cols-2 gap-2">
                <input
                  type="number"
                  placeholder={isHi ? 'तैयारी समय (मिनट)' : 'Prep Time (mins)'}
                  value={storePrepMins}
                  onChange={(e) => setStorePrepMins(e.target.value)}
                  className="px-3 py-2 rounded-xl border text-xs font-semibold"
                />
                <input
                  type="text"
                  placeholder={isHi ? 'FSSAI नंबर (वैकल्पिक)' : 'FSSAI License (Optional)'}
                  value={storeFssai}
                  onChange={(e) => setStoreFssai(e.target.value)}
                  className="px-3 py-2 rounded-xl border text-xs font-semibold"
                />
              </div>
            )}
            <div className="grid grid-cols-2 gap-2 pt-1">
              <div>
                <label className="text-[11px] font-bold block mb-1">{isHi ? 'खुलने का समय' : 'Opening Time'}</label>
                <input type="text" value={openTimeInput} onChange={(e) => setOpenTimeInput(e.target.value)} className="w-full px-3 py-2 rounded-xl border text-xs font-semibold" />
              </div>
              <div>
                <label className="text-[11px] font-bold block mb-1">{isHi ? 'बंद होने का समय' : 'Closing Time'}</label>
                <input type="text" value={closeTimeInput} onChange={(e) => setCloseTimeInput(e.target.value)} className="w-full px-3 py-2 rounded-xl border text-xs font-semibold" />
              </div>
            </div>
            <div>
              <label className="text-[11px] font-bold block mb-1">{isHi ? 'साप्ताहिक छुट्टी (वैकल्पिक)' : 'Weekly Closed Days'}</label>
              <div className="flex flex-wrap gap-1.5">
                {WEEK_DAYS.map((d) => {
                  const sel = weeklyHolidaysInput.includes(d.id);
                  return (
                    <button
                      key={d.id}
                      type="button"
                      onClick={() =>
                        setWeeklyHolidaysInput((prev) => (sel ? prev.filter((x) => x !== d.id) : [...prev, d.id]))
                      }
                      className={`px-2.5 py-1 rounded-lg text-xs font-bold border ${sel ? 'bg-[#0E5A52] text-white border-[#0E5A52]' : 'bg-white border-[#E5E7EB]'}`}
                    >
                      {isHi ? d.hi : d.en}
                    </button>
                  );
                })}
              </div>
            </div>
            <button
              type="button"
              onClick={() => {
                setStoreEditOpen(false);
                setLocationModalOpen(true);
              }}
              className="w-full py-2 rounded-xl border border-[#0E5A52]/40 text-[#0E5A52] text-xs font-bold flex items-center justify-center gap-1.5"
            >
              <MapPin className="w-4 h-4" />
              {isHi ? 'दुकान का नक्शा व लोकेशन पिन बदलें' : 'Update Store Pin Location'}
            </button>
            <button
              type="button"
              onClick={async () => {
                try {
                  const prepVal = Math.min(180, Math.max(5, Math.floor(Number(storePrepMins) || 20)));
                  const updated = await apiFetch<StoreItem>('vendor', '/stores/me/profile', {
                    method: 'PATCH',
                    body: JSON.stringify({
                      shop_name: shopNameInput.trim(),
                      category: shopCatInput,
                      supports_prepared_food: storeSupportsFood,
                      default_prep_minutes: prepVal,
                      open_time: openTimeInput.trim(),
                      close_time: closeTimeInput.trim(),
                      weekly_holidays: weeklyHolidaysInput,
                      ...(storeFssai.trim() ? { fssai_license: storeFssai.trim() } : {}),
                      banner_url: shopBannerInput || undefined,
                    }),
                  });
                  setStore(updated);
                  setStoreEditOpen(false);
                  showToast(isHi ? 'दुकान विवरण अपडेट हुआ ✓' : 'Store details updated ✓');
                } catch (err) {
                  showToast(err instanceof Error ? err.message : 'Save failed');
                }
              }}
              className="w-full py-2.5 rounded-xl bg-[#0E5A52] text-white text-xs font-extrabold"
            >
              {isHi ? 'सहेजें' : 'Save Store Details'}
            </button>
          </div>
        </div>
      )}

      {/* KYC & Payouts Modal */}
      {kycModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3.5 max-h-[90vh] overflow-y-auto">
            <div className="flex justify-between items-center border-b pb-2">
              <h3 className="font-extrabold text-sm">{isHi ? 'KYC और जाँच की स्थिति' : 'KYC & Verification Status'}</h3>
              <button type="button" onClick={() => setKycModalOpen(false)}><X className="w-5 h-5" /></button>
            </div>
            <div className="space-y-2 text-xs">
              <div className="p-3 rounded-xl border flex justify-between items-center">
                <span className="font-bold">{isHi ? 'दुकान की मंज़ूरी' : 'Store Approval'}</span>
                <span className="px-2 py-0.5 rounded font-bold bg-emerald-50 text-[#0C8346]">
                  {store.is_approved ? (isHi ? 'मंज़ूर (Approved)' : 'Approved') : isHi ? 'जाँच चल रही है' : 'Pending Review'}
                </span>
              </div>
              <div className="p-3 rounded-xl border flex justify-between items-center">
                <span className="font-bold">{isHi ? 'आधार पहचान' : 'Aadhaar Identity'}</span>
                <span className={`px-2 py-0.5 rounded font-bold ${store.aadhaar_verified || user.aadhaar_verified ? 'bg-emerald-50 text-[#0C8346]' : 'bg-amber-50 text-amber-800'}`}>
                  {store.aadhaar_verified || user.aadhaar_verified ? (isHi ? 'मंज़ूर (Approved)' : 'Approved') : isHi ? 'बाकी है' : 'Pending'}
                </span>
              </div>
              <div className="p-3 rounded-xl border flex justify-between items-center">
                <span className="font-bold">{hasPayoutConfigured ? (store.payout_method === 'upi' ? 'UPI Payout' : 'Bank Account') : isHi ? 'पेआउट खाता' : 'Payout Method'}</span>
                <span className={`px-2 py-0.5 rounded font-bold ${!hasPayoutConfigured ? 'bg-slate-100 text-slate-600' : isPayoutApproved ? 'bg-emerald-50 text-[#0C8346]' : 'bg-amber-50 text-amber-800'}`}>
                  {!hasPayoutConfigured ? (isHi ? 'जोड़ा नहीं गया' : 'Not Added') : isPayoutApproved ? (isHi ? 'मंज़ूर (Approved)' : 'Approved') : isHi ? 'जाँच बाकी' : 'Pending Verification'}
                </span>
              </div>
              <div className="p-3 rounded-xl border space-y-2">
                <div className="flex justify-between items-center">
                  <span className="font-bold">{isHi ? 'GST नंबर (ज़रूरी नहीं)' : 'GSTIN (Optional)'}</span>
                  <span className={`px-2 py-0.5 rounded font-bold ${!gstVal ? 'bg-slate-100 text-slate-600' : gstApproved ? 'bg-emerald-50 text-[#0C8346]' : 'bg-amber-50 text-amber-800'}`}>
                    {!gstVal ? (isHi ? 'वैकल्पिक' : 'Optional') : gstApproved ? (isHi ? 'मंज़ूर (Approved)' : 'Approved') : isHi ? 'जाँच बाकी' : 'Pending Verification'}
                  </span>
                </div>
                <div className="flex gap-2">
                  <input type="text" value={gstInput} onChange={(e) => setGstInput(e.target.value.toUpperCase())} placeholder="22AAAAA0000A1Z5" className="flex-1 px-2.5 py-1.5 rounded-lg border text-xs font-mono" />
                    <button
                      type="button"
                      disabled={savingGst}
                      onClick={async () => {
                        setSavingGst(true);
                        try {
                          const updated = await apiFetch<StoreItem>('vendor', '/stores/me/profile', {
                            method: 'PATCH',
                            body: JSON.stringify({ gst_number: gstInput.trim() }),
                          });
                          setStore(updated);
                          showToast(gstInput.trim() ? (isHi ? 'GST सेव हो गया (जाँच बाकी)' : 'GST submitted for verification ✓') : (isHi ? 'GST हटाया गया' : 'Optional GST cleared ✓'));
                        } catch (err) {
                          showToast(err instanceof Error ? err.message : 'Save failed');
                        } finally {
                          setSavingGst(false);
                        }
                      }}
                      className="px-3 py-1.5 rounded-lg bg-[#0E5A52] text-white text-xs font-bold"
                    >
                      {savingGst ? '...' : isHi ? 'सेव करें' : 'Save'}
                    </button>
                  </div>
                </div>
                <div className="p-3 rounded-xl border space-y-2">
                  <div className="font-bold">{isHi ? 'बैंक और UPI पेआउट' : 'Bank & UPI Payout Management'}</div>
                  <div className="text-[11px] text-[#4B5563]">
                    {hasPayoutConfigured
                      ? `${store.payout_account_summary || store.upi_id} • ${isHi ? 'SMS OTP व 48h कूलडाउन सुरक्षा' : 'Protected by SMS OTP & 48h cooldown'}`
                      : isHi ? 'पेआउट पाने के लिए बैंक या UPI जोड़ें' : 'Add Bank Account or UPI ID to receive payouts'}
                  </div>
                  <button
                    type="button"
                    onClick={() => {
                      setKycModalOpen(false);
                      setBankModalOpen(true);
                    }}
                    className="w-full py-2 rounded-xl bg-[#0E5A52] text-white text-xs font-extrabold"
                  >
                    {hasPayoutConfigured ? (isHi ? 'बैंक / UPI बदलें' : 'Add / Change Bank or UPI') : (isHi ? 'बैंक / UPI जोड़ें' : 'Add Bank or UPI')}
                  </button>
                </div>
            </div>
          </div>
        </div>
      )}

      {/* Bank / Payout Modal */}
      {bankModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-4 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'बैंक और UPI पेआउट' : 'Bank & UPI Payout Settings'}</h3>
              <button type="button" onClick={() => setBankModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            {isPayoutApproved && (
              <div className="p-2.5 rounded-xl bg-amber-50 border border-amber-200 text-xs text-amber-900">
                {isHi ? 'पहले से पक्के किए खाते को बदलने पर सुरक्षा के लिए फिर से एडमिन जाँच होगी।' : 'Editing verified payout details triggers re-verification.'}
              </div>
            )}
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
                void refreshVendorState(false);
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
              <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'दुकान का स्थान बदलें' : 'Update Store Location Pin'}</h3>
              <button type="button" onClick={() => setLocationModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <LeafletMap center={editLocCoords} zoom={15} interactive onSelectPosition={(lat, lng) => setEditLocCoords([lat, lng])} className="h-56 w-full rounded-xl overflow-hidden border border-[#E5E7EB]" />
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
                  showToast(isHi ? 'स्थान सहेजा गया ✓' : 'Store location updated ✓');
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

      {/* App Preferences Modal (Language + Appearance + Functional Notifications) */}
      {appPrefsOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white text-[#13241C] rounded-2xl max-w-md w-full p-5 space-y-4 max-h-[90vh] overflow-y-auto">
            <div className="flex justify-between items-center border-b pb-2">
              <h3 className="font-extrabold text-sm">{isHi ? 'ऐप प्राथमिकताएँ' : 'App Preferences'}</h3>
              <button type="button" onClick={() => setAppPrefsOpen(false)}><X className="w-5 h-5" /></button>
            </div>
            <div className="space-y-1.5">
              <div className="text-[11px] font-black uppercase text-[#52635A]">{isHi ? 'भाषा (Language)' : 'Language'}</div>
              <div className="grid grid-cols-2 gap-2">
                {(['en', 'hi'] as const).map((code) => (
                  <button
                    key={code}
                    type="button"
                    onClick={() => {
                      setLang(code);
                      setRoleLang('vendor', code);
                    }}
                    className={`p-2.5 rounded-xl border text-xs font-bold ${
                      lang === code ? 'border-[#0E5A52] bg-[#E6F3EB] text-[#0E5A52]' : 'border-[#E5E7EB]'
                    }`}
                  >
                    {code === 'en' ? 'English' : 'हिंदी (सरल)'}
                  </button>
                ))}
              </div>
            </div>
            <div className="space-y-1.5">
              <div className="text-[11px] font-black uppercase text-[#52635A]">{isHi ? 'दिखावट (Appearance)' : 'Appearance'}</div>
              <div className="grid grid-cols-3 gap-2">
                {([
                  { id: 'light' as const, label: isHi ? 'लाइट' : 'Light' },
                  { id: 'dark' as const, label: isHi ? 'डार्क' : 'Dark' },
                  { id: 'system' as const, label: isHi ? 'सिस्टम' : 'System' },
                ]).map((opt) => (
                  <button
                    key={opt.id}
                    type="button"
                    onClick={() => {
                      setAppearanceMode(opt.id);
                      window.localStorage.setItem('gb_v_web_appearance', opt.id);
                    }}
                    className={`p-2 rounded-xl border text-xs font-bold ${
                      appearanceMode === opt.id ? 'border-[#0E5A52] bg-[#E6F3EB] text-[#0E5A52]' : 'border-[#E5E7EB]'
                    }`}
                  >
                    {opt.label}
                  </button>
                ))}
              </div>
            </div>
            <div className="space-y-1.5">
              <div className="text-[11px] font-black uppercase text-[#52635A]">{isHi ? 'नोटिफिकेशन' : 'Notifications'}</div>
              {([
                { key: 'newOrders' as const, label: isHi ? 'नए ऑर्डर सूचना' : 'New Orders' },
                { key: 'cancellations' as const, label: isHi ? 'ऑर्डर रद्दीकरण अलर्ट' : 'Order Cancellations' },
                { key: 'returns' as const, label: isHi ? 'रिटर्न व बदलाव अलर्ट' : 'Returns & Exchanges' },
                { key: 'handover' as const, label: isHi ? 'डिलीवरी साथी हैंडओवर अलर्ट' : 'Runner Handover Alerts' },
                { key: 'settlements' as const, label: isHi ? 'पेआउट व सेटलमेंट अपडेट' : 'Settlement & Payouts' },
                { key: 'sound' as const, label: isHi ? 'अलर्ट आवाज़ (Sound)' : 'Alert Sound' },
                { key: 'vibration' as const, label: isHi ? 'वाइब्रेशन (Vibration)' : 'Alert Vibration' },
              ]).map((item) => (
                <label key={item.key} className="flex items-center justify-between p-2 rounded-xl border text-xs font-bold cursor-pointer">
                  <span>{item.label}</span>
                  <input
                    type="checkbox"
                    checked={notifPrefs[item.key]}
                    onChange={(e) => {
                      const next = { ...notifPrefs, [item.key]: e.target.checked };
                      setNotifPrefs(next);
                      window.localStorage.setItem('gb_v_web_notif_prefs', JSON.stringify(next));
                    }}
                    className="accent-[#0E5A52]"
                  />
                </label>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* Help & Support Ticket Modal (contact@apnagaonbazaar.in) */}
      {supportModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-lg w-full p-5 space-y-3 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between border-b border-[#E5E7EB] pb-2">
              <div>
                <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'मदद और सहायता टिकट' : 'Help & Support Desk'}</h3>
                <a href="mailto:contact@apnagaonbazaar.in" className="text-xs font-bold text-[#0E5A52] underline">
                  contact@apnagaonbazaar.in
                </a>
              </div>
              <button type="button" onClick={() => setSupportModalOpen(false)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>

            {!selectedTicketDetail ? (
              <>
                <form
                  onSubmit={async (e) => {
                    e.preventDefault();
                    if (!ticketSubject.trim() || !ticketMessage.trim()) return;
                    try {
                      const t = await apiFetch<SupportTicketItem>('vendor', '/support/tickets', {
                        method: 'POST',
                        body: JSON.stringify({
                          category: ticketCategory,
                          ...(ticketOrderId ? { order_id: ticketOrderId } : {}),
                          subject: ticketSubject.trim(),
                          message: ticketMessage.trim(),
                          ...(ticketAttachment ? { attachment_url: ticketAttachment } : {}),
                        }),
                      });
                      setTickets((p) => [t, ...p]);
                      setTicketSubject('');
                      setTicketMessage('');
                      setTicketOrderId('');
                      setTicketAttachment(null);
                      showToast(isHi ? `टिकट ${t.id} दर्ज हो गया ✓` : `Support ticket ${t.id} created ✓`);
                    } catch (err) {
                      showToast(err instanceof Error ? err.message : 'Ticket error');
                    }
                  }}
                  className="space-y-2.5 p-3 rounded-xl bg-slate-50 border"
                >
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                    <select value={ticketCategory} onChange={(e) => setTicketCategory(e.target.value)} className="px-2.5 py-2 rounded-lg border text-xs font-bold bg-white">
                      <option value="Order Issue">{isHi ? 'ऑर्डर समस्या' : 'Order Issue'}</option>
                      <option value="Payment / Settlement">{isHi ? 'पेमेंट / पेआउट' : 'Payment / Settlement'}</option>
                      <option value="KYC / Verification">{isHi ? 'केवाईसी / सत्यापन' : 'KYC / Verification'}</option>
                      <option value="Catalog / Product">{isHi ? 'प्रोडक्ट / कैटलॉग' : 'Catalog / Product'}</option>
                      <option value="Other">{isHi ? 'अन्य' : 'Other'}</option>
                    </select>
                    <select value={ticketOrderId} onChange={(e) => setTicketOrderId(e.target.value)} className="px-2.5 py-2 rounded-lg border text-xs bg-white">
                      <option value="">{isHi ? 'ऑर्डर (वैकल्पिक)' : 'Order (Optional)'}</option>
                      {orders.slice(0, 15).map((o) => <option key={o.id} value={o.id}>#{o.id.slice(0, 8)} • ₹{o.total_amount}</option>)}
                    </select>
                  </div>
                  <input type="text" required value={ticketSubject} onChange={(e) => setTicketSubject(e.target.value)} placeholder={isHi ? 'समस्या का विषय *' : 'Subject *'} className="w-full px-3 py-2 rounded-lg border text-xs font-semibold bg-white" />
                  <textarea rows={2} required value={ticketMessage} onChange={(e) => setTicketMessage(e.target.value)} placeholder={isHi ? 'पूरी बात लिखें *' : 'Describe your issue *'} className="w-full px-3 py-2 rounded-lg border text-xs bg-white" />
                  <div className="flex items-center justify-between gap-2">
                    <label className="px-3 py-1.5 rounded-lg border bg-white text-xs font-bold cursor-pointer">
                      {uploadingTicketImg ? 'Uploading...' : ticketAttachment ? (isHi ? 'स्क्रीनशॉट संलग्न ✓' : 'Screenshot Attached ✓') : isHi ? '+ स्क्रीनशॉट जोड़ें' : '+ Attach Screenshot'}
                      <input
                        type="file"
                        accept="image/*"
                        className="hidden"
                        onChange={async (e) => {
                          const f = e.target.files?.[0];
                          if (!f) return;
                          setUploadingTicketImg(true);
                          try {
                            const b64 = await fileToBase64(f);
                            const up = await apiFetch<{ attachment_url: string }>('vendor', '/support/upload-evidence', {
                              method: 'POST',
                              body: JSON.stringify({ data_url: `data:${f.type || 'image/jpeg'};base64,${b64}`, file_name: f.name }),
                            });
                            setTicketAttachment(up.attachment_url);
                          } catch {
                            showToast('Failed to upload screenshot');
                          } finally {
                            setUploadingTicketImg(false);
                          }
                        }}
                      />
                    </label>
                    <button type="submit" disabled={uploadingTicketImg} className="px-4 py-2 rounded-lg bg-[#0C8346] text-white text-xs font-extrabold">
                      {isHi ? 'टिकट भेजें' : 'Submit Ticket'}
                    </button>
                  </div>
                </form>

                <div className="space-y-2">
                  <div className="text-xs font-bold text-[#4B5563]">{isHi ? 'आपके सहायता टिकट' : 'Your Tickets'}</div>
                  {tickets.length === 0 ? (
                    <div className="text-xs text-[#9CA3AF] py-3 text-center">{isHi ? 'कोई टिकट नहीं है' : 'No tickets raised yet'}</div>
                  ) : (
                    tickets.map((t) => (
                      <button
                        key={t.id}
                        type="button"
                        onClick={() => void openSupportTicketThread(t.id)}
                        className="w-full text-left p-3 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB] flex items-center justify-between text-xs hover:bg-slate-100"
                      >
                        <div>
                          <div className="font-bold text-[#111827]">{t.subject}</div>
                          <div className="text-[11px] text-[#4B5563]">#{t.id} • {t.category}</div>
                        </div>
                        <StatusBadge status={t.status} />
                      </button>
                    ))
                  )}
                </div>
              </>
            ) : (
              <div className="space-y-3">
                <button type="button" onClick={() => setSelectedTicketDetail(null)} className="text-xs font-bold text-[#0C8346] underline">
                  ← {isHi ? 'सभी टिकट देखें' : 'Back to tickets'}
                </button>
                <div className="font-bold text-sm">{selectedTicketDetail.subject} ({selectedTicketDetail.status})</div>
                <div className="max-h-52 overflow-y-auto space-y-2 p-2.5 rounded-xl bg-slate-50 border">
                  {(selectedTicketDetail.messages || []).map((m: any) => (
                    <div key={m.id} className={`p-2 rounded-lg text-xs ${m.sender_role === 'ADMIN' ? 'bg-white border mr-6' : 'bg-[#0C8346]/10 ml-6'}`}>
                      <div className="text-[10px] font-bold text-[#4B5563]">{m.sender_role === 'ADMIN' ? 'Admin Support' : isHi ? 'आप' : 'You'}</div>
                      <div>{m.message}</div>
                    </div>
                  ))}
                </div>
                <form
                  onSubmit={async (e) => {
                    e.preventDefault();
                    if (!ticketReplyText.trim()) return;
                    try {
                      await apiFetch('vendor', `/support/tickets/${selectedTicketDetail.id}/reply`, {
                        method: 'POST',
                        body: JSON.stringify({ message: ticketReplyText.trim() }),
                      });
                      setTicketReplyText('');
                      void openSupportTicketThread(selectedTicketDetail.id);
                    } catch {
                      showToast('Reply failed');
                    }
                  }}
                  className="flex gap-2"
                >
                  <input type="text" value={ticketReplyText} onChange={(e) => setTicketReplyText(e.target.value)} placeholder={isHi ? 'जवाब लिखें...' : 'Write reply...'} className="flex-1 px-3 py-2 rounded-lg border text-xs" />
                  <button type="submit" className="px-3.5 py-2 rounded-lg bg-[#0C8346] text-white text-xs font-bold">{isHi ? 'भेजें' : 'Send'}</button>
                </form>
              </div>
            )}
          </div>
        </div>
      )}

      {/* 11. Legal & Policies Modal */}
      {legalModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3">
            <div className="flex justify-between items-center border-b pb-2">
              <h3 className="font-extrabold text-sm">{isHi ? 'नियम और प्राइवेसी पॉलिसी' : 'Legal & Policies'}</h3>
              <button type="button" onClick={() => setLegalModalOpen(false)}><X className="w-5 h-5" /></button>
            </div>
            <LegalFooter lang={lang} />
          </div>
        </div>
      )}

      {/* 12. Account Settings Modal (Logout & Delete Vendor Account live cleanly here) */}
      {accountSettingsOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-3">
            <div className="flex justify-between items-center border-b pb-2">
              <h3 className="font-extrabold text-sm">{isHi ? 'अकाउंट सेटिंग्स' : 'Account Settings'}</h3>
              <button type="button" onClick={() => setAccountSettingsOpen(false)}><X className="w-5 h-5" /></button>
            </div>
            <div className="p-3 rounded-xl bg-slate-50 border text-xs space-y-1">
              <div className="text-[#4B5563]">{isHi ? 'पंजीकृत मोबाइल नंबर:' : 'Registered Mobile Number:'}</div>
              <div className="font-bold">+91 {user.phone}</div>
              <div className="text-[11px] text-[#52635A]">
                {isHi
                  ? 'मोबाइल नंबर बदलने या सुरक्षा सहायता के लिए contact@apnagaonbazaar.in पर लिखें।'
                  : 'Contact contact@apnagaonbazaar.in to request registered phone changes or account recovery.'}
              </div>
            </div>
            <div className="p-3 rounded-xl bg-[#E6F3EB]/60 border border-[#E0D5BC] text-[11px] text-[#13241C]">
              {isHi
                ? 'सुरक्षा एवं गोपनीयता: बैंक/UPI बदलाव SMS OTP और 48h कूलडाउन से सुरक्षित हैं।'
                : 'Security & Data Privacy: Payout edits are verified via SMS OTP with a 48h cooldown.'}
            </div>
            <button
              type="button"
              onClick={() => {
                setAccountSettingsOpen(false);
                setLogoutConfirmOpen(true);
              }}
              className="w-full py-2.5 rounded-xl bg-[#DC2626] hover:bg-red-700 text-white text-xs font-extrabold flex items-center justify-center gap-2"
            >
              <LogOut className="w-4 h-4" />
              {isHi ? 'लॉगआउट करें' : 'Logout'}
            </button>
            <button
              type="button"
              onClick={() => {
                if (activeOrdersExist) {
                  showToast(isHi ? 'चालू ऑर्डर पूरे होने के बाद ही अकाउंट डिलीट हो सकता है।' : 'Complete active orders before deleting account.');
                  return;
                }
                setAccountSettingsOpen(false);
                setDeleteOpen(true);
              }}
              className="w-full py-2.5 rounded-xl border border-red-200 text-[#DC2626] text-xs font-bold hover:bg-red-50"
            >
              {isHi ? 'दुकानदार अकाउंट हमेशा के लिए डिलीट करें' : 'Delete Vendor Account & Data'}
            </button>
          </div>
        </div>
      )}

      {/* About Application Modal */}
      {aboutModalOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white text-[#13241C] rounded-2xl max-w-md w-full p-5 space-y-3 max-h-[88vh] overflow-y-auto">
            <div className="flex justify-end"><button type="button" onClick={() => setAboutModalOpen(false)}><X className="w-5 h-5" /></button></div>
            <div className="w-14 h-14 mx-auto rounded-2xl bg-[#0D3829] border border-[#D49A1A] text-[#D49A1A] flex items-center justify-center">
              <Store className="w-7 h-7" />
            </div>
            <div className="text-center">
              <div className="text-base font-black">{isHi ? 'गाँव दुकान — दुकानदार पोर्टल' : 'Gaon Dukaan — Vendor Portal'}</div>
              <div className="text-xs text-[#52635A] font-semibold">Version 1.0.6 (Build 9006) • 0% Seller Commission</div>
              <div className="text-xs font-bold text-[#0E5A52] mt-0.5">© 2026 Apna GaonBazaar • contact@apnagaonbazaar.in</div>
            </div>
            <div className="space-y-1.5 text-left text-xs">
              {[
                { enTitle: '0% Commission & Pricing', enBody: 'Keep 100% of vendor selling price; ₹3/order customer platform fee applies separately.', hiTitle: '0% विक्रेता कमीशन', hiBody: 'आपकी कमाई पर कोई कमीशन नहीं; ₹3/ऑर्डर प्लेटफ़ॉर्म शुल्क ग्राहक के बिल पर लगता है।' },
                { enTitle: 'Orders, Serial/IMEI & Handover PIN', enBody: 'Accept orders cleanly, optionally record IMEI/serials on electronics, and verify Runner 4-digit PIN on handover.', hiTitle: 'ऑर्डर व 4-अंकीय हैंडओवर पिन', hiBody: 'नए ऑर्डर स्वीकार करें और रनर के 4-अंकीय पिन की पुष्टि करके सामान सौंपें।' },
                { enTitle: 'Ledger, Clearing & 48h Payout Cooldown', enBody: '₹0 gateway deduction on COD; prepaid fee+GST deducted transparently. Bank/UPI changes via OTP enforce 48h cooldown.', hiTitle: 'बहीखाता व OTP सुरक्षा', hiBody: 'COD बिक्री पर ₹0 शुल्क; बैंक/UPI बदलाव के बाद 48 घंटे का सुरक्षा कूलडाउन रहता है।' },
                { enTitle: 'Aadhaar KYC & Support', enBody: 'Cryptographic UIDAI QR verification never stores raw Aadhaar numbers. Helpdesk: contact@apnagaonbazaar.in.', hiTitle: 'आधार सुरक्षा व मदद', hiBody: 'कच्चा आधार नंबर सेव नहीं होता। सहायता ईमेल: contact@apnagaonbazaar.in' },
              ].map((t) => (
                <details key={t.enTitle} className="rounded-xl border border-[#E0D5BC] bg-[#FFFCF5] p-2.5">
                  <summary className="font-bold cursor-pointer">{isHi ? t.hiTitle : t.enTitle}</summary>
                  <p className="mt-1 text-[11px] text-[#52635A]">{isHi ? t.hiBody : t.enBody}</p>
                </details>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* Logout Confirm Modal */}
      {logoutConfirmOpen && (
        <div className="fixed inset-0 z-50 bg-slate-900/50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-4">
            <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'लॉगआउट पक्का करें' : 'Confirm Logout'}</h3>
            <p className="text-xs text-[#4B5563]">{isHi ? 'क्या आप सच में ऐप से लॉगआउट करना चाहते हैं?' : 'Are you sure you want to logout?'}</p>
            <div className="flex justify-end gap-2">
              <button type="button" onClick={() => setLogoutConfirmOpen(false)} className="px-4 py-2 text-xs font-bold text-[#4B5563]">
                {isHi ? 'नहीं' : 'Cancel'}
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

      {/* Serial / IMEI Packing Modal */}
      {serialPackOrder && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-3.5 shadow-2xl">
            <h3 className="text-base font-extrabold text-[#111827]">
              {isHi ? 'IMEI / सीरियल नंबर दर्ज करें (वैकल्पिक/सुरक्षा हेतु)' : 'Device IMEI / Serial Numbers'}
            </h3>
            <p className="text-xs text-[#4B5563]">
              {isHi
                ? 'पैक करने से पहले इलेक्ट्रॉनिक्स / मोबाइल उपकरणों का सीरियल या IMEI लिखें (यह ग्राहक चालान व वॉरंटी में दिखेगा)।'
                : 'Enter device serial or IMEI before packing electronics items (masked from delivery riders, shown to buyer on invoice).'}
            </p>
            <div className="space-y-2 max-h-60 overflow-y-auto">
              {(serialPackOrder.items || []).map((it) => (
                <div key={it.id} className="space-y-1">
                  <label className="text-xs font-bold text-[#111827]">
                    {isHi ? it.name_hi : it.name_en} ({it.quantity}×)
                  </label>
                  <input
                    type="text"
                    value={serialPackMap[it.id] || ''}
                    onChange={(e) => setSerialPackMap((prev) => ({ ...prev, [it.id]: e.target.value }))}
                    placeholder={isHi ? 'IMEI / Serial No.' : 'Enter Serial / IMEI'}
                    className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs font-semibold"
                  />
                </div>
              ))}
            </div>
            <div className="flex gap-2 pt-1">
              <button type="button" onClick={() => setSerialPackOrder(null)} className="flex-1 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold">
                {isHi ? 'रद्द करें' : 'Cancel'}
              </button>
              <button
                type="button"
                onClick={() => {
                  const cleaned: Record<string, string> = {};
                  for (const [k, v] of Object.entries(serialPackMap)) {
                    if (v.trim()) cleaned[k] = v.trim();
                  }
                  void handleOrderAction(serialPackOrder.id, 'PACK', undefined, {
                    item_serials: Object.keys(cleaned).length > 0 ? cleaned : undefined,
                  });
                }}
                className="flex-1 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
              >
                {isHi ? 'पैक तैयार करें' : 'Confirm Pack'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Flag Return Dispute Modal */}
      {flagReturnModal && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-3 shadow-2xl">
            <h3 className="text-base font-extrabold text-[#111827]">
              {isHi ? 'एडमिन समीक्षा के लिए विवाद दर्ज करें' : 'Flag Return for Admin Review'}
            </h3>
            <textarea
              rows={3}
              value={flagReturnNote}
              onChange={(e) => setFlagReturnNote(e.target.value)}
              placeholder={isHi ? 'विवाद का कारण लिखें (जैसे: सील टूटी / उपयोग किया सामान)' : 'Reason for dispute (e.g. seal broken, item used)...'}
              className="w-full px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs"
            />
            <div className="flex gap-2">
              <button type="button" onClick={() => setFlagReturnModal(null)} className="flex-1 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold">
                {isHi ? 'रद्द करें' : 'Cancel'}
              </button>
              <button
                type="button"
                onClick={() => void handleReviewReturn(flagReturnModal.id, 'FLAGGED', flagReturnNote)}
                className="flex-1 py-2.5 rounded-[10px] bg-amber-600 text-white text-xs font-bold"
              >
                {isHi ? 'विवाद भेजें' : 'Submit Flag'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Runner Handover OTP Modal */}
      {handoffOrder && (
        <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 space-y-4 shadow-2xl">
            <h3 className="text-base font-extrabold text-[#111827]">{isHi ? 'रनर हैंडओवर कोड लिखें' : 'Confirm Runner Handover'}</h3>
            <p className="text-xs text-[#4B5563]">
              {isHi ? 'रनर के ऐप में दिख रहा 4-अंकीय कोड लिखें:' : 'Enter the 4-digit Handover PIN from the Delivery Runner:'}
            </p>
            <input
              id="handover-otp-input"
              type="text"
              inputMode="numeric"
              maxLength={4}
              value={handoverCode}
              onChange={(e) => setHandoverCode(e.target.value.replace(/\D/g, '').slice(0, 4))}
              placeholder="4-digit PIN"
              className="w-full min-h-[48px] px-3 py-2.5 rounded-[10px] border border-[#E5E7EB] text-center text-base font-black tracking-widest"
            />
            <div className="flex gap-2">
              <button type="button" onClick={() => setHandoffOrder(null)} className="flex-1 py-2.5 rounded-[10px] border border-[#E5E7EB] text-xs font-bold">
                {isHi ? 'रद्द करें' : 'Cancel'}
              </button>
              <button
                type="button"
                onClick={() => void handleOrderAction(handoffOrder.id, 'HANDOFF', handoverCode)}
                className="flex-1 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
              >
                {isHi ? 'सौंपें' : 'Confirm'}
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
              <h3 className="text-sm font-extrabold text-[#111827]">Order #{chatOrder.order_id || chatOrder.id.slice(0, 8)} Chat</h3>
              <button type="button" onClick={() => setChatOrder(null)} className="p-1 text-[#4B5563]"><X className="w-5 h-5" /></button>
            </div>
            <div className="max-h-56 overflow-y-auto space-y-1.5 p-2.5 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB]">
              {chatMessages.length === 0 ? (
                <p className="text-xs text-[#9CA3AF] text-center py-4">{isHi ? 'अभी कोई संदेश नहीं है।' : 'No messages yet.'}</p>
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
              <input type="text" value={chatText} onChange={(e) => setChatText(e.target.value)} placeholder={isHi ? 'संदेश लिखें...' : 'Write message...'} className="flex-1 px-3 py-2 rounded-[10px] border border-[#E5E7EB] text-xs" />
              <button type="submit" className="px-3.5 py-2 rounded-[10px] bg-[#0C8346] text-white"><Send className="w-4 h-4" /></button>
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
        <div className="fixed bottom-20 left-1/2 -translate-x-1/2 z-[80] px-4 py-2.5 rounded-xl bg-[#111827] text-white text-xs font-extrabold shadow-xl">
          {toast}
        </div>
      )}
    </div>
  );
};

export default VendorApp;
