import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  AlertCircle,
  Apple,
  ArrowLeft,
  CheckCircle2,
  ClipboardList,
  Clock,
  Cookie,
  Footprints,
  Globe,
  Grid,
  Home,
  LampDesk,
  Laptop,
  Lightbulb,
  Loader2,
  MapPin,
  Menu,
  Mic,
  Minus,
  Navigation,
  Package,
  PhoneOff,
  Plug,
  Plus,
  RefreshCw,
  Ruler,
  Search,
  Send,
  ShieldCheck,
  Shirt,
  ShoppingBag,
  ShoppingCart,
  Smartphone,
  Sparkles,
  SquarePen,
  Star,
  Store,
  Sun,
  Trash2,
  Truck,
  Tv,
  User,
  Utensils,
  Volume2,
  VolumeX,
  X,
} from 'lucide-react';
import {
  apiFetch,
  calculateDeliveryFeeClient,
  CUSTOMER_MAIN_CATEGORIES,
  DEFAULT_COORDS,
  fetchDeliveryConfig,
  formatInr,
  getRoleLang,
  getRoleUser,
  hasRoleSession,
  hasSavedRoleLang,
  haversineDistanceKm,
  MAX_DELIVERY_RADIUS_KM,
  PLATFORM_FEE_INR,
  postAiConversation,
  streamAiConversation,
  getAiUsage,
  updateAiVoicePreference,
  fetchAiVoicePreview,
  createAiLiveTicket,
  buildAiLiveWsUrl,
  resolveMainCategoryIdForRaw,
  resolveMediaUrl,
  safeReadJson,
  safeWriteJson,
  setRoleLang,
  updateRoleUserCache,
  type AddressItem,
  type AiMatchedProduct,
  type AiQueryResponse,
  type CategoryItem,
  type AppConfig,
  type DeliveryConfigInfo,
  type OrderRecord,
  type PaymentGatewayStatus,
  type PortalLang,
  type PortalUser,
  type ProductItem,
  type ProductVariantItem,
  type RationListRecord,
  type StoreItem,
} from '../shared/apiClient';
import {
  GB_BG_LIGHT,
  LanguageSelectionView,
  NotificationBellButton,
  NotificationSheetModal,
  PhoneOtpAuthView,
  ProductThumbnail,
  SplashScreenView,
  StatusBadge,
  type NotificationItemData,
} from '../shared/components';
import CustomerLocationModal, { type ActiveLocation } from './CustomerLocationModal';
import CustomerCheckoutModal, { type CartEntry } from './CustomerCheckoutModal';
import CustomerOrderDetailModal from './CustomerOrderDetailModal';
import CustomerAccountTab from './CustomerAccountTab';

type CustomerTab = 'home' | 'ai' | 'cart' | 'orders' | 'account';
type OrdersSubTab = 'all' | 'active' | 'delivered' | 'cancelled' | 'ration';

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
  onerror: ((ev?: { error?: string }) => void) | null;
  onend: (() => void) | null;
  start: () => void;
  stop?: () => void;
  abort?: () => void;
}

const CART_STORAGE_KEY = 'gb_customer_cart_v2';
const LOC_STORAGE_KEY = 'gb_customer_active_location_v3';

const EMPTY_ACTIVE_LOC: ActiveLocation = {
  lat: 0,
  lng: 0,
  label: '',
  village: '',
  block: '',
  district: '',
  state: '',
  pin_code: '',
};

// Exact Hinglish synonyms from apps/customer/lib/screens/home_tab.dart
const HINGLISH_SYNONYMS: string[][] = [
  ['salt', 'namak', 'tata salt', 'नमक', 'टाटा नमक'],
  ['potato', 'potatoes', 'aloo', 'alu', 'aalu', 'आलू'],
  ['onion', 'onions', 'pyaz', 'pyaaz', 'kanda', 'प्याज', 'प्याज़'],
  ['tomato', 'tomatoes', 'tamatar', 'टमाटर'],
  ['chili', 'chilli', 'hari mirch', 'mirch', 'mirchi', 'लाल मिर्च', 'हरी मिर्च', 'मिर्च'],
  ['coriander', 'dhaniya', 'dhania', 'hara dhania', 'धनिया', 'हरा धनिया'],
  ['cauliflower', 'phool gobhi', 'gobhi', 'फूल गोभी', 'गोभी'],
  ['cabbage', 'patta gobhi', 'band gobhi', 'पत्ता गोभी'],
  ['okra', 'lady finger', 'ladyfinger', 'bhindi', 'भिंडी'],
  ['brinjal', 'baingan', 'eggplant', 'बैंगन'],
  ['pomegranate', 'anaar', 'anar', 'अनार'],
  ['carrot', 'gajar', 'गाजर'],
  ['ginger', 'adrak', 'अदरक'],
  ['banana', 'kela', 'keela', 'केला'],
  ['apple', 'apples', 'seb', 'sev', 'सेब'],
  ['milk', 'doodh', 'dudh', 'amul', 'sudha', 'दूध'],
  ['paneer', 'panir', 'पनीर'],
  ['curd', 'dahi', 'yogurt', 'दही'],
  ['ghee', 'desighee', 'घी', 'देसी घी'],
  ['atta', 'aata', 'chakki atta', 'wheat', 'flour', 'gehu', 'aashirvaad', 'आटा', 'गेहूं'],
  ['rice', 'chawal', 'sonam', 'basmati', 'चावल', 'सोनम'],
  ['sugar', 'cheeni', 'chini', 'shakkar', 'चीनी', 'शक्कर'],
  ['mustard', 'oil', 'tel', 'sarson', 'सरसों', 'तेल'],
  ['dal', 'arhar', 'toor', 'masoor', 'moong', 'दाल', 'अरहर'],
  ['tea', 'chai', 'chaipatti', 'चाय', 'चायपत्ती'],
  ['turmeric', 'haldi', 'हल्दी'],
  ['cumin', 'jeera', 'jira', 'जीरा'],
  ['soap', 'sabun', 'dettol', 'साबुन'],
  ['detergent', 'surf', 'surf excel', 'ghadi', 'सर्फ', 'डिटर्जेंट'],
  ['dishwash', 'vim', 'bartan', 'बर्तन'],
  ['broom', 'jhadu', 'jhaadu', 'gala', 'झाड़ू'],
  ['biscuit', 'biscuits', 'parle', 'बिस्कुट'],
  ['noodles', 'maggi', 'maggie', 'मैगी'],
  ['namkeen', 'bhujia', 'haldiram', 'नमकीन'],
  ['colgate', 'toothpaste', 'paste', 'brush', 'manjan', 'कोलगेट', 'टूथपेस्ट'],
  ['bulb', 'led', 'philips', '9w', '12w', 'बल्ब'],
  ['cable', 'charger', 'usb', 'type-c', 'adapter', 'earphone', 'earbuds', 'wireless earbuds', 'neckband', 'powerbank', 'power bank', 'mobile cover', 'tempered glass', 'चार्जर', 'केबल', 'ईयरफोन', 'कवर'],
  ['agarbatti', 'diya', 'deepak', 'pooja', 'puja', 'अगरबत्ती', 'दीपक', 'पूजा'],
  ['notebook', 'copy', 'kopi', 'classmate', 'कॉपी'],
  ['shirt', 'tshirt', 't-shirt', 'kurta', 'kurti', 'saree', 'sari', 'jeans', 'dress', 'suit', 'lehenga', 'kapda', 'kapde', 'fashion', 'कपड़े', 'शर्ट', 'साड़ी', 'कुर्ता', 'जींस'],
  ['shoe', 'shoes', 'sandal', 'slipper', 'chappal', 'joota', 'jooti', 'footwear', 'sneaker', 'जूता', 'चप्पल', 'सैंडल'],
  ['mobile', 'smartphone', 'phone', 'tablet', 'tab', '5g', 'मोबाइल', 'फ़ोन', 'टैबलेट'],
  ['laptop', 'computer', 'ssd', 'ram', 'keyboard', 'mouse', 'लैपटॉप', 'कंप्यूटर'],
  ['tv', 'television', 'smart tv', 'speaker', 'bluetooth', 'electronics', 'mixer', 'grinder', 'fan', 'cooler', 'iron', 'kettle', 'induction', 'appliance', 'मिक्सर', 'टीवी', 'पंखा', 'कूलर', 'इस्त्री'],
  ['thali', 'biryani', 'samosa', 'momos', 'chowmein', 'roti', 'paratha', 'dosa', 'idli', 'pizza', 'burger', 'food', 'khana', 'nashta', 'थाली', 'बिरयानी', 'समोसा', 'खाना', 'नाश्ता'],
  ['cream', 'lotion', 'lipstick', 'facewash', 'serum', 'kajal', 'shampoo', 'perfume', 'makeup', 'beauty', 'cosmetic', 'क्रीम', 'लोशन', 'शैम्पू', 'सौंदर्य'],
];

// Expanded marketplace categories aligned 1:1 with backend & Flutter apps
const MAIN_CATEGORY_ICONS: Record<string, React.ComponentType<{ className?: string }>> = {
  grocery_essentials: ShoppingBag,
  fruits_vegetables: Apple,
  dairy_milk: Package,
  food_restaurants: Utensils,
  fashion_footwear: Shirt,
  electronics_electricals: Tv,
  home_appliances: LampDesk,
  beauty_personal_care: Sparkles,
  home_kitchen: Home,
  cleaning_laundry: Sparkles,
  stationery_school: SquarePen,
  puja_religious: Sun,
};

const DEFAULT_CATEGORIES: Array<{
  id: string;
  name_hi: string;
  name_en: string;
  Icon: React.ComponentType<{ className?: string }>;
  image_url?: string | null;
  members?: string[];
}> = [
  { id: 'All', name_hi: 'सभी', name_en: 'All', Icon: Grid },
  ...CUSTOMER_MAIN_CATEGORIES.map((grp) => ({
    id: grp.id,
    name_hi: grp.name_hi,
    name_en: grp.name_en,
    Icon: MAIN_CATEGORY_ICONS[grp.id] || Package,
    members: grp.memberIds,
  })),
];

export interface CustomerAppProps {
  initialStage?: 'auto' | 'splash' | 'language' | 'login' | 'home';
}

interface PendingVerificationOrder {
  order_id?: string;
  amount?: number;
}

function _hayMatchesAlias(hay: string, hayWords: Set<string>, term: string): boolean {
  const clean = term.trim().toLowerCase();
  if (!clean) return false;
  if (clean.length <= 5 && /^[a-z0-9]+$/.test(clean)) {
    return hayWords.has(clean);
  }
  return hay.includes(clean);
}

function matchesSearchWithHinglish(p: ProductItem, rawQuery: string): boolean {
  const q = rawQuery.trim().toLowerCase();
  if (!q) return true;
  const variantText = (p.variants || [])
    .map((v) => `${v.label || ''} ${v.size || ''} ${v.colour || ''} ${v.ram || ''} ${v.storage || ''}`)
    .join(' ');
  const tagsText = Array.isArray(p.tags) ? p.tags.join(' ') : (p.tags || '');
  const hay = `${p.name_en} ${p.name_hi} ${p.category} ${p.subcategory || ''} ${p.brand || ''} ${p.unit} ${(p.aliases || []).join(' ')} ${tagsText} ${variantText}`.toLowerCase();
  const hayWords = new Set(hay.split(/[^a-z0-9\u0900-\u097f]+/).filter(Boolean));
  if (_hayMatchesAlias(hay, hayWords, q)) return true;

  const noise = new Set(['add', 'search', 'buy', 'show', 'kg', 'kilo', 'g', 'gm', 'gram', 'l', 'litre', 'liter', 'pack', 'packet', 'pcs', 'piece', 'karo', 'chahiye', 'do', 'ek', '1', '2', '3', '4', '5']);
  const tokens = q.split(/\s+/).filter((t) => t && !noise.has(t));
  if (tokens.length === 0) return hay.includes(q);

  for (const tok of tokens) {
    if (_hayMatchesAlias(hay, hayWords, tok)) return true;
    for (const group of HINGLISH_SYNONYMS) {
      const inGroup = group.some((alias) => alias === tok || (alias.length >= 3 && tok.length >= 3 && (tok.includes(alias) || alias.includes(tok))));
      if (inGroup && group.some((alias) => _hayMatchesAlias(hay, hayWords, alias))) return true;
    }
  }
  return false;
}

function isNoiseOrFillerSpeech(raw: string): boolean {
  const clean = raw
    .toLowerCase()
    .replace(/[^a-z0-9\u0900-\u097f\s]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (clean.length < 2) return true;
  const fillers = new Set([
    'uh', 'uhh', 'um', 'umm', 'hmm', 'hm', 'mm', 'mmm', 'ah', 'ahh',
    'er', 'err', 'oh', 'ooh', 'blah', 'shh', 'wait', 'ruko', 'ek minute',
  ]);
  const words = clean.split(' ');
  return words.length <= 2 && words.every((w) => fillers.has(w));
}

const CATALOG_CACHE_KEY = 'gb_customer_catalog_v1';
const ORDERS_CACHE_KEY = 'gb_customer_orders_v1';

interface CachedCatalogSnapshot {
  coordKey: string;
  categories: CategoryItem[];
  stores: StoreItem[];
  productsByStore: Record<string, ProductItem[]>;
}

function makeCoordKey(lat: number, lng: number): string {
  return `${lat.toFixed(4)}:${lng.toFixed(4)}`;
}

export const CustomerApp: React.FC<CustomerAppProps> = ({ initialStage = 'auto' }) => {
  const [lang, setLang] = useState<PortalLang>(() => getRoleLang('customer'));
  const [user, setUser] = useState<PortalUser | null>(() =>
    hasRoleSession('customer') ? getRoleUser('customer') : null
  );

  const [stage, setStage] = useState<'splash' | 'language' | 'login' | 'home'>(() => {
    if (initialStage === 'splash') return 'splash';
    if (initialStage === 'language') return 'language';
    if (initialStage === 'login') return 'login';
    if (initialStage === 'home') return 'home';
    return 'splash';
  });

  const [tab, setTab] = useState<CustomerTab>('home');
  const [ordersSubTab, setOrdersSubTab] = useState<OrdersSubTab>('all');

  const [activeLoc, setActiveLoc] = useState<ActiveLocation>(() => {
    const saved = safeReadJson<ActiveLocation>(LOC_STORAGE_KEY, EMPTY_ACTIVE_LOC);
    return saved && saved.lat && saved.lng ? saved : EMPTY_ACTIVE_LOC;
  });
  const initialCoordKey = activeLoc.lat && activeLoc.lng ? makeCoordKey(activeLoc.lat, activeLoc.lng) : '';
  const cachedCatalog = useMemo(() => {
    const snap = safeReadJson<CachedCatalogSnapshot | null>(CATALOG_CACHE_KEY, null);
    if (snap && initialCoordKey && snap.coordKey === initialCoordKey && Array.isArray(snap.stores)) {
      return snap;
    }
    return null;
  }, [initialCoordKey]);
  const [addresses, setAddresses] = useState<AddressItem[]>([]);
  const [categories, setCategories] = useState<CategoryItem[]>(() => cachedCatalog?.categories || []);
  const [stores, setStores] = useState<StoreItem[]>(() => cachedCatalog?.stores || []);
  const [productsByStore, setProductsByStore] = useState<Record<string, ProductItem[]>>(
    () => cachedCatalog?.productsByStore || {}
  );
  const [selectedCategory, setSelectedCategory] = useState<string>('All');
  const [selectedSubcategory, setSelectedSubcategory] = useState<string>('All');
  const [searchQuery, setSearchQuery] = useState<string>('');
  const [listening, setListening] = useState(false);

  const [cart, setCart] = useState<CartEntry[]>(() => safeReadJson<CartEntry[]>(CART_STORAGE_KEY, []));
  const [checkoutStoreId, setCheckoutStoreId] = useState<string | null>(null);
  const [orders, setOrders] = useState<OrderRecord[]>(() =>
    hasRoleSession('customer') ? safeReadJson<OrderRecord[]>(ORDERS_CACHE_KEY, []) : []
  );
  const [pendingVerifications, setPendingVerifications] = useState<PendingVerificationOrder[]>([]);
  const [gatewayStatus, setGatewayStatus] = useState<PaymentGatewayStatus | null>(null);
  const [deliveryConfig, setDeliveryConfig] = useState<DeliveryConfigInfo | null>(null);
  const [appConfig, setAppConfig] = useState<AppConfig | null>(null);
  const [notifications, setNotifications] = useState<NotificationItemData[]>([]);
  const [notifOpen, setNotifOpen] = useState(false);

  // Store & Product detail modals (exact StoreDetailsScreen & ProductDetailsScreen)
  const [detailStore, setDetailStore] = useState<StoreItem | null>(null);
  const [detailStoreCat, setDetailStoreCat] = useState<string>('All');
  const [detailStoreQuery, setDetailStoreQuery] = useState<string>('');
  const [detailStoreSort, setDetailStoreSort] = useState<'featured' | 'price_asc' | 'price_desc'>('featured');
  const [detailStoreVegOnly, setDetailStoreVegOnly] = useState<boolean>(false);
  const [detailProduct, setDetailProduct] = useState<{ product: ProductItem; storeName: string } | null>(null);
  const [selectedVariantId, setSelectedVariantId] = useState<string>('');
  const [selectedAddons, setSelectedAddons] = useState<Array<{ name: string; price: number }>>([]);
  const [activeImageIdx, setActiveImageIdx] = useState<number>(0);
  const [showSizeChart, setShowSizeChart] = useState<boolean>(false);

  const openStoreDetail = useCallback(
    (store: StoreItem) => {
      setDetailStore(store);
      setDetailStoreCat('All');
      setDetailStoreQuery('');
      if (!productsByStore[store.id]) {
        void apiFetch<ProductItem[]>('customer', `/stores/${store.id}/products`)
          .then((items) => {
            setProductsByStore((prev) => ({ ...prev, [store.id]: Array.isArray(items) ? items : [] }));
          })
          .catch(() => {});
      }
    },
    [productsByStore]
  );

  const openProductDetail = (product: ProductItem, storeName: string) => {
    const vars = Array.isArray(product.variants) ? product.variants : [];
    const singleAvail = vars.length === 1 && vars[0].in_stock && vars[0].stock_quantity > 0 ? vars[0].id : '';
    setSelectedVariantId(singleAvail);
    setSelectedAddons([]);
    setActiveImageIdx(0);
    setShowSizeChart(false);
    setDetailProduct({ product, storeName });
  };

  // Bolo AI state (unified voice + typed assistant, no preset chips, spoken turns stay spotlighted instead of continuous transcript)
  const [aiMessages, setAiMessages] = useState<
    Array<{
      from: 'user' | 'bot';
      text: string;
      items?: Array<{ product: AiMatchedProduct; quantity: number }>;
      candidates?: AiMatchedProduct[];
      stores?: StoreItem[];
      orders?: OrderRecord[];
      showCartCard?: boolean;
      redirectSupport?: boolean;
    }>
  >([]);
  const [boloSpotlight, setBoloSpotlight] = useState<{
    statusText: string;
    candidates: AiMatchedProduct[];
    stores?: StoreItem[];
    confirmedItems?: Array<{ product: AiMatchedProduct; quantity: number }>;
    pendingOrderPick?: OrderRecord[];
    showCartCard?: boolean;
    redirectCheckout?: boolean;
  } | null>(null);
  const [boloHistory, setBoloHistory] = useState<Array<{ role: 'user' | 'assistant'; text: string }>>([]);
  const [activeAiSearch, setActiveAiSearch] = useState<{
    query: string;
    shown_items: Array<{ id: string; name_en: string; name_hi?: string; unit: string; price: number; store_name: string }>;
  } | undefined>(undefined);
  const [aiInput, setAiInput] = useState('');
  const [aiBusy, setAiBusy] = useState(false);
  const [voiceOutputEnabled, setVoiceOutputEnabled] = useState(true);
  const [preferredVoice, setPreferredVoice] = useState<'female' | 'male'>(() => {
    try {
      return localStorage.getItem('gb_bolo_voice') === 'male' ? 'male' : 'female';
    } catch {
      return 'female';
    }
  });
  const [previewingVoice, setPreviewingVoice] = useState<'female' | 'male' | null>(null);
  const [voiceUsageWarning, setVoiceUsageWarning] = useState<string | null>(null);
  const [voiceCallActive, setVoiceCallActive] = useState(false);
  const voiceCallActiveRef = useRef(false);
  const recognitionRef = useRef<SpeechRecognitionInstance | null>(null);
  const boloAbortRef = useRef<AbortController | null>(null);
  const lastBoloSpokenRef = useRef<{ text: string; endedAt: number }>({ text: '', endedAt: 0 });
  const isBoloSpeakingRef = useRef(false);
  const liveWsRef = useRef<WebSocket | null>(null);
  const liveAudioCtxRef = useRef<AudioContext | null>(null);
  const liveMicStreamRef = useRef<MediaStream | null>(null);
  const liveProcRef = useRef<ScriptProcessorNode | null>(null);
  const liveNextPlayRef = useRef<number>(0);
  const liveSourcesRef = useRef<AudioBufferSourceNode[]>([]);
  const liveActiveRef = useRef(false);
  const liveUserBufRef = useRef('');
  const liveBotBufRef = useRef('');
  const lastCatalogSyncRef = useRef<{ key: string; at: number } | null>(null);
  const lastUserSyncAtRef = useRef<number>(0);
  const [voiceLocale, setVoiceLocale] = useState<'hi-IN' | 'en-IN'>(() => (lang === 'hi' ? 'hi-IN' : 'en-IN'));
  const [voiceNotice, setVoiceNotice] = useState<string | null>(null);

  // Monthly Ration state inside Orders tab
  const [rationLists, setRationLists] = useState<RationListRecord[]>([]);
  const [rationBusy, setRationBusy] = useState(false);

  // Loading & Modals
  const [loadingCatalog, setLoadingCatalog] = useState(false);
  const [loadingProducts, setLoadingProducts] = useState(false);
  const [brokenBanners, setBrokenBanners] = useState<Record<string, boolean>>({});
  const [catalogError, setCatalogError] = useState<string | null>(null);
  const [locationModalOpen, setLocationModalOpen] = useState(false);
  const [checkoutOpen, setCheckoutOpen] = useState(false);
  const [selectedOrder, setSelectedOrder] = useState<OrderRecord | null>(null);
  const [toast, setToast] = useState<string | null>(null);

  const isHi = lang === 'hi';

  const hasConfirmedLocation = Boolean(
    activeLoc.lat &&
      activeLoc.lng &&
      (activeLoc.village || activeLoc.block || activeLoc.district || activeLoc.label)
  );

  const showToast = useCallback((msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast((curr) => (curr === msg ? null : curr)), 3200);
  }, []);

  const toggleLanguage = useCallback(() => {
    setLang((prev) => {
      const next: PortalLang = prev === 'hi' ? 'en' : 'hi';
      setRoleLang('customer', next);
      setVoiceLocale(next === 'hi' ? 'hi-IN' : 'en-IN');
      return next;
    });
  }, []);

  useEffect(() => {
    safeWriteJson(CART_STORAGE_KEY, cart);
  }, [cart]);

  useEffect(() => {
    if (activeLoc.lat && activeLoc.lng) {
      safeWriteJson(LOC_STORAGE_KEY, activeLoc);
    }
  }, [activeLoc]);

  // Verify and refresh token cleanly on mount; react only to genuine revocation (never offline/5xx)
  useEffect(() => {
    const handleRevoked = (ev: Event) => {
      const detail = (ev as CustomEvent<{ role?: string }>).detail;
      if (detail?.role === 'customer') {
        setUser(null);
        setStage((curr) => (curr === 'splash' ? curr : 'login'));
      }
    };
    window.addEventListener('gb-session-revoked', handleRevoked);

    if (hasRoleSession('customer')) {
      apiFetch<PortalUser>('customer', '/auth/me')
        .then((me) => {
          setUser(me);
          updateRoleUserCache('customer', me);
        })
        .catch(() => {
          if (!hasRoleSession('customer')) {
            setUser(null);
            setStage((curr) => (curr === 'splash' ? curr : 'login'));
          }
        });
    }

    return () => window.removeEventListener('gb-session-revoked', handleRevoked);
  }, []);

  const finishSplash = useCallback(() => {
    if (hasRoleSession('customer')) {
      setStage('home');
    } else if (!hasSavedRoleLang('customer')) {
      setStage('language');
    } else {
      setStage('login');
    }
  }, []);

  const loadStoresAndProducts = useCallback(async (opts?: { force?: boolean; silent?: boolean }) => {
    const force = Boolean(opts?.force);
    const coordKey = hasConfirmedLocation ? makeCoordKey(activeLoc.lat, activeLoc.lng) : 'none';
    const now = Date.now();
    if (
      !force &&
      stores.length > 0 &&
      lastCatalogSyncRef.current &&
      lastCatalogSyncRef.current.key === coordKey &&
      now - lastCatalogSyncRef.current.at < 45_000
    ) {
      return;
    }

    const snap = safeReadJson<CachedCatalogSnapshot | null>(CATALOG_CACHE_KEY, null);
    const hasCachedForLoc = Boolean(
      hasConfirmedLocation &&
        snap &&
        snap.coordKey === coordKey &&
        Array.isArray(snap.stores) &&
        snap.stores.length > 0
    );
    if (hasCachedForLoc && snap && stores.length === 0) {
      setCategories(snap.categories || []);
      setStores(snap.stores || []);
      setProductsByStore(snap.productsByStore || {});
    }

    const silent = Boolean(opts?.silent) || hasCachedForLoc || stores.length > 0;
    if (!silent) {
      setLoadingCatalog(true);
    }
    setCatalogError(null);
    try {
      const catsPromise = apiFetch<CategoryItem[]>('customer', '/categories').catch(() => []);
      const gwPromise = apiFetch<PaymentGatewayStatus>('customer', '/payments/status').catch(() => null);
      const appCfgPromise = apiFetch<AppConfig>('customer', '/app-config').catch(() => null);
      const cfg = await fetchDeliveryConfig('customer').catch(() => null);
      if (cfg) setDeliveryConfig(cfg);
      const queryRadiusKm = cfg?.max_delivery_radius_km || MAX_DELIVERY_RADIUS_KM;

      if (!hasConfirmedLocation) {
        const [cats, gw, ac] = await Promise.all([catsPromise, gwPromise, appCfgPromise]);
        setCategories(Array.isArray(cats) ? cats : []);
        if (gw) setGatewayStatus(gw);
        if (ac) setAppConfig(ac);
        setStores([]);
        setProductsByStore({});
        return;
      }

      const [cats, nearbyStores, gw, ac] = await Promise.all([
        catsPromise,
        apiFetch<StoreItem[]>(
          'customer',
          `/stores/nearby?latitude=${activeLoc.lat}&longitude=${activeLoc.lng}&radius_km=${queryRadiusKm}`
        ),
        gwPromise,
        appCfgPromise,
      ]);
      if (ac) setAppConfig(ac);

      const catList = Array.isArray(cats) ? cats : [];
      setCategories(catList);
      if (gw) setGatewayStatus(gw);

      const storeList = (Array.isArray(nearbyStores) ? nearbyStores : []).filter((s) => s.is_approved !== false);
      setStores(storeList);
      setLoadingCatalog(false);

      if (storeList.length > 0) {
        if (!silent) setLoadingProducts(true);
        const map: Record<string, ProductItem[]> = {};
        for (let i = 0; i < storeList.length; i += 10) {
          const chunk = storeList.slice(i, i + 10);
          const prodsEntries = await Promise.all(
            chunk.map(async (st) => {
              try {
                const items = await apiFetch<ProductItem[]>('customer', `/stores/${st.id}/products`);
                return [st.id, Array.isArray(items) ? items : []] as const;
              } catch {
                return [st.id, [] as ProductItem[]] as const;
              }
            })
          );
          for (const [sid, list] of prodsEntries) {
            map[sid] = list;
          }
        }
        setProductsByStore(map);
        setLoadingProducts(false);
        lastCatalogSyncRef.current = { key: coordKey, at: Date.now() };
        safeWriteJson(CATALOG_CACHE_KEY, {
          coordKey,
          categories: catList,
          stores: storeList,
          productsByStore: map,
        } satisfies CachedCatalogSnapshot);
      } else {
        setProductsByStore({});
        lastCatalogSyncRef.current = { key: coordKey, at: Date.now() };
      }
    } catch (err) {
      if (stores.length === 0) {
        setCatalogError(err instanceof Error ? err.message : 'Could not load nearby village stores.');
      }
    } finally {
      setLoadingCatalog(false);
      setLoadingProducts(false);
    }
  }, [hasConfirmedLocation, activeLoc.lat, activeLoc.lng, stores.length]);

  useEffect(() => {
    if (stage === 'home') {
      void loadStoresAndProducts();
    }
  }, [stage, user?.id, hasConfirmedLocation, activeLoc.lat, activeLoc.lng, loadStoresAndProducts]);

  const loadAuthenticatedUserData = useCallback(async (opts?: { force?: boolean }) => {
    if (!user) {
      setAddresses([]);
      setOrders([]);
      setRationLists([]);
      setPendingVerifications([]);
      setNotifications([]);
      return;
    }
    const now = Date.now();
    if (!opts?.force && orders.length > 0 && now - lastUserSyncAtRef.current < 15_000) {
      return;
    }
    try {
      const [addrs, ords, rls, notifs, pendingPays] = await Promise.all([
        apiFetch<AddressItem[]>('customer', '/addresses').catch(() => []),
        apiFetch<OrderRecord[]>('customer', '/orders').catch(() => []),
        apiFetch<RationListRecord[]>('customer', '/ration-lists').catch(() => []),
        apiFetch<NotificationItemData[]>('customer', '/notifications').catch(() => []),
        apiFetch<PendingVerificationOrder[]>('customer', '/payments/pending-verifications').catch(() => []),
      ]);
      const addrList = Array.isArray(addrs) ? addrs : [];
      setAddresses(addrList);
      if (addrList.length > 0 && !activeLoc.addressId && !activeLoc.lat) {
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
      const ordList = Array.isArray(ords) ? ords : [];
      setOrders(ordList);
      safeWriteJson(ORDERS_CACHE_KEY, ordList);
      lastUserSyncAtRef.current = Date.now();
      setRationLists(Array.isArray(rls) ? rls : []);
      setNotifications(Array.isArray(notifs) ? notifs : []);
      setPendingVerifications(Array.isArray(pendingPays) ? pendingPays : []);
    } catch {
      // Non-fatal
    }
  }, [user, activeLoc.addressId, activeLoc.lat, orders.length]);

  useEffect(() => {
    if (stage === 'home') {
      void loadAuthenticatedUserData();
    }
  }, [stage, user, loadAuthenticatedUserData]);

  useEffect(() => {
    if (!user || stage !== 'home') return;
    const id = window.setInterval(() => {
      apiFetch<NotificationItemData[]>('customer', '/notifications')
        .then((n) => setNotifications(Array.isArray(n) ? n : []))
        .catch(() => null);
    }, 30000);
    return () => window.clearInterval(id);
  }, [user, stage]);

  const markAllNotificationsRead = async () => {
    setNotifications((prev) => prev.map((n) => ({ ...n, is_read: true })));
    try {
      await apiFetch('customer', '/notifications/mark-all-read', { method: 'POST' });
    } catch {
      // non-fatal
    }
  };

  const markSingleNotificationRead = async (id: string, item?: NotificationItemData) => {
    setNotifications((prev) => prev.map((n) => (n.id === id ? { ...n, is_read: true } : n)));
    try {
      await apiFetch('customer', `/notifications/${encodeURIComponent(id)}/read`, { method: 'PATCH' });
    } catch {
      // non-fatal
    }
    if (item?.reference_type === 'order' && item.reference_id) {
      const matched = orders.find((o) => o.id === item.reference_id);
      if (matched) {
        setNotifOpen(false);
        setSelectedOrder(matched);
      }
    }
  };

  // Cart helpers supporting product variants (Size/Colour/Portion/RAM) & Food Add-ons
  const buildCartKey = (
    productId: string,
    variantId?: string,
    addons?: Array<{ name: string; price: number }>
  ): string => {
    const ak = addons && addons.length > 0 ? addons.map((a) => a.name).sort().join('|') : '';
    return `${productId}__${variantId || 'base'}__${ak}`;
  };

  const addProductToCart = (
    prod: ProductItem | AiMatchedProduct,
    storeName: string,
    qtyDelta = 1,
    opts?: {
      variant?: ProductVariantItem;
      addons?: Array<{ name: string; price: number }>;
      cartKeyOverride?: string;
    }
  ) => {
    const storeId = prod.store_id || '';
    if (!storeId) return;

    const selVar = opts?.variant;
    const addons = opts?.addons || [];
    const addonTotal = addons.reduce((s, a) => s + Number(a.price || 0), 0);
    const baseUnitPrice = selVar
      ? Number((selVar as any).display_price ?? selVar.customer_price ?? selVar.price ?? selVar.vendor_price)
      : Number((prod as any).display_price ?? (('customer_price' in prod && prod.customer_price != null ? prod.customer_price : prod.price) || 0));
    const unitPrice = Number((baseUnitPrice + addonTotal).toFixed(2));
    const maxStock = Math.max(1, selVar ? selVar.stock_quantity || 1 : prod.stock_quantity || 20);
    const key = opts?.cartKeyOverride || buildCartKey(prod.id, selVar?.id, addons);

    setCart((prev) => {
      const idx = prev.findIndex((c) => (c.cartKey || c.productId) === key || (key.endsWith('__base__') && c.productId === prod.id && !c.variantId));
      if (idx === -1) {
        if (qtyDelta <= 0) return prev;
        return [
          ...prev,
          {
            cartKey: key,
            productId: prod.id,
            storeId,
            storeName,
            nameEn: prod.name_en,
            nameHi: prod.name_hi,
            unit: prod.unit,
            price: unitPrice,
            imageUrl: selVar?.image_url || prod.image_url,
            quantity: qtyDelta,
            maxStock,
            variantId: selVar?.id,
            variantLabel: selVar?.label,
            selectedSize: selVar?.size || undefined,
            selectedColour: selVar?.colour || undefined,
            selectedAddons: addons.length > 0 ? addons : undefined,
          },
        ];
      }

      const nextQty = prev[idx].quantity + qtyDelta;
      if (nextQty <= 0) {
        return prev.filter((_, i) => i !== idx);
      }
      if (nextQty > prev[idx].maxStock) {
        showToast(isHi ? `दुकान में इतना ही सामान (${prev[idx].maxStock}) बचा है` : `Maximum available stock (${prev[idx].maxStock}) reached.`);
        return prev;
      }
      return prev.map((c, i) => (i === idx ? { ...c, quantity: nextQty } : c));
    });
  };

  const clearStoreFromCart = useCallback((storeId: string) => {
    setCart((prev) => prev.filter((c) => c.storeId !== storeId));
    setCheckoutStoreId((curr) => (curr === storeId ? null : curr));
  }, []);

  const totalCartItems = useMemo(() => cart.reduce((s, c) => s + c.quantity, 0), [cart]);
  const activePlatformFee = appConfig?.platform_fee ?? deliveryConfig?.platform_fee ?? PLATFORM_FEE_INR;

  const cartStoreGroups = useMemo(() => {
    const orderIds: string[] = [];
    const byStore: Record<string, CartEntry[]> = {};
    for (const item of cart) {
      if (!byStore[item.storeId]) {
        byStore[item.storeId] = [];
        orderIds.push(item.storeId);
      }
      byStore[item.storeId].push(item);
    }
    return orderIds.map((sid) => {
      const items = byStore[sid];
      const store = stores.find((s) => s.id === sid) || null;
      const storeName = store?.shop_name || items[0]?.storeName || 'GaonBazaar Store';
      let distKm: number | null = null;
      if (hasConfirmedLocation && store) {
        if (store.distance_km != null) distKm = store.distance_km;
        else if (store.latitude && store.longitude) {
          distKm = haversineDistanceKm(activeLoc.lat, activeLoc.lng, store.latitude, store.longitude);
        }
      }
      const radiusKm = store?.delivery_radius_km ?? deliveryConfig?.max_delivery_radius_km ?? MAX_DELIVERY_RADIUS_KM;
      const isServiceable = distKm != null ? distKm <= radiusKm : false;
      const subtotal = items.reduce((s, c) => s + c.price * c.quantity, 0);
      const deliveryFee = distKm != null ? calculateDeliveryFeeClient(distKm) : null;
      const total = deliveryFee != null ? subtotal + deliveryFee + activePlatformFee : null;
      return {
        storeId: sid,
        storeName,
        store,
        items,
        subtotal,
        distanceKm: distKm,
        radiusKm,
        isServiceable,
        deliveryFee,
        platformFee: activePlatformFee,
        total,
      };
    });
  }, [cart, stores, hasConfirmedLocation, activeLoc.lat, activeLoc.lng, deliveryConfig?.max_delivery_radius_km, activePlatformFee]);

  const activeCheckoutStoreId = useMemo(() => {
    if (cartStoreGroups.length === 0) return null;
    if (checkoutStoreId && cartStoreGroups.some((g) => g.storeId === checkoutStoreId)) {
      return checkoutStoreId;
    }
    return cartStoreGroups[0].storeId;
  }, [cartStoreGroups, checkoutStoreId]);

  const cartForCheckout = useMemo(
    () => (activeCheckoutStoreId ? cart.filter((c) => c.storeId === activeCheckoutStoreId) : cart),
    [cart, activeCheckoutStoreId]
  );

  const cartQtyMap = useMemo(() => {
    const m: Record<string, number> = {};
    for (const c of cart) {
      m[c.productId] = (m[c.productId] || 0) + c.quantity;
      if (c.cartKey) m[c.cartKey] = c.quantity;
    }
    return m;
  }, [cart]);

  const cartSubtotal = useMemo(() => cart.reduce((s, c) => s + c.price * c.quantity, 0), [cart]);
  const combinedDeliveryFee = useMemo(() => {
    if (cartStoreGroups.length === 0 || cartStoreGroups.some((g) => g.deliveryFee == null)) return null;
    return cartStoreGroups.reduce((s, g) => s + (g.deliveryFee || 0), 0);
  }, [cartStoreGroups]);
  const combinedPlatformFee = useMemo(
    () => (cartStoreGroups.length > 0 ? cartStoreGroups.length * activePlatformFee : 0),
    [cartStoreGroups.length, activePlatformFee]
  );
  const cartTotal = useMemo(
    () => (combinedDeliveryFee != null ? cartSubtotal + combinedDeliveryFee + combinedPlatformFee : null),
    [cartSubtotal, combinedDeliveryFee, combinedPlatformFee]
  );
  const cartDistanceKm = cartStoreGroups[0]?.distanceKm ?? null;
  const cartDeliveryFee = combinedDeliveryFee;

  // Category resolution matching home_tab.dart & backend Category IDs
  const resolvedCategories = useMemo(() => {
    if (categories.length === 0) return DEFAULT_CATEGORIES;
    const defaultAll = DEFAULT_CATEGORIES[0];
    const activeCats = categories.filter((c) => c.is_active !== false);
    const grouped: Record<string, CategoryItem[]> = {};
    for (const c of activeCats) {
      const grpId = c.main_category_id || resolveMainCategoryIdForRaw(c.id);
      if (!grouped[grpId]) grouped[grpId] = [];
      grouped[grpId].push(c);
    }
    return [
      defaultAll,
      ...CUSTOMER_MAIN_CATEGORIES.map((grp) => {
        const members = grouped[grp.id] || [];
        const imgUrl = members.find((m) => (m.image_url || '').trim())?.image_url || undefined;
        return {
          id: grp.id,
          name_hi: members[0]?.main_category_hi || grp.name_hi,
          name_en: members[0]?.main_category_en || grp.name_en,
          image_url: imgUrl,
          Icon: MAIN_CATEGORY_ICONS[grp.id] || Package,
          members: members.length > 0 ? members.map((m) => m.id) : grp.memberIds,
        };
      }),
    ];
  }, [categories]);

  const selectedMemberCategorySet = useMemo(() => {
    if (selectedCategory === 'All') return new Set<string>();
    const clean = selectedCategory.toLowerCase();
    const grp = CUSTOMER_MAIN_CATEGORIES.find((g) => g.id === clean);
    const set = new Set<string>([clean]);
    if (grp) grp.memberIds.forEach((m) => set.add(m.toLowerCase()));
    categories.forEach((c) => {
      if ((c.main_category_id || '').toLowerCase() === clean) {
        set.add(c.id.toLowerCase());
      }
    });
    return set;
  }, [selectedCategory, categories]);

  const subcategoryChips = useMemo(() => {
    if (selectedCategory === 'All') return [];
    const chips: Array<{ id: string; name_en: string; name_hi: string }> = [
      { id: 'All', name_en: 'All', name_hi: 'सभी' },
    ];
    const seen = new Set<string>(['All']);
    const memberApiCats = categories.filter(
      (c) => c.is_active !== false && selectedMemberCategorySet.has(c.id.toLowerCase())
    );
    if (memberApiCats.length > 1) {
      for (const c of memberApiCats) {
        const cid = `cat:${c.id}`;
        if (!seen.has(cid)) {
          seen.add(cid);
          chips.push({ id: cid, name_en: c.name_en, name_hi: c.name_hi });
        }
      }
    }
    for (const st of stores) {
      for (const p of productsByStore[st.id] || []) {
        if (!selectedMemberCategorySet.has((p.category || '').toLowerCase())) continue;
        const sub = (p.subcategory || '').trim();
        if (sub && !seen.has(`sub:${sub}`)) {
          seen.add(`sub:${sub}`);
          chips.push({ id: `sub:${sub}`, name_en: sub, name_hi: sub });
        }
      }
    }
    return chips.length > 2 ? chips : [];
  }, [selectedCategory, categories, selectedMemberCategorySet, stores, productsByStore]);

  const storeNameMap = useMemo(() => {
    const map: Record<string, string> = {};
    for (const s of stores) map[s.id] = s.shop_name;
    return map;
  }, [stores]);

  // Grouped sections per store (exact home_tab.dart filtering + Hinglish search)
  const storeProductSections = useMemo(() => {
    const sections: Array<{ store: StoreItem; products: ProductItem[] }> = [];
    for (const st of stores) {
      const rawList = productsByStore[st.id] || [];
      const filtered = rawList.filter((p) => {
        if (selectedCategory !== 'All') {
          const cat = (p.category || '').toLowerCase();
          if (!selectedMemberCategorySet.has(cat)) return false;
          if (selectedSubcategory !== 'All') {
            if (selectedSubcategory.startsWith('cat:')) {
              if (cat !== selectedSubcategory.slice(4).toLowerCase()) return false;
            } else if (selectedSubcategory.startsWith('sub:')) {
              if ((p.subcategory || '').trim().toLowerCase() !== selectedSubcategory.slice(4).toLowerCase()) {
                return false;
              }
            }
          }
        }
        return matchesSearchWithHinglish(p, searchQuery);
      });
      if (filtered.length > 0) {
        sections.push({ store: st, products: filtered });
      }
    }
    return sections;
  }, [stores, productsByStore, selectedCategory, selectedSubcategory, selectedMemberCategorySet, searchQuery]);

  const filteredStores = useMemo(() => {
    if (selectedCategory === 'All' && !searchQuery.trim()) return stores;
    return stores.filter((st) => {
      if (storeProductSections.some((sec) => sec.store.id === st.id)) return true;
      if (selectedCategory !== 'All' && selectedSubcategory === 'All' && !searchQuery.trim()) {
        return selectedMemberCategorySet.has((st.category || '').toLowerCase());
      }
      return false;
    });
  }, [stores, storeProductSections, selectedCategory, selectedSubcategory, selectedMemberCategorySet, searchQuery]);

  const totalFilteredCount = useMemo(
    () => storeProductSections.reduce((acc, s) => acc + s.products.length, 0),
    [storeProductSections]
  );

  // Voice Search / Continuous Bolo Two-Way Call
  const detectTurnSpeechLang = (text: string): 'hi-IN' | 'en-IN' => {
    if (/[\u0900-\u097F]/.test(text)) return 'hi-IN';
    const lower = text.toLowerCase();
    if (/\b(mujhe|chahiye|dikhao|jodo|jod|kilo|bhaiya|kitna|kahan|mera|hamara|namaste|suno|doodh|chawal|aata)\b/.test(lower)) {
      return 'hi-IN';
    }
    return 'en-IN';
  };

  const isLikelySelfEchoWeb = (transcript: string): boolean => {
    const last = lastBoloSpokenRef.current;
    if (!last.text || Date.now() - last.endedAt > 4200) return false;
    const tokens = transcript
      .toLowerCase()
      .replace(/[^a-z0-9\u0900-\u097F\s]/g, ' ')
      .split(/\s+/)
      .filter(Boolean);
    if (tokens.length === 0) return true;
    const shortOk = new Set(['yes', 'yeah', 'ok', 'okay', 'no', 'haan', 'han', 'nahi', 'add', 'hello', 'hi', 'good', 'fine']);
    if (tokens.length <= 2 && tokens.some((t) => shortOk.has(t))) return false;
    const echoSet = new Set(
      last.text
        .toLowerCase()
        .replace(/[^a-z0-9\u0900-\u097F\s]/g, ' ')
        .split(/\s+/)
        .filter(Boolean)
    );
    const hits = tokens.filter((t) => echoSet.has(t)).length;
    return tokens.length >= 3 && hits / tokens.length >= 0.72;
  };

  const selectVoiceGenderWeb = async (voice: 'female' | 'male') => {
    setPreferredVoice(voice);
    try {
      localStorage.setItem('gb_bolo_voice', voice);
    } catch {
      // ignore
    }
    if (user) {
      try {
        await updateAiVoicePreference(voice);
      } catch {
        // ignore offline pref sync failure
      }
    }
  };

  const applyWebSpeechVoiceGender = (utt: SpeechSynthesisUtterance, voiceGender: 'female' | 'male') => {
    try {
      const voices = window.speechSynthesis.getVoices() || [];
      const langBase = utt.lang.toLowerCase().startsWith('hi') ? 'hi' : 'en';
      const inLang = voices.filter((v) => v.lang.toLowerCase().startsWith(langBase));
      const pool = inLang.length > 0 ? inLang : voices;
      const wantMale = voiceGender === 'male';
      const maleHints = ['male', 'ravi', 'prabhat', 'madhur', 'hemant', 'george', 'daniel', 'david', 'mark'];
      const femaleHints = ['female', 'heera', 'swara', 'kalpana', 'aditi', 'neerja', 'raveena', 'priya', 'zira', 'hazel'];
      const hints = wantMale ? maleHints : femaleHints;
      const picked = pool.find((v) => hints.some((h) => v.name.toLowerCase().includes(h)));
      if (picked) {
        utt.voice = picked;
        utt.pitch = 1.0;
      } else {
        utt.pitch = wantMale ? 0.88 : 1.08;
      }
    } catch {
      utt.pitch = voiceGender === 'male' ? 0.88 : 1.08;
    }
  };

  const previewVoiceGenderWeb = async (voice: 'female' | 'male') => {
    await selectVoiceGenderWeb(voice);
    setPreviewingVoice(voice);
    const sample = isHi
      ? voice === 'female'
        ? 'नमस्ते, मैं बोलो हूँ। आज मैं आपकी क्या मदद कर सकती हूँ?'
        : 'नमस्ते, मैं बोलो हूँ। बताइए आज मैं आपकी क्या मदद कर सकता हूँ?'
      : "Hi! I'm Bolo, and I'm ready to chat and help you shop.";
    try {
      if (user) {
        const prev = await fetchAiVoicePreview(voice, lang);
        if (prev.available && prev.blobUrl) {
          const audio = new Audio(prev.blobUrl);
          audio.onended = () => {
            URL.revokeObjectURL(prev.blobUrl!);
            setPreviewingVoice(null);
          };
          audio.onerror = () => setPreviewingVoice(null);
          await audio.play();
          return;
        }
      }
    } catch {
      // fallback to browser speech synthesis below
    }
    if (typeof window !== 'undefined' && 'speechSynthesis' in window) {
      try {
        window.speechSynthesis.cancel();
        const utt = new SpeechSynthesisUtterance(sample);
        utt.lang = isHi ? 'hi-IN' : 'en-IN';
        applyWebSpeechVoiceGender(utt, voice);
        utt.onend = () => setPreviewingVoice(null);
        utt.onerror = () => setPreviewingVoice(null);
        window.speechSynthesis.speak(utt);
        return;
      } catch {
        // ignore
      }
    }
    setPreviewingVoice(null);
  };

  const clearLivePlaybackWeb = () => {
    for (const src of liveSourcesRef.current) {
      try {
        src.stop();
      } catch {
        // ignore
      }
    }
    liveSourcesRef.current = [];
    if (liveAudioCtxRef.current) {
      liveNextPlayRef.current = liveAudioCtxRef.current.currentTime;
    }
  };

  const closeLiveAudioWeb = useCallback(() => {
    liveActiveRef.current = false;
    clearLivePlaybackWeb();
    try {
      liveWsRef.current?.send(JSON.stringify({ type: 'end' }));
      liveWsRef.current?.close();
    } catch {
      // ignore
    }
    liveWsRef.current = null;
    try {
      liveProcRef.current?.disconnect();
    } catch {
      // ignore
    }
    liveProcRef.current = null;
    try {
      liveMicStreamRef.current?.getTracks().forEach((t) => t.stop());
    } catch {
      // ignore
    }
    liveMicStreamRef.current = null;
    try {
      void liveAudioCtxRef.current?.close();
    } catch {
      // ignore
    }
    liveAudioCtxRef.current = null;
  }, []);

  const playPcm24kChunkWeb = (b64: string) => {
    const ctx = liveAudioCtxRef.current;
    if (!ctx || !b64) return;
    const bin = atob(b64);
    const sampleCount = Math.floor(bin.length / 2);
    if (sampleCount <= 0) return;
    const floatData = new Float32Array(sampleCount);
    for (let i = 0; i < sampleCount; i++) {
      const lo = bin.charCodeAt(i * 2);
      const hi = bin.charCodeAt(i * 2 + 1);
      const val = (hi << 8) | lo;
      const signed = val >= 0x8000 ? val - 0x10000 : val;
      floatData[i] = signed / 32768.0;
    }
    const buf = ctx.createBuffer(1, sampleCount, 24000);
    buf.getChannelData(0).set(floatData);
    const src = ctx.createBufferSource();
    src.buffer = buf;
    src.connect(ctx.destination);
    const now = ctx.currentTime;
    if (liveNextPlayRef.current < now) liveNextPlayRef.current = now + 0.02;
    src.start(liveNextPlayRef.current);
    liveNextPlayRef.current += buf.duration;
    liveSourcesRef.current.push(src);
    src.onended = () => {
      liveSourcesRef.current = liveSourcesRef.current.filter((s) => s !== src);
    };
  };

  const applyBoloUiEventsWeb = (events: Array<Record<string, unknown>> | undefined, targetSource: 'voice' | 'text', textFallback?: string) => {
    if (!Array.isArray(events) || events.length === 0) return false;
    let updated = false;
    for (const ev of events) {
      const et = String(ev.type || '');
      if (et === 'product_cards' && Array.isArray(ev.products)) {
        const prods = ev.products as AiMatchedProduct[];
        if (targetSource === 'voice') {
          setBoloSpotlight({ statusText: textFallback || (isHi ? 'उपलब्ध उत्पाद:' : 'Available products:'), candidates: prods });
        } else {
          setAiMessages((prev) => [...prev, { from: 'bot', text: textFallback || (isHi ? 'उपलब्ध उत्पाद:' : 'Here are matching products:'), candidates: prods }]);
        }
        updated = true;
      } else if (et === 'cart_mutation') {
        const op = String(ev.operation || '');
        if (op === 'add' && ev.product) {
          const p = ev.product as AiMatchedProduct;
          const q = Number(ev.quantity || 1);
          addProductToCart(p, p.store_name || storeNameMap[p.store_id || ''] || 'GaonBazaar Store', q);
        } else if (op === 'update' && ev.product_id) {
          const pid = String(ev.product_id);
          const nextQ = Number(ev.quantity || 1);
          setCart((prev) => prev.map((c) => (c.productId === pid ? { ...c, quantity: Math.max(1, nextQ) } : c)));
        } else if (op === 'remove' && ev.product_id) {
          const pid = String(ev.product_id);
          setCart((prev) => prev.filter((c) => c.productId !== pid));
        }
      } else if (et === 'cart_snapshot') {
        if (targetSource === 'voice') {
          setBoloSpotlight({ statusText: textFallback || (isHi ? 'आपका मौजूदा कार्ट:' : 'Your current shopping cart:'), candidates: [], showCartCard: true });
        } else {
          setAiMessages((prev) => [...prev, { from: 'bot', text: textFallback || (isHi ? 'आपका मौजूदा कार्ट:' : 'Your current shopping cart:'), showCartCard: true }]);
        }
        updated = true;
      } else if (et === 'store_cards' && Array.isArray(ev.stores)) {
        const stList = ev.stores as StoreItem[];
        if (targetSource === 'voice') setBoloSpotlight({ statusText: textFallback || '', candidates: [], stores: stList });
        else setAiMessages((prev) => [...prev, { from: 'bot', text: textFallback || '', stores: stList }]);
        updated = true;
      } else if (et === 'order_cards' && Array.isArray(ev.orders)) {
        const ordList = ev.orders as OrderRecord[];
        if (targetSource === 'voice') setBoloSpotlight({ statusText: textFallback || '', candidates: [], pendingOrderPick: ordList });
        else setAiMessages((prev) => [...prev, { from: 'bot', text: textFallback || '', orders: ordList }]);
        updated = true;
      } else if (et === 'navigate') {
        const scr = String(ev.screen || '');
        if (scr === 'cart' || scr === 'checkout') setTab('cart');
        else if (scr === 'orders') setTab('orders');
        else if (scr === 'home') setTab('home');
      }
    }
    return updated;
  };

  const speakBoloReply = (replyText: string, detectedLang?: string | null, onAfterSpeak?: () => void) => {
    lastBoloSpokenRef.current = { text: replyText, endedAt: Date.now() };
    try {
      recognitionRef.current?.abort?.();
    } catch {
      // ignore
    }
    if (!voiceOutputEnabled || typeof window === 'undefined' || !('speechSynthesis' in window)) {
      isBoloSpeakingRef.current = false;
      if (onAfterSpeak) window.setTimeout(onAfterSpeak, 160);
      return;
    }
    try {
      window.speechSynthesis.cancel();
      isBoloSpeakingRef.current = true;
      const utt = new SpeechSynthesisUtterance(replyText);
      utt.lang = detectedLang === 'hi' || /[\u0900-\u097F]/.test(replyText) ? 'hi-IN' : 'en-IN';
      applyWebSpeechVoiceGender(utt, preferredVoice);
      let called = false;
      const done = () => {
        if (called) return;
        called = true;
        isBoloSpeakingRef.current = false;
        lastBoloSpokenRef.current = { text: replyText, endedAt: Date.now() };
        if (onAfterSpeak) window.setTimeout(onAfterSpeak, 260);
      };
      utt.onend = done;
      utt.onerror = done;
      window.speechSynthesis.speak(utt);
    } catch {
      isBoloSpeakingRef.current = false;
      if (onAfterSpeak) window.setTimeout(onAfterSpeak, 160);
    }
  };

  const endBoloVoiceCall = useCallback(() => {
    voiceCallActiveRef.current = false;
    isBoloSpeakingRef.current = false;
    closeLiveAudioWeb();
    boloAbortRef.current?.abort();
    boloAbortRef.current = null;
    setVoiceCallActive(false);
    setListening(false);
    setAiBusy(false);
    try {
      recognitionRef.current?.abort?.();
      recognitionRef.current?.stop?.();
    } catch {
      // ignore
    }
    recognitionRef.current = null;
    if (typeof window !== 'undefined' && 'speechSynthesis' in window) {
      try {
        window.speechSynthesis.cancel();
      } catch {
        // ignore
      }
    }
  }, []);

  const listenNextBoloTurn = () => {
    if (!voiceCallActiveRef.current || isBoloSpeakingRef.current) return;
    const w = window as unknown as {
      SpeechRecognition?: new () => SpeechRecognitionInstance;
      webkitSpeechRecognition?: new () => SpeechRecognitionInstance;
    };
    const SR = w.SpeechRecognition || w.webkitSpeechRecognition;
    if (!SR) {
      setVoiceNotice(
        isHi
          ? 'इस ब्राउज़र में माइक्रोफोन वॉइस-टू-टेक्स्ट समर्थित नहीं है; कृपया नीचे टाइप करें।'
          : 'Browser speech recognition is unavailable here; type your query below or use Chrome/Edge.'
      );
      endBoloVoiceCall();
      return;
    }
    try {
      recognitionRef.current?.abort?.();
    } catch {
      // ignore
    }
    const rec = new SR();
    recognitionRef.current = rec;
    rec.lang = voiceLocale;
    rec.interimResults = false;
    let handledTranscript = false;
    setListening(true);
    rec.onresult = (ev) => {
      const transcript = (ev.results?.[0]?.[0]?.transcript || '').trim();
      setListening(false);
      if (!voiceCallActiveRef.current) return;
      if (!transcript || isNoiseOrFillerSpeech(transcript) || isLikelySelfEchoWeb(transcript)) {
        window.setTimeout(() => listenNextBoloTurn(), 180);
        return;
      }
      handledTranscript = true;
      void sendAiPrompt(transcript, 'voice');
    };
    rec.onerror = (ev) => {
      setListening(false);
      if (!voiceCallActiveRef.current) return;
      const errCode = ev?.error || '';
      if (errCode === 'not-allowed' || errCode === 'service-not-allowed') {
        setVoiceNotice(
          isHi
            ? 'माइक्रोफोन की अनुमति नहीं मिली। कृपया ब्राउज़र सेटिंग में अनुमति दें।'
            : 'Microphone permission denied. Allow microphone access or type below.'
        );
        endBoloVoiceCall();
        return;
      }
      window.setTimeout(() => listenNextBoloTurn(), 220);
    };
    rec.onend = () => {
      setListening(false);
      if (!handledTranscript && voiceCallActiveRef.current) {
        window.setTimeout(() => listenNextBoloTurn(), 200);
      }
    };
    rec.start();
  };

  const startLiveVoiceSessionWeb = async (): Promise<boolean> => {
    if (!user || typeof window === 'undefined' || !navigator.mediaDevices?.getUserMedia) {
      return false;
    }
    try {
      const ticketRes = await createAiLiveTicket();
      if (!voiceCallActiveRef.current) return false;
      if (ticketRes.usage?.warning_5min) {
        const minsLeft = Math.max(1, Math.floor((ticketRes.usage.remaining_seconds || 300) / 60));
        setVoiceUsageWarning(
          isHi
            ? `आज की बोलो कॉल सीमा में लगभग ${minsLeft} मिनट शेष हैं।`
            : `About ${minsLeft} min of your daily Bolo voice allowance remaining today.`
        );
      }
      if (!ticketRes.capabilities?.gemini_live_configured) {
        return false;
      }
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: {
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true,
          channelCount: 1,
        },
      });
      if (!voiceCallActiveRef.current) {
        stream.getTracks().forEach((t) => t.stop());
        return false;
      }
      liveMicStreamRef.current = stream;
      const AudioCtx = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
      const ctx = new AudioCtx();
      liveAudioCtxRef.current = ctx;
      liveNextPlayRef.current = ctx.currentTime;

      const locCoords = hasConfirmedLocation ? activeLoc : DEFAULT_COORDS;
      const wsUrl = buildAiLiveWsUrl({
        ticket: ticketRes.ticket,
        voice: preferredVoice,
        lang,
        latitude: locCoords.lat,
        longitude: locCoords.lng,
      });

      const ws = new WebSocket(wsUrl);
      liveWsRef.current = ws;

      const ready = await new Promise<boolean>((resolve) => {
        let settled = false;
        const finish = (ok: boolean) => {
          if (settled) return;
          settled = true;
          resolve(ok);
        };
        const timer = window.setTimeout(() => finish(false), 6000);
        ws.onmessage = (ev) => {
          if (typeof ev.data !== 'string') return;
          try {
            const msg = JSON.parse(ev.data) as Record<string, unknown>;
            const mType = String(msg.type || '');
            if (mType === 'session_ready') {
              window.clearTimeout(timer);
              liveActiveRef.current = true;
              setListening(true);
              setAiBusy(false);
              ws.send(JSON.stringify({
                type: 'context',
                cart_items: cart.map((c) => ({ product_id: c.productId, quantity: c.quantity, price: c.price })),
                latitude: locCoords.lat,
                longitude: locCoords.lng,
              }));
              // Start 16kHz downsampled mono Int16 PCM capture over WebAudio
              const source = ctx.createMediaStreamSource(stream);
              const proc = ctx.createScriptProcessor(4096, 1, 1);
              liveProcRef.current = proc;
              proc.onaudioprocess = (audioEv) => {
                if (!liveActiveRef.current || ws.readyState !== WebSocket.OPEN) return;
                const input = audioEv.inputBuffer.getChannelData(0);
                const ratio = ctx.sampleRate / 16000;
                const outLen = Math.max(1, Math.floor(input.length / ratio));
                const pcm = new Int16Array(outLen);
                for (let i = 0; i < outLen; i++) {
                  const s = Math.max(-1, Math.min(1, input[Math.floor(i * ratio)] || 0));
                  pcm[i] = s < 0 ? s * 0x8000 : s * 0x7fff;
                }
                ws.send(pcm.buffer);
              };
              source.connect(proc);
              proc.connect(ctx.destination);
              finish(true);
            } else if (mType === 'mode_switch') {
              window.clearTimeout(timer);
              finish(false);
              if (voiceCallActiveRef.current) {
                closeLiveAudioWeb();
                listenNextBoloTurn();
              }
            } else if (mType === 'audio' && typeof msg.data === 'string') {
              isBoloSpeakingRef.current = true;
              playPcm24kChunkWeb(msg.data);
            } else if (mType === 'interrupted') {
              isBoloSpeakingRef.current = false;
              liveBotBufRef.current = '';
              clearLivePlaybackWeb();
              setListening(true);
            } else if (mType === 'transcript') {
              const role = String(msg.role || 'assistant');
              const t = String(msg.text || '');
              if (role === 'user') liveUserBufRef.current += t;
              else liveBotBufRef.current += t;
            } else if (mType === 'turn_complete') {
              isBoloSpeakingRef.current = false;
              const u = liveUserBufRef.current.trim();
              const a = liveBotBufRef.current.trim();
              if (u || a) {
                setBoloHistory((prev) => [
                  ...prev.slice(-10),
                  ...(u ? [{ role: 'user' as const, text: u }] : []),
                  ...(a ? [{ role: 'assistant' as const, text: a }] : []),
                ]);
              }
              liveUserBufRef.current = '';
              liveBotBufRef.current = '';
              setListening(true);
            } else if (mType === 'ui_event' && msg.event && typeof msg.event === 'object') {
              applyBoloUiEventsWeb([msg.event as Record<string, unknown>], 'voice');
            } else if (mType === 'usage_warning' && typeof msg.remaining_seconds === 'number') {
              const mins = Math.max(1, Math.floor(msg.remaining_seconds / 60));
              setVoiceUsageWarning(
                isHi
                  ? `आज की बोलो कॉल सीमा में लगभग ${mins} मिनट शेष हैं।`
                  : `About ${mins} min remaining in your 30-min daily Bolo allowance.`
              );
            } else if (mType === 'error') {
              window.clearTimeout(timer);
              setVoiceNotice(String(msg.message || 'Voice limit reached.'));
              finish(false);
              endBoloVoiceCall();
            }
          } catch {
            // ignore malformed frame
          }
        };
        ws.onerror = () => {
          window.clearTimeout(timer);
          finish(false);
        };
        ws.onclose = () => {
          window.clearTimeout(timer);
          if (liveActiveRef.current && voiceCallActiveRef.current) {
            closeLiveAudioWeb();
            listenNextBoloTurn();
          }
          finish(false);
        };
      });

      if (!ready) {
        closeLiveAudioWeb();
        return false;
      }
      return true;
    } catch {
      closeLiveAudioWeb();
      return false;
    }
  };

  const startVoiceSearch = (target: 'home' | 'ai' | 'store') => {
    setVoiceNotice(null);
    const w = window as unknown as {
      SpeechRecognition?: new () => SpeechRecognitionInstance;
      webkitSpeechRecognition?: new () => SpeechRecognitionInstance;
    };
    const SR = w.SpeechRecognition || w.webkitSpeechRecognition;

    if (target === 'ai') {
      if (voiceCallActiveRef.current) {
        if (liveActiveRef.current && isBoloSpeakingRef.current) {
          clearLivePlaybackWeb();
          isBoloSpeakingRef.current = false;
          setListening(true);
          return;
        }
        if (aiBusy || isBoloSpeakingRef.current || (typeof window !== 'undefined' && 'speechSynthesis' in window && window.speechSynthesis.speaking)) {
          boloAbortRef.current?.abort();
          setAiBusy(false);
          isBoloSpeakingRef.current = false;
          if (typeof window !== 'undefined' && 'speechSynthesis' in window) {
            window.speechSynthesis.cancel();
          }
          listenNextBoloTurn();
          return;
        }
        endBoloVoiceCall();
        return;
      }
      if (!SR && !(user && navigator.mediaDevices?.getUserMedia)) {
        setVoiceNotice(
          isHi
            ? 'इस ब्राउज़र में माइक्रोफोन वॉइस-टू-टेक्स्ट समर्थित नहीं है; कृपया नीचे टाइप करें या Chrome का उपयोग करें।'
            : 'Browser speech recognition is unavailable here; type your query below or use Chrome/Edge.'
        );
        return;
      }
      voiceCallActiveRef.current = true;
      setVoiceCallActive(true);
      setBoloSpotlight(null);
      setVoiceUsageWarning(null);
      void (async () => {
        const startedLive = await startLiveVoiceSessionWeb();
        if (startedLive || !voiceCallActiveRef.current) return;
        const greetText = isHi
          ? preferredVoice === 'female'
            ? 'नमस्ते! मैं बोलो हूँ। बताइए आज मैं आपकी क्या मदद कर सकती हूँ?'
            : 'नमस्ते! मैं बोलो हूँ। बताइए आज मैं आपकी क्या मदद कर सकता हूँ?'
          : 'Hello! How can I help you today?';
        speakBoloReply(greetText, isHi ? 'hi' : 'en', () => listenNextBoloTurn());
      })();
      return;
    }

    if (!SR) {
      showToast(
        isHi
          ? 'इस ब्राउज़र में माइक्रोफोन वॉइस-टू-टेक्स्ट समर्थित नहीं है; कृपया नीचे टाइप करें या Chrome का उपयोग करें।'
          : 'Browser speech recognition is unavailable here; type your query below or use Chrome/Edge.'
      );
      return;
    }

    const rec = new SR();
    rec.lang = isHi ? 'hi-IN' : 'en-IN';
    rec.interimResults = false;
    setListening(true);
    rec.onresult = (ev) => {
      const transcript = (ev.results?.[0]?.[0]?.transcript || '').trim();
      if (transcript && !isNoiseOrFillerSpeech(transcript)) {
        if (target === 'store') {
          setDetailStoreQuery(transcript);
        } else {
          setSearchQuery(transcript);
        }
      }
    };
    rec.onerror = () => {
      setListening(false);
    };
    rec.onend = () => setListening(false);
    rec.start();
  };

  const matchCatalogFromStores = (queryText: string, maxBudget?: number | null): AiMatchedProduct[] => {
    const cleanQ = queryText.trim().toLowerCase();
    const synonymMatches = new Set<string>();
    for (const group of HINGLISH_SYNONYMS) {
      if (group.some((a) => cleanQ.includes(a))) {
        group.forEach((a) => synonymMatches.add(a));
      }
    }
    const scored: Array<{ score: number; item: AiMatchedProduct }> = [];
    for (const st of stores) {
      for (const p of productsByStore[st.id] || []) {
        if (!p.in_stock || p.stock_quantity <= 0) continue;
        if (!matchesSearchWithHinglish(p, queryText)) continue;
        const cp = Number((p as any).display_price ?? p.customer_price ?? p.price);
        if (maxBudget != null && maxBudget > 0 && cp > maxBudget) continue;
        const nEn = (p.name_en || '').toLowerCase().trim();
        const nHi = (p.name_hi || '').toLowerCase().trim();
        let score = 10;
        if (nEn === cleanQ || nHi === cleanQ || synonymMatches.has(nEn) || synonymMatches.has(nHi)) {
          score = 100;
        } else if (nEn.startsWith(cleanQ) || Array.from(synonymMatches).some((s) => nEn.startsWith(s))) {
          score = 60;
        } else if (nEn.split(/\s+/).includes(cleanQ)) {
          score = 40;
        }
        scored.push({
          score,
          item: {
            id: p.id,
            name_en: p.name_en,
            name_hi: p.name_hi,
            unit: p.unit,
            price: cp,
            image_url: p.image_url || undefined,
            store_id: p.store_id,
            store_name: st.shop_name,
            in_stock: p.in_stock,
            stock_quantity: p.stock_quantity,
          },
        });
      }
    }
    scored.sort((a, b) => b.score - a.score);
    return scored.slice(0, 8).map((s) => s.item);
  };

  const handleBoloTrackOrder = (source: 'voice' | 'text', detectedLang?: string | null) => {
    const confirmed = orders.filter((o) => {
      const pm = (o.payment_method || '').toUpperCase();
      if (pm === 'COD') return true;
      const ps = (o.payment_status || '').toUpperCase();
      return ['PAID', 'REFUNDED', 'PARTIALLY_REFUNDED'].includes(ps);
    });
    const active = confirmed.filter(
      (o) => !['DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'].includes((o.status || '').toUpperCase())
    );
    const isTurnHi = detectedLang === 'hi' || isHi;
    if (active.length === 1) {
      const msg = isTurnHi
        ? `आपका ऑर्डर #${active[0].id.slice(0, 8)} अभी ${active[0].status} चरण में है। ट्रैकिंग खोल रही हूँ।`
        : `Opening live tracking for your order #${active[0].id.slice(0, 8)} (${active[0].status}).`;
      setSelectedOrder(active[0]);
      if (source === 'voice') setBoloSpotlight({ statusText: msg, candidates: [] });
      else setAiMessages((prev) => [...prev, { from: 'bot', text: msg }]);
      speakBoloReply(msg, detectedLang);
      return;
    }
    if (active.length > 1) {
      const msg = isTurnHi
        ? `आपके ${active.length} सक्रिय ऑर्डर हैं। नीचे से चुनें:`
        : `You have ${active.length} active orders. Pick one to track:`;
      if (source === 'voice') setBoloSpotlight({ statusText: msg, candidates: [], pendingOrderPick: active });
      else setAiMessages((prev) => [...prev, { from: 'bot', text: msg }]);
      setTab('orders');
      setOrdersSubTab('active');
      speakBoloReply(msg, detectedLang);
      return;
    }
    const delivered = confirmed.find((o) => (o.status || '').toUpperCase() === 'DELIVERED');
    if (delivered) {
      const msg = isTurnHi
        ? `आपका पिछला ऑर्डर #${delivered.id.slice(0, 8)} डिलीवर हो चुका है। विवरण खोल रही हूँ।`
        : `Your latest order #${delivered.id.slice(0, 8)} has been delivered. Opening order details.`;
      setSelectedOrder(delivered);
      if (source === 'voice') setBoloSpotlight({ statusText: msg, candidates: [] });
      else setAiMessages((prev) => [...prev, { from: 'bot', text: msg }]);
      speakBoloReply(msg, detectedLang);
      return;
    }
    const emptyMsg = isTurnHi ? 'अभी आपका कोई ऑर्डर नहीं मिला।' : 'You do not have any orders yet.';
    if (source === 'voice') setBoloSpotlight({ statusText: emptyMsg, candidates: [] });
    else setAiMessages((prev) => [...prev, { from: 'bot', text: emptyMsg }]);
    speakBoloReply(emptyMsg, detectedLang);
  };

  const sendAiPrompt = async (customText?: string, source: 'voice' | 'text' = 'text') => {
    const q = (customText ?? aiInput).trim();
    if (!q) return;
    if (source === 'voice' && isNoiseOrFillerSpeech(q)) {
      if (voiceCallActiveRef.current) listenNextBoloTurn();
      return;
    }
    const resumeCallIfActive = () => {
      if (source === 'voice' && voiceCallActiveRef.current) {
        listenNextBoloTurn();
      }
    };
    if (source === 'text') {
      setAiMessages((prev) => [...prev, { from: 'user', text: q }]);
      if (!customText) setAiInput('');
    }
    setAiBusy(true);
    boloAbortRef.current?.abort();
    const abortCtrl = new AbortController();
    boloAbortRef.current = abortCtrl;
    const turnVoiceLang = detectTurnSpeechLang(q);
    try {
      if (user) {
        const locCoords = hasConfirmedLocation ? activeLoc : DEFAULT_COORDS;
        const res = await streamAiConversation(
          {
            turn_type: 'user',
            query: q,
            preferred_language: turnVoiceLang.startsWith('hi') ? 'hi' : lang,
            preferred_voice: preferredVoice,
            latitude: locCoords.lat,
            longitude: locCoords.lng,
            history: boloHistory.slice(-8),
            cart_items: cart.map((c) => ({
              id: c.productId,
              name: c.nameEn,
              unit: c.unit,
              price: c.price,
              quantity: c.quantity,
            })),
            active_search: activeAiSearch,
          },
          { signal: abortCtrl.signal }
        );
        const action = (res.action || 'conversation').toLowerCase();
        const detLang = res.detected_language || (turnVoiceLang.startsWith('hi') ? 'hi' : 'en');
        setBoloHistory((prev) => [
          ...prev.slice(-10),
          { role: 'user', text: q },
          { role: 'assistant', text: res.reply },
        ]);
        if (Array.isArray(res.ui_events) && res.ui_events.length > 0) {
          const handledUi = applyBoloUiEventsWeb(res.ui_events, source, res.reply);
          if (handledUi) {
            speakBoloReply(res.reply, detLang, resumeCallIfActive);
            return;
          }
        }

        if (action === 'track_order') {
          handleBoloTrackOrder(source, detLang);
          resumeCallIfActive();
          return;
        }
        if (action === 'navigate_checkout') {
          const navMsg = res.reply || (detLang === 'hi' ? 'चेकआउट पर ले जा रही हूँ। कृपया पुष्टि करें।' : 'Opening Cart & Checkout for your confirmation.');
          if (source === 'voice') setBoloSpotlight({ statusText: navMsg, candidates: [], redirectCheckout: true });
          else setAiMessages((prev) => [...prev, { from: 'bot', text: navMsg }]);
          speakBoloReply(navMsg, detLang, resumeCallIfActive);
          setTab('cart');
          return;
        }
        if (action === 'find_stores') {
          const openStores = stores.slice(0, 6);
          if (source === 'voice') setBoloSpotlight({ statusText: res.reply, candidates: [], stores: openStores });
          else setAiMessages((prev) => [...prev, { from: 'bot', text: res.reply, stores: openStores }]);
          speakBoloReply(res.reply, detLang, resumeCallIfActive);
          return;
        }
        if (action === 'catalog_search' || action === 'search_catalog' || action === 'recommend_products') {
          const searchTerm = (res.catalog_query || q).trim();
          const matched = matchCatalogFromStores(searchTerm, res.max_budget);
          const replyText =
            res.reply ||
            (matched.length > 0
              ? detLang === 'hi'
                ? `${searchTerm} के लिए ${matched.length} विकल्प मिले हैं — ${matched[0].name_hi} ₹${matched[0].price} में उपलब्ध है।`
                : detLang === 'hinglish'
                ? `${searchTerm} ke ${matched.length} options mile hain — ${matched[0].name_en} ₹${matched[0].price} mein available hai.`
                : `Found ${matched.length} options for ${searchTerm}, starting at ₹${matched[0].price}. Would you like to add one?`
              : detLang === 'hi'
              ? `माफ़ कीजिए, आसपास की दुकानों में ${searchTerm} अभी उपलब्ध नहीं मिला।`
              : `Sorry, I couldn't find ${searchTerm} in nearby open stores.`);
          setActiveAiSearch({
            query: searchTerm,
            shown_items: matched.map((m) => ({
              id: m.id,
              name_en: m.name_en,
              name_hi: m.name_hi,
              unit: m.unit,
              price: m.price,
              store_name: m.store_name || 'GaonBazaar Store',
            })),
          });
          if (source === 'voice') {
            setBoloSpotlight({ statusText: replyText, candidates: matched });
          } else {
            setAiMessages((prev) => [...prev, { from: 'bot', text: replyText, candidates: matched }]);
          }
          speakBoloReply(replyText, detLang, resumeCallIfActive);
          return;
        }
        if (action === 'cart_add' || action === 'add_to_cart') {
          const targetTerm = (res.target_query || activeAiSearch?.query || q).trim();
          const matched = matchCatalogFromStores(targetTerm, res.max_budget);
          const qty = Math.max(1, res.quantity || 1);
          if (matched.length > 0) {
            const first = matched[0];
            addProductToCart(first, first.store_name || storeNameMap[first.store_id || ''] || 'GaonBazaar Store', qty);
            const confirmedText =
              res.reply ||
              (detLang === 'hi'
                ? `${first.name_hi} (${qty} × ${first.unit}) कार्ट में जोड़ दिया गया है।`
                : `Added ${first.name_en} (${qty} × ${first.unit}) to your cart.`);
            if (source === 'voice') {
              setBoloSpotlight({ statusText: confirmedText, candidates: [], confirmedItems: [{ product: first, quantity: qty }] });
            } else {
              setAiMessages((prev) => [
                ...prev,
                { from: 'bot', text: confirmedText, items: [{ product: first, quantity: qty }] },
              ]);
            }
            speakBoloReply(confirmedText, detLang, resumeCallIfActive);
            showToast(detLang === 'hi' ? 'सामान कार्ट में जोड़ा गया ✓' : 'Added to cart ✓');
            return;
          }
        }
        if (action === 'cart_show') {
          const summaryMsg =
            cart.length === 0
              ? detLang === 'hi'
                ? 'आपका कार्ट अभी खाली है।'
                : 'Your cart is currently empty.'
              : detLang === 'hi'
              ? `आपके कार्ट में ${totalCartItems} सामान हैं (कुल ${formatInr(cartSubtotal)})।`
              : `Your cart has ${totalCartItems} items totaling ${formatInr(cartSubtotal)}.`;
          if (source === 'voice') setBoloSpotlight({ statusText: summaryMsg, candidates: [], showCartCard: true });
          else setAiMessages((prev) => [...prev, { from: 'bot', text: summaryMsg, showCartCard: true }]);
          speakBoloReply(summaryMsg, detLang, resumeCallIfActive);
          return;
        }
        if (source === 'voice') {
          setBoloSpotlight({ statusText: res.reply, candidates: [] });
        } else {
          setAiMessages((prev) => [...prev, { from: 'bot', text: res.reply }]);
        }
        speakBoloReply(res.reply, detLang, resumeCallIfActive);
        return;
      }

      // Guest or /ai/query fallback
      const locCoords = hasConfirmedLocation ? activeLoc : DEFAULT_COORDS;
      const res = await apiFetch<AiQueryResponse>('customer', '/ai/query', {
        method: 'POST',
        auth: Boolean(user),
        body: JSON.stringify({
          query: q,
          preferred_language: turnVoiceLang.startsWith('hi') ? 'hi' : lang,
          latitude: locCoords.lat,
          longitude: locCoords.lng,
          store_id: activeCheckoutStoreId || stores[0]?.id || undefined,
          cart_items: cart.map((c) => ({ product_id: c.productId, quantity: c.quantity, price: c.price })),
        }),
      });
      const text = turnVoiceLang.startsWith('hi') ? res.reply_hi || res.reply : res.reply_en || res.reply;
      if (source === 'voice') {
        setBoloSpotlight({
          statusText: text,
          candidates: res.candidate_products || [],
          confirmedItems: res.items,
        });
      } else {
        setAiMessages((prev) => [
          ...prev,
          {
            from: 'bot',
            text,
            items: res.items,
            candidates: res.candidate_products,
            redirectSupport: res.intent === 'REDIRECT_SUPPORT',
          },
        ]);
      }
      speakBoloReply(text, turnVoiceLang.startsWith('hi') ? 'hi' : 'en', resumeCallIfActive);
    } catch {
      const lowerQ = q.toLowerCase();
      const isPureChat = /^(hi|hello|hey|namaste|suno|thanks|thank you|ok|okay|theek hai)$/.test(lowerQ);
      const localMatches = isPureChat ? [] : matchCatalogFromStores(q);
      const fallbackMsg = isPureChat
        ? isHi
          ? 'नमस्ते! बताइए आज आपको क्या सामान चाहिए?'
          : 'Hello! How can I help you shop today?'
        : localMatches.length > 0
        ? isHi
          ? `${localMatches.length} मिलते-जुलते सामान मिले।`
          : `Found ${localMatches.length} matching products in nearby stores.`
        : isHi
        ? 'मैं सुन रही हूँ — कृपया सामान का नाम बताएं या ऑर्डर ट्रैक करें कहें।'
        : 'I am listening — ask me about products, nearby stores, or tracking an order.';
      if (source === 'voice') setBoloSpotlight({ statusText: fallbackMsg, candidates: localMatches });
      else setAiMessages((prev) => [...prev, { from: 'bot', text: fallbackMsg, candidates: localMatches }]);
      speakBoloReply(fallbackMsg, undefined, resumeCallIfActive);
    } finally {
      setAiBusy(false);
    }
  };

  const validateRationIntoCart = async (listId: string) => {
    if (!user) {
      setStage('login');
      return;
    }
    const targetStoreId = cart[0]?.storeId || stores[0]?.id;
    if (!targetStoreId) {
      showToast(isHi ? 'पहले अपना डिलीवरी स्थान चुनें ताकि नज़दीकी दुकान मिल सके' : 'Please select your delivery location first');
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
        showToast(isHi ? 'चुनी दुकान में अभी इस लिस्ट का कोई सामान स्टॉक में नहीं मिला' : 'No matching in-stock items in selected store');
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

  const reconcilePendingOrder = async (orderId: string) => {
    try {
      const res = await apiFetch<{ payment_status?: string }>('customer', `/payments/upi-status/${orderId}`);
      await loadAuthenticatedUserData();
      const ps = (res.payment_status || 'PENDING').toUpperCase();
      showToast(
        ps === 'PAID'
          ? isHi
            ? 'पेमेंट पक्का हो गया! आपका ऑर्डर चालू है।'
            : 'Payment confirmed! Your order is active.'
          : isHi
          ? `पेमेंट की स्थिति: ${ps}`
          : `Current payment status: ${ps}`
      );
    } catch {
      showToast(isHi ? 'पेमेंट की स्थिति अभी नहीं दिख सकी' : 'Could not check payment status');
    }
  };

  // Boot Stages matching Android 1:1
  if (stage === 'splash') {
    return <SplashScreenView role="customer" onFinish={finishSplash} />;
  }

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

  if (stage === 'login') {
    return (
      <PhoneOtpAuthView
        role="customer"
        lang={lang}
        onToggleLang={toggleLanguage}
        onBackToLanguage={() => setStage('language')}
        onAuthenticated={(res) => {
          setUser(res.user);
          setStage('home');
        }}
      />
    );
  }

  const confirmedOrders = orders.filter((o) => {
    const pm = (o.payment_method || '').toUpperCase();
    if (pm === 'COD') return true;
    const ps = (o.payment_status || '').toUpperCase();
    return ['PAID', 'REFUNDED', 'PARTIALLY_REFUNDED'].includes(ps);
  });
  const activeOrders = confirmedOrders.filter(
    (o) => !['DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'].includes((o.status || '').toUpperCase())
  );
  const deliveredOrders = confirmedOrders.filter(
    (o) => (o.status || '').toUpperCase() === 'DELIVERED'
  );
  const cancelledOrders = confirmedOrders.filter((o) =>
    ['CANCELLED', 'REJECTED', 'RETURNED'].includes((o.status || '').toUpperCase())
  );

  const buyAgainFromOrder = async (order: OrderRecord) => {
    const items = order.items || [];
    if (items.length === 0) return;
    try {
      const storeProducts = await apiFetch<ProductItem[]>('customer', `/stores/${order.store_id}/products`);
      const byId = new Map((Array.isArray(storeProducts) ? storeProducts : []).map((p) => [p.id, p]));
      let added = 0;
      let skipped = 0;
      for (const it of items) {
        const liveProd = byId.get(it.product_id);
        if (!liveProd) {
          skipped++;
          continue;
        }
        const matchedVar = it.selected_variant_id
          ? (liveProd.variants || []).find((v) => v.id === it.selected_variant_id)
          : undefined;
        const avail = matchedVar ? matchedVar.in_stock && matchedVar.stock_quantity > 0 : liveProd.in_stock && liveProd.stock_quantity > 0;
        const maxQty = matchedVar ? matchedVar.stock_quantity : liveProd.stock_quantity;
        if (!avail || maxQty <= 0) {
          skipped++;
          continue;
        }
        addProductToCart(liveProd, order.store_name, Math.min(it.quantity, maxQty), {
          variant: matchedVar,
        });
        added++;
      }
      if (added === 0) {
        showToast(isHi ? 'इस ऑर्डर का कोई भी सामान अभी स्टॉक में नहीं है।' : 'Items from this order are currently out of stock.');
        return;
      }
      showToast(
        skipped > 0
          ? isHi
            ? `${added} सामान कार्ट में जोड़े गए (${skipped} अनुपलब्ध)`
            : `Added ${added} available items at live prices (${skipped} unavailable)`
          : isHi
          ? `${added} सामान वर्तमान मूल्य पर कार्ट में जोड़े गए ✓`
          : `Added ${added} items at live store prices to Cart ✓`
      );
      setTab('cart');
    } catch {
      showToast(isHi ? 'स्टॉक जांचने में समस्या आई' : 'Unable to check live store stock right now');
    }
  };

  const quickCancelOrder = async (order: OrderRecord) => {
    if (!window.confirm(isHi ? 'क्या आप यह ऑर्डर रद्द करना चाहते हैं?' : 'Cancel this order within the 120s window?')) return;
    try {
      await apiFetch('customer', `/orders/${order.id}/cancel`, {
        method: 'POST',
        body: JSON.stringify({ reason: 'Customer cancelled within 120s window' }),
      });
      await loadAuthenticatedUserData();
      showToast(isHi ? 'ऑर्डर रद्द हो गया ✓' : 'Order cancelled ✓');
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Unable to cancel order');
    }
  };
  const unreadCount = notifications.filter((n) => !n.is_read).length;

  const renderProductCard = (p: ProductItem, stName: string) => {
    const unitPrice = p.customer_price ?? p.price;
    const qty = cartQtyMap[p.id] || 0;
    const outOfStock = !p.in_stock || p.stock_quantity <= 0;
    const hasVariants = Array.isArray(p.variants) && p.variants.length > 0;

    return (
      <div
        key={p.id}
        className="bg-white rounded-[12px] border border-[#E5E7EB] p-2.5 flex flex-col justify-between shadow-2xs hover:shadow-sm transition cursor-pointer"
        onClick={() => openProductDetail(p, stName)}
      >
        <div>
          <div
            className={`w-full rounded-lg overflow-hidden bg-white flex items-center justify-center relative ${
              (p.category || '').toLowerCase() === 'fashion' ? 'aspect-[3/4] max-h-36' : 'h-28 sm:h-32'
            }`}
          >
            <ProductThumbnail
              src={p.thumbnail_url || p.image_url}
              alt={isHi ? p.name_hi : p.name_en}
              className="w-full h-full"
            />
            {hasVariants && (
              <span className="absolute bottom-1 left-1 px-1.5 py-0.5 rounded bg-slate-900/75 text-white text-[9px] font-bold">
                {p.variants!.length} {isHi ? 'विकल्प' : 'Options'}
              </span>
            )}
          </div>
          <div className="mt-2 text-[11px] font-medium text-[#9CA3AF] truncate">{p.unit}</div>
          <div className="text-[13px] font-semibold text-[#111827] line-clamp-2 leading-tight min-h-[32px]">
            {isHi ? p.name_hi : p.name_en}
          </div>
        </div>

        <div
          className="mt-2 flex items-end justify-between gap-1.5"
          onClick={(e) => e.stopPropagation()}
        >
          <div className="min-w-0">
            {p.mrp && p.mrp > unitPrice && (
              <div className="text-[11px] text-[#9CA3AF] line-through leading-none">
                {formatInr(p.mrp)}
              </div>
            )}
            <div className="text-[15px] font-extrabold text-[#0C8346] leading-tight">
              {formatInr(unitPrice)}
            </div>
          </div>

          {outOfStock ? (
            <span className="px-2 py-1 rounded-md bg-slate-100 text-[10px] font-bold text-[#9CA3AF]">
              {isHi ? 'समाप्त' : 'Out'}
            </span>
          ) : hasVariants ? (
            <button
              type="button"
              onClick={() => openProductDetail(p, stName)}
              className="px-2.5 py-1.5 rounded-lg border-[1.5px] border-[#0C8346] text-[#0C8346] hover:bg-[#0C8346] hover:text-white text-[11px] font-extrabold transition"
            >
              {qty > 0 ? (isHi ? `कार्ट (${qty})` : `Options (${qty})`) : (isHi ? 'चुनें' : 'Select')}
            </button>
          ) : qty === 0 ? (
            <button
              type="button"
              onClick={() => addProductToCart(p, stName, 1)}
              className="px-3 py-1.5 rounded-lg border-[1.5px] border-[#0C8346] text-[#0C8346] hover:bg-[#0C8346] hover:text-white text-xs font-extrabold transition"
            >
              {isHi ? '+ जोड़ें' : '+ ADD'}
            </button>
          ) : (
            <div className="flex items-center gap-1 bg-[#0C8346] text-white rounded-lg px-1.5 py-1">
              <button
                type="button"
                onClick={() => addProductToCart(p, stName, -1)}
                className="w-5 h-5 flex items-center justify-center font-bold"
                aria-label="Decrease"
              >
                <Minus className="w-3.5 h-3.5" />
              </button>
              <span className="text-xs font-extrabold min-w-[14px] text-center">{qty}</span>
              <button
                type="button"
                onClick={() => addProductToCart(p, stName, 1)}
                className="w-5 h-5 flex items-center justify-center font-bold"
                aria-label="Increase"
              >
                <Plus className="w-3.5 h-3.5" />
              </button>
            </div>
          )}
        </div>
      </div>
    );
  };

  return (
    <div style={{ backgroundColor: GB_BG_LIGHT }} className="min-h-screen text-[#111827] flex flex-col pb-16 md:pb-8">
      {/* Persistent Desktop / Tablet Header */}
      <header className="hidden md:block bg-white border-b border-[#E5E7EB] sticky top-0 z-30">
        <div className="max-w-[1440px] mx-auto px-4 lg:px-8 h-16 flex items-center justify-between gap-3 lg:gap-5">
          {/* Brand + Delivery Location */}
          <div className="flex items-center gap-3 min-w-0">
            <button
              type="button"
              onClick={() => {
                setDetailProduct(null);
                setDetailStore(null);
                setTab('home');
              }}
              className="flex items-center gap-2.5 shrink-0 text-left group"
            >
              <div className="w-9 h-9 rounded-xl bg-[#0C8346] text-white flex items-center justify-center shadow-xs group-hover:bg-[#065F36] transition">
                <Truck className="w-5 h-5" />
              </div>
              <div className="hidden lg:block">
                <div className="text-[15px] font-black text-[#111827] leading-none">
                  {isHi ? 'अपना गाँव बाज़ार' : 'Apna GaonBazaar'}
                </div>
                <div className="text-[10.5px] font-bold text-[#0C8346] mt-0.5">
                  {isHi ? '8 किमी ग्रामीण डिलीवरी' : '8 km Village Delivery'}
                </div>
              </div>
            </button>

            <button
              type="button"
              onClick={() => setLocationModalOpen(true)}
              className="flex items-center gap-2 px-3 py-1.5 rounded-xl border border-[#E5E7EB] hover:border-[#0C8346]/50 bg-[#F8F9FA] min-w-0 max-w-[230px] text-left transition"
            >
              <MapPin className="w-4 h-4 text-[#0C8346] shrink-0" />
              <div className="min-w-0">
                <div className="text-[10px] font-bold text-[#9CA3AF] leading-none">
                  {isHi ? 'डिलीवरी स्थान' : 'Deliver to'}
                </div>
                <div className="text-xs font-extrabold text-[#111827] truncate mt-0.5">
                  {hasConfirmedLocation
                    ? `${activeLoc.village || activeLoc.label}${
                        activeLoc.pin_code?.trim() ? ` - ${activeLoc.pin_code.trim()}` : ''
                      }`
                    : isHi
                    ? 'पता चुनें'
                    : 'Select Address'}
                </div>
              </div>
            </button>
          </div>

          {/* Center Global Search Bar (Desktop lg+) */}
          <div className="hidden lg:block flex-1 max-w-xl">
            <div className="bg-[#F8F9FA] focus-within:bg-white rounded-xl border border-[#E5E7EB] focus-within:border-[#0C8346] px-3 py-1.5 flex items-center gap-2 transition">
              <Search className="w-4 h-4 text-[#0C8346] shrink-0" />
              <input
                type="text"
                value={searchQuery}
                onChange={(e) => {
                  setSearchQuery(e.target.value);
                  if (tab !== 'home') setTab('home');
                }}
                placeholder={isHi ? 'किराना, सब्ज़ी, दूध, आटा खोजें...' : 'Search grocery, vegetables, dairy, atta...'}
                className="w-full bg-transparent text-xs lg:text-sm text-[#111827] outline-none placeholder:text-[#9CA3AF]"
              />
              {searchQuery && (
                <button
                  type="button"
                  onClick={() => setSearchQuery('')}
                  className="p-1 rounded-full text-[#9CA3AF] hover:bg-slate-200"
                  aria-label="Clear search"
                >
                  <X className="w-3.5 h-3.5" />
                </button>
              )}
              <button
                type="button"
                onClick={() => startVoiceSearch('home')}
                title={isHi ? 'बोलकर खोजें' : 'Voice search'}
                className={`p-1.5 rounded-lg transition ${
                  listening ? 'bg-red-100 text-[#DC2626]' : 'bg-[#0C8346]/10 text-[#0C8346] hover:bg-[#0C8346]/20'
                }`}
              >
                <Mic className="w-4 h-4" />
              </button>
            </div>
          </div>

          {/* Desktop Navigation Pills + Cart + Controls */}
          <nav className="flex items-center gap-1 lg:gap-1.5 shrink-0">
            {[
              { id: 'home' as const, label: isHi ? 'होम' : 'Home', Icon: Home },
              { id: 'ai' as const, label: isHi ? 'बोलो' : 'Bolo', Icon: Mic },
              { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList },
              { id: 'account' as const, label: isHi ? 'खाता' : 'Account', Icon: User },
            ].map((item) => {
              const active = tab === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setTab(item.id)}
                  className={`px-3 py-2 rounded-xl text-xs font-extrabold flex items-center gap-1.5 transition ${
                    active
                      ? 'bg-[#0C8346]/10 text-[#0C8346]'
                      : 'text-[#4B5563] hover:bg-slate-100 hover:text-[#111827]'
                  }`}
                >
                  <item.Icon className="w-4 h-4" />
                  <span className="hidden lg:inline">{item.label}</span>
                </button>
              );
            })}

            <button
              type="button"
              onClick={() => setTab('cart')}
              className={`relative ml-1 px-3.5 py-2 rounded-xl text-xs font-extrabold flex items-center gap-2 transition ${
                tab === 'cart'
                  ? 'bg-[#065F36] text-white shadow-xs'
                  : 'bg-[#0C8346] hover:bg-[#065F36] text-white'
              }`}
            >
              <ShoppingCart className="w-4 h-4" />
              <span>{isHi ? 'कार्ट' : 'Cart'}</span>
              {totalCartItems > 0 && (
                <span className="px-1.5 py-0.5 rounded-full bg-white text-[#0C8346] text-[10px] font-black leading-none">
                  {totalCartItems}
                </span>
              )}
            </button>

            <button
              type="button"
              onClick={toggleLanguage}
              className="ml-1 px-2.5 py-1.5 rounded-full border border-[#0C8346]/35 text-[#0C8346] text-xs font-extrabold hover:bg-[#0C8346]/5"
            >
              {isHi ? 'EN' : 'हिंदी'}
            </button>
            <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} />
          </nav>
        </div>
      </header>

      {/* Main Content */}
      <main className="w-full max-w-[1440px] mx-auto flex-1 md:px-6 lg:px-8 md:py-6">
        {/* TAB 0: HOME (Exact home_tab.dart structure, ZERO invented hero banner) */}
        {tab === 'home' && (
          <div className="space-y-3 md:space-y-0 pb-4">
            {/* Mobile Top Location Bar */}
            <div className="md:hidden bg-white border-b border-[#E5E7EB] px-4 py-3 flex items-center justify-between gap-2.5 sticky top-0 z-20">
              <button
                type="button"
                onClick={() => setLocationModalOpen(true)}
                className="flex items-center gap-2.5 min-w-0 flex-1 text-left"
              >
                <div className="w-9 h-9 rounded-[10px] bg-[#0C8346]/10 text-[#0C8346] flex items-center justify-center shrink-0">
                  <MapPin className="w-5 h-5" />
                </div>
                <div className="min-w-0">
                  <div className="text-[11px] font-bold text-[#9CA3AF] leading-none">
                    {isHi ? 'डिलीवरी स्थान' : 'Deliver to'}
                  </div>
                  <div className="text-[14px] font-extrabold text-[#111827] truncate mt-0.5">
                    {hasConfirmedLocation
                      ? `${activeLoc.village || activeLoc.label}${
                          activeLoc.pin_code?.trim() ? ` - ${activeLoc.pin_code.trim()}` : ''
                        }`
                      : isHi
                      ? 'डिलीवरी पता चुनें'
                      : 'Select delivery address'}
                  </div>
                </div>
              </button>

              <div className="flex items-center gap-1.5 shrink-0">
                <button
                  type="button"
                  onClick={toggleLanguage}
                  className="px-2.5 py-1.5 rounded-full border border-[#0C8346]/35 text-[#0C8346] text-xs font-extrabold hover:bg-[#0C8346]/5"
                >
                  {isHi ? 'EN' : 'हिंदी'}
                </button>
                <NotificationBellButton unreadCount={unreadCount} onClick={() => setNotifOpen(true)} />
              </div>
            </div>

            {/* Mobile & Tablet Search Bar Row */}
            <div className="lg:hidden px-4 md:px-0 md:pb-1">
              <div className="bg-white rounded-[12px] border border-[#E5E7EB] px-3 py-2 flex items-center gap-2 shadow-2xs">
                <Search className="w-5 h-5 text-[#0C8346] shrink-0" />
                <input
                  type="text"
                  value={searchQuery}
                  onChange={(e) => setSearchQuery(e.target.value)}
                  placeholder={isHi ? 'किराना, सब्ज़ी, दूध, आटा खोजें...' : 'Search grocery, vegetables, dairy, atta...'}
                  className="w-full bg-transparent text-sm text-[#111827] outline-none placeholder:text-[#9CA3AF]"
                />
                {searchQuery && (
                  <button
                    type="button"
                    onClick={() => setSearchQuery('')}
                    className="p-1 rounded-full text-[#9CA3AF] hover:bg-slate-100"
                    aria-label="Clear search"
                  >
                    <X className="w-4 h-4" />
                  </button>
                )}
                <button
                  type="button"
                  onClick={() => startVoiceSearch('home')}
                  title={isHi ? 'बोलकर खोजें' : 'Voice search'}
                  className={`p-1.5 rounded-lg transition ${
                    listening ? 'bg-red-100 text-[#DC2626]' : 'bg-[#0C8346]/10 text-[#0C8346] hover:bg-[#0C8346]/20'
                  }`}
                >
                  <Mic className="w-4 h-4" />
                </button>
              </div>
            </div>

            {/* Mobile & Tablet Horizontal Categories Strip */}
            <div className="lg:hidden px-4 md:px-0 pt-1 md:pb-3">
              <div className="flex items-center gap-2 overflow-x-auto pb-1 no-scrollbar">
                {resolvedCategories.map((cat) => {
                  const isSelected = selectedCategory === cat.id;
                  return (
                    <button
                      key={cat.id}
                      type="button"
                      onClick={() => {
                        setSelectedCategory(cat.id);
                        setSelectedSubcategory('All');
                      }}
                      className={`min-w-[84px] px-2.5 py-2 rounded-[14px] flex flex-col items-center justify-center shrink-0 transition border-[1.5px] ${
                        isSelected
                          ? 'bg-[#0C8346]/10 border-[#0C8346]'
                          : 'bg-transparent border-transparent hover:bg-white'
                      }`}
                    >
                      <div
                        className={`w-11 h-11 rounded-full flex items-center justify-center mb-1.5 border overflow-hidden ${
                          isSelected
                            ? 'bg-white border-[#0C8346] text-[#0C8346]'
                            : 'bg-white border-[#E5E7EB] text-[#4B5563]'
                        }`}
                      >
                        {cat.image_url ? (
                          <ProductThumbnail src={cat.image_url} alt={cat.name_en} className="w-full h-full object-cover" />
                        ) : (
                          <cat.Icon className="w-5 h-5" />
                        )}
                      </div>
                      <span
                        className={`text-[11.5px] whitespace-nowrap leading-tight ${
                          isSelected ? 'font-extrabold text-[#0C8346]' : 'font-semibold text-[#111827]'
                        }`}
                      >
                        {isHi ? cat.name_hi : cat.name_en}
                      </span>
                    </button>
                  );
                })}
              </div>
            </div>

            {/* Responsive Desktop Sidebar + Catalog Content Grid */}
            <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start">
              {/* Desktop Left Category Sidebar */}
              <aside className="hidden lg:block lg:col-span-3 xl:col-span-2 sticky top-20 bg-white rounded-2xl border border-[#E5E7EB] p-3 space-y-1 shadow-2xs">
                <div className="px-2.5 py-1.5 text-[11px] font-extrabold uppercase tracking-wider text-[#9CA3AF]">
                  {isHi ? 'श्रेणियाँ' : 'Categories'}
                </div>
                {resolvedCategories.map((cat) => {
                  const isSelected = selectedCategory === cat.id;
                  return (
                    <button
                      key={cat.id}
                      type="button"
                      onClick={() => {
                        setSelectedCategory(cat.id);
                        setSelectedSubcategory('All');
                      }}
                      className={`w-full px-3 py-2.5 rounded-xl flex items-center gap-2.5 text-left transition ${
                        isSelected
                          ? 'bg-[#0C8346]/10 text-[#0C8346] font-extrabold'
                          : 'text-[#111827] hover:bg-slate-50 font-semibold'
                      }`}
                    >
                      <div
                        className={`w-8 h-8 rounded-lg flex items-center justify-center shrink-0 overflow-hidden ${
                          isSelected ? 'bg-[#0C8346] text-white' : 'bg-[#F8F9FA] text-[#4B5563]'
                        }`}
                      >
                        {cat.image_url ? (
                          <ProductThumbnail src={cat.image_url} alt={cat.name_en} className="w-full h-full object-cover" />
                        ) : (
                          <cat.Icon className="w-4 h-4" />
                        )}
                      </div>
                      <span className="text-xs truncate">{isHi ? cat.name_hi : cat.name_en}</span>
                    </button>
                  );
                })}
              </aside>

              {/* Right Main Catalog Feed */}
              <div className="lg:col-span-9 xl:col-span-10 space-y-5">

            {appConfig?.launch_offer_active && appConfig.banner_headline && (
              <div
                data-testid="launch-offer-banner"
                className="mx-4 md:mx-0 rounded-2xl p-4 sm:p-5 bg-gradient-to-br from-[#0D5C36] to-[#17804C] border border-[#F6C453]/60 shadow-sm flex items-center justify-between gap-4"
              >
                <div className="min-w-0 space-y-1.5">
                  {appConfig.banner_badge && (
                    <span className="inline-block px-2.5 py-0.5 rounded-full bg-[#F6C453] text-[#112A1D] text-[10px] font-extrabold tracking-wide">
                      {appConfig.banner_badge}
                    </span>
                  )}
                  <h2 className="text-base sm:text-lg font-black text-white leading-snug">
                    {appConfig.banner_headline}
                  </h2>
                  {appConfig.banner_subtext && (
                    <p className="text-xs text-white/90 leading-relaxed max-w-2xl">
                      {appConfig.banner_subtext}
                    </p>
                  )}
                </div>
              </div>
            )}

            {catalogError && (
              <div className="mx-4 p-3.5 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-[#DC2626] flex items-center justify-between gap-2">
                <span className="flex items-center gap-2">
                  <AlertCircle className="w-4 h-4 shrink-0" />
                  {catalogError}
                </span>
                <button
                  type="button"
                  onClick={() => void loadStoresAndProducts()}
                  className="px-3 py-1 rounded-lg bg-[#DC2626] text-white font-bold"
                >
                  {isHi ? 'पुनः प्रयास' : 'Retry'}
                </button>
              </div>
            )}

            {/* Location Required Empty State OR Available Stores + Products */}
            {!hasConfirmedLocation ? (
              <div className="mx-4 my-6 bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center space-y-3">
                <div className="w-16 h-16 mx-auto rounded-full bg-[#0C8346]/10 text-[#0C8346] flex items-center justify-center">
                  <MapPin className="w-8 h-8" />
                </div>
                <h3 className="text-[17px] font-extrabold text-[#111827]">
                  {isHi ? 'अपना डिलीवरी स्थान चुनें' : 'Set Your Delivery Location'}
                </h3>
                <p className="text-xs text-[#4B5563] max-w-sm mx-auto leading-relaxed">
                  {isHi
                    ? 'आपके पते पर डिलीवरी करने वाली दुकानें और ताज़ा उत्पाद देखने के लिए पता चुनें या GPS चालू करें।'
                    : 'Choose a delivery address or allow GPS to view stores currently delivering to your area.'}
                </p>
                <div className="pt-2">
                  <button
                    type="button"
                    onClick={() => setLocationModalOpen(true)}
                    className="px-6 py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold shadow-xs"
                  >
                    {isHi ? 'पता चुनें' : 'Select Address'}
                  </button>
                </div>
              </div>
            ) : loadingCatalog ? (
              <div className="py-12 flex flex-col items-center justify-center gap-2 text-xs font-bold text-[#4B5563]">
                <Loader2 className="w-7 h-7 animate-spin text-[#0C8346]" />
                {isHi ? 'नज़दीकी दुकानें लोड हो रही हैं...' : 'Loading nearby village stores...'}
              </div>
            ) : stores.length === 0 ? (
              <div className="mx-4 my-6 bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center space-y-3">
                <div className="w-14 h-14 mx-auto rounded-full bg-[#F8F9FA] text-[#4B5563] flex items-center justify-center">
                  <Store className="w-7 h-7" />
                </div>
                <h3 className="text-base font-extrabold text-[#111827]">
                  {isHi ? 'इस स्थान पर अभी कोई दुकान डिलीवरी नहीं कर रही है' : 'No stores currently delivering to this location'}
                </h3>
                <p className="text-xs text-[#4B5563] max-w-sm mx-auto">
                  {isHi
                    ? 'आपके चुने पते के 8 किमी के अंदर अभी कोई खुली दुकान नहीं मिली।'
                    : 'No approved online stores found within 8.0 km of your selected address.'}
                </p>
                <button
                  type="button"
                  onClick={() => setLocationModalOpen(true)}
                  className="px-5 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                >
                  {isHi ? 'पता बदलें' : 'Change Location'}
                </button>
              </div>
            ) : (
              <>
                {/* Available Stores (Horizontal Strip on Mobile, Multi-Column Grid on Tablet & Desktop) */}
                {filteredStores.length > 0 && (
                  <section className="pt-1 space-y-2.5">
                    <div className="px-4 md:px-0 flex items-center justify-between">
                      <h2 className="text-[16px] md:text-lg font-extrabold text-[#111827]">
                        {isHi ? `पास की दुकानें (${filteredStores.length})` : `Available Stores (${filteredStores.length})`}
                      </h2>
                      {selectedCategory !== 'All' && (
                        <button
                          type="button"
                          onClick={() => {
                            setSelectedCategory('All');
                            setSelectedSubcategory('All');
                          }}
                          className="text-xs font-bold text-[#0C8346] hover:underline"
                        >
                          {isHi ? 'सभी दिखाएं' : 'View All'}
                        </button>
                      )}
                    </div>

                    <div className="flex gap-3 overflow-x-auto px-4 pb-2 no-scrollbar md:grid md:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 md:gap-3.5 md:px-0 md:pb-0 md:overflow-visible">
                      {filteredStores.map((st) => (
                        <button
                          key={st.id}
                          type="button"
                          onClick={() => openStoreDetail(st)}
                          className="w-[176px] md:w-full shrink-0 bg-white rounded-[12px] border border-[#E5E7EB] p-2.5 md:p-3 text-left shadow-2xs hover:shadow-md hover:border-[#0C8346]/40 transition"
                        >
                          <div className="relative h-[72px] md:h-24 w-full rounded-lg bg-[#0C8346]/12 overflow-hidden flex items-center justify-center">
                            {resolveMediaUrl(st.banner_url) && !brokenBanners[st.id] ? (
                              <img
                                src={resolveMediaUrl(st.banner_url)}
                                alt={st.shop_name}
                                onError={() => setBrokenBanners((prev) => ({ ...prev, [st.id]: true }))}
                                className="w-full h-full object-cover"
                              />
                            ) : (
                              <Store className="w-8 h-8 text-[#0C8346]" />
                            )}
                            <span className="absolute top-1.5 right-1.5 px-1.5 py-0.5 rounded bg-black/70 text-white text-[10px] font-bold flex items-center gap-0.5">
                              <Star className="w-2.5 h-2.5 fill-amber-400 text-amber-400" />
                              {(st.rating || 4.8).toFixed(1)}
                            </span>
                          </div>
                          <div className="mt-2 text-[13px] md:text-sm font-bold text-[#111827] truncate">{st.shop_name}</div>
                          <div className="text-[11px] text-[#9CA3AF] truncate">{st.village}</div>
                          <div className="mt-1.5 flex items-center justify-between text-[10.5px] font-semibold">
                            <span className="text-[#4B5563] flex items-center gap-0.5">
                              <Navigation className="w-2.5 h-2.5" />
                              {st.distance_km != null ? `${st.distance_km.toFixed(1)} km` : '--'}
                            </span>
                            <span className="flex items-center gap-1 font-bold" style={{ color: st.is_online ? '#16A34A' : '#9CA3AF' }}>
                              <span
                                className="w-1.5 h-1.5 rounded-full"
                                style={{ backgroundColor: st.is_online ? '#16A34A' : '#9CA3AF' }}
                              />
                              {st.is_online ? (isHi ? 'खुला' : 'Open') : isHi ? 'बंद' : 'Closed'}
                            </span>
                          </div>
                        </button>
                      ))}
                    </div>
                  </section>
                )}

                {subcategoryChips.length > 0 && (
                  <div className="px-4 md:px-0 flex items-center gap-2 overflow-x-auto pb-1 no-scrollbar">
                    {subcategoryChips.map((sub) => {
                      const activeSub = selectedSubcategory === sub.id;
                      return (
                        <button
                          key={sub.id}
                          type="button"
                          onClick={() => setSelectedSubcategory(sub.id)}
                          className={`px-3 py-1.5 rounded-full text-xs font-bold whitespace-nowrap border transition ${
                            activeSub
                              ? 'bg-[#0C8346] text-white border-[#0C8346]'
                              : 'bg-white text-[#374151] border-[#E5E7EB] hover:border-[#0C8346]/40'
                          }`}
                        >
                          {isHi ? sub.name_hi : sub.name_en}
                        </button>
                      );
                    })}
                  </div>
                )}

                {/* Popular Products + Per-Store Product Sections */}
                <div className="px-4 md:px-0 pt-1">
                  <h2 className="text-[16px] md:text-lg font-extrabold text-[#111827]">
                    {selectedCategory === 'All'
                      ? isHi
                        ? 'लोकप्रिय उत्पाद'
                        : 'Popular Products'
                      : `${(() => {
                          const grpObj = resolvedCategories.find((c) => c.id === selectedCategory);
                          return grpObj ? (isHi ? grpObj.name_hi : grpObj.name_en) : selectedCategory;
                        })()} (${totalFilteredCount})`}
                  </h2>
                </div>

                {loadingProducts && storeProductSections.length === 0 ? (
                  <div className="py-10 flex flex-col items-center justify-center gap-2 text-xs font-bold text-[#4B5563]">
                    <Loader2 className="w-6 h-6 animate-spin text-[#0C8346]" />
                    {isHi ? 'ताज़ा उत्पाद लोड हो रहे हैं...' : 'Loading store products...'}
                  </div>
                ) : storeProductSections.length === 0 ? (
                  <div className="mx-4 md:mx-0 bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center space-y-3">
                    <div className="text-sm font-bold text-[#111827]">
                      {isHi ? 'कोई उत्पाद नहीं मिला' : 'No products found'}
                    </div>
                    <p className="text-xs text-[#4B5563]">
                      {isHi
                        ? 'इस श्रेणी या खोज में कोई उत्पाद उपलब्ध नहीं है।'
                        : 'No products available in this category or search query.'}
                    </p>
                    <button
                      type="button"
                      onClick={() => {
                        setSelectedCategory('All');
                        setSearchQuery('');
                      }}
                      className="px-5 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                    >
                      {isHi ? 'सभी उत्पाद देखें' : 'View All Products'}
                    </button>
                  </div>
                ) : (
                  storeProductSections.map(({ store, products }) => (
                    <section key={store.id} className="px-4 md:px-0 pt-2 space-y-2.5">
                      <div className="flex items-center justify-between gap-2">
                        <div className="flex items-center gap-2 min-w-0">
                          <div className="p-1.5 rounded-lg bg-[#0C8346]/12 text-[#0C8346] shrink-0">
                            <Store className="w-4 h-4" />
                          </div>
                          <h3 className="text-[14px] md:text-[15px] font-extrabold text-[#111827] truncate">
                            {isHi ? `${store.shop_name} के उत्पाद` : `Products from ${store.shop_name}`}
                          </h3>
                        </div>
                        <button
                          type="button"
                          onClick={() => openStoreDetail(store)}
                          className="text-xs font-bold text-[#0C8346] hover:underline shrink-0"
                        >
                          {isHi ? 'दुकान खोलें' : 'View Store'}
                        </button>
                      </div>

                      <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-5 gap-3 md:gap-3.5">
                        {products.map((p) => renderProductCard(p, store.shop_name))}
                      </div>
                    </section>
                  ))
                )}
              </>
            )}
              </div>
            </div>
          </div>
        )}

        {/* TAB 1: SMART SHOPPING ASSISTANT */}
        {/* TAB 1: BOLO AI ASSISTANT */}
        {tab === 'ai' && (
          <div className="flex flex-col min-h-[calc(100vh-4rem)] md:min-h-0">
            <div className="bg-white border-b border-[#E5E7EB] md:rounded-2xl md:border px-4 md:px-6 py-3 flex items-center justify-between sticky top-0 md:static z-20">
              <div>
                <h2 className="text-[17px] md:text-lg font-extrabold text-[#111827]">
                  {isHi ? 'बोलो' : 'Bolo'}
                </h2>
                <p className="text-[11px] text-[#4B5563]">
                  {isHi ? 'हिंदी, इंग्लिश या हिंग्लिश में सहज बातचीत करें' : 'Natural conversation in Hindi, English & Hinglish'}
                </p>
              </div>
              <button
                type="button"
                onClick={() => setVoiceOutputEnabled((v) => !v)}
                className="p-2 rounded-full hover:bg-slate-100 text-[#4B5563]"
                title="Toggle voice output"
              >
                {voiceOutputEnabled ? <Volume2 className="w-5 h-5" /> : <VolumeX className="w-5 h-5" />}
              </button>
            </div>

            <div className="flex-1 w-full max-w-6xl mx-auto px-4 md:px-0 py-4 md:py-5 md:grid md:grid-cols-12 md:gap-6 items-start space-y-4 md:space-y-0">
              {/* Centered Microphone Hero */}
              <div className="md:col-span-5 bg-white rounded-2xl border border-[#E5E7EB] p-6 text-center space-y-3">
                <div
                  data-testid="bolo-welcome-card"
                  className="p-3 rounded-xl bg-[#F7F5EF] border border-[#0C8346]/15 text-xs sm:text-sm font-semibold text-[#111827]"
                >
                  {isHi
                    ? 'नमस्ते! मैं बोलो हूँ। बोलकर या लिखकर बातचीत शुरू करें।'
                    : "Hi! I'm Bolo. Tap the mic to start talking or type below."}
                </div>
                {!voiceCallActive && (
                  <div className="flex items-center justify-center gap-2 flex-wrap">
                    {(['female', 'male'] as const).map((v) => {
                      const isSel = preferredVoice === v;
                      const label = v === 'female' ? (isHi ? 'महिला आवाज़' : 'Female Voice') : (isHi ? 'पुरुष आवाज़' : 'Male Voice');
                      return (
                        <div
                          key={v}
                          className={`inline-flex items-center rounded-full border text-xs font-bold ${
                            isSel
                              ? 'bg-[#0C8346]/10 border-[#0C8346] text-[#0C8346]'
                              : 'bg-white border-[#E5E7EB] text-[#111827]'
                          }`}
                        >
                          <button
                            type="button"
                            data-testid={`bolo-voice-${v}`}
                            onClick={() => void selectVoiceGenderWeb(v)}
                            className="pl-3 pr-1.5 py-1.5"
                          >
                            {label}
                          </button>
                          <button
                            type="button"
                            data-testid={`bolo-preview-${v}`}
                            onClick={() => void previewVoiceGenderWeb(v)}
                            disabled={previewingVoice === v}
                            title="Play Preview"
                            className="pr-2.5 pl-1 py-1.5 text-[#0C8346] hover:opacity-75"
                          >
                            <Volume2 className={`w-3.5 h-3.5 ${previewingVoice === v ? 'animate-pulse' : ''}`} />
                          </button>
                        </div>
                      );
                    })}
                  </div>
                )}
                {voiceUsageWarning && (
                  <div
                    data-testid="bolo-usage-warning"
                    className="p-2 rounded-lg bg-[#0C8346]/10 text-[#0C8346] text-xs font-bold"
                  >
                    {voiceUsageWarning}
                  </div>
                )}
                <button
                  type="button"
                  data-testid="bolo-mic-btn"
                  onClick={() => startVoiceSearch('ai')}
                  className={`mx-auto w-24 h-24 rounded-full flex items-center justify-center text-white shadow-lg transition-transform active:scale-95 bg-[#0C8346] hover:bg-[#065F36] ${
                    listening || aiBusy || voiceCallActive
                      ? 'ring-8 ring-emerald-100'
                      : 'ring-8 ring-[#0C8346]/10'
                  }`}
                  aria-label="Tap to Speak"
                >
                  <Mic className="w-10 h-10" />
                </button>
                {/* Subtle fixed-height green animated waveform */}
                <div
                  data-testid="bolo-green-waveform"
                  className="h-6 flex items-center justify-center gap-1"
                  aria-hidden="true"
                >
                  {[10, 18, 22, 14, 20, 15, 10].map((h, idx) => (
                    <span
                      key={idx}
                      className={`w-1 rounded-full transition-all duration-200 ${
                        listening || voiceCallActive
                          ? 'bg-[#0C8346] animate-pulse'
                          : 'bg-[#0C8346]/25'
                      }`}
                      style={{
                        height: listening || voiceCallActive ? `${h}px` : '4px',
                        animationDelay: `${idx * 90}ms`,
                      }}
                    />
                  ))}
                </div>
                <div className="h-5 font-extrabold text-[#0C8346] text-sm">
                  {listening
                    ? isHi
                      ? 'सुन रहे हैं…'
                      : 'Listening…'
                    : aiBusy
                    ? isHi
                      ? 'सोच रहे हैं…'
                      : 'Thinking…'
                    : voiceCallActive
                    ? isHi
                      ? 'बातचीत चालू है'
                      : 'Listening…'
                    : isHi
                    ? 'बोलने के लिए माइक पर टैप करें'
                    : 'Tap to Speak'}
                </div>
                <div className="h-9 flex items-center justify-center">
                  {voiceCallActive && (
                    <button
                      type="button"
                      data-testid="bolo-end-call"
                      onClick={endBoloVoiceCall}
                      className="inline-flex items-center gap-1.5 px-4 py-1.5 rounded-full border border-red-300 bg-red-50 text-red-700 text-xs font-extrabold hover:bg-red-100 transition"
                    >
                      <PhoneOff className="w-3.5 h-3.5" />
                      {isHi ? 'कॉल समाप्त करें' : 'End Call'}
                    </button>
                  )}
                </div>
                {voiceNotice && (
                  <div className="p-2.5 rounded-lg bg-amber-50 border border-amber-200 text-xs font-semibold text-amber-800">
                    {voiceNotice}
                  </div>
                )}
              </div>

              {/* Right Column: Voice Spotlight / Typed Chat & Persistent Input */}
              <div className="md:col-span-7 md:bg-white md:rounded-2xl md:border md:border-[#E5E7EB] md:p-5 flex flex-col justify-between gap-4 md:min-h-[420px]">
                {boloSpotlight && (
                  <div className="p-4 rounded-2xl bg-[#F7F5EF] border border-[#E5E7EB] space-y-3">
                    <div className="flex items-center gap-2 text-xs font-extrabold text-[#0C8346]">
                      <Volume2 className="w-4 h-4 shrink-0" />
                      <span>{boloSpotlight.statusText}</span>
                    </div>
                    {boloSpotlight.candidates && boloSpotlight.candidates.length > 0 && (
                      <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                        {boloSpotlight.candidates.map((cand) => {
                          const storeMatched = Object.values(productsByStore)
                            .flat()
                            .find((p) => p.id === cand.id);
                          return (
                            <div
                              key={cand.id}
                              onClick={() => storeMatched && openProductDetail(storeMatched, cand.store_name || 'GaonBazaar Store')}
                              className="p-2.5 rounded-xl bg-white border border-[#E5E7EB] flex items-center gap-2.5 cursor-pointer hover:border-[#0C8346]"
                            >
                              <ProductThumbnail src={cand.image_url} alt={cand.name_en} className="w-12 h-12 shrink-0 rounded-lg bg-[#F7F5EF]" />
                              <div className="min-w-0 flex-1">
                                <div className="text-xs font-extrabold text-[#111827] truncate">
                                  {isHi ? cand.name_hi : cand.name_en}
                                </div>
                                <div className="text-[11px] text-[#4B5563]">
                                  {cand.unit} • {formatInr(cand.price)}
                                </div>
                              </div>
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation();
                                  addProductToCart(cand, cand.store_name || 'GaonBazaar Store', 1);
                                  showToast(isHi ? 'कार्ट में जोड़ा गया ✓' : 'Added to cart ✓');
                                }}
                                className="px-2.5 py-1 rounded-lg bg-[#0C8346] text-white text-[11px] font-bold shrink-0"
                              >
                                {isHi ? 'जोड़ें' : 'Add'}
                              </button>
                            </div>
                          );
                        })}
                      </div>
                    )}
                    {boloSpotlight.confirmedItems && boloSpotlight.confirmedItems.length > 0 && (
                      <div className="p-2.5 rounded-xl bg-white border border-[#0C8346]/30 space-y-1.5">
                        {boloSpotlight.confirmedItems.map((it) => (
                          <div key={it.product.id} className="flex items-center gap-2 text-xs font-bold text-[#111827]">
                            <CheckCircle2 className="w-4 h-4 text-[#0C8346] shrink-0" />
                            <span>
                              {isHi ? it.product.name_hi : it.product.name_en} ({it.quantity} × {it.product.unit}) • {formatInr(it.product.price)}
                            </span>
                          </div>
                        ))}
                        <button
                          type="button"
                          onClick={() => setTab('cart')}
                          className="w-full py-2 mt-1 rounded-lg bg-[#0C8346] text-white text-xs font-bold"
                        >
                          {isHi ? 'कार्ट देखें' : 'View Cart'}
                        </button>
                      </div>
                    )}
                    {boloSpotlight.stores && boloSpotlight.stores.length > 0 && (
                      <div className="flex flex-wrap gap-2">
                        {boloSpotlight.stores.map((st) => (
                          <button
                            key={st.id}
                            type="button"
                            onClick={() => openStoreDetail(st)}
                            className="px-3 py-1.5 rounded-xl bg-white border border-[#E5E7EB] text-xs font-bold text-[#111827] hover:border-[#0C8346]"
                          >
                            {st.shop_name} {st.distance_km != null ? `(${st.distance_km.toFixed(1)} km)` : ''}
                          </button>
                        ))}
                      </div>
                    )}
                    {boloSpotlight.showCartCard && (
                      <div className="p-3 rounded-xl bg-white border border-[#0C8346]/25 space-y-2.5" data-testid="bolo-cart-card">
                        {cart.length === 0 ? (
                          <div className="text-xs text-[#4B5563]">{isHi ? 'आपका कार्ट अभी खाली है।' : 'Your cart is currently empty.'}</div>
                        ) : (
                          <>
                            <div className="space-y-2">
                              {cart.map((c) => (
                                <div key={c.cartKey || c.productId} className="flex items-center gap-2.5">
                                  <ProductThumbnail src={c.imageUrl} alt={c.nameEn} className="w-10 h-10 shrink-0 rounded-lg bg-[#F7F5EF]" />
                                  <div className="min-w-0 flex-1">
                                    <div className="text-xs font-bold text-[#111827] truncate">{isHi ? c.nameHi : c.nameEn}</div>
                                    <div className="text-[11px] text-[#4B5563]">
                                      {c.quantity} × {c.selectedSize || c.variantLabel || c.unit}
                                    </div>
                                  </div>
                                  <div className="text-xs font-extrabold text-[#111827]">{formatInr(c.price * c.quantity)}</div>
                                </div>
                              ))}
                            </div>
                            <div className="border-t border-[#E5E7EB] pt-2 text-[11px] space-y-1">
                              <div className="flex justify-between text-[#4B5563]">
                                <span>{isHi ? 'सामान योग' : 'Subtotal'}</span>
                                <span>{formatInr(cartSubtotal)}</span>
                              </div>
                              <div className="flex justify-between text-[#4B5563]">
                                <span>{isHi ? 'डिलीवरी शुल्क' : 'Delivery Fee'}</span>
                                <span>{cartDeliveryFee != null ? formatInr(cartDeliveryFee) : '—'}</span>
                              </div>
                              <div className="flex justify-between text-[#4B5563]">
                                <span>{isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee'}</span>
                                <span>{formatInr(activePlatformFee)}</span>
                              </div>
                              <div className="flex justify-between text-xs font-extrabold text-[#111827] pt-0.5">
                                <span>{isHi ? 'कुल बिल' : 'Total'}</span>
                                <span className="text-[#0C8346]">
                                  {formatInr(cartSubtotal + (cartDeliveryFee ?? 0) + activePlatformFee)}
                                </span>
                              </div>
                            </div>
                            <button
                              type="button"
                              onClick={() => setTab('cart')}
                              className="w-full py-2 rounded-lg bg-[#0C8346] text-white text-xs font-bold"
                            >
                              {isHi ? 'कार्ट व चेकआउट खोलें' : 'Go to Cart & Checkout'}
                            </button>
                          </>
                        )}
                      </div>
                    )}
                    {boloSpotlight.redirectCheckout && (
                      <button
                        type="button"
                        onClick={() => {
                          setTab('cart');
                          if (cart.length > 0 && hasConfirmedLocation) setCheckoutOpen(true);
                        }}
                        className="px-4 py-2 rounded-xl bg-[#0C8346] text-white text-xs font-bold"
                      >
                        {isHi ? 'चेकआउट खोलें' : 'Go to Checkout'}
                      </button>
                    )}
                  </div>
                )}

                {aiMessages.length > 0 ? (
                  <div className="space-y-3 max-h-96 overflow-y-auto pr-1">
                    {aiMessages.map((m, idx) => (
                      <div key={idx} className={m.from === 'user' ? 'flex justify-end' : 'flex justify-start'}>
                        <div
                          className={`rounded-2xl px-4 py-3 text-xs sm:text-sm max-w-[88%] ${
                            m.from === 'user'
                              ? 'bg-[#0C8346] text-white rounded-br-sm font-semibold'
                              : 'bg-white border border-[#E5E7EB] text-[#111827] rounded-bl-sm space-y-2'
                          }`}
                        >
                          <div className="font-semibold">{m.text}</div>
                          {m.candidates && m.candidates.length > 0 && (
                            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2 pt-1">
                              {m.candidates.map((cand) => {
                                const storeMatched = Object.values(productsByStore)
                                  .flat()
                                  .find((p) => p.id === cand.id);
                                return (
                                  <div
                                    key={cand.id}
                                    onClick={() => storeMatched && openProductDetail(storeMatched, cand.store_name || 'GaonBazaar Store')}
                                    className="p-2 rounded-xl bg-[#F8F9FA] border border-[#E5E7EB] flex items-center gap-2 cursor-pointer"
                                  >
                                    <ProductThumbnail src={cand.image_url} alt={cand.name_en} className="w-10 h-10 shrink-0 rounded-lg bg-white" />
                                    <div className="min-w-0 flex-1">
                                      <div className="text-xs font-bold truncate">{isHi ? cand.name_hi : cand.name_en}</div>
                                      <div className="text-[11px] text-[#4B5563]">
                                        {cand.unit} • {formatInr(cand.price)}
                                      </div>
                                    </div>
                                    <button
                                      type="button"
                                      onClick={(e) => {
                                        e.stopPropagation();
                                        addProductToCart(cand, cand.store_name || 'GaonBazaar Store', 1);
                                        showToast(isHi ? 'कार्ट में जोड़ा गया ✓' : 'Added to cart ✓');
                                      }}
                                      className="px-2 py-1 rounded bg-[#0C8346] text-white text-[10px] font-bold"
                                    >
                                      {isHi ? 'जोड़ें' : 'Add'}
                                    </button>
                                  </div>
                                );
                              })}
                            </div>
                          )}
                          {m.items && m.items.length > 0 && (
                            <div className="p-2.5 rounded-xl bg-[#0C8346]/8 border border-[#0C8346]/25 space-y-1.5">
                              {m.items.map((it) => (
                                <div key={it.product.id} className="flex items-center gap-2 text-xs font-bold">
                                  <CheckCircle2 className="w-4 h-4 text-[#0C8346] shrink-0" />
                                  <span>
                                    {isHi ? it.product.name_hi : it.product.name_en} ({it.quantity} × {it.product.unit}) • ₹
                                    {it.product.price}
                                  </span>
                                </div>
                              ))}
                              <button
                                type="button"
                                onClick={() => setTab('cart')}
                                className="w-full py-2 mt-1 rounded-lg bg-[#0C8346] text-white text-xs font-bold"
                              >
                                {isHi ? 'कार्ट देखें' : 'View Cart'}
                              </button>
                            </div>
                          )}
                          {m.stores && m.stores.length > 0 && (
                            <div className="flex flex-wrap gap-1.5">
                              {m.stores.map((st) => (
                                <button
                                  key={st.id}
                                  type="button"
                                  onClick={() => openStoreDetail(st)}
                                  className="px-2.5 py-1 rounded-lg bg-slate-100 text-xs font-bold text-[#111827]"
                                >
                                  {st.shop_name}
                                </button>
                              ))}
                            </div>
                          )}
                          {m.showCartCard && (
                            <div className="p-2.5 rounded-xl bg-[#F8F9FA] border border-[#0C8346]/25 space-y-2" data-testid="bolo-chat-cart-card">
                              {cart.length === 0 ? (
                                <div className="text-xs text-[#4B5563]">{isHi ? 'आपका कार्ट अभी खाली है।' : 'Your cart is currently empty.'}</div>
                              ) : (
                                <>
                                  {cart.map((c) => (
                                    <div key={c.cartKey || c.productId} className="flex items-center gap-2">
                                      <ProductThumbnail src={c.imageUrl} alt={c.nameEn} className="w-9 h-9 shrink-0 rounded-lg bg-white" />
                                      <div className="min-w-0 flex-1">
                                        <div className="text-xs font-bold truncate">{isHi ? c.nameHi : c.nameEn}</div>
                                        <div className="text-[11px] text-[#4B5563]">
                                          {c.quantity} × {c.selectedSize || c.variantLabel || c.unit}
                                        </div>
                                      </div>
                                      <div className="text-xs font-bold">{formatInr(c.price * c.quantity)}</div>
                                    </div>
                                  ))}
                                  <div className="border-t border-[#E5E7EB] pt-1.5 text-[11px] space-y-0.5">
                                    <div className="flex justify-between text-[#4B5563]">
                                      <span>{isHi ? 'सामान योग' : 'Subtotal'}</span>
                                      <span>{formatInr(cartSubtotal)}</span>
                                    </div>
                                    <div className="flex justify-between text-[#4B5563]">
                                      <span>{isHi ? 'प्लेटफ़ॉर्म शुल्क' : 'Platform Fee'}</span>
                                      <span>{formatInr(activePlatformFee)}</span>
                                    </div>
                                    <div className="flex justify-between text-xs font-extrabold text-[#0C8346]">
                                      <span>{isHi ? 'कुल बिल' : 'Total'}</span>
                                      <span>
                                        {formatInr(cartSubtotal + (cartDeliveryFee ?? 0) + activePlatformFee)}
                                      </span>
                                    </div>
                                  </div>
                                  <button
                                    type="button"
                                    onClick={() => setTab('cart')}
                                    className="w-full py-1.5 rounded-lg bg-[#0C8346] text-white text-xs font-bold"
                                  >
                                    {isHi ? 'कार्ट देखें' : 'View Cart'}
                                  </button>
                                </>
                              )}
                            </div>
                          )}
                          {m.redirectSupport && (
                            <button
                              type="button"
                              onClick={() => setTab('account')}
                              className="text-xs font-extrabold text-[#0C8346] underline"
                            >
                              {isHi ? 'सहायता चैट खोलें →' : 'Open Support Chat →'}
                            </button>
                          )}
                        </div>
                      </div>
                    ))}
                  </div>
                ) : !boloSpotlight ? (
                  <div className="hidden md:flex flex-1 flex-col items-center justify-center text-center p-6 rounded-xl bg-[#F8F9FA] border border-dashed border-[#E5E7EB]">
                    <Mic className="w-8 h-8 text-[#0C8346] mb-2" />
                    <div className="text-sm font-extrabold text-[#111827]">
                      {isHi ? 'बोलो — बोलकर या लिखकर सामान ढूँढें' : 'Bolo — Speak or Type to Shop'}
                    </div>
                    <p className="text-xs text-[#4B5563] mt-1 max-w-sm">
                      {isHi
                        ? 'हिंदी, अंग्रेजी या हिंग्लिश में पूछें — पास की दुकानों से ताज़ा सामान, कीमत और ऑर्डर ट्रैकिंग पाएं।'
                        : 'Speak naturally in English, Hindi, or Hinglish to find nearby products, check prices, add to cart, or track orders.'}
                    </p>
                  </div>
                ) : null}

                {/* Bottom Text Input */}
                <form
                  onSubmit={(e) => {
                    e.preventDefault();
                    void sendAiPrompt(undefined, 'text');
                  }}
                  className="flex gap-2 bg-white md:bg-[#F8F9FA] p-2.5 rounded-2xl border border-[#E5E7EB] sticky bottom-16 md:static"
                >
                  <input
                    type="text"
                    value={aiInput}
                    onChange={(e) => setAiInput(e.target.value)}
                    placeholder={isHi ? 'हिंदी, अंग्रेजी या हिंग्लिश में लिखें...' : 'Type in English, Hindi, or Hinglish...'}
                    className="flex-1 px-3 py-2 bg-transparent text-sm outline-none"
                  />
                  <button
                    type="submit"
                    disabled={aiBusy}
                    className="px-4 py-2 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold flex items-center gap-1"
                  >
                    {aiBusy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
                  </button>
                </form>
              </div>
            </div>
          </div>
        )}

        {/* TAB 2: MY CART */}
        {tab === 'cart' && (
          <div className="min-h-[calc(100vh-4rem)] md:min-h-0 flex flex-col">
            <div className="md:hidden bg-white border-b border-[#E5E7EB] px-4 py-3 flex items-center justify-between sticky top-0 z-20">
              <div className="flex items-center gap-2.5">
                <button
                  type="button"
                  onClick={() => setTab('home')}
                  className="p-1.5 -ml-1.5 rounded-full hover:bg-slate-100 text-[#111827]"
                  aria-label="Back to Home"
                >
                  <ArrowLeft className="w-5 h-5" />
                </button>
                <h2 className="text-[17px] font-extrabold text-[#111827]">
                  {isHi ? 'मेरा कार्ट' : 'My Cart'}
                </h2>
              </div>
              {cart.length > 0 && (
                <button
                  type="button"
                  onClick={() => setCart([])}
                  className="text-xs font-bold text-[#DC2626] hover:underline flex items-center gap-1"
                >
                  <Trash2 className="w-3.5 h-3.5" />
                  {isHi ? 'खाली करें' : 'Clear'}
                </button>
              )}
            </div>

            {cart.length === 0 ? (
              <div className="flex-1 flex items-center justify-center p-6 md:py-16">
                <div className="bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center max-w-md w-full space-y-3 shadow-2xs">
                  <ShoppingCart className="w-12 h-12 text-[#0C8346] mx-auto" />
                  <h3 className="text-base font-extrabold text-[#111827]">
                    {isHi ? 'आपका कार्ट खाली है' : 'Your cart is empty'}
                  </h3>
                  <p className="text-xs text-[#4B5563]">
                    {isHi ? 'ताज़ा गाँव की दुकानों से सामान जोड़ना शुरू करें।' : 'Start adding fresh items from nearby village stores.'}
                  </p>
                  <button
                    type="button"
                    onClick={() => setTab('home')}
                    className="px-6 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                  >
                    {isHi ? 'खरीदारी शुरू करें' : 'Start Shopping'}
                  </button>
                </div>
              </div>
            ) : (
              <div className="flex-1 max-w-6xl w-full mx-auto p-4 md:px-0 md:py-2 space-y-4">
                <div className="hidden md:flex items-center justify-between">
                  <h2 className="text-xl font-black text-[#111827]">{isHi ? 'मेरा कार्ट' : 'My Cart'}</h2>
                  <button
                    type="button"
                    onClick={() => setCart([])}
                    className="text-xs font-bold text-[#DC2626] hover:underline flex items-center gap-1"
                  >
                    <Trash2 className="w-3.5 h-3.5" />
                    {isHi ? 'कार्ट खाली करें' : 'Clear Cart'}
                  </button>
                </div>

                <div className="lg:grid lg:grid-cols-12 lg:gap-6 items-start space-y-4 lg:space-y-0">
                  {/* Left: Multi-store or Single-store Groups */}
                  <div className="lg:col-span-7 xl:col-span-8 space-y-4">
                    {cartStoreGroups.length > 1 && (
                      <div className="p-3 rounded-xl bg-[#0C8346]/8 border border-[#0C8346]/25 text-xs font-bold text-[#111827] flex items-center gap-2">
                        <Truck className="w-4 h-4 text-[#0C8346] shrink-0" />
                        <span>
                          {isHi
                            ? `कार्ट में ${cartStoreGroups.length} दुकानें हैं — हर दुकान से अलग चेकआउट और डिलीवरी होगी।`
                            : `${cartStoreGroups.length} stores in cart — organized by store with separate delivery.`}
                        </span>
                      </div>
                    )}

                    {cartStoreGroups.map((group) => (
                      <div
                        key={group.storeId}
                        data-testid={`cart-store-group-${group.storeId}`}
                        className={
                          cartStoreGroups.length > 1
                            ? 'rounded-2xl bg-[#FAFBF9] border border-[#E5E7EB] p-3.5 space-y-3'
                            : 'space-y-3'
                        }
                      >
                        <div className="p-3.5 rounded-2xl bg-[#0C8346]/8 border border-[#0C8346]/30 flex items-center justify-between gap-2">
                          <div className="flex items-center gap-2 min-w-0">
                            <Store className="w-5 h-5 text-[#0C8346] shrink-0" />
                            <span className="text-sm font-bold text-[#111827] truncate">{group.storeName}</span>
                          </div>
                          <div className="flex items-center gap-2 shrink-0">
                            {group.distanceKm != null && (
                              <span className="text-xs font-bold text-[#0C8346]">
                                {group.distanceKm.toFixed(1)} {isHi ? 'किमी' : 'km'}
                              </span>
                            )}
                            {cartStoreGroups.length > 1 && (
                              <button
                                type="button"
                                onClick={() => clearStoreFromCart(group.storeId)}
                                className="text-xs font-bold text-red-600 hover:underline px-1"
                              >
                                {isHi ? 'हटाएं' : 'Remove'}
                              </button>
                            )}
                          </div>
                        </div>

                        <div className="space-y-3">
                          {group.items.map((it) => (
                            <div
                              key={it.cartKey || it.productId}
                              className="bg-white rounded-[12px] border border-[#E5E7EB] p-3.5 flex items-center gap-3.5 shadow-2xs"
                            >
                              <ProductThumbnail src={it.imageUrl} alt={it.nameEn} className="w-[54px] h-[54px] rounded-lg shrink-0" />
                              <div className="min-w-0 flex-1">
                                <div className="text-sm font-bold text-[#111827] truncate">{isHi ? it.nameHi : it.nameEn}</div>
                                <div className="text-xs text-[#9CA3AF]">
                                  {it.variantLabel ? `${it.unit} • ${it.variantLabel}` : it.unit}
                                </div>
                                {it.selectedAddons && it.selectedAddons.length > 0 && (
                                  <div className="text-[11px] text-slate-500 truncate">
                                    + {it.selectedAddons.map((a) => a.name).join(', ')}
                                  </div>
                                )}
                                <div className="text-sm font-extrabold text-[#0C8346] mt-0.5">{formatInr(it.price)}</div>
                              </div>
                              <div className="flex items-center gap-1.5 bg-[#0C8346] text-white rounded-lg px-2 py-1 shrink-0">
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
                                      -1,
                                      { cartKeyOverride: it.cartKey || buildCartKey(it.productId, it.variantId, it.selectedAddons) }
                                    )
                                  }
                                  className="w-5 h-5 flex items-center justify-center font-bold"
                                >
                                  <Minus className="w-3.5 h-3.5" />
                                </button>
                                <span className="text-xs font-extrabold min-w-[16px] text-center">{it.quantity}</span>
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
                                      1,
                                      { cartKeyOverride: it.cartKey || buildCartKey(it.productId, it.variantId, it.selectedAddons) }
                                    )
                                  }
                                  className="w-5 h-5 flex items-center justify-center font-bold"
                                >
                                  <Plus className="w-3.5 h-3.5" />
                                </button>
                              </div>
                            </div>
                          ))}
                        </div>

                        {cartStoreGroups.length > 1 && (
                          <div className="bg-white rounded-xl border border-[#E5E7EB] p-3 flex items-center justify-between gap-3">
                            <div className="text-xs space-y-0.5">
                              <div className="font-extrabold text-[#111827]">
                                {isHi ? 'दुकान बिल: ' : 'Store Total: '}
                                <span className="text-[#0C8346]">
                                  {group.total != null ? formatInr(group.total) : '--'}
                                </span>
                              </div>
                              <div className="text-[11px] text-[#4B5563]">
                                {formatInr(group.subtotal)} + {group.deliveryFee != null ? formatInr(group.deliveryFee) : '--'} {isHi ? 'डिलीवरी' : 'del'} + {formatInr(group.platformFee)} {isHi ? 'शुल्क' : 'fee'}
                              </div>
                            </div>
                            <button
                              type="button"
                              data-testid={`checkout-store-${group.storeId}`}
                              disabled={Boolean(user?.ordering_restricted) || (hasConfirmedLocation && !group.isServiceable)}
                              onClick={() => {
                                if (!user) {
                                  setStage('login');
                                  return;
                                }
                                if (!hasConfirmedLocation) {
                                  setLocationModalOpen(true);
                                  return;
                                }
                                setCheckoutStoreId(group.storeId);
                                setCheckoutOpen(true);
                              }}
                              className="px-3.5 py-2 rounded-lg bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold disabled:opacity-50 shrink-0"
                            >
                              {hasConfirmedLocation && !group.isServiceable
                                ? isHi
                                  ? 'क्षेत्र से बाहर'
                                  : 'Out of Area'
                                : isHi
                                ? 'ऑर्डर करें'
                                : 'Checkout Store'}
                            </button>
                          </div>
                        )}
                      </div>
                    ))}
                  </div>

                  {/* Right: Address + Bill Details + Checkout CTA */}
                  <div className="lg:col-span-5 xl:col-span-4 space-y-4 lg:sticky lg:top-24">
                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 space-y-1.5 shadow-2xs">
                      <div className="flex items-center justify-between">
                        <span className="text-sm font-bold text-[#111827] flex items-center gap-1.5">
                          <MapPin className="w-4 h-4 text-[#0C8346]" />
                          {isHi ? 'डिलीवरी का पता' : 'Delivery Address'}
                        </span>
                        <button
                          type="button"
                          onClick={() => setLocationModalOpen(true)}
                          className="text-xs font-bold text-[#0C8346] hover:underline"
                        >
                          {isHi ? 'बदलें' : 'Change'}
                        </button>
                      </div>
                      <p className="text-xs text-[#4B5563]">
                        {hasConfirmedLocation
                          ? [activeLoc.village, activeLoc.block, activeLoc.district, activeLoc.pin_code].filter(Boolean).join(', ')
                          : isHi
                          ? 'अभी कोई पता सहेजा नहीं गया है — पता जोड़ें'
                          : 'No delivery address saved — tap Change to add address'}
                      </p>
                    </div>

                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 space-y-2.5 shadow-2xs">
                      <h3 className="text-[15px] font-extrabold text-[#111827]">
                        {cartStoreGroups.length > 1
                          ? isHi
                            ? `सभी दुकानों का बिल (${cartStoreGroups.length} दुकानें)`
                            : `Combined Summary (${cartStoreGroups.length} Stores)`
                          : isHi
                          ? 'बिल का हिसाब'
                          : 'Bill Details'}
                      </h3>
                      <div className="flex justify-between text-xs text-[#4B5563]">
                        <span>{isHi ? 'सामान कुल' : 'Items Subtotal'}</span>
                        <span className="font-bold text-[#111827]">{formatInr(cartSubtotal)}</span>
                      </div>
                      <div className="flex justify-between text-xs text-[#4B5563]">
                        <span>
                          {isHi ? 'डिलीवरी चार्ज' : 'Delivery Fee'}
                          {cartStoreGroups.length === 1 && cartDistanceKm != null ? ` (${cartDistanceKm.toFixed(1)} km)` : ''}
                        </span>
                        <span className="font-bold text-[#111827]">
                          {cartDeliveryFee != null ? formatInr(cartDeliveryFee) : '--'}
                        </span>
                      </div>
                      <div className="flex justify-between text-xs text-[#4B5563]">
                        <span>{isHi ? 'प्लेटफ़ॉर्म चार्ज' : 'Platform Fee'}</span>
                        <span className="font-bold text-[#111827]">{formatInr(combinedPlatformFee)}</span>
                      </div>
                      <div className="border-t border-[#E5E7EB] pt-2.5 flex justify-between items-center">
                        <span className="text-base font-extrabold text-[#111827]">{isHi ? 'कुल बिल' : 'Total to Pay'}</span>
                        <span className="text-lg font-black text-[#0C8346]">
                          {cartTotal != null ? formatInr(cartTotal) : formatInr(cartSubtotal + combinedPlatformFee)}
                        </span>
                      </div>
                    </div>

                    <div className="bg-white rounded-[12px] border border-[#E5E7EB] p-4 flex items-center justify-between gap-4 shadow-2xs">
                      <div>
                        <div className="text-lg font-black text-[#111827]">
                          {cartTotal != null ? formatInr(cartTotal) : formatInr(cartSubtotal + combinedPlatformFee)}
                        </div>
                        <div className="text-[11px] text-[#9CA3AF]">
                          {cartStoreGroups.length > 1
                            ? isHi
                              ? `${cartStoreGroups.length} दुकानें`
                              : `${cartStoreGroups.length} stores`
                            : isHi
                            ? 'कुल बिल'
                            : 'Total Bill'}
                        </div>
                      </div>
                      <button
                        type="button"
                        disabled={Boolean(user?.ordering_restricted)}
                        onClick={() => {
                          if (!user) {
                            setStage('login');
                            return;
                          }
                          if (user.ordering_restricted) {
                            showToast(
                              isHi
                                ? 'नए ऑर्डर पर अस्थायी रोक है — पुराने ऑर्डर व रिफंड चालू हैं।'
                                : 'New orders temporarily restricted — active orders & refunds open.'
                            );
                            return;
                          }
                          if (!hasConfirmedLocation) {
                            setLocationModalOpen(true);
                            return;
                          }
                          setCheckoutOpen(true);
                        }}
                        className="flex-1 py-3 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-bold disabled:opacity-50"
                      >
                        {user?.ordering_restricted
                          ? isHi
                            ? 'नए ऑर्डर बंद (समीक्षा)'
                            : 'Ordering Restricted'
                          : cartStoreGroups.length > 1
                          ? isHi
                            ? 'दुकान 1 चेकआउट'
                            : 'Checkout Store 1'
                          : isHi
                          ? 'चेकआउट करें'
                          : 'Proceed to Checkout'}
                      </button>
                    </div>
                  </div>
                </div>
              </div>
            )}
          </div>
        )}

        {/* TAB 3: ORDERS + MONTHLY RATION LIST */}
        {tab === 'orders' && (
          <div className="min-h-[calc(100vh-4rem)] md:min-h-0 flex flex-col">
            <div className="bg-white border-b border-[#E5E7EB] md:rounded-2xl md:border sticky top-0 md:static z-20">
              <div className="px-4 md:px-6 py-3 flex items-center justify-between">
                <div className="flex items-center gap-2.5">
                  <button
                    type="button"
                    onClick={() => setTab('home')}
                    className="md:hidden p-1.5 -ml-1.5 rounded-full hover:bg-slate-100 text-[#111827]"
                    aria-label="Back to Home"
                  >
                    <ArrowLeft className="w-5 h-5" />
                  </button>
                  <h2 className="text-[17px] md:text-lg font-extrabold text-[#111827]">
                    {isHi ? 'मेरे ऑर्डर और मासिक राशन' : 'Orders & Monthly Ration'}
                  </h2>
                </div>
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={() => setOrdersSubTab((s) => (s === 'ration' ? 'all' : 'ration'))}
                    className={`px-3 py-1.5 rounded-xl text-xs font-bold border ${
                      ordersSubTab === 'ration'
                        ? 'bg-[#0C8346] text-white border-[#0C8346]'
                        : 'bg-white text-[#0C8346] border-[#0C8346]/30 hover:bg-[#0C8346]/5'
                    }`}
                  >
                    {isHi ? 'मासिक राशन' : 'Monthly Ration'}
                  </button>
                  <button
                    type="button"
                    onClick={() => void loadAuthenticatedUserData()}
                    className="p-2 rounded-full text-[#0C8346] hover:bg-[#0C8346]/10"
                    aria-label="Refresh orders"
                  >
                    <RefreshCw className="w-4 h-4" />
                  </button>
                </div>
              </div>

              {(user?.ordering_restricted || user?.cod_disabled || (user?.consecutive_abusive_cancels ?? 0) > 0) && (
                <div className="mx-4 md:mx-6 mb-3 p-3 rounded-xl border border-amber-200 bg-amber-50 text-xs text-amber-900 space-y-1">
                  <div className="font-extrabold">
                    {user?.ordering_restricted
                      ? isHi
                        ? 'नए ऑर्डर पर अस्थायी रोक (अंडर रिव्यू)'
                        : 'Ordering Temporarily Restricted (Account Under Review)'
                      : user?.cod_disabled
                      ? isHi
                        ? 'कैश ऑन डिलीवरी (COD) अस्थायी रूप से बंद है'
                        : 'Cash on Delivery (COD) Disabled — Online Payment Active'
                      : isHi
                      ? `ऑर्डर कैंसिलेशन चेतावनी (${user?.consecutive_abusive_cancels}/3)`
                      : `Cancellation Warning Notice (${user?.consecutive_abusive_cancels}/3)`}
                  </div>
                  <p className="text-[11px] leading-relaxed">
                    {user?.ordering_restricted
                      ? isHi
                        ? 'बार-बार ऑर्डर कैंसिल होने के कारण नए ऑर्डर अस्थायी रूप से रोके गए हैं। आपके पुराने ऑर्डर, रिफंड और ग्राहक सहायता पहले की तरह चालू हैं।'
                        : 'New orders are paused pending review due to repeated abusive cancellations. Your existing orders, refunds, and customer support remain fully active.'
                      : user?.cod_disabled
                      ? isHi
                        ? 'आप अभी भी UPI, कार्ड, नेट बैंकिंग या EMI से ऑर्डर कर सकते हैं और अपने सभी पुराने ऑर्डर व रिफंड देख सकते हैं।'
                        : 'You can continue placing orders using online payment (UPI, Card, Net Banking, or EMI) and track all existing orders and refunds.'
                      : isHi
                      ? 'ऑर्डर देने के 120 सेकंड बाद बार-बार कैंसिल करने से बचें ताकि COD और ऑर्डर सुविधा बनी रहे।'
                      : 'Avoid cancelling orders repeatedly after the 120s window to keep COD and ordering enabled.'}
                  </p>
                </div>
              )}

              {/* 4 Required Filters: All / Active / Delivered / Cancelled */}
              <div className="grid grid-cols-4 border-t border-[#E5E7EB] max-w-3xl">
                {[
                  { id: 'all' as const, label: `${isHi ? 'सभी' : 'All'} (${confirmedOrders.length})` },
                  { id: 'active' as const, label: `${isHi ? 'चालू' : 'Active'} (${activeOrders.length})` },
                  { id: 'delivered' as const, label: `${isHi ? 'डिलीवर' : 'Delivered'} (${deliveredOrders.length})` },
                  { id: 'cancelled' as const, label: `${isHi ? 'रद्द' : 'Cancelled'} (${cancelledOrders.length})` },
                ].map((sub) => {
                  const active = ordersSubTab === sub.id;
                  return (
                    <button
                      key={sub.id}
                      type="button"
                      onClick={() => setOrdersSubTab(sub.id)}
                      className={`py-3 px-2 text-xs font-extrabold border-b-2 truncate ${
                        active ? 'border-[#0C8346] text-[#0C8346]' : 'border-transparent text-[#4B5563]'
                      }`}
                    >
                      {sub.label}
                    </button>
                  );
                })}
              </div>
            </div>

            <div className="max-w-6xl w-full mx-auto p-4 md:px-0 md:py-5 space-y-3.5 flex-1">
              {ordersSubTab !== 'ration' && (() => {
                const displayOrders =
                  ordersSubTab === 'active'
                    ? activeOrders
                    : ordersSubTab === 'delivered'
                    ? deliveredOrders
                    : ordersSubTab === 'cancelled'
                    ? cancelledOrders
                    : confirmedOrders;
                const showPending = ordersSubTab === 'all' || ordersSubTab === 'active';
                return (
                  <>
                    {showPending &&
                      pendingVerifications.map((pending, idx) => {
                        const oid = (pending.order_id || '').toString();
                        return (
                          <div key={oid || idx} className="p-4 rounded-[14px] bg-amber-50 border border-amber-300 space-y-2">
                            <div className="text-sm font-extrabold text-amber-900">
                              {isHi ? 'पेमेंट की जाँच बाकी है' : 'Payment Verification Pending'}
                            </div>
                            <p className="text-xs text-amber-800">
                              {isHi
                                ? `कोशिश #${oid.slice(0, 8)} • ${formatInr(pending.amount)} — बैंक या UPI कन्फर्म होने का इंतज़ार है।`
                                : `Attempt #${oid.slice(0, 8)} • ${formatInr(pending.amount)} — awaiting Razorpay/UPI confirmation.`}
                            </p>
                            {oid && (
                              <button
                                type="button"
                                onClick={() => void reconcilePendingOrder(oid)}
                                className="px-4 py-2 rounded-lg border border-amber-700 text-amber-900 text-xs font-bold"
                              >
                                {isHi ? 'पेमेंट स्थिति देखें' : 'Check Payment Status'}
                              </button>
                            )}
                          </div>
                        );
                      })}

                    {displayOrders.length === 0 && (!showPending || pendingVerifications.length === 0) ? (
                      <div className="bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center space-y-3 max-w-lg mx-auto">
                        <ClipboardList className="w-10 h-10 text-[#0C8346] mx-auto" />
                        <div className="text-sm font-extrabold text-[#111827]">
                          {ordersSubTab === 'active'
                            ? isHi ? 'अभी कोई चालू ऑर्डर नहीं है' : 'No Active Orders'
                            : ordersSubTab === 'delivered'
                            ? isHi ? 'कोई डिलीवर ऑर्डर नहीं है' : 'No Delivered Orders'
                            : ordersSubTab === 'cancelled'
                            ? isHi ? 'कोई रद्द ऑर्डर नहीं है' : 'No Cancelled Orders'
                            : isHi ? 'अभी कोई ऑर्डर नहीं है' : 'No Orders Yet'}
                        </div>
                        <button
                          type="button"
                          onClick={() => setTab('home')}
                          className="px-5 py-2.5 rounded-[10px] bg-[#0C8346] text-white text-xs font-bold"
                        >
                          {isHi ? 'खरीदारी शुरू करें' : 'Start Shopping'}
                        </button>
                      </div>
                    ) : (
                      <div className="grid grid-cols-1 md:grid-cols-2 gap-3.5">
                        {displayOrders.map((o) => {
                          const oStatus = (o.status || '').toUpperCase();
                          const oActive = !['DELIVERED', 'CANCELLED', 'REJECTED', 'RETURNED'].includes(oStatus);
                          const oDelivered = oStatus === 'DELIVERED';
                          const oCancelled = ['CANCELLED', 'REJECTED', 'RETURNED'].includes(oStatus);
                          const totalUnits = (o.items || []).reduce((s, i) => s + i.quantity, 0) || (o.items || []).length;
                          const canSelfCancel = oActive && o.can_cancel && (o.cancel_seconds_remaining ?? 0) > 0;
                          return (
                            <div
                              key={o.id}
                              onClick={() => setSelectedOrder(o)}
                              className="w-full text-left p-4 rounded-[14px] bg-white border border-[#E5E7EB] hover:border-[#0C8346] space-y-2.5 shadow-2xs transition cursor-pointer"
                            >
                              <div className="flex items-start justify-between gap-2">
                                <div className="min-w-0">
                                  <div className="text-[15px] font-extrabold text-[#111827] truncate">{o.store_name}</div>
                                  <div className="text-[11px] font-semibold text-[#9CA3AF]">
                                    #{o.order_id || o.id.slice(0, 8)} • {new Date(o.placed_at).toLocaleString()}
                                  </div>
                                </div>
                                <div className="flex flex-col items-end gap-1 shrink-0">
                                  <StatusBadge status={o.status} lang={lang} />
                                  <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-slate-100 text-slate-700">
                                    {o.payment_status}
                                  </span>
                                </div>
                              </div>

                              {(o.items || []).length > 0 && (
                                <div className="flex items-center gap-2">
                                  <div className="flex items-center gap-1.5">
                                    {(o.items || []).slice(0, 4).map((it) => (
                                      <ProductThumbnail
                                        key={it.id}
                                        src={it.image_url}
                                        alt={it.name_en}
                                        className="w-10 h-10 rounded-lg bg-[#F7F5EF] border border-[#E5E7EB] shrink-0"
                                      />
                                    ))}
                                  </div>
                                  <div className="text-xs text-[#4B5563] min-w-0 flex-1">
                                    <div className="font-bold text-[#111827]">
                                      {totalUnits} {totalUnits === 1 ? 'item' : 'items'}
                                    </div>
                                    <div className="truncate">
                                      {(o.items || []).map((i) => `${i.quantity}x ${isHi ? i.name_hi : i.name_en}`).join(', ')}
                                    </div>
                                  </div>
                                </div>
                              )}

                              <div className="text-sm font-extrabold text-[#0C8346]">
                                {formatInr(o.total_amount)} • {o.payment_method === 'COD' ? (isHi ? 'कैश ऑन डिलीवरी' : 'Cash on Delivery') : isHi ? 'ऑनलाइन पेमेंट' : 'Online Payment'}
                              </div>

                              <div className="flex flex-wrap gap-1.5 pt-1 border-t border-slate-100" onClick={(e) => e.stopPropagation()}>
                                <button
                                  type="button"
                                  onClick={() => setSelectedOrder(o)}
                                  className={`px-3 py-1.5 rounded-lg text-[11px] font-bold ${
                                    oActive ? 'bg-[#0C8346] text-white' : 'border border-[#0C8346] text-[#0C8346]'
                                  }`}
                                >
                                  {oActive ? (isHi ? 'ट्रैक ऑर्डर' : 'Track Order') : isHi ? 'विवरण देखें' : 'View Details'}
                                </button>
                                {oDelivered && (o.items || []).length > 0 && (
                                  <button
                                    type="button"
                                    onClick={() => void buyAgainFromOrder(o)}
                                    className="px-3 py-1.5 rounded-lg bg-[#0C8346] text-white text-[11px] font-bold"
                                  >
                                    {isHi ? 'फिर से खरीदें' : 'Buy Again'}
                                  </button>
                                )}
                                {canSelfCancel && (
                                  <button
                                    type="button"
                                    onClick={() => void quickCancelOrder(o)}
                                    className="px-3 py-1.5 rounded-lg border border-red-600 text-red-600 text-[11px] font-bold"
                                  >
                                    {isHi ? 'रद्द करें' : 'Cancel Order'}
                                  </button>
                                )}
                                {(o.refund_status || o.active_return_status || o.payment_status === 'REFUNDED') && (
                                  <button
                                    type="button"
                                    onClick={() => setSelectedOrder(o)}
                                    className="px-3 py-1.5 rounded-lg border border-teal-600 text-teal-800 text-[11px] font-bold"
                                  >
                                    {isHi ? 'रिफंड स्थिति' : 'Refund Status'}
                                  </button>
                                )}
                              </div>
                            </div>
                          );
                        })}
                      </div>
                    )}
                  </>
                );
              })()}

              {ordersSubTab === 'ration' && (
                <div>
                  {rationLists.length === 0 ? (
                    <div className="bg-white rounded-2xl border border-[#E5E7EB] p-8 text-center space-y-2 max-w-lg mx-auto">
                      <ShoppingBag className="w-9 h-9 text-[#0C8346] mx-auto" />
                      <div className="text-sm font-extrabold text-[#111827]">
                        {isHi ? 'मासिक राशन सूची' : 'Monthly Ration List'}
                      </div>
                      <p className="text-xs text-[#4B5563]">
                        {isHi ? 'आपकी सहेजी गई मासिक राशन सूची यहाँ दिखाई देगी।' : 'Your saved monthly household ration lists will appear here.'}
                      </p>
                    </div>
                  ) : (
                    <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
                      {rationLists.map((lst) => (
                        <div key={lst.id} className="p-4 rounded-[14px] bg-white border border-[#E5E7EB] space-y-3 shadow-2xs">
                          <div className="flex items-center justify-between gap-2">
                            <div>
                              <h3 className="text-sm font-extrabold text-[#111827]">{lst.name}</h3>
                              <p className="text-[11px] text-[#4B5563]">{lst.items.length} items</p>
                            </div>
                            <button
                              type="button"
                              disabled={rationBusy}
                              onClick={() => void validateRationIntoCart(lst.id)}
                              className="px-3.5 py-2 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-bold flex items-center gap-1.5"
                            >
                              {rationBusy && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                              {isHi ? 'कार्ट में जोड़ें' : 'Add All Available'}
                            </button>
                          </div>
                          <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                            {lst.items.map((it) => (
                              <div key={it.id} className="px-3 py-2 rounded-lg bg-[#F8F9FA] border border-[#E5E7EB] text-xs flex justify-between">
                                <span className="font-bold text-[#111827]">
                                  {isHi ? it.product_name_hi || it.product_name_en : it.product_name_en}
                                </span>
                                <span className="text-[#4B5563]">
                                  {it.quantity} × {it.unit}
                                </span>
                              </div>
                            ))}
                          </div>
                        </div>
                      ))}
                    </div>
                  )}
                </div>
              )}
            </div>
          </div>
        )}

        {/* TAB 4: ACCOUNT */}
        {tab === 'account' && (
          <div>
            <div className="md:hidden bg-white border-b border-[#E5E7EB] px-4 py-3 flex items-center gap-2.5 sticky top-0 z-20">
              <button
                type="button"
                onClick={() => setTab('home')}
                className="p-1.5 -ml-1.5 rounded-full hover:bg-slate-100 text-[#111827]"
                aria-label="Back to Home"
              >
                <ArrowLeft className="w-5 h-5" />
              </button>
              <h2 className="text-[17px] font-extrabold text-[#111827]">
                {isHi ? 'खाता' : 'Account'}
              </h2>
            </div>
            <CustomerAccountTab
              lang={lang}
              user={user}
              addresses={addresses}
              onToggleLang={toggleLanguage}
              onSetLang={(next) => {
                setLang(next);
                setRoleLang('customer', next);
                setVoiceLocale(next === 'hi' ? 'hi-IN' : 'en-IN');
              }}
              onUserUpdated={(next) => {
                setUser(next);
                if (!next) setStage('login');
              }}
              onOpenLocationModal={() => setLocationModalOpen(true)}
              onNavigateOrders={() => setTab('orders')}
              onRequireLogin={() => setStage('login')}
            />
          </div>
        )}
      </main>

      {/* Mobile Fixed Bottom Navigation Bar */}
      <nav className="md:hidden fixed bottom-0 inset-x-0 z-30 bg-white border-t border-[#E5E7EB] h-16">
        <div className="max-w-5xl mx-auto h-full grid grid-cols-5">
          {[
            { id: 'home' as const, label: isHi ? 'होम' : 'Home', Icon: Home },
            { id: 'ai' as const, label: isHi ? 'बोलो' : 'Bolo', Icon: Mic },
            { id: 'cart' as const, label: isHi ? 'कार्ट' : 'Cart', Icon: ShoppingCart, badge: totalCartItems },
            { id: 'orders' as const, label: isHi ? 'ऑर्डर' : 'Orders', Icon: ClipboardList },
            { id: 'account' as const, label: isHi ? 'खाता' : 'Account', Icon: User },
          ].map((item) => {
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setTab(item.id)}
                className={`relative flex flex-col items-center justify-center gap-0.5 text-[11px] font-bold ${
                  active ? 'text-[#0C8346]' : 'text-[#4B5563]'
                }`}
              >
                <div className="relative">
                  <item.Icon className="w-[22px] h-[22px]" />
                  {item.badge != null && item.badge > 0 && (
                    <span className="absolute -top-1.5 -right-2.5 min-w-[16px] h-4 px-1 rounded-full bg-[#DC2626] text-white text-[9.5px] font-extrabold flex items-center justify-center">
                      {item.badge}
                    </span>
                  )}
                </div>
                <span className={active ? 'text-[12px] font-extrabold' : 'text-[11px] font-medium'}>{item.label}</span>
              </button>
            );
          })}
        </div>
      </nav>

      {/* Store Details Modal */}
      {detailStore && (
        <div className="fixed inset-0 z-40 bg-[#F8F9FA] overflow-y-auto flex flex-col">
          <div className="bg-white border-b border-[#E5E7EB] px-4 lg:px-8 py-3 sticky top-0 z-10">
            <div className="max-w-6xl mx-auto flex items-center gap-3">
              <button
                type="button"
                onClick={() => setDetailStore(null)}
                className="p-1.5 -ml-1.5 rounded-full hover:bg-slate-100 text-[#111827]"
              >
                <ArrowLeft className="w-5 h-5" />
              </button>
              <h2 className="text-[16px] md:text-lg font-extrabold text-[#111827] truncate">{detailStore.shop_name}</h2>
            </div>
          </div>

          <div className="max-w-6xl w-full mx-auto flex-1 md:py-5 md:px-6 lg:px-8">
            {/* Store Info Banner */}
            <div className="bg-white md:rounded-2xl border-b md:border border-[#E5E7EB] p-4 md:p-5 flex items-center gap-4">
              <div className="w-12 h-12 md:w-14 md:h-14 rounded-[12px] bg-[#0C8346]/12 text-[#0C8346] flex items-center justify-center shrink-0">
                <Store className="w-7 h-7" />
              </div>
              <div className="min-w-0 flex-1">
                <div className="flex items-center gap-2 flex-wrap">
                  <div className="text-[15px] md:text-lg font-extrabold text-[#111827] truncate">{detailStore.shop_name}</div>
                  {detailStore.fssai_verified && (
                    <span className="px-2 py-0.5 rounded-full bg-emerald-50 text-emerald-700 border border-emerald-200 text-[10px] font-extrabold flex items-center gap-1">
                      <ShieldCheck className="w-3 h-3" /> FSSAI Verified
                    </span>
                  )}
                  {detailStore.supports_prepared_food && (
                    <span className="px-2 py-0.5 rounded-full bg-orange-50 text-orange-800 border border-orange-200 text-[10px] font-bold flex items-center gap-1">
                      <Clock className="w-3 h-3" /> ~{detailStore.default_prep_minutes || 20} min prep
                    </span>
                  )}
                </div>
                <div className="text-xs text-[#9CA3AF] truncate">
                  {detailStore.village}, {detailStore.block}
                </div>
                <div className="flex items-center gap-1 text-[11px] font-semibold text-[#111827] mt-0.5">
                  <Star className="w-3.5 h-3.5 fill-amber-400 text-amber-400" />
                  {(detailStore.rating || 4.8).toFixed(1)}
                  {detailStore.distance_km != null && ` • ${detailStore.distance_km.toFixed(1)} ${isHi ? 'किमी दूर' : 'km away'}`}
                </div>
              </div>
            </div>

            {(() => {
              const allStoreProds = productsByStore[detailStore.id] || [];
              const storeCats = ['All', ...Array.from(new Set(allStoreProds.map((p) => p.category)))];
              const filtered = allStoreProds
                .filter((p) => detailStoreCat === 'All' || p.category.toLowerCase() === detailStoreCat.toLowerCase())
                .filter((p) => matchesSearchWithHinglish(p, detailStoreQuery))
                .filter((p) => !detailStoreVegOnly || String((p.specifications || {}).dietary || '').toLowerCase() === 'veg')
                .sort((a, b) => {
                  const pa = a.customer_price ?? a.price;
                  const pb = b.customer_price ?? b.price;
                  if (detailStoreSort === 'price_asc') return pa - pb;
                  if (detailStoreSort === 'price_desc') return pb - pa;
                  return 0;
                });

              return (
                <div className="p-4 md:px-0 space-y-4">
                  <div className="flex flex-wrap items-center gap-2">
                    <div className="relative flex-1 min-w-[180px] flex items-center">
                      <Search className="w-4 h-4 text-slate-400 absolute left-3 pointer-events-none" />
                      <input
                        type="text"
                        value={detailStoreQuery}
                        onChange={(e) => setDetailStoreQuery(e.target.value)}
                        placeholder={isHi ? 'दुकान में सामान खोजें...' : 'Search products in store...'}
                        className="w-full pl-9 pr-16 py-2 rounded-xl border border-[#E5E7EB] bg-white text-xs font-medium outline-none focus:border-[#0C8346]"
                      />
                      <div className="absolute right-2 flex items-center gap-1">
                        {detailStoreQuery && (
                          <button
                            type="button"
                            onClick={() => setDetailStoreQuery('')}
                            aria-label={isHi ? 'खोज साफ़ करें' : 'Clear search'}
                            className="p-1 text-slate-400 hover:text-slate-700"
                          >
                            <X className="w-3.5 h-3.5" />
                          </button>
                        )}
                        <button
                          type="button"
                          onClick={() => startVoiceSearch('store')}
                          title={isHi ? 'बोलकर खोजें' : 'Voice search'}
                          className={`p-1 rounded-lg transition ${
                            listening ? 'bg-red-100 text-[#DC2626]' : 'bg-[#0C8346]/10 text-[#0C8346] hover:bg-[#0C8346]/20'
                          }`}
                        >
                          <Mic className="w-3.5 h-3.5" />
                        </button>
                      </div>
                    </div>
                    <select
                      value={detailStoreSort}
                      onChange={(e) => setDetailStoreSort(e.target.value as 'featured' | 'price_asc' | 'price_desc')}
                      className="px-3 py-2 rounded-xl border border-[#E5E7EB] bg-white text-xs font-bold"
                    >
                      <option value="featured">{isHi ? 'प्रमुख' : 'Featured'}</option>
                      <option value="price_asc">{isHi ? 'दाम: कम से ज़्यादा' : 'Price: Low to High'}</option>
                      <option value="price_desc">{isHi ? 'दाम: ज़्यादा से कम' : 'Price: High to Low'}</option>
                    </select>
                    {(detailStore.supports_prepared_food || detailStore.category?.toLowerCase() === 'food') && (
                      <button
                        type="button"
                        onClick={() => setDetailStoreVegOnly((v) => !v)}
                        className={`px-3 py-2 rounded-xl text-xs font-bold border ${
                          detailStoreVegOnly
                            ? 'bg-emerald-50 border-emerald-600 text-emerald-700'
                            : 'bg-white border-[#E5E7EB] text-[#4B5563]'
                        }`}
                      >
                        {isHi ? 'केवल Veg' : 'Veg Only'}
                      </button>
                    )}
                  </div>
                  {storeCats.length > 2 && (
                    <div className="flex gap-2 overflow-x-auto pb-1 no-scrollbar">
                      {storeCats.map((cat) => (
                        <button
                          key={cat}
                          type="button"
                          onClick={() => setDetailStoreCat(cat)}
                          className={`px-3 py-1.5 rounded-full text-xs font-bold border whitespace-nowrap ${
                            detailStoreCat === cat
                              ? 'bg-[#0C8346]/12 border-[#0C8346] text-[#0C8346]'
                              : 'bg-white border-[#E5E7EB] text-[#4B5563]'
                          }`}
                        >
                          {cat === 'All' ? (isHi ? 'सभी' : 'All') : cat}
                        </button>
                      ))}
                    </div>
                  )}

                  {filtered.length === 0 ? (
                    <div className="bg-white rounded-xl border border-[#E5E7EB] p-8 text-center text-xs text-[#4B5563]">
                      {isHi ? 'इस श्रेणी में कोई उत्पाद उपलब्ध नहीं है।' : 'No approved in-stock items in this category yet.'}
                    </div>
                  ) : (
                    <div className="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 xl:grid-cols-5 gap-3 md:gap-4">
                      {filtered.map((p) => renderProductCard(p, detailStore.shop_name))}
                    </div>
                  )}
                </div>
              );
            })()}
          </div>
        </div>
      )}

      {/* Product Details Modal (Multi-Gallery, VariantsMatrix, SizeChart, Food Addons, Electronics Specs, Policy) */}
      {detailProduct && (() => {
        const dp = detailProduct.product;
        const vars = Array.isArray(dp.variants) ? dp.variants : [];
        const selVar = vars.find((v) => v.id === selectedVariantId) || null;
        const needsVarPick = vars.length > 0 && !selVar;
        const specs = (dp.specifications || {}) as Record<string, unknown>;
        const rawAddons = Array.isArray(specs.addons) ? (specs.addons as Array<{ name?: string; price?: number; vendor_price?: number }>) : [];
        const addonExtra = selectedAddons.reduce((s, a) => s + Number(a.price || 0), 0);
        const effPrice = Number(((selVar ? (selVar.customer_price ?? selVar.price) : (dp.customer_price ?? dp.price)) + addonExtra).toFixed(2));
        const effMrp = selVar?.mrp ?? dp.mrp;
        const effInStock = selVar ? (selVar.in_stock && selVar.stock_quantity > 0) : (dp.in_stock && dp.stock_quantity > 0);
        const effStock = selVar ? selVar.stock_quantity : dp.stock_quantity;
        const gallery = Array.from(
          new Set(
            [selVar?.image_url, dp.image_url, ...(Array.isArray(dp.gallery_urls) ? dp.gallery_urls : [])]
              .map((u) => (u || '').trim())
              .filter(Boolean)
          )
        );
        const activeImg = gallery[activeImageIdx] || gallery[0] || dp.image_url;
        const isApparelFootwear = ['fashion', 'footwear'].includes((dp.category || '').toLowerCase());
        const dietary = specs.dietary ? String(specs.dietary) : '';
        const specRows = Object.entries(specs).filter(
          ([k, v]) => !['addons', 'dietary', 'prep_minutes', 'allergens'].includes(k) && v != null && String(v).trim() !== ''
        );
        const targetCartKey = buildCartKey(dp.id, selVar?.id, selectedAddons);
        const qtyForSelection = cartQtyMap[targetCartKey] || 0;

        return (
          <div className="fixed inset-0 z-50 bg-[#F8F9FA] overflow-y-auto flex flex-col">
            <div className="bg-white border-b border-[#E5E7EB] px-4 lg:px-8 py-3 sticky top-0 z-10">
              <div className="max-w-5xl mx-auto flex items-center gap-3">
                <button
                  type="button"
                  onClick={() => setDetailProduct(null)}
                  className="p-1.5 -ml-1.5 rounded-full hover:bg-slate-100 text-[#111827]"
                >
                  <ArrowLeft className="w-5 h-5" />
                </button>
                <h2 className="text-[16px] md:text-lg font-extrabold text-[#111827] truncate">
                  {isHi ? dp.name_hi : dp.name_en}
                </h2>
              </div>
            </div>

            <div className="max-w-5xl w-full mx-auto p-5 md:py-8 flex-1 md:grid md:grid-cols-12 md:gap-8 items-start space-y-4 md:space-y-0">
              <div className="md:col-span-5 space-y-2.5">
                <div
                  className={`bg-white rounded-2xl border border-[#E5E7EB] p-4 flex items-center justify-center shadow-2xs ${
                    (dp.category || '').toLowerCase() === 'fashion'
                      ? 'aspect-[3/4] max-h-[420px] mx-auto w-full'
                      : 'h-56 md:h-80'
                  }`}
                >
                  <ProductThumbnail
                    src={activeImg}
                    alt={dp.name_en}
                    className="w-full h-full"
                  />
                </div>
                {gallery.length > 1 && (
                  <div className="flex gap-2 overflow-x-auto pb-1">
                    {gallery.map((g, idx) => (
                      <button
                        key={g}
                        type="button"
                        onClick={() => setActiveImageIdx(idx)}
                        className={`w-14 h-14 rounded-xl border-2 p-1 bg-white shrink-0 ${
                          activeImageIdx === idx ? 'border-[#0C8346]' : 'border-[#E5E7EB]'
                        }`}
                      >
                        <ProductThumbnail src={g} alt={`${dp.name_en} ${idx + 1}`} className="w-full h-full" />
                      </button>
                    ))}
                  </div>
                )}
              </div>

              <div className="md:col-span-7 space-y-4">
                <div className="flex items-center justify-between flex-wrap gap-2">
                  <div className="flex items-center gap-2 flex-wrap">
                    {dietary && (
                      <span className={`px-2 py-0.5 rounded-md text-[11px] font-bold border ${
                        dietary.toLowerCase().includes('non') ? 'border-red-500 text-red-700 bg-red-50' : 'border-emerald-600 text-emerald-700 bg-emerald-50'
                      }`}>
                        {dietary}
                      </span>
                    )}
                    <span className="px-2.5 py-1 rounded-md bg-[#0C8346]/10 text-[#0C8346] text-xs font-bold">
                      {dp.category}
                    </span>
                    <span className="px-2.5 py-1 rounded-md bg-teal-50 text-teal-800 text-[11px] font-bold">
                      {dp.return_window_hours || 24}h Return
                    </span>
                  </div>
                  <span
                    className={`px-2.5 py-1 rounded-md text-xs font-bold ${
                      effInStock ? 'bg-emerald-50 text-[#16A34A]' : 'bg-red-50 text-[#DC2626]'
                    }`}
                  >
                    {effInStock
                      ? isHi ? `स्टॉक में (${effStock})` : `In Stock (${effStock})`
                      : isHi ? 'स्टॉक खत्म' : 'Out of Stock'}
                  </span>
                </div>

                <div>
                  <h1 className="text-[22px] md:text-[28px] font-black text-[#111827]">
                    {isHi ? dp.name_hi : dp.name_en}
                  </h1>
                  <p className="text-[13px] md:text-sm text-[#9CA3AF] mt-1">
                    {isHi
                      ? `माप: ${dp.unit} • दुकान: ${detailProduct.storeName}`
                      : `Unit: ${dp.unit} • Seller: ${detailProduct.storeName}`}
                  </p>
                  <div className="flex items-center gap-2.5 mt-3">
                    <span className="text-[26px] md:text-[30px] font-black text-[#0C8346]">
                      {formatInr(effPrice)}
                    </span>
                    {effMrp && effMrp > effPrice && (
                      <span className="text-base text-[#9CA3AF] line-through">
                        {formatInr(effMrp)}
                      </span>
                    )}
                  </div>
                  {(gatewayStatus?.emi_enabled || gatewayStatus?.cardless_emi_enabled) &&
                    effPrice >= (gatewayStatus?.emi_min_amount_inr || 3000) && (
                      <div className="mt-2.5 p-2.5 rounded-xl bg-teal-50/70 border border-teal-200 space-y-0.5">
                        <div className="text-xs font-extrabold text-teal-800">
                          {(() => {
                            const modes = [
                              gatewayStatus?.credit_card_emi_enabled
                                ? isHi
                                  ? 'क्रेडिट कार्ड EMI'
                                  : 'Credit Card EMI'
                                : null,
                              gatewayStatus?.debit_card_emi_enabled
                                ? isHi
                                  ? 'डेबिट कार्ड EMI'
                                  : 'Debit Card EMI'
                                : null,
                              gatewayStatus?.cardless_emi_enabled &&
                              (gatewayStatus?.cardless_emi_providers?.length || 0) > 0
                                ? isHi
                                  ? 'कार्डलेस EMI'
                                  : 'Cardless EMI'
                                : null,
                              gatewayStatus?.no_cost_emi_enabled ? 'No Cost EMI' : null,
                            ].filter(Boolean);
                            const label = modes.length > 0 ? modes.join(' • ') : isHi ? 'योग्य कार्ड EMI' : 'Eligible Card EMI';
                            return isHi ? `EMI उपलब्ध: ${label}` : `EMI Available: ${label}`;
                          })()}
                        </div>
                        <p className="text-[11px] text-teal-900">
                          {isHi
                            ? 'बैंक और प्रदाता के अनुसार सटीक किस्त और ब्याज दर Razorpay चेकआउट पर दिखेंगे।'
                            : 'Exact bank tenure, monthly installment & interest details display inside Razorpay Checkout.'}
                        </p>
                      </div>
                    )}
                </div>

                {/* Variants & Size Chart */}
                {vars.length > 0 && (
                  <div className="bg-white rounded-xl border border-[#E5E7EB] p-4 space-y-2.5">
                    <div className="flex items-center justify-between">
                      <span className="text-xs font-extrabold uppercase tracking-wider text-slate-700">
                        {isHi ? 'साइज या विकल्प चुनें' : 'Select Size / Variant'}
                      </span>
                      {isApparelFootwear && (
                        <button
                          type="button"
                          onClick={() => setShowSizeChart((s) => !s)}
                          className="text-xs font-bold text-[#0C8346] flex items-center gap-1 hover:underline"
                        >
                          <Ruler className="w-3.5 h-3.5" />
                          {isHi ? 'साइज चार्ट देखें' : 'Size Chart'}
                        </button>
                      )}
                    </div>
                    <div className="flex flex-wrap gap-2">
                      {vars.map((v) => {
                        const avail = v.in_stock && v.stock_quantity > 0;
                        const picked = selectedVariantId === v.id;
                        return (
                          <button
                            key={v.id}
                            type="button"
                            disabled={!avail}
                            onClick={() => {
                              setSelectedVariantId(v.id);
                              setActiveImageIdx(0);
                            }}
                            className={`px-3 py-1.5 rounded-xl text-xs font-bold border transition ${
                              !avail
                                ? 'bg-slate-100 border-slate-200 text-slate-400 line-through cursor-not-allowed'
                                : picked
                                ? 'bg-[#0C8346] border-[#0C8346] text-white'
                                : 'bg-white border-[#E5E7EB] text-slate-800 hover:border-[#0C8346]'
                            }`}
                          >
                            {v.label} • {formatInr(v.customer_price ?? v.price)}
                          </button>
                        );
                      })}
                    </div>
                    {showSizeChart && isApparelFootwear && (
                      <div className="mt-2 p-3 rounded-lg bg-slate-50 border border-slate-200 text-[11px]">
                        {(dp.category || '').toLowerCase() === 'footwear' ? (
                          <div className="grid grid-cols-3 gap-1 font-medium">
                            <span className="font-bold">IND/UK</span><span className="font-bold">Foot (cm)</span><span className="font-bold">EU</span>
                            <span>6</span><span>24.5 cm</span><span>40</span>
                            <span>7</span><span>25.4 cm</span><span>41</span>
                            <span>8</span><span>26.2 cm</span><span>42</span>
                            <span>9</span><span>27.1 cm</span><span>43</span>
                            <span>10</span><span>27.9 cm</span><span>44</span>
                          </div>
                        ) : (
                          <div className="grid grid-cols-3 gap-1 font-medium">
                            <span className="font-bold">Size</span><span className="font-bold">Chest</span><span className="font-bold">Length</span>
                            <span>S</span><span>36-38"</span><span>26"</span>
                            <span>M</span><span>38-40"</span><span>27"</span>
                            <span>L</span><span>40-42"</span><span>28"</span>
                            <span>XL</span><span>42-44"</span><span>29"</span>
                          </div>
                        )}
                      </div>
                    )}
                  </div>
                )}

                {/* Prepared Food Add-ons */}
                {rawAddons.length > 0 && (
                  <div className="bg-white rounded-xl border border-[#E5E7EB] p-4 space-y-2">
                    <div className="text-xs font-extrabold uppercase tracking-wider text-slate-700">
                      {isHi ? 'अतिरिक्त विकल्प (Add-ons)' : 'Customize / Add-ons (Optional)'}
                    </div>
                    {rawAddons.map((a) => {
                      const aname = String(a.name || '');
                      const aprice = Number(a.price ?? a.vendor_price ?? 0);
                      const checked = selectedAddons.some((x) => x.name === aname);
                      return (
                        <label key={aname} className="flex items-center justify-between text-xs py-1 cursor-pointer">
                          <span className="flex items-center gap-2 font-semibold">
                            <input
                              type="checkbox"
                              checked={checked}
                              onChange={(e) => {
                                if (e.target.checked) setSelectedAddons((prev) => [...prev, { name: aname, price: aprice }]);
                                else setSelectedAddons((prev) => prev.filter((x) => x.name !== aname));
                              }}
                            />
                            {aname}
                          </span>
                          <span className="font-bold text-[#0C8346]">+{formatInr(aprice)}</span>
                        </label>
                      );
                    })}
                  </div>
                )}

                {/* Specifications & Warranty */}
                {(specRows.length > 0 || dp.warranty_info || dp.requires_serial_tracking) && (
                  <div className="bg-white rounded-xl border border-[#E5E7EB] p-4 space-y-2 text-xs">
                    <div className="font-extrabold text-[#111827]">{isHi ? 'विशिष्टता व वारंटी' : 'Specifications & Warranty'}</div>
                    {specRows.map(([k, v]) => (
                      <div key={k} className="flex justify-between border-b border-slate-100 pb-1 last:border-b-0">
                        <span className="text-slate-500 capitalize">{k.replace(/_/g, ' ')}</span>
                        <span className="font-bold text-slate-800">{String(v)}</span>
                      </div>
                    ))}
                    {dp.warranty_info && (
                      <div className="font-bold text-[#0C8346]">Warranty: {dp.warranty_info}</div>
                    )}
                    {dp.requires_serial_tracking && (
                      <div className="text-[11px] text-slate-500">
                        {isHi ? 'पैकिंग पर सीरियल / IMEI दर्ज की जाएगी।' : 'Serial / IMEI recorded on dispatch for warranty & safety.'}
                      </div>
                    )}
                  </div>
                )}

                {/* Desktop inline CTA */}
                <div className="hidden md:flex items-center gap-3 pt-2">
                  <button
                    type="button"
                    disabled={!effInStock || needsVarPick}
                    onClick={() => {
                      addProductToCart(dp, detailProduct.storeName, 1, {
                        variant: selVar || undefined,
                        addons: selectedAddons,
                      });
                      showToast(isHi ? 'कार्ट में जोड़ा गया ✓' : 'Added to cart ✓');
                    }}
                    className="px-6 py-3.5 rounded-[12px] border-2 border-[#0C8346] text-[#0C8346] hover:bg-[#0C8346]/5 text-sm font-extrabold whitespace-nowrap disabled:opacity-50"
                  >
                    {needsVarPick
                      ? isHi ? 'विकल्प चुनें' : 'Select Variant'
                      : qtyForSelection > 0
                      ? isHi ? `कार्ट में (${qtyForSelection}) • +1` : `Add to Cart (${qtyForSelection})`
                      : isHi ? 'कार्ट में डालें' : 'Add to Cart'}
                  </button>
                  <button
                    type="button"
                    disabled={!effInStock || needsVarPick}
                    onClick={() => {
                      addProductToCart(dp, detailProduct.storeName, 1, {
                        variant: selVar || undefined,
                        addons: selectedAddons,
                      });
                      setDetailProduct(null);
                      if (!user) setStage('login');
                      else if (!hasConfirmedLocation) setLocationModalOpen(true);
                      else setCheckoutOpen(true);
                    }}
                    className="px-7 py-3.5 rounded-[12px] bg-[#0C8346] hover:bg-[#065F36] text-white text-sm font-extrabold whitespace-nowrap disabled:opacity-50 shadow-xs"
                  >
                    {isHi ? 'अभी खरीदें' : 'Buy Now'}
                  </button>
                </div>

                <div className="bg-white rounded-xl border border-[#E5E7EB] p-4 space-y-2">
                  <div className="text-[13px] font-extrabold text-[#111827]">
                    {isHi ? 'गाँव बाज़ार का भरोसा' : 'GaonBazaar Rural Guarantee'}
                  </div>
                  <p className="text-xs text-[#4B5563] leading-relaxed whitespace-pre-line">
                    {dp.return_policy_summary ||
                      (isHi
                        ? '• जाँचा-परखा सामान सीधे स्थानीय दुकानदार से।\n• आपके पते के 8.0 किमी के अंदर गाँव डिलीवरी।\n• सिर्फ ₹5.00 प्लेटफ़ॉर्म चार्ज व 2 मिनट (120 सेकंड) में ऑर्डर कैंसिल सुरक्षा।'
                        : '• Authentic items fulfilled directly by the local seller.\n• Local doorstep delivery within 8.0 km of your store.\n• Flat ₹5.00 platform fee with 120s (2-minute) cancellation & category return support.')}
                  </p>
                  <a href="https://www.apnagaonbazaar.in/terms#refunds" target="_blank" rel="noreferrer" className="inline-block text-xs font-bold text-[#0C8346] underline">
                    {isHi ? 'वापसी और पेमेंट नियम पढ़ें →' : 'View Return, Exchange & Payment Policies →'}
                  </a>
                </div>

                {(() => {
                  const allPool = stores.flatMap((st) =>
                    (productsByStore[st.id] || [])
                      .filter((p) => p.id !== dp.id && p.in_stock && p.stock_quantity > 0)
                      .map((p) => ({ prod: p, storeName: st.shop_name }))
                  );
                  const dpCat = (dp.category || '').toLowerCase();
                  const dpSub = (dp.subcategory || '').toLowerCase();
                  const similar = allPool
                    .filter((x) => {
                      const xc = (x.prod.category || '').toLowerCase();
                      const xs = (x.prod.subcategory || '').toLowerCase();
                      return (dpSub && xs === dpSub) || xc === dpCat;
                    })
                    .slice(0, 8);
                  const simIds = new Set(similar.map((x) => x.prod.id));
                  const compCategoryMap: Record<string, string[]> = {
                    fashion: ['footwear', 'accessories'],
                    footwear: ['fashion', 'cleaning'],
                    electronics: ['electronics', 'home_appliances'],
                    grocery: ['snacks', 'dairy', 'beverages'],
                    vegetables: ['grocery', 'dairy'],
                    fruits: ['dairy', 'snacks'],
                    dairy: ['grocery', 'snacks'],
                    snacks: ['beverages', 'dairy'],
                  };
                  const targetComps = compCategoryMap[dpCat] || ['grocery', 'snacks'];
                  const youMayAlsoLike = allPool
                    .filter((x) => !simIds.has(x.prod.id) && targetComps.includes((x.prod.category || '').toLowerCase()))
                    .slice(0, 8);

                  const renderHorizSection = (title: string, rows: Array<{ prod: ProductItem; storeName: string }>) =>
                    rows.length === 0 ? null : (
                      <div className="space-y-2.5 pt-2">
                        <h3 className="text-sm font-extrabold text-[#111827]">{title}</h3>
                        <div className="flex gap-2.5 overflow-x-auto pb-2 no-scrollbar">
                          {rows.map(({ prod, storeName: stName }) => (
                            <button
                              key={prod.id}
                              type="button"
                              onClick={() => openProductDetail(prod, stName)}
                              className="w-36 shrink-0 bg-white rounded-xl border border-[#E5E7EB] p-2.5 text-left space-y-1.5 hover:border-[#0C8346] transition"
                            >
                              <ProductThumbnail
                                src={prod.image_url}
                                alt={prod.name_en}
                                className="w-full h-24 rounded-lg bg-[#F7F5EF]"
                              />
                              <div className="text-xs font-bold text-[#111827] truncate">
                                {isHi ? prod.name_hi : prod.name_en}
                              </div>
                              <div className="text-[11px] text-[#4B5563]">{prod.unit}</div>
                              <div className="text-xs font-extrabold text-[#0C8346]">
                                {formatInr(prod.customer_price ?? prod.price)}
                              </div>
                            </button>
                          ))}
                        </div>
                      </div>
                    );

                  return (
                    <>
                      {renderHorizSection(isHi ? 'मिलते-जुलते सामान' : 'Similar Products', similar)}
                      {renderHorizSection(isHi ? 'आपको ये भी पसंद आ सकते हैं' : 'You May Also Like', youMayAlsoLike)}
                    </>
                  );
                })()}
              </div>
            </div>

            <div className="md:hidden bg-white border-t border-[#E5E7EB] p-3.5 sticky bottom-0">
              <div className="max-w-xl mx-auto flex items-center justify-between gap-2.5">
                <div className="min-w-0">
                  <div className="text-lg font-black text-[#111827]">
                    {formatInr(effPrice)}
                  </div>
                  <div className="text-[11px] text-[#9CA3AF] truncate">{selVar ? selVar.label : dp.unit}</div>
                </div>
                <div className="flex items-center gap-2 shrink-0">
                  <button
                    type="button"
                    disabled={!effInStock || needsVarPick}
                    onClick={() => {
                      addProductToCart(dp, detailProduct.storeName, 1, {
                        variant: selVar || undefined,
                        addons: selectedAddons,
                      });
                      showToast(isHi ? 'कार्ट में जोड़ा गया ✓' : 'Added to cart ✓');
                    }}
                    className="px-3.5 py-2.5 rounded-[10px] border-[1.5px] border-[#0C8346] text-[#0C8346] text-xs font-extrabold whitespace-nowrap disabled:opacity-50"
                  >
                    {qtyForSelection > 0
                      ? isHi ? `कार्ट में (${qtyForSelection})` : `Add to Cart (${qtyForSelection})`
                      : isHi ? 'कार्ट में जोड़ें' : 'Add to Cart'}
                  </button>
                  <button
                    type="button"
                    disabled={!effInStock || needsVarPick}
                    onClick={() => {
                      addProductToCart(dp, detailProduct.storeName, 1, {
                        variant: selVar || undefined,
                        addons: selectedAddons,
                      });
                      setDetailProduct(null);
                      if (!user) setStage('login');
                      else if (!hasConfirmedLocation) setLocationModalOpen(true);
                      else setCheckoutOpen(true);
                    }}
                    className="px-4 py-2.5 rounded-[10px] bg-[#0C8346] hover:bg-[#065F36] text-white text-xs font-extrabold whitespace-nowrap disabled:opacity-50"
                  >
                    {isHi ? 'अभी खरीदें' : 'Buy Now'}
                  </button>
                </div>
              </div>
            </div>
          </div>
        );
      })()}

      {/* Modals */}
      <NotificationSheetModal
        open={notifOpen}
        lang={lang}
        notifications={notifications}
        onClose={() => setNotifOpen(false)}
        onMarkAllRead={() => void markAllNotificationsRead()}
        onMarkOneRead={(id, item) => void markSingleNotificationRead(id, item)}
      />

      <CustomerLocationModal
        open={locationModalOpen}
        lang={lang}
        isLoggedIn={Boolean(user)}
        userName={user?.name}
        userPhone={user?.phone}
        activeLocation={hasConfirmedLocation ? activeLoc : { ...EMPTY_ACTIVE_LOC, lat: DEFAULT_COORDS.lat, lng: DEFAULT_COORDS.lng }}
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
        cart={cartForCheckout}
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
          if (activeCheckoutStoreId) {
            clearStoreFromCart(activeCheckoutStoreId);
          } else {
            setCart([]);
          }
          setTab('orders');
          setOrdersSubTab('active');
          setSelectedOrder(created);
          void loadAuthenticatedUserData({ force: true });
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
        onOpenSupport={() => {
          setSelectedOrder(null);
          setTab('account');
        }}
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
        <div className="fixed bottom-20 left-1/2 -translate-x-1/2 z-50 px-4 py-2.5 rounded-xl bg-[#111827] text-white text-xs font-extrabold shadow-xl">
          {toast}
        </div>
      )}
    </div>
  );
};

export default CustomerApp;
