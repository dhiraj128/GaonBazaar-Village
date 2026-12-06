import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Bell,
  Bot,
  ChevronDown,
  ClipboardList,
  Globe,
  Home,
  Loader2,
  MapPin,
  Mic,
  Minus,
  Package,
  Plus,
  Search,
  Send,
  ShoppingBag,
  ShoppingCart,
  Sparkles,
  Star,
  Store,
  Trash2,
  User,
} from 'lucide-react';
import {
  apiFetch,
  DEFAULT_COORDS,
  formatInr,
  getRoleLang,
  getRoleToken,
  getRoleUser,
  hasSavedRoleLang,
  MAX_DELIVERY_RADIUS_KM,
  safeReadJson,
  safeWriteJson,
  setRoleLang,
  type AddressItem,
  type AiMatchedProduct,
  type AiQueryResponse,
  type CategoryItem,
  type OrderRecord,
  type PaymentGatewayStatus,
  type PortalLang,
  type PortalUser,
  type ProductItem,
  type RationListRecord,
  type StoreItem,
} from '../shared/apiClient';
import {
  LanguageSelectionView,
  LegalFooter,
  PhoneOtpAuthView,
  PortalBrandIcon,
  ProductThumbnail,
  StatusBadge,
} from '../shared/components';
import CustomerLocationModal, { type ActiveLocation } from './CustomerLocationModal';
import CustomerCheckoutModal, { type CartEntry } from './CustomerCheckoutModal';
import CustomerOrderDetailModal from './CustomerOrderDetailModal';
import CustomerAccountTab from './CustomerAccountTab';

type CustomerTab = 'home' | 'ai' | 'cart' | 'orders' | 'account';

interface SpeechRecognitionAlternative {
  transcript?: string;
}
interface SpeechRecognitionEventLike {
  results?: ArrayLike<ArrayLike<SpeechRecognitionAlternative>>;
}
interface SpeechRecognitionInstance {
  lang: string;
  interimResults: boolean;
  onresult: ((ev: SpeechRecognitionEventLike) => void) | null;
  onerror: (() => void) | null;
  onend: (() => void) | null;
  start: () => void;
}

const CART_STORAGE_KEY = 'gb_customer_cart_v2';
const LOC_STORAGE_KEY = 'gb_customer_active_location_v2';

const DEFAULT_ACTIVE_LOC: ActiveLocation = {
  lat: DEFAULT_COORDS.lat,
  lng: DEFAULT_COORDS.lng,
  label: DEFAULT_COORDS.label,
  village: DEFAULT_COORDS.village,
  block: DEFAULT_COORDS.block,
  district: DEFAULT_COORDS.district,
  state: DEFAULT_COORDS.state,
  pin_code: DEFAULT_COORDS.pin_code,
};

export interface CustomerAppProps {
  initialStage?: 'auto' | 'language' | 'login' | 'home';
}

export const CustomerApp: React.FC<CustomerAppProps> = ({ initialStage = 'auto' }) => {
  const [lang, setLang] = useState<PortalLang>(() => getRoleLang('customer'));
  const [user, setUser] = useState<PortalUser | null>(() => {
    const tok = getRoleToken('customer');
    return tok ? getRoleUser('customer') : null;
  });

  const [stage, setStage] = useState<'language' | 'login' | 'home'>(() => {
    if (initialStage === 'language') return 'language';
    if (initialStage === 'login') return 'login';
    if (initialStage === 'home') return 'home';
    const hasTok = Boolean(getRoleToken('customer'));
    if (hasTok) return 'home';
    if (!hasSavedRoleLang('customer')) return 'language';
    return 'login';
  });

  const [tab, setTab] = useState<CustomerTab>('home');
  const [activeLoc, setActiveLoc] = useState<ActiveLocation>(() =>
    safeReadJson<ActiveLocation>(LOC_STORAGE_KEY, DEFAULT_ACTIVE_LOC)
  );
  const [addresses, setAddresses] = useState<AddressItem[]>([]);
  const [categories, setCategories] = useState<CategoryItem[]>([]);
  const [stores, setStores] = useState<StoreItem[]>([]);
  const [selectedStoreId, setSelectedStoreId] = useState<string>('');
  const [productsByStore, setProductsByStore] = useState<Record<string, ProductItem[]>>({});
  const [selectedCategory, setSelectedCategory] = useState<string>('ALL');
  const [searchQuery, setSearchQuery] = useState<string>('');
  const [listening, setListening] = useState(false);

  const [cart, setCart] = useState<CartEntry[]>(() => safeReadJson<CartEntry[]>(CART_STORAGE_KEY, []));
  const [orders, setOrders] = useState<OrderRecord[]>([]);
  const [gatewayStatus, setGatewayStatus] = useState<PaymentGatewayStatus | null>(null);
  const [unreadCount, setUnreadCount] = useState<number>(0);

  // AI & Ration
  const [aiSubTab, setAiSubTab] = useState<'assistant' | 'ration'>('assistant');
  const [aiMessages, setAiMessages] = useState<
    Array<{ from: 'user' | 'bot'; text: string; items?: Array<{ product: AiMatchedProduct; quantity: number }>; redirectSupport?: boolean }>
  >([]);
  const [aiInput, setAiInput] = useState('');
  const [aiBusy, setAiBusy] = useState(false);
  const [rationLists, setRationLists] = useState<RationListRecord[]>([]);
  const [rationBusy, setRationBusy] = useState(false);

  // Loading & Modals
  const [loadingCatalog, setLoadingCatalog] = useState(true);
  const [catalogError, setCatalogError] = useState<string | null>(null);
  const [locationModalOpen, setLocationModalOpen] = useState(false);
  const [checkoutOpen, setCheckoutOpen] = useState(false);
  const [selectedOrder, setSelectedOrder] = useState<OrderRecord | null>(null);
  const [toast, setToast] = useState<string | null>(null);

  const isHi = lang === 'hi';

  const showToast = useCallback((msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast((curr) => (curr === msg ? null : curr)), 3200);
  }, []);

  const toggleLanguage = useCallback(() => {
    setLang((prev) => {
      const next: PortalLang = prev === 'hi' ? 'en' : 'hi';
      setRoleLang('customer', next);
      return next;
    });
  }, []);

  useEffect(() => {
    safeWriteJson(CART_STORAGE_KEY, cart);
  }, [cart]);

  useEffect(() => {
    safeWriteJson(LOC_STORAGE_KEY, activeLoc);
  }, [activeLoc]);

  // Verify token cleanly on mount
  useEffect(() => {
    const tok = getRoleToken('customer');
    if (!tok) return;
    apiFetch<PortalUser>('customer', '/auth/me')
      .then((me) => setUser(me))
      .catch(() => {
        // Token might have expired cleanly
        if (!getRoleToken('customer')) setUser(null);
      });
  }, []);

  const loadStoresAndProducts = useCallback(async () => {
    setLoadingCatalog(true);
    setCatalogError(null);
    try {
      const [cats, nearbyStores, gw] = await Promise.all([
        apiFetch<CategoryItem[]>('customer', '/categories', { auth: false }).catch(() => []),
        apiFetch<StoreItem[]>(
          'customer',
          `/stores/nearby?latitude=${activeLoc.lat}&longitude=${activeLoc.lng}&radius_km=${MAX_DELIVERY_RADIUS_KM}`,
          { auth: false }
        ),
        apiFetch<PaymentGatewayStatus>('customer', '/payments/status', { auth: false }).catch(() => null),
      ]);

      setCategories(Array.isArray(cats) ? cats : []);
      const storeList = Array.isArray(nearbyStores) ? nearbyStores : [];
      setStores(storeList);
      if (gw) setGatewayStatus(gw);

      if (storeList.length > 0) {
        const activeId =
          selectedStoreId && storeList.some((s) => s.id === selectedStoreId)
            ? selectedStoreId
            : (storeList.find((s) => s.is_online) || storeList[0]).id;
        setSelectedStoreId(activeId);

        const prodsEntries = await Promise.all(
          storeList.slice(0, 6).map(async (st) => {
            try {
              const items = await apiFetch<ProductItem[]>('customer', `/stores/${st.id}/products`, {
                auth: false,
              });
              return [st.id, Array.isArray(items) ? items : []] as const;
            } catch {
              return [st.id, [] as ProductItem[]] as const;
            }
          })
        );
        const map: Record<string, ProductItem[]> = {};
        for (const [sid, list] of prodsEntries) {
          map[sid] = list;
        }
        setProductsByStore(map);
      } else {
        setSelectedStoreId('');
        setProductsByStore({});
      }
    } catch (err) {
      setCatalogError(err instanceof Error ? err.message : 'Could not load nearby village stores.');
    } finally {
      setLoadingCatalog(false);
    }
  }, [activeLoc.lat, activeLoc.lng, selectedStoreId]);

  useEffect(() => {
    if (stage === 'home') {
      void loadStoresAndProducts();
    }
  }, [stage, activeLoc.lat, activeLoc.lng, loadStoresAndProducts]);

  const loadAuthenticatedUserData = useCallback(async () => {
    if (!user) {
      setAddresses([]);
      setOrders([]);
      setRationLists([]);
      return;
    }
    try {
      const [addrs, ords, rls, notifs] = await Promise.all([
        apiFetch<AddressItem[]>('customer', '/addresses').catch(() => []),
        apiFetch<OrderRecord[]>('customer', '/orders').catch(() => []),
        apiFetch<RationListRecord[]>('customer', '/ration-lists').catch(() => []),
        apiFetch<{ unread_count?: number } | Array<{ is_read?: boolean }>>('customer', '/notifications').catch(() => null),
      ]);
      const addrList = Array.isArray(addrs) ? addrs : [];
      setAddresses(addrList);
      if (addrList.length > 0 && !activeLoc.addressId) {
        const def = addrList.find((a) => a.is_default) || addrList[0];
        setActiveLoc({
          lat: def.latitude,
          lng: def.longitude,
          addressId: def.id,
          label: `${def.title}: ${def.village}${def.block ? `, ${def.block}` : ''}`,
          village: def.village,
          block: def.block,
          district: def.district,
          state: def.state,
          pin_code: def.pin_code || undefined,
        });
      }
      setOrders(Array.isArray(ords) ? ords : []);
      setRationLists(Array.isArray(rls) ? rls : []);
      if (Array.isArray(notifs)) {
        setUnreadCount(notifs.filter((n) => !n.is_read).length);
      } else if (notifs && typeof notifs.unread_count === 'number') {
        setUnreadCount(notifs.unread_count);
      }
    } catch {
      // Non-fatal
    }
  }, [user, activeLoc.addressId]);

  useEffect(() => {
    if (stage === 'home') {
      void loadAuthenticatedUserData();
    }
  }, [stage, user, loadAuthenticatedUserData]);

  // Cart manipulation
  const addProductToCart = (prod: ProductItem | AiMatchedProduct, storeName: string, qtyDelta = 1) => {
    const storeId = prod.store_id || selectedStoreId;
    if (!storeId) return;

    setCart((prev) => {
      if (prev.length > 0 && prev[0].storeId !== storeId) {
        const confirmSwitch = window.confirm(
          isHi
            ? `आपके कार्ट में पहले से ${prev[0].storeName} का सामान है। क्या इसे बदलकर ${storeName} से जोड़ें?`
            : `Your cart has items from ${prev[0].storeName}. Replace cart with items from ${storeName}?`
        );
        if (!confirmSwitch) return prev;
        return [
          {
            productId: prod.id,
            storeId,
            storeName,
            nameEn: prod.name_en,
            nameHi: prod.name_hi,
            unit: prod.unit,
            price: Number(('customer_price' in prod && prod.customer_price != null ? prod.customer_price : prod.price) || 0),
            imageUrl: prod.image_url,
            quantity: Math.max(1, qtyDelta),
            maxStock: Math.max(1, prod.stock_quantity || 20),
          },
        ];
      }

      const idx = prev.findIndex((c) => c.productId === prod.id);
      if (idx === -1) {
        if (qtyDelta <= 0) return prev;
        return [
          ...prev,
          {
            productId: prod.id,
            storeId,
            storeName,
            nameEn: prod.name_en,
            nameHi: prod.name_hi,
            unit: prod.unit,
            price: Number(('customer_price' in prod && prod.customer_price != null ? prod.customer_price : prod.price) || 0),
            imageUrl: prod.image_url,
            quantity: qtyDelta,
            maxStock: Math.max(1, prod.stock_quantity || 20),
          },
        ];
      }

      const nextQty = prev[idx].quantity + qtyDelta;
      if (nextQty <= 0) {
        return prev.filter((c) => c.productId !== prod.id);
      }
      if (nextQty > prev[idx].maxStock) {
        showToast(isHi ? 'अधिकतम उपलब्ध स्टॉक तक पहुँच गए' : 'Reached available stock limit');
        return prev;
      }
      return prev.map((c, i) => (i === idx ? { ...c, quantity: nextQty } : c));
    });
  };

  const cartQtyMap = useMemo(() => {
    const m: Record<string, number> = {};
    for (const c of cart) m[c.productId] = c.quantity;
    return m;
  }, [cart]);

  const totalCartItems = useMemo(() => cart.reduce((s, c) => s + c.quantity, 0), [cart]);
  const cartSubtotal = useMemo(() => cart.reduce((s, c) => s + c.price * c.quantity, 0), [cart]);

  // Filtered products
  const storeNameMap = useMemo(() => {
    const map: Record<string, string> = {};
    for (const s of stores) map[s.id] = s.shop_name;
    return map;
  }, [stores]);

  const displayedProducts = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    const list: ProductItem[] = q
      ? stores.flatMap((st) => productsByStore[st.id] || [])
      : productsByStore[selectedStoreId] || [];

    return list.filter((p) => {
      if (selectedCategory !== 'ALL') {
        const cat = (p.category || '').toLowerCase();
        if (cat !== selectedCategory.toLowerCase()) return false;
      }
      if (!q) return true;
      const haystack = `${p.name_en} ${p.name_hi} ${p.category} ${p.brand || ''} ${p.unit}`.toLowerCase();
      return haystack.includes(q);
    });
  }, [searchQuery, stores, productsByStore, selectedStoreId, selectedCategory]);

  const startVoiceSearch = () => {
    const SR = (window as unknown as {
      SpeechRecognition?: new () => SpeechRecognitionInstance;
      webkitSpeechRecognition?: new () => SpeechRecognitionInstance;
    }).SpeechRecognition ||
      (window as unknown as { webkitSpeechRecognition?: new () => SpeechRecognitionInstance }).webkitSpeechRecognition;

    if (!SR) {
      showToast(isHi ? 'इस ब्राउज़र में वॉइस सर्च समर्थित नहीं है' : 'Voice search is not supported in this browser');
      return;
    }
    const rec = new SR();
    rec.lang = isHi ? 'hi-IN' : 'en-IN';
    rec.interimResults = false;
    setListening(true);
    rec.onresult = (ev) => {
      const transcript = ev.results?.[0]?.[0]?.transcript || '';
      if (transcript) {
        if (tab === 'ai') setAiInput(transcript);
        else setSearchQuery(transcript);
      }
    };
    rec.onerror = () => setListening(false);
    rec.onend = () => setListening(false);
    rec.start();
  };

  const sendAiPrompt = async (customText?: string) => {
    const q = (customText ?? aiInput).trim();
    if (!q) return;
    setAiMessages((prev) => [...prev, { from: 'user', text: q }]);
    if (!customText) setAiInput('');
    setAiBusy(true);
    try {
      const res = await apiFetch<AiQueryResponse>('customer', '/ai/query', {
        method: 'POST',
        auth: Boolean(user),
        body: JSON.stringify({
          query: q,
          preferred_language: lang,
          latitude: activeLoc.lat,
          longitude: activeLoc.lng,
          store_id: selectedStoreId || undefined,
          cart_items: cart.map((c) => ({ product_id: c.productId, quantity: c.quantity, price: c.price })),
        }),
      });
      const text = isHi ? res.reply_hi || res.reply : res.reply_en || res.reply;
      setAiMessages((prev) => [
        ...prev,
        {
          from: 'bot',
          text,
          items: res.items,
          redirectSupport: res.intent === 'REDIRECT_SUPPORT',
        },
      ]);
      if (res.intent === 'ADD_TO_CART' && res.items && res.items.length > 0) {
        for (const it of res.items) {
          addProductToCart(it.product, it.product.store_name || storeNameMap[it.product.store_id || ''] || 'GaonBazaar Store', it.quantity || 1);
        }
        showToast(isHi ? 'सामान कार्ट में जोड़ा गया ✓' : 'Added AI items to cart ✓');
      }
    } catch (err) {
      setAiMessages((prev) => [
        ...prev,
        { from: 'bot', text: err instanceof Error ? err.message : 'Unable to query AI assistant right now.' },
      ]);
    } finally {
      setAiBusy(false);
    }
  };

  const validateRationIntoCart = async (listId: string) => {
    if (!user) {
      setStage('login');
      return;
    }
    const targetStoreId = selectedStoreId || stores[0]?.id;
    if (!targetStoreId) {
      showToast(isHi ? 'नज़दीक कोई दुकान उपलब्ध नहीं है' : 'No nearby store available');
      return;
    }
    setRationBusy(true);
    try {
      const res = await apiFetch<{
        matched_items?: Array<{ store_product_id?: string; product_id?: string; name_en: string; name_hi?: string; unit: string; price: number; quantity: number; store_name?: string; stock_quantity?: number; in_stock?: boolean }>;
      }>('customer', `/ration-lists/${listId}/validate-cart`, {
        method: 'POST',
        body: JSON.stringify({ store_id: targetStoreId }),
      });
      const matched = (res.matched_items || []).filter((m) => m.in_stock !== false);
      if (matched.length === 0) {
        showToast(isHi ? 'चुनी हुई दुकान में इस सूची के आइटम उपलब्ध नहीं मिले' : 'No matching in-stock items in selected store');
        return;
      }
      for (const m of matched) {
        const pid = m.store_product_id || m.product_id;
        if (!pid) continue;
        addProductToCart(
          {
            id: pid,
            name_en: m.name_en,
            name_hi: m.name_hi || m.name_en,
            unit: m.unit,
            price: m.price,
            store_id: targetStoreId,
            in_stock: true,
            stock_quantity: m.stock_quantity || 20,
          },
          storeNameMap[targetStoreId] || m.store_name || 'GaonBazaar Store',
          m.quantity || 1
        );
      }
      showToast(isHi ? `${matched.length} राशन आइटम कार्ट में जोड़े गए ✓` : `Added ${matched.length} ration items to cart ✓`);
      setTab('cart');
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Ration validation failed');
    } finally {
      setRationBusy(false);
    }
  };

  // Stage 1: Language Onboarding
  if (stage === 'language') {
    return (
      <LanguageSelectionView
        role="customer"
        lang={lang}
        onSelectLang={(next) => {
          setLang(next);
          setRoleLang('customer', next);
        }}
        onContinue={(chosen) => {
          setRoleLang('customer', chosen);
          setStage(user ? 'home' : 'login');
        }}
      />
    );
  }

  // Stage 2: Phone OTP Login
  if (stage === 'login') {
    return (
      <PhoneOtpAuthView
        role="customer"
        lang={lang}
        onToggleLang={toggleLanguage}
        onAuthenticated={(res) => {
          setUser(res.user);
          setStage('home');
        }}
        onSkipToBrowse={() => setStage('home')}
      />
    );
  }

  const selectedStore = stores.find((s) => s.id === selectedStoreId) || stores[0] || null;
  const activeOrders = orders.filter((o) => !['DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'].includes((o.status || '').toUpperCase()));
  const pastOrders = orders.filter((o) => ['DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'].includes((o.status || '').toUpperCase()));

  return (
    <div className="min-h-screen bg-slate-50 text-slate-900 flex flex-col pb-20 md:pb-6">
      {/* Sticky Top Header */}
      <header className="sticky top-0 z-30 bg-white/95 backdrop-blur border-b border-slate-200 shadow-xs">
        <div className="max-w-7xl mx-auto px-3 sm:px-6 py-2.5 flex flex-wrap items-center justify-between gap-2.5">
          <div className="flex items-center gap-2.5">
            <PortalBrandIcon role="customer" size="sm" />
            <div>
              <div className="text-sm sm:text-base font-black text-slate-900 leading-tight">
                {isHi ? 'अपना गाँव बाज़ार' : 'Apna GaonBazaar'}
              </div>
              <button
                type="button"
                onClick={() => setLocationModalOpen(true)}
                className="flex items-center gap-1 text-[11px] font-bold text-emerald-700 hover:underline max-w-[200px] sm:max-w-[280px]"
              >
                <MapPin className="w-3 h-3 shrink-0" />
                <span className="truncate">{activeLoc.label}</span>
                <ChevronDown className="w-3 h-3 shrink-0" />
              </button>
            </div>
          </div>

          {/* Desktop Search Bar */}
          <div className="order-3 md:order-2 w-full md:w-auto md:flex-1 max-w-md flex items-center gap-1.5 bg-slate-100 border border-slate-200 rounded-2xl px-3 py-1.5 focus-within:bg-white focus-within:ring-2 focus-within:ring-emerald-500">
            <Search className="w-4 h-4 text-slate-400 shrink-0" />
            <input
              type="text"
              value={searchQuery}
              onChange={(e) => {
                setSearchQuery(e.target.value);
                if (tab !== 'home') setTab('home');
              }}
              placeholder={isHi ? 'आटा, दाल, सरसों तेल या दुकान खोजें...' : 'Search atta, dal, oil, vegetables...'}
              className="w-full bg-transparent text-xs sm:text-sm font-semibold outline-none"
            />
            <button
              type="button"
              onClick={startVoiceSearch}
              title={isHi ? 'बोलकर खोजें' : 'Voice search'}
              className={`p-1 rounded-lg transition ${listening ? 'bg-red-100 text-red-600' : 'text-slate-500 hover:bg-slate-200'}`}
            >
              <Mic className="w-4 h-4" />
            </button>
          </div>

          {/* Desktop Navigation Tabs + Controls */}
          <div className="order-2 md:order-3 flex items-center gap-1.5 sm:gap-2">
            <nav className="hidden md:flex items-center gap-1 mr-1">
              {[
                { id: 'home' as const, label: isHi ? 'दुकान' : 'Home', Icon: Home },
                { id: 'ai' as const, label: isHi ? 'AI व राशन' : 'AI & Ration', Icon: Sparkles },
                { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList },
                { id: 'account' as const, label: isHi ? 'खाता' : 'Account', Icon: User },
              ].map((nav) => (
                <button
                  key={nav.id}
                  type="button"
                  onClick={() => setTab(nav.id)}
                  className={`px-3 py-1.5 rounded-xl text-xs font-extrabold flex items-center gap-1.5 transition ${
                    tab === nav.id ? 'bg-emerald-600 text-white shadow-xs' : 'text-slate-600 hover:bg-slate-100'
                  }`}
                >
                  <nav.Icon className="w-3.5 h-3.5" />
                  {nav.label}
                </button>
              ))}
            </nav>

            <button
              type="button"
              onClick={() => setTab('cart')}
              className={`relative px-3 py-1.5 rounded-xl text-xs font-extrabold flex items-center gap-1.5 transition ${
                tab === 'cart' ? 'bg-emerald-700 text-white' : 'bg-emerald-50 text-emerald-800 border border-emerald-200 hover:bg-emerald-100'
              }`}
            >
              <ShoppingCart className="w-4 h-4" />
              <span className="hidden sm:inline">{formatInr(cartSubtotal)}</span>
              {totalCartItems > 0 && (
                <span className="px-1.5 py-0.2 rounded-full bg-emerald-600 text-white text-[10px] font-black">
                  {totalCartItems}
                </span>
              )}
            </button>

            <button
              type="button"
              onClick={toggleLanguage}
              className="p-2 rounded-xl border border-slate-200 text-slate-700 hover:bg-slate-50 text-xs font-bold flex items-center gap-1"
              title="Toggle Hindi/English"
            >
              <Globe className="w-3.5 h-3.5" />
              <span className="hidden sm:inline">{isHi ? 'EN' : 'हिन्दी'}</span>
            </button>

            {user ? (
              <button
                type="button"
                onClick={() => setTab('orders')}
                className="relative p-2 rounded-xl border border-slate-200 text-slate-700 hover:bg-slate-50"
                title="Notifications"
              >
                <Bell className="w-4 h-4" />
                {unreadCount > 0 && (
                  <span className="absolute -top-1 -right-1 w-4 h-4 rounded-full bg-red-600 text-white text-[9px] font-black flex items-center justify-center">
                    {unreadCount}
                  </span>
                )}
              </button>
            ) : (
              <button
                type="button"
                onClick={() => setStage('login')}
                className="px-3 py-1.5 rounded-xl bg-slate-900 hover:bg-slate-800 text-white text-xs font-extrabold"
              >
                {isHi ? 'लॉगिन' : 'Login'}
              </button>
            )}
          </div>
        </div>
      </header>

      {/* Main Content Container */}
      <main className="max-w-7xl w-full mx-auto px-3 sm:px-6 py-4 sm:py-6 flex-1">
        {/* TAB: HOME */}
        {tab === 'home' && (
          <div className="space-y-5">
            {/* Hero Banner */}
            <div className="rounded-3xl bg-gradient-to-r from-emerald-700 via-emerald-600 to-green-700 text-white p-5 sm:p-7 shadow-lg flex flex-col sm:flex-row sm:items-center justify-between gap-4">
              <div className="space-y-1.5">
                <span className="inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-full bg-white/15 text-[11px] font-extrabold">
                  <MapPin className="w-3 h-3" />
                  {activeLoc.village || activeLoc.label} • {MAX_DELIVERY_RADIUS_KM} km Zone
                </span>
                <h1 className="text-xl sm:text-2xl font-black tracking-tight">
                  {isHi
                    ? 'गाँव की असली दुकानों से सीधा ताज़ा सामान'
                    : 'Fresh Groceries Direct From Your Village Dukaan'}
                </h1>
                <p className="text-xs sm:text-sm text-emerald-50 font-medium">
                  {isHi
                    ? 'सिर्फ ₹3 प्लेटफ़ॉर्म शुल्क • ₹15 से शुरू डिलीवरी • ऑनलाइन UPI व COD दोनों उपलब्ध'
                    : 'Flat ₹3 Platform Fee • Delivery from ₹15 • Online UPI & Cash on Delivery'}
                </p>
              </div>
              <div className="flex flex-wrap gap-2 shrink-0">
                <button
                  type="button"
                  onClick={() => setTab('ai')}
                  className="px-4 py-2.5 rounded-2xl bg-white text-emerald-800 text-xs font-extrabold shadow-sm hover:bg-emerald-50 flex items-center gap-1.5"
                >
                  <Sparkles className="w-4 h-4" />
                  {isHi ? 'AI से राशन मंगाएँ' : 'Order via AI Assistant'}
                </button>
              </div>
            </div>

            {catalogError && (
              <div className="p-4 rounded-2xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700 flex items-center justify-between gap-3">
                <span className="flex items-center gap-2">
                  <AlertCircle className="w-4 h-4 shrink-0" />
                  {catalogError}
                </span>
                <button
                  type="button"
                  onClick={() => void loadStoresAndProducts()}
                  className="px-3 py-1.5 rounded-lg bg-red-600 text-white font-bold"
                >
                  Retry
                </button>
              </div>
            )}

            {/* Categories Strip */}
            <div className="flex items-center gap-2 overflow-x-auto pb-1 no-scrollbar">
              <button
                type="button"
                onClick={() => setSelectedCategory('ALL')}
                className={`px-3.5 py-2 rounded-xl text-xs font-extrabold whitespace-nowrap border transition ${
                  selectedCategory === 'ALL'
                    ? 'bg-emerald-600 text-white border-emerald-600'
                    : 'bg-white text-slate-700 border-slate-200 hover:bg-slate-50'
                }`}
              >
                {isHi ? 'सभी श्रेणी' : 'All Categories'}
              </button>
              {categories.map((c) => {
                const active = selectedCategory.toLowerCase() === (c.name_en || c.id).toLowerCase();
                return (
                  <button
                    key={c.id}
                    type="button"
                    onClick={() => setSelectedCategory(c.name_en)}
                    className={`px-3.5 py-2 rounded-xl text-xs font-extrabold whitespace-nowrap border transition ${
                      active
                        ? 'bg-emerald-600 text-white border-emerald-600'
                        : 'bg-white text-slate-700 border-slate-200 hover:bg-slate-50'
                    }`}
                  >
                    {isHi ? c.name_hi : c.name_en}
                  </button>
                );
              })}
            </div>

            {/* Nearby Stores Row */}
            <section className="space-y-2.5">
              <div className="flex items-center justify-between">
                <h2 className="text-sm sm:text-base font-extrabold text-slate-900 flex items-center gap-2">
                  <Store className="w-4 h-4 text-emerald-600" />
                  {isHi
                    ? `आपके पास उपलब्ध दुकानें (${stores.length})`
                    : `Nearby Village Stores (${stores.length})`}
                </h2>
                <button
                  type="button"
                  onClick={() => setLocationModalOpen(true)}
                  className="text-xs font-extrabold text-emerald-700 hover:underline"
                >
                  {isHi ? 'लोकेशन बदलें' : 'Change Location'}
                </button>
              </div>

              {loadingCatalog ? (
                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3">
                  {[1, 2, 3].map((i) => (
                    <div key={i} className="h-24 rounded-2xl bg-white border border-slate-200 animate-pulse p-4" />
                  ))}
                </div>
              ) : stores.length === 0 ? (
                <div className="p-6 rounded-2xl bg-white border border-slate-200 text-center space-y-2">
                  <p className="text-sm font-extrabold text-slate-800">
                    {isHi
                      ? `${activeLoc.label} के 8 किमी के भीतर अभी कोई सक्रिय दुकान नहीं मिली।`
                      : `No active stores found within ${MAX_DELIVERY_RADIUS_KM} km of ${activeLoc.label}.`}
                  </p>
                  <button
                    type="button"
                    onClick={() =>
                      setActiveLoc({
                        ...DEFAULT_ACTIVE_LOC,
                      })
                    }
                    className="px-4 py-2 rounded-xl bg-emerald-600 text-white text-xs font-extrabold"
                  >
                    {isHi ? 'चतुर्शी हब पर वापस जाएँ' : 'Switch to Pilot Hub (Chaturshi)'}
                  </button>
                </div>
              ) : (
                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3">
                  {stores.map((st) => {
                    const selected = st.id === selectedStore?.id;
                    return (
                      <button
                        key={st.id}
                        type="button"
                        onClick={() => setSelectedStoreId(st.id)}
                        className={`p-4 rounded-2xl border-2 text-left transition flex items-start justify-between gap-3 ${
                          selected
                            ? 'border-emerald-600 bg-emerald-50/70 shadow-sm'
                            : 'border-slate-200 bg-white hover:border-emerald-300'
                        }`}
                      >
                        <div className="min-w-0">
                          <div className="flex items-center gap-2">
                            <span className="text-sm font-extrabold text-slate-900 truncate">{st.shop_name}</span>
                          </div>
                          <p className="text-xs text-slate-500 mt-0.5 truncate">
                            {st.category} • {st.village}, {st.block}
                          </p>
                          <div className="flex items-center gap-2 mt-2 text-[11px] font-bold">
                            <span className="inline-flex items-center gap-0.5 text-amber-600">
                              <Star className="w-3.5 h-3.5 fill-amber-400 text-amber-400" />
                              {(st.rating || 4.8).toFixed(1)}
                            </span>
                            {st.distance_km != null && (
                              <span className="text-slate-600">{st.distance_km.toFixed(1)} km</span>
                            )}
                          </div>
                        </div>
                        <StatusBadge status={st.is_online ? 'ONLINE' : 'OFFLINE'} />
                      </button>
                    );
                  })}
                </div>
              )}
            </section>

            {/* Products Grid */}
            {stores.length > 0 && (
              <section className="space-y-3">
                <div className="flex items-center justify-between">
                  <h2 className="text-sm sm:text-base font-extrabold text-slate-900">
                    {searchQuery.trim()
                      ? isHi
                        ? `"${searchQuery}" के परिणाम (${displayedProducts.length})`
                        : `Search results for "${searchQuery}" (${displayedProducts.length})`
                      : isHi
                      ? `${selectedStore?.shop_name || 'दुकान'} के उत्पाद (${displayedProducts.length})`
                      : `${selectedStore?.shop_name || 'Store'} Products (${displayedProducts.length})`}
                  </h2>
                </div>

                {displayedProducts.length === 0 ? (
                  <div className="p-8 rounded-2xl bg-white border border-slate-200 text-center text-xs text-slate-500">
                    {isHi ? 'इस श्रेणी या खोज में कोई उत्पाद नहीं मिला।' : 'No matching items found in this store/category.'}
                  </div>
                ) : (
                  <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-5 gap-3">
                    {displayedProducts.map((p) => {
                      const unitPrice = p.customer_price ?? p.price;
                      const qty = cartQtyMap[p.id] || 0;
                      const stName = storeNameMap[p.store_id] || selectedStore?.shop_name || 'GaonBazaar Store';
                      const outOfStock = !p.in_stock || p.stock_quantity <= 0;
                      return (
                        <div
                          key={p.id}
                          className="bg-white rounded-2xl border border-slate-200 overflow-hidden flex flex-col justify-between shadow-xs hover:shadow-md transition"
                        >
                          <div>
                            <ProductThumbnail src={p.image_url} alt={isHi ? p.name_hi : p.name_en} className="w-full h-32 sm:h-36" />
                            <div className="p-3 space-y-1">
                              <div className="text-[10px] font-bold uppercase tracking-wider text-emerald-700 truncate">
                                {p.category} • {p.unit}
                              </div>
                              <h3 className="text-xs sm:text-sm font-extrabold text-slate-900 line-clamp-2 leading-snug">
                                {isHi ? p.name_hi : p.name_en}
                              </h3>
                              {searchQuery.trim() && (
                                <p className="text-[10px] text-slate-500 truncate">{stName}</p>
                              )}
                            </div>
                          </div>

                          <div className="px-3 pb-3 pt-1 flex items-center justify-between gap-2">
                            <div>
                              <div className="text-sm font-black text-slate-900">{formatInr(unitPrice)}</div>
                              {p.mrp && p.mrp > unitPrice && (
                                <div className="text-[10px] text-slate-400 line-through">{formatInr(p.mrp)}</div>
                              )}
                            </div>

                            {outOfStock ? (
                              <span className="px-2 py-1 rounded-lg bg-slate-100 text-[10px] font-bold text-slate-500">
                                {isHi ? 'स्टॉक समाप्त' : 'Out'}
                              </span>
                            ) : qty === 0 ? (
                              <button
                                type="button"
                                onClick={() => addProductToCart(p, stName, 1)}
                                className="px-3 py-1.5 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold transition active:scale-95"
                              >
                                {isHi ? '+ जोड़ें' : '+ Add'}
                              </button>
                            ) : (
                              <div className="flex items-center gap-1.5 bg-emerald-50 border border-emerald-200 rounded-xl px-1.5 py-1">
                                <button
                                  type="button"
                                  onClick={() => addProductToCart(p, stName, -1)}
                                  className="w-6 h-6 rounded-lg bg-white text-emerald-800 flex items-center justify-center font-bold shadow-2xs"
                                >
                                  <Minus className="w-3.5 h-3.5" />
                                </button>
                                <span className="text-xs font-black text-emerald-900 min-w-[14px] text-center">
                                  {qty}
                                </span>
                                <button
                                  type="button"
                                  onClick={() => addProductToCart(p, stName, 1)}
                                  className="w-6 h-6 rounded-lg bg-emerald-600 text-white flex items-center justify-center font-bold"
                                >
                                  <Plus className="w-3.5 h-3.5" />
                                </button>
                              </div>
                            )}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </section>
            )}
            <LegalFooter lang={lang} />
          </div>
        )}

        {/* TAB: AI ASSISTANT & MONTHLY RATION */}
        {tab === 'ai' && (
          <div className="max-w-3xl mx-auto space-y-4">
            <div className="flex gap-2">
              <button
                type="button"
                onClick={() => setAiSubTab('assistant')}
                className={`flex-1 py-2.5 rounded-xl text-xs font-extrabold border transition flex items-center justify-center gap-1.5 ${
                  aiSubTab === 'assistant'
                    ? 'bg-emerald-600 text-white border-emerald-600'
                    : 'bg-white text-slate-700 border-slate-200'
                }`}
              >
                <Bot className="w-4 h-4" />
                {isHi ? 'AI स्मार्ट शॉपिंग सहायक' : 'AI Shopping Assistant'}
              </button>
              <button
                type="button"
                onClick={() => setAiSubTab('ration')}
                className={`flex-1 py-2.5 rounded-xl text-xs font-extrabold border transition flex items-center justify-center gap-1.5 ${
                  aiSubTab === 'ration'
                    ? 'bg-emerald-600 text-white border-emerald-600'
                    : 'bg-white text-slate-700 border-slate-200'
                }`}
              >
                <ShoppingBag className="w-4 h-4" />
                {isHi ? 'मासिक राशन सूची' : 'Monthly Ration List'}
              </button>
            </div>

            {aiSubTab === 'assistant' ? (
              <div className="bg-white rounded-3xl border border-slate-200 p-4 sm:p-6 space-y-4 shadow-xs">
                <div className="flex items-center gap-3">
                  <div className="w-10 h-10 rounded-2xl bg-emerald-100 text-emerald-700 flex items-center justify-center">
                    <Sparkles className="w-5 h-5" />
                  </div>
                  <div>
                    <h2 className="text-sm sm:text-base font-extrabold text-slate-900">
                      {isHi ? 'हिंदी / हिंग्लिश में बोलकर या लिखकर सामान मंगाएँ' : 'Shop Naturally in Hindi, Hinglish or English'}
                    </h2>
                    <p className="text-xs text-slate-500">
                      {isHi ? 'केवल लाइव उपलब्ध स्टॉक से सीधे कार्ट में जुड़ता है' : 'Matches live store inventory & adds straight to cart'}
                    </p>
                  </div>
                </div>

                <div className="flex flex-wrap gap-2">
                  {[
                    isHi ? '1 लीटर दूध जोड़ें' : 'Add 1 litre milk',
                    isHi ? '2 किलो आलू और 1 किलो प्याज' : '2 kg aloo and 1 kg onion',
                    isHi ? '5 किलो आटा दिखाओ' : 'Find 5 kg atta',
                    isHi ? 'मेरा कार्ट दिखाओ' : 'Show my cart',
                  ].map((chip) => (
                    <button
                      key={chip}
                      type="button"
                      onClick={() => void sendAiPrompt(chip)}
                      className="px-3 py-1.5 rounded-full bg-emerald-50 border border-emerald-200 text-[11px] font-bold text-emerald-800 hover:bg-emerald-100"
                    >
                      {chip}
                    </button>
                  ))}
                </div>

                <div className="min-h-[220px] max-h-96 overflow-y-auto space-y-3 p-3.5 rounded-2xl bg-slate-50 border border-slate-200">
                  {aiMessages.length === 0 ? (
                    <p className="text-xs text-slate-500 text-center py-12">
                      {isHi ? 'ऊपर किसी बटन पर टैप करें या अपनी ज़रूरत लिखें।' : 'Tap a quick suggestion above or type what groceries you need.'}
                    </p>
                  ) : (
                    aiMessages.map((m, idx) => (
                      <div key={idx} className={`space-y-1.5 ${m.from === 'user' ? 'text-right' : ''}`}>
                        <div
                          className={`inline-block text-left text-xs px-3.5 py-2.5 rounded-2xl max-w-[88%] ${
                            m.from === 'user'
                              ? 'bg-emerald-600 text-white'
                              : 'bg-white border border-slate-200 text-slate-800'
                          }`}
                        >
                          {m.text}
                        </div>
                        {m.redirectSupport && (
                          <div>
                            <button
                              type="button"
                              onClick={() => setTab('account')}
                              className="text-[11px] font-extrabold text-emerald-700 underline"
                            >
                              {isHi ? 'सहायता चैट खोलें →' : 'Open Support Chat →'}
                            </button>
                          </div>
                        )}
                      </div>
                    ))
                  )}
                </div>

                <form
                  onSubmit={(e) => {
                    e.preventDefault();
                    void sendAiPrompt();
                  }}
                  className="flex gap-2"
                >
                  <input
                    type="text"
                    value={aiInput}
                    onChange={(e) => setAiInput(e.target.value)}
                    placeholder={isHi ? 'उदा. 2 किलो आटा और 1 लीटर तेल जोड़ो...' : 'e.g. Add 5kg atta and 1L mustard oil...'}
                    className="flex-1 px-3.5 py-2.5 rounded-2xl border border-slate-300 text-xs sm:text-sm outline-none focus:ring-2 focus:ring-emerald-500"
                  />
                  <button
                    type="button"
                    onClick={startVoiceSearch}
                    className="p-2.5 rounded-2xl border border-slate-300 text-slate-700 hover:bg-slate-50"
                  >
                    <Mic className="w-4 h-4" />
                  </button>
                  <button
                    type="submit"
                    disabled={aiBusy}
                    className="px-4 py-2.5 rounded-2xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold flex items-center gap-1.5"
                  >
                    {aiBusy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
                  </button>
                </form>
              </div>
            ) : (
              <div className="bg-white rounded-3xl border border-slate-200 p-4 sm:p-6 space-y-4">
                <h2 className="text-sm sm:text-base font-extrabold text-slate-900">
                  {isHi ? 'आपकी मासिक राशन सूची' : 'Your Monthly Ration Lists'}
                </h2>
                {!user ? (
                  <div className="p-4 rounded-2xl bg-slate-50 border border-slate-200 text-center space-y-2">
                    <p className="text-xs text-slate-600">
                      {isHi ? 'अपनी मासिक राशन सूची देखने और एक टैप में ऑर्डर करने के लिए लॉगिन करें।' : 'Sign in with OTP to view & reorder your saved Monthly Ration List.'}
                    </p>
                    <button
                      type="button"
                      onClick={() => setStage('login')}
                      className="px-4 py-2 rounded-xl bg-emerald-600 text-white text-xs font-extrabold"
                    >
                      {isHi ? 'लॉगिन करें' : 'Sign In'}
                    </button>
                  </div>
                ) : rationLists.length === 0 ? (
                  <p className="text-xs text-slate-500">{isHi ? 'कोई राशन सूची लोड नहीं हुई।' : 'Loading ration lists...'}</p>
                ) : (
                  rationLists.map((lst) => (
                    <div key={lst.id} className="p-4 rounded-2xl border border-slate-200 bg-slate-50 space-y-3">
                      <div className="flex items-center justify-between gap-2">
                        <div>
                          <h3 className="text-sm font-extrabold text-slate-900">{lst.name}</h3>
                          <p className="text-[11px] text-slate-500">{lst.items.length} items</p>
                        </div>
                        <button
                          type="button"
                          disabled={rationBusy}
                          onClick={() => void validateRationIntoCart(lst.id)}
                          className="px-3.5 py-2 rounded-xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-extrabold flex items-center gap-1.5"
                        >
                          {rationBusy && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                          {isHi ? 'सभी उपलब्ध कार्ट में डालें' : 'Add All Available to Cart'}
                        </button>
                      </div>
                      <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                        {lst.items.map((it) => (
                          <div key={it.id} className="px-3 py-2 rounded-xl bg-white border border-slate-200 text-xs flex justify-between">
                            <span className="font-bold text-slate-800">{isHi ? it.product_name_hi || it.product_name_en : it.product_name_en}</span>
                            <span className="text-slate-500">
                              {it.quantity} × {it.unit}
                            </span>
                          </div>
                        ))}
                      </div>
                    </div>
                  ))
                )}
              </div>
            )}
          </div>
        )}

        {/* TAB: CART */}
        {tab === 'cart' && (
          <div className="max-w-3xl mx-auto space-y-4">
            <h2 className="text-lg font-extrabold text-slate-900 flex items-center gap-2">
              <ShoppingCart className="w-5 h-5 text-emerald-600" />
              {isHi ? `आपका कार्ट (${totalCartItems})` : `Your Cart (${totalCartItems})`}
            </h2>

            {cart.length === 0 ? (
              <div className="bg-white rounded-3xl border border-slate-200 p-8 text-center space-y-3">
                <Package className="w-10 h-10 text-emerald-600 mx-auto" />
                <p className="text-sm font-extrabold text-slate-800">
                  {isHi ? 'आपका कार्ट अभी खाली है' : 'Your cart is empty'}
                </p>
                <button
                  type="button"
                  onClick={() => setTab('home')}
                  className="px-5 py-2.5 rounded-xl bg-emerald-600 text-white text-xs font-extrabold"
                >
                  {isHi ? 'सामान देखें' : 'Browse Groceries'}
                </button>
              </div>
            ) : (
              <div className="bg-white rounded-3xl border border-slate-200 p-4 sm:p-6 space-y-4">
                <div className="flex items-center justify-between border-b border-slate-100 pb-3">
                  <div>
                    <div className="text-xs font-bold text-slate-500">{isHi ? 'दुकान' : 'Store'}</div>
                    <div className="text-sm font-extrabold text-slate-900">{cart[0].storeName}</div>
                  </div>
                  <button
                    type="button"
                    onClick={() => setCart([])}
                    className="text-xs font-bold text-red-600 hover:underline flex items-center gap-1"
                  >
                    <Trash2 className="w-3.5 h-3.5" />
                    {isHi ? 'कार्ट खाली करें' : 'Clear Cart'}
                  </button>
                </div>

                <div className="divide-y divide-slate-100">
                  {cart.map((it) => (
                    <div key={it.productId} className="py-3 flex items-center justify-between gap-3">
                      <div className="flex items-center gap-3 min-w-0">
                        <ProductThumbnail src={it.imageUrl} alt={it.nameEn} className="w-12 h-12 rounded-xl shrink-0" />
                        <div className="min-w-0">
                          <div className="text-xs sm:text-sm font-extrabold text-slate-900 truncate">
                            {isHi ? it.nameHi : it.nameEn}
                          </div>
                          <div className="text-[11px] text-slate-500">
                            {it.unit} • {formatInr(it.price)}
                          </div>
                        </div>
                      </div>
                      <div className="flex items-center gap-3 shrink-0">
                        <div className="flex items-center gap-1.5 bg-emerald-50 border border-emerald-200 rounded-xl px-1.5 py-1">
                          <button
                            type="button"
                            onClick={() =>
                              addProductToCart(
                                {
                                  id: it.productId,
                                  store_id: it.storeId,
                                  name_en: it.nameEn,
                                  name_hi: it.nameHi,
                                  unit: it.unit,
                                  price: it.price,
                                  stock_quantity: it.maxStock,
                                  in_stock: true,
                                },
                                it.storeName,
                                -1
                              )
                            }
                            className="w-6 h-6 rounded-lg bg-white text-emerald-800 flex items-center justify-center font-bold"
                          >
                            <Minus className="w-3.5 h-3.5" />
                          </button>
                          <span className="text-xs font-black min-w-[16px] text-center">{it.quantity}</span>
                          <button
                            type="button"
                            onClick={() =>
                              addProductToCart(
                                {
                                  id: it.productId,
                                  store_id: it.storeId,
                                  name_en: it.nameEn,
                                  name_hi: it.nameHi,
                                  unit: it.unit,
                                  price: it.price,
                                  stock_quantity: it.maxStock,
                                  in_stock: true,
                                },
                                it.storeName,
                                1
                              )
                            }
                            className="w-6 h-6 rounded-lg bg-emerald-600 text-white flex items-center justify-center font-bold"
                          >
                            <Plus className="w-3.5 h-3.5" />
                          </button>
                        </div>
                        <div className="text-sm font-extrabold text-slate-900 min-w-[60px] text-right">
                          {formatInr(it.price * it.quantity)}
                        </div>
                      </div>
                    </div>
                  ))}
                </div>

                <div className="pt-2 border-t border-slate-200 flex items-center justify-between">
                  <div>
                    <div className="text-xs text-slate-500">{isHi ? 'सामान का कुल योग' : 'Items Subtotal'}</div>
                    <div className="text-lg font-black text-slate-900">{formatInr(cartSubtotal)}</div>
                  </div>
                  <button
                    type="button"
                    onClick={() => {
                      if (!user) {
                        setStage('login');
                        return;
                      }
                      setCheckoutOpen(true);
                    }}
                    className="px-6 py-3 rounded-2xl bg-emerald-600 hover:bg-emerald-700 text-white text-sm font-extrabold shadow-md transition"
                  >
                    {isHi ? 'चेकआउट के लिए आगे बढ़ें' : 'Proceed to Checkout'}
                  </button>
                </div>
              </div>
            )}
          </div>
        )}

        {/* TAB: ORDERS */}
        {tab === 'orders' && (
          <div className="max-w-3xl mx-auto space-y-5">
            <div className="flex items-center justify-between">
              <h2 className="text-lg font-extrabold text-slate-900">
                {isHi ? 'आपके ऑर्डर और लाइव ट्रैकिंग' : 'Your Orders & Live Tracking'}
              </h2>
              {user && (
                <button
                  type="button"
                  onClick={() => void loadAuthenticatedUserData()}
                  className="text-xs font-extrabold text-emerald-700 hover:underline"
                >
                  {isHi ? 'रीफ्रेश करें' : 'Refresh'}
                </button>
              )}
            </div>

            {!user ? (
              <div className="bg-white rounded-3xl border border-slate-200 p-8 text-center space-y-3">
                <p className="text-sm font-bold text-slate-700">
                  {isHi ? 'अपने ऑर्डर और डिलीवरी OTP देखने के लिए लॉगिन करें।' : 'Sign in with OTP to view your orders & live delivery map.'}
                </p>
                <button
                  type="button"
                  onClick={() => setStage('login')}
                  className="px-5 py-2.5 rounded-xl bg-emerald-600 text-white text-xs font-extrabold"
                >
                  {isHi ? 'मोबाइल OTP लॉगिन' : 'Sign In with OTP'}
                </button>
              </div>
            ) : orders.length === 0 ? (
              <div className="bg-white rounded-3xl border border-slate-200 p-8 text-center space-y-3">
                <p className="text-sm font-bold text-slate-700">
                  {isHi ? 'अभी तक कोई ऑर्डर नहीं मिला।' : 'No orders placed yet.'}
                </p>
                <button
                  type="button"
                  onClick={() => setTab('home')}
                  className="px-5 py-2.5 rounded-xl bg-emerald-600 text-white text-xs font-extrabold"
                >
                  {isHi ? 'खरीदारी शुरू करें' : 'Start Shopping'}
                </button>
              </div>
            ) : (
              <>
                {activeOrders.length > 0 && (
                  <div className="space-y-2.5">
                    <h3 className="text-xs font-extrabold uppercase tracking-wider text-emerald-700">
                      {isHi ? `सक्रिय ऑर्डर (${activeOrders.length})` : `Active Orders (${activeOrders.length})`}
                    </h3>
                    {activeOrders.map((o) => (
                      <button
                        key={o.id}
                        type="button"
                        onClick={() => setSelectedOrder(o)}
                        className="w-full text-left p-4 rounded-2xl bg-white border-2 border-emerald-200 hover:border-emerald-400 shadow-xs space-y-2 transition"
                      >
                        <div className="flex items-center justify-between gap-2">
                          <span className="text-sm font-extrabold text-slate-900">
                            {o.store_name} • #{o.order_id || o.id.slice(0, 8)}
                          </span>
                          <StatusBadge status={o.status} />
                        </div>
                        <div className="flex flex-wrap items-center justify-between text-xs text-slate-600 gap-2">
                          <span>
                            {formatInr(o.total_amount)} • {o.payment_method} ({o.payment_status})
                          </span>
                          {o.delivery_otp && (
                            <span className="px-2.5 py-0.5 rounded-lg bg-emerald-50 border border-emerald-200 font-black text-emerald-800">
                              OTP: {o.delivery_otp}
                            </span>
                          )}
                        </div>
                      </button>
                    ))}
                  </div>
                )}

                {pastOrders.length > 0 && (
                  <div className="space-y-2.5">
                    <h3 className="text-xs font-extrabold uppercase tracking-wider text-slate-500">
                      {isHi ? `पिछले ऑर्डर (${pastOrders.length})` : `Past Orders (${pastOrders.length})`}
                    </h3>
                    {pastOrders.map((o) => (
                      <button
                        key={o.id}
                        type="button"
                        onClick={() => setSelectedOrder(o)}
                        className="w-full text-left p-4 rounded-2xl bg-white border border-slate-200 hover:bg-slate-50 space-y-1.5 transition"
                      >
                        <div className="flex items-center justify-between gap-2">
                          <span className="text-sm font-bold text-slate-900">
                            {o.store_name} • #{o.order_id || o.id.slice(0, 8)}
                          </span>
                          <StatusBadge status={o.status} />
                        </div>
                        <div className="text-xs text-slate-500 flex justify-between">
                          <span>{formatInr(o.total_amount)} • {o.payment_method}</span>
                          <span>{new Date(o.placed_at).toLocaleDateString()}</span>
                        </div>
                      </button>
                    ))}
                  </div>
                )}
              </>
            )}
          </div>
        )}

        {/* TAB: ACCOUNT */}
        {tab === 'account' && (
          <CustomerAccountTab
            lang={lang}
            user={user}
            addresses={addresses}
            onToggleLang={toggleLanguage}
            onUserUpdated={(next) => setUser(next)}
            onOpenLocationModal={() => setLocationModalOpen(true)}
            onRequireLogin={() => setStage('login')}
          />
        )}
      </main>

      {/* Mobile Bottom Navigation */}
      <nav className="md:hidden fixed bottom-0 inset-x-0 z-30 bg-white border-t border-slate-200 grid grid-cols-5 py-1.5 px-1 shadow-[0_-4px_12px_rgba(0,0,0,0.06)]">
        {[
          { id: 'home' as const, label: isHi ? 'दुकान' : 'Home', Icon: Home },
          { id: 'ai' as const, label: 'AI', Icon: Sparkles },
          { id: 'cart' as const, label: isHi ? 'कार्ट' : 'Cart', Icon: ShoppingCart, badge: totalCartItems },
          { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList, badge: activeOrders.length },
          { id: 'account' as const, label: isHi ? 'खाता' : 'Account', Icon: User },
        ].map((item) => {
          const active = tab === item.id;
          return (
            <button
              key={item.id}
              type="button"
              onClick={() => setTab(item.id)}
              className={`relative flex flex-col items-center justify-center py-1 rounded-xl text-[10px] font-extrabold ${
                active ? 'text-emerald-700' : 'text-slate-500'
              }`}
            >
              <item.Icon className={`w-5 h-5 ${active ? 'text-emerald-600' : ''}`} />
              <span>{item.label}</span>
              {item.badge != null && item.badge > 0 && (
                <span className="absolute top-0.5 right-3 min-w-[16px] h-4 px-1 rounded-full bg-emerald-600 text-white text-[9px] font-black flex items-center justify-center">
                  {item.badge}
                </span>
              )}
            </button>
          );
        })}
      </nav>

      {/* Modals */}
      <CustomerLocationModal
        open={locationModalOpen}
        lang={lang}
        isLoggedIn={Boolean(user)}
        userName={user?.name}
        userPhone={user?.phone}
        activeLocation={activeLoc}
        addresses={addresses}
        onClose={() => setLocationModalOpen(false)}
        onSelectLocation={(loc) => setActiveLoc(loc)}
        onAddressesUpdated={(next) => setAddresses(next)}
        onRequireLogin={() => {
          setLocationModalOpen(false);
          setStage('login');
        }}
      />

      <CustomerCheckoutModal
        open={checkoutOpen}
        lang={lang}
        user={user}
        cart={cart}
        addresses={addresses}
        selectedAddressId={activeLoc.addressId}
        gatewayStatus={gatewayStatus}
        onClose={() => setCheckoutOpen(false)}
        onOpenLocationPicker={() => {
          setCheckoutOpen(false);
          setLocationModalOpen(true);
        }}
        onOrderSuccess={(created) => {
          setCheckoutOpen(false);
          setCart([]);
          setTab('orders');
          setSelectedOrder(created);
          void loadAuthenticatedUserData();
          showToast(isHi ? 'ऑर्डर सफलतापूर्वक दर्ज हुआ ✓' : 'Order placed successfully ✓');
        }}
        onRequireLogin={() => {
          setCheckoutOpen(false);
          setStage('login');
        }}
      />

      <CustomerOrderDetailModal
        order={selectedOrder}
        lang={lang}
        onClose={() => setSelectedOrder(null)}
        onOrderUpdated={() => {
          void loadAuthenticatedUserData().then(() => {
            if (selectedOrder) {
              apiFetch<OrderRecord>('customer', `/orders/${selectedOrder.id}`)
                .then((fresh) => setSelectedOrder(fresh))
                .catch(() => null);
            }
          });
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

export default CustomerApp;
