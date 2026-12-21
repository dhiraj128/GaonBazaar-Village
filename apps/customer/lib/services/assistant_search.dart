import 'package:shared_models/shared_models.dart';

enum TurnLanguage { english, hindi, hinglish }

TurnLanguage turnLanguage(String text, String? detected) {
  final devanagari = RegExp(r'[\u0900-\u097f]').hasMatch(text);
  if (RegExp(
          r'\b(mujhe|dikhao|dikha|chahiye|wala|wali|wale|andar|neeche|rupaye|se|ka|ki|ke|mein|mai|doodh|dudh|chawal|sasta|aata|atta|aloo|pyaaz|pyaz|bhindi|tamatar|karo|kardo|hata|hatao|jodo|daalo|dal|nikalo|isko|isse|usko|batao|bata|kitna|kitne|kaise|kya|hai|hain|namaste|namaskar|theek|accha|achha|haan|nahi|nahin|pehle|suno|mera|meri|hum|aap|mere|ko|ek|kar|bhai|didi)\b',
          caseSensitive: false)
          .hasMatch(text) ||
      (devanagari &&
          RegExp(r'\b(milk|under|show|rice|please|find|add|remove|pack)\b',
                  caseSensitive: false)
              .hasMatch(text))) {
    return TurnLanguage.hinglish;
  }
  return devanagari || detected?.startsWith('hi') == true
      ? TurnLanguage.hindi
      : TurnLanguage.english;
}

const _aliases = {
  'one एक वन ek': '1',
  'two दो टू do': '2',
  'three तीन teen': '3',
  'four चार char': '4',
  'six छह छः chhe': '6',
  'seven सात saat': '7',
  'eight आठ aath': '8',
  'nine नौ nau': '9',
  'five पाँच पांच': '5',
  'ten दस das': '10',
  'twenty बीस bees': '20',
  'thirty तीस tees': '30',
  'forty चालीस chalis': '40',
  'fifty पचास pachas': '50',
  'hundred सौ sau': '100',
  'sixty साठ saath': '60',
  'seventy सत्तर sattar': '70',
  'eighty अस्सी assi': '80',
  'ninety नब्बे nabbe': '90',
  'kilograms kilogram kilos kilo kgs kg किलोग्राम किलो केजी': 'kg',
  'grams gram gms gm ग्राम': 'g',
  'litres liters litre liter ltrs ltr लीटर लिटर': 'l',
  'millilitres millilitre milliliters milliliter मिली': 'ml',
  'packets packet packs pkts pkt पैकेट': 'pack',
  'दूध मिल्क doodh dudh': 'milk',
  'चावल राइस chawal chaawal': 'rice',
  'आटा aata atta': 'flour',
  'आलू aloo potatoes': 'potato',
  'प्याज प्याज़ प्याज़ pyaaz pyaz onions': 'onion',
  'टमाटर tamatar tomatoes': 'tomato',
  'गोभी gobi gobhi cauliflower phool': 'cauliflower',
  'पत्ता patta cabbage': 'cabbage',
  'भिंडी bhindi okra ladyfinger': 'bhindi',
  'बैंगन baingan brinjal eggplant': 'baingan',
  'धनिया dhania dhaniya coriander': 'dhaniya',
  'हरा hara': 'hara',
  'अदरक adrak ginger': 'ginger',
  'लहसुन lahsun lasun garlic': 'garlic',
  'गाजर gajar carrot': 'carrot',
  'पुदीना pudina mint': 'mint',
  'अनार anaar anar pomegranate': 'anaar',
  'जीरा jeera jira zeera cumin': 'jeera',
  'नमक namak salt': 'salt',
  'हल्दी haldi turmeric': 'haldi',
  'तेल tel': 'oil',
  'घी ghee': 'ghee',
  'पनीर paneer panir': 'paneer',
  'दही dahi curd yogurt': 'dahi',
  'शर्ट shirt upperwear kurta': 'shirt',
  'जूता जूते joota shoes sneakers': 'shoes',
  'चप्पल chappal sandal slippers': 'chappal',
  'ईयरफोन earbuds headphones earphones audio': 'earphones',
  'बल्ब bulb led': 'bulb',
  'साबुन sabun soap': 'soap',
  'बिस्कुट biskut biscuits': 'biscuit',
  'चीनी chini cheeni': 'sugar',
  'गुड़ gud jaggery': 'gud',
  'अमूल': 'amul',
  'पारले': 'parle',
  'मैगी': 'maggi',
};
final _words = {
  for (final entry in _aliases.entries)
    for (final word in entry.key.split(' ')) word: entry.value
};

String _normalize(String input) {
  var s = input.toLowerCase().replaceAllMapped(
      RegExp('[०-९]'), (m) => (m[0]!.codeUnitAt(0) - 0x966).toString());
  s = s.replaceAllMapped(
      RegExp(r'(\d)([a-z\u0900-\u097f])'), (m) => '${m[1]} ${m[2]}');
  s = s.replaceAll(RegExp(r'[.!?।]+(?=\s|$)'), '');
  return s
      .split(RegExp(r'[^a-z0-9\u0900-\u097f₹.]+'))
      .map((w) => _words[w] ?? w)
      .join(' ')
      .replaceAllMapped(RegExp(r'\b([1-9]) 100\b'), (m) => '${m[1]}00')
      .replaceAllMapped(
          RegExp(r'\b([2-9])0 ([1-9])\b'), (m) => '${m[1]}${m[2]}')
      .trim();
}

class AssistantSearchMatch {
  final GBProduct product;
  final GBProductVariant? variant;
  final int packs;
  final String effectiveUnit;
  final double unitPrice;
  final double totalPrice;
  final int availableStock;
  final bool requiresVariantSelection;

  const AssistantSearchMatch({
    required this.product,
    this.variant,
    required this.packs,
    required this.effectiveUnit,
    required this.unitPrice,
    required this.totalPrice,
    required this.availableStock,
    this.requiresVariantSelection = false,
  });
}

class AssistantSearch {
  List<String> _terms = [];
  String? _unit;
  double? _limit;
  bool _inclusive = false;
  int count = 1;

  List<String> get activeTerms => List.unmodifiable(_terms);
  String? get activeUnit => _unit;
  double? get activePriceLimit => _limit;
  bool get isPriceInclusive => _inclusive;
  int get activeCount => count;
  bool get hasActiveQuery => _terms.isNotEmpty;

  void reset() {
    _terms = [];
    _unit = null;
    _limit = null;
    _inclusive = false;
    count = 1;
  }

  static int? resolveOrdinalIndex(String text) {
    final low = text.toLowerCase();
    if (RegExp(r'\b(first|1st|pehla|pehli)\b|पहला|पहली').hasMatch(low)) return 0;
    if (RegExp(r'\b(second|2nd|doosra|dusra|doosri|dusri)\b|दूसरा|दूसरी').hasMatch(low)) return 1;
    if (RegExp(r'\b(third|3rd|teesra|tisra|teesri)\b|तीसरा|तीसरी').hasMatch(low)) return 2;
    if (RegExp(r'\b(fourth|4th|chautha|chauthi)\b|चौथा|चौथी').hasMatch(low)) return 3;
    if (RegExp(r'\b(last|aakhri|akhri)\b|आखिरी').hasMatch(low)) return -1;
    return null;
  }

  Map<String, dynamic>? toContextJson(List<AssistantSearchMatch> matches) {
    if (_terms.isEmpty && _limit == null && _unit == null && matches.isEmpty) {
      return null;
    }
    return {
      if (_terms.isNotEmpty) 'terms': _terms,
      if (_unit != null) 'pack_size': _unit,
      if (_limit != null) 'budget_limit': _limit,
      'count': count,
      if (matches.isNotEmpty)
        'shown_items': matches
            .asMap()
            .entries
            .take(5)
            .map((entry) {
              final m = entry.value;
              return {
                'index': entry.key + 1,
                'product_id': m.product.id,
                if (m.variant != null) 'variant_id': m.variant!.id,
                'name': m.product.nameEn,
                'pack_unit': m.effectiveUnit,
                'packs': m.packs,
                'unit_price': m.unitPrice,
                'total_price': m.totalPrice,
                'available_stock': m.availableStock,
              };
            })
            .toList(),
    };
  }

  static int _packsBetween(String? requestedUnit, int packCount, String offeredUnit) {
    if (requestedUnit == null) return packCount;
    final pattern = RegExp(r'(\d+(?:\.\d+)?)\s*(kg|g|ml|l)(?![a-z])');
    final requested = pattern.firstMatch(_normalize(requestedUnit));
    final offered = pattern.firstMatch(_normalize(offeredUnit));
    if (requested == null || offered == null) return 0;
    bool weight(String? unit) => unit == 'kg' || unit == 'g';
    double amount(RegExpMatch m) =>
        double.parse(m[1]!) * (m[2] == 'kg' || m[2] == 'l' ? 1000 : 1);
    if (weight(requested[2]) != weight(offered[2]) || amount(offered) <= 0) {
      return 0;
    }
    final packs = amount(requested) / amount(offered);
    return (packs - packs.roundToDouble()).abs() < 1e-6
        ? packCount * packs.round()
        : 0;
  }

  int packsFor(GBProduct product) {
    return _packsBetween(_unit, count, product.unit);
  }

  AssistantSearchMatch? _matchProduct(GBProduct p, {required bool enforceBudget}) {
    if (p.hasSelectableVariants) {
      AssistantSearchMatch? best;
      for (final v in p.variants) {
        if (!v.inStock || v.stockQuantity <= 0) continue;
        final vUnit = (v.size?.trim().isNotEmpty == true)
            ? v.size!
            : (v.portion?.trim().isNotEmpty == true ? v.portion! : v.label);
        final packs = _packsBetween(_unit, count, vUnit);
        if (packs <= 0 || v.stockQuantity < packs) continue;
        final total = v.customerPrice * packs;
        if (enforceBudget &&
            _limit != null &&
            !(_inclusive ? total <= _limit! : total < _limit!)) {
          continue;
        }
        final candidate = AssistantSearchMatch(
          product: p,
          variant: v,
          packs: packs,
          effectiveUnit: vUnit,
          unitPrice: v.customerPrice,
          totalPrice: total,
          availableStock: v.stockQuantity,
          requiresVariantSelection: _unit == null && p.variants.where((x) => x.inStock && x.stockQuantity > 0).length > 1,
        );
        if (best == null ||
            candidate.packs < best.packs ||
            (candidate.packs == best.packs && candidate.totalPrice < best.totalPrice)) {
          best = candidate;
        }
      }
      return best;
    }

    if (!p.inStock || p.stockQuantity <= 0) return null;
    final packs = packsFor(p);
    if (packs <= 0 || p.stockQuantity < packs) return null;
    final total = p.price * packs;
    if (enforceBudget &&
        _limit != null &&
        !(_inclusive ? total <= _limit! : total < _limit!)) {
      return null;
    }
    return AssistantSearchMatch(
      product: p,
      variant: null,
      packs: packs,
      effectiveUnit: p.unit,
      unitPrice: p.price,
      totalPrice: total,
      availableStock: p.stockQuantity,
    );
  }

  static bool _sameBaseTerms(List<String> a, List<String> b) {
    if (a.isEmpty || b.isEmpty) return false;
    final setA = a.toSet();
    final setB = b.toSet();
    return setA.length == setB.length && setA.containsAll(setB);
  }

  static List<String> _wordsForProduct(GBProduct p) {
    final variantText = p.variants
        .map((v) => '${v.label} ${v.size ?? ''} ${v.colour ?? ''}')
        .join(' ');
    return _normalize(
            '${p.nameEn} ${p.nameHi} ${p.brand ?? ''} ${p.variant ?? ''} $variantText')
        .split(' ');
  }

  List<AssistantSearchMatch>? findMatches(
    String transcript,
    Iterable<GBProduct> catalog,
  ) {
    var query = _normalize(transcript);
    final price = RegExp(
            r'(under|below|less than|up to|upto|within|max|तक|अंदर|कम|नीचे)\s*(?:rs\.?|₹|रुपये|रुपए)?\s*(\d+(?:\.\d+)?)|(?:₹\s*)?(\d+(?:\.\d+)?)\s*(?:rs|rupees|rupaye|रुपये|रुपए|रुपएं)?\s*(?:के |से |ke |se )?(कम|कम में|नीचे|अंदर|तक|kam|neeche|andar|tak)')
        .firstMatch(query);
    if (price != null) query = query.replaceRange(price.start, price.end, ' ');
    final sizePattern = RegExp(r'(\d+(?:\.\d+)?)\s*(kg|g|ml|l|pack)(?![a-z])');
    final sizes = sizePattern.allMatches(query).toList();
    query = query.replaceAll(sizePattern, ' ');
    const fillers =
        'show me find search for please i want need would like some the a an of any what about only ones it that this instead and how much is available option options product products item items mujhe dikhao chahiye wala wali wale ka ki ke se mein mai aur bas hain hai dikhana batao मुझे दिखाओ चाहिए वाला वाली वाले का की के से में और सिर्फ है हैं दिखाइए दिखाएं बताओ रुपये rupees rs pack';
    final fillerSet = fillers.split(' ').toSet();
    final terms = query
        .split(' ')
        .where((w) => w.isNotEmpty && !fillerSet.contains(w))
        .toList();
    final brands = catalog
        .map((p) => _normalize(p.brand ?? ''))
        .where((b) => b.isNotEmpty)
        .toSet();
    final brandOnly = terms.isNotEmpty && brands.contains(terms.join(' '));
    if (brandOnly && _terms.isNotEmpty) {
      final oldBrands = brands.expand((b) => b.split(' ')).toSet();
      _terms = [..._terms.where((w) => !oldBrands.contains(w)), ...terms];
    } else if (terms.isNotEmpty && _terms.isNotEmpty && !_sameBaseTerms(terms, _terms)) {
      _terms = terms;
      _limit = null;
      _inclusive = false;
      _unit = null;
      count = 1;
    } else if (terms.isNotEmpty) {
      _terms = terms;
    }
    if (price != null) {
      _limit = double.parse((price[2] ?? price[3])!);
      _inclusive = const {
        'up to',
        'upto',
        'within',
        'max',
        'तक',
        'tak',
        'andar',
        'अंदर'
      }.contains(price[1] ?? price[4]);
    }
    for (final size in sizes) {
      if (size[2] == 'pack') {
        count = int.tryParse(size[1]!) ?? 1;
      } else {
        _unit = '${size[1]} ${size[2]}';
      }
    }
    if (_terms.isEmpty || (terms.isEmpty && sizes.isEmpty && price == null)) {
      return null;
    }

    final matches = <AssistantSearchMatch>[];
    for (final p in catalog) {
      final words = _wordsForProduct(p);
      if (!_terms.every(words.contains)) continue;
      final matched = _matchProduct(p, enforceBudget: true);
      if (matched != null) {
        matches.add(matched);
      }
    }
    matches.sort((a, b) => a.totalPrice.compareTo(b.totalPrice));
    return matches;
  }

  List<GBProduct>? find(String transcript, Iterable<GBProduct> catalog) {
    final matches = findMatches(transcript, catalog);
    if (matches == null) return null;
    return matches.map((m) => m.product).toList();
  }

  /// Real in-stock catalog alternatives when exact size/budget constraints find no match.
  List<AssistantSearchMatch> alternatives(Iterable<GBProduct> catalog) {
    if (_terms.isEmpty) return const [];
    final alts = <AssistantSearchMatch>[];
    for (final p in catalog) {
      final words = _wordsForProduct(p);
      if (!_terms.every(words.contains)) continue;
      if (p.hasSelectableVariants) {
        for (final v in p.variants) {
          if (!v.inStock || v.stockQuantity <= 0) continue;
          final vUnit = (v.size?.trim().isNotEmpty == true)
              ? v.size!
              : (v.portion?.trim().isNotEmpty == true ? v.portion! : v.label);
          final reqPacks = _packsBetween(_unit, count, vUnit);
          final altPacks =
              (reqPacks > 0 && v.stockQuantity >= reqPacks) ? reqPacks : 1;
          alts.add(AssistantSearchMatch(
            product: p,
            variant: v,
            packs: altPacks,
            effectiveUnit: vUnit,
            unitPrice: v.customerPrice,
            totalPrice: v.customerPrice * altPacks,
            availableStock: v.stockQuantity,
          ));
        }
      } else if (p.inStock && p.stockQuantity > 0) {
        final reqPacks = packsFor(p);
        final altPacks =
            (reqPacks > 0 && p.stockQuantity >= reqPacks) ? reqPacks : 1;
        alts.add(AssistantSearchMatch(
          product: p,
          variant: null,
          packs: altPacks,
          effectiveUnit: p.unit,
          unitPrice: p.price,
          totalPrice: p.price * altPacks,
          availableStock: p.stockQuantity,
        ));
      }
    }
    alts.sort((a, b) => a.unitPrice.compareTo(b.unitPrice));
    return alts.take(4).toList();
  }

  /// Non-mutating resolution helper used by explicit cart add commands naming a product.
  List<AssistantSearchMatch> resolveTargetMatches(
    String targetQuery,
    Iterable<GBProduct> catalog, {
    String? packSize,
    int? explicitQty,
  }) {
    final probe = AssistantSearch();
    final combined = [
      if (packSize != null && packSize.trim().isNotEmpty) packSize.trim(),
      if (explicitQty != null && explicitQty > 0 && (packSize == null || packSize.isEmpty))
        '$explicitQty pack',
      targetQuery.trim(),
    ].join(' ');
    return probe.findMatches(combined, catalog) ?? const [];
  }
}
