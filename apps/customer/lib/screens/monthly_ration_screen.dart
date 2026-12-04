import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:shared_models/shared_models.dart';
import '../state/app_state.dart';

class MonthlyRationScreen extends StatefulWidget {
  final void Function(int)? onNavigateTab;
  final bool embedded;
  const MonthlyRationScreen({super.key, this.onNavigateTab, this.embedded = false});

  @override
  State<MonthlyRationScreen> createState() => _MonthlyRationScreenState();
}

class _MonthlyRationScreenState extends State<MonthlyRationScreen> {
  bool _loading = true;
  bool _saving = false;
  bool _validating = false;
  String? _error;

  List<Map<String, dynamic>> _lists = [];
  Map<String, dynamic>? _activeList;
  Map<String, dynamic>? _validationResult;
  final TextEditingController _listNameCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadLists());
  }

  @override
  void dispose() {
    _listNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLists({String? selectListId}) async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.getRationLists();
    if (!mounted) return;
    if (res.isSuccess && res.data != null) {
      final lists = res.data!;
      Map<String, dynamic>? chosen;
      if (selectListId != null) {
        chosen = lists.cast<Map<String, dynamic>?>().firstWhere(
              (l) => l?['id']?.toString() == selectListId,
              orElse: () => lists.isNotEmpty ? lists.first : null,
            );
      } else if (_activeList != null) {
        final curId = _activeList!['id']?.toString();
        chosen = lists.cast<Map<String, dynamic>?>().firstWhere(
              (l) => l?['id']?.toString() == curId,
              orElse: () => lists.isNotEmpty ? lists.first : null,
            );
      } else if (lists.isNotEmpty) {
        chosen = lists.first;
      }
      setState(() {
        _lists = lists;
        _activeList = chosen != null ? Map<String, dynamic>.from(chosen) : null;
        _listNameCtrl.text = _activeList?['name']?.toString() ?? 'My Monthly Ration';
        _loading = false;
      });
      if (_activeList != null) {
        await _validateAgainstNearbyStores();
      }
    } else {
      setState(() {
        _error = res.errorMessage ?? 'Failed to load ration lists';
        _loading = false;
      });
    }
  }

  Future<void> _validateAgainstNearbyStores() async {
    if (_activeList == null || !mounted) return;
    final listId = _activeList!['id']?.toString();
    if (listId == null || listId.isEmpty) return;

    setState(() => _validating = true);
    final state = AppStateProvider.of(context);
    final addr = state.selectedAddress;
    final res = await state.apiClient.validateRationListCart(
      listId,
      latitude: state.hasConfirmedAddress ? addr.latitude : null,
      longitude: state.hasConfirmedAddress ? addr.longitude : null,
    );
    if (!mounted) return;
    setState(() {
      _validating = false;
      if (res.isSuccess && res.data != null) {
        _validationResult = res.data;
      }
    });
  }

  List<Map<String, dynamic>> _currentItems() {
    final raw = _activeList?['items'] as List? ?? [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> _saveCurrentItems(List<Map<String, dynamic>> items, {String? listName}) async {
    if (_activeList == null || _saving) return;
    final listId = _activeList!['id']?.toString();
    if (listId == null) return;

    setState(() => _saving = true);
    final state = AppStateProvider.of(context);
    final payloadItems = items.map((it) {
      return {
        if (it['product_id'] != null) 'product_id': it['product_id'],
        'product_name_en': it['product_name_en'] ?? 'Grocery Item',
        if (it['product_name_hi'] != null) 'product_name_hi': it['product_name_hi'],
        'unit': it['unit'] ?? '1 kg',
        'quantity': (it['quantity'] as num?)?.toInt() ?? 1,
        if (it['notes'] != null) 'notes': it['notes'],
      };
    }).toList();

    final res = await state.apiClient.updateRationList(
      listId,
      name: (listName ?? _listNameCtrl.text).trim().isEmpty ? 'My Monthly Ration' : (listName ?? _listNameCtrl.text).trim(),
      items: payloadItems,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (res.isSuccess && res.data != null) {
      setState(() {
        _activeList = Map<String, dynamic>.from(res.data!);
        final idx = _lists.indexWhere((l) => l['id']?.toString() == listId);
        if (idx >= 0) _lists[idx] = _activeList!;
      });
      await _validateAgainstNearbyStores();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'Could not update ration list'),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  Future<void> _createNewListDialog(bool isHi) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHi ? 'नई मासिक राशन सूची बनाएं' : 'Create Monthly Ration List'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            labelText: isHi ? 'सूची का नाम (उदा. घर का राशन)' : 'List Name (e.g. Family Monthly Ration)',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(isHi ? 'रद्द करें' : 'Cancel')),
          ElevatedButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isNotEmpty) Navigator.pop(ctx, v);
            },
            child: Text(isHi ? 'बनाएं' : 'Create'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || !mounted) return;

    setState(() => _saving = true);
    final state = AppStateProvider.of(context);
    final res = await state.apiClient.createRationList(name: name);
    if (!mounted) return;
    setState(() => _saving = false);
    if (res.isSuccess && res.data != null) {
      await _loadLists(selectListId: res.data!['id']?.toString());
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.errorMessage ?? 'Could not create ration list'),
          backgroundColor: GBColors.error,
        ),
      );
    }
  }

  Future<void> _addItemDialog(bool isHi) async {
    final searchCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final unitCtrl = TextEditingController(text: '1 kg');
    int qty = 1;
    final state = AppStateProvider.of(context);
    final catalogRes = await state.apiClient.getGlobalCatalog();
    final catalog = catalogRes.data ?? <Map<String, dynamic>>[];

    if (!mounted) {
      searchCtrl.dispose();
      nameCtrl.dispose();
      unitCtrl.dispose();
      return;
    }

    String? selectedCatalogId;
    String? selectedNameHi;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final q = searchCtrl.text.trim().toLowerCase();
          final matches = q.isEmpty
              ? catalog.take(15).toList()
              : catalog.where((c) {
                  final en = (c['name_en'] ?? '').toString().toLowerCase();
                  final hi = (c['name_hi'] ?? '').toString().toLowerCase();
                  final cat = (c['category'] ?? '').toString().toLowerCase();
                  final kw = (c['keywords'] ?? '').toString().toLowerCase();
                  return en.contains(q) || hi.contains(q) || cat.contains(q) || kw.contains(q);
                }).take(20).toList();

          return Padding(
            padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isHi ? 'राशन सूची में सामान जोड़ें' : 'Add Item to Monthly Ration',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  if (catalog.isNotEmpty) ...[
                    TextField(
                      controller: searchCtrl,
                      onChanged: (_) => setModalState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search, size: 20),
                        hintText: isHi ? 'उत्पाद खोजें (जैसे आटा, दूध, तेल, साबुन)...' : 'Search products (e.g. Atta, Milk, Oil, Rice)...',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      isHi
                          ? (q.isEmpty ? 'लोकप्रिय सामान चुनें' : 'मिलते-जुलते उत्पाद (${matches.length})')
                          : (q.isEmpty ? 'Suggested Staples' : 'Matching Products (${matches.length})'),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: GBColors.textSecondaryLight),
                    ),
                    const SizedBox(height: 8),
                    if (matches.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          isHi ? 'कोई मिलान नहीं मिला—नीचे नाम टाइप करके जोड़ सकते हैं।' : 'No catalog match found — you can type custom item details below.',
                          style: const TextStyle(fontSize: 11.5, color: GBColors.textSecondaryLight),
                        ),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: matches.map((c) {
                          final cnameEn = c['name_en']?.toString() ?? '';
                          final cnameHi = c['name_hi']?.toString() ?? cnameEn;
                          final cid = c['id']?.toString();
                          final selected = selectedCatalogId == cid;
                          return ChoiceChip(
                            label: Text(isHi ? cnameHi : cnameEn, style: const TextStyle(fontSize: 12)),
                            selected: selected,
                            onSelected: (_) {
                              setModalState(() {
                                selectedCatalogId = cid;
                                nameCtrl.text = cnameEn;
                                selectedNameHi = cnameHi;
                                unitCtrl.text = c['default_unit']?.toString() ?? '1 kg';
                              });
                            },
                          );
                        }).toList(),
                      ),
                    const SizedBox(height: 14),
                  ],
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: isHi ? 'सामान का नाम' : 'Item Name',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: unitCtrl,
                          decoration: InputDecoration(
                            labelText: isHi ? 'इकाई (उदा. 1 kg, 1 L)' : 'Unit (e.g. 1 kg, 1 L)',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Row(
                        children: [
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: qty > 1 ? () => setModalState(() => qty--) : null,
                          ),
                          Text('$qty', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                          IconButton(
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: () => setModalState(() => qty++),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: GBColors.primary, foregroundColor: Colors.white),
                      onPressed: () {
                        if (nameCtrl.text.trim().isNotEmpty) Navigator.pop(ctx, true);
                      },
                      child: Text(isHi ? 'सूची में सहेजें' : 'Save to Ration List'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (confirmed == true) {
      final items = _currentItems();
      items.add({
        if (selectedCatalogId != null) 'product_id': selectedCatalogId,
        'product_name_en': nameCtrl.text.trim(),
        'product_name_hi': selectedNameHi ?? nameCtrl.text.trim(),
        'unit': unitCtrl.text.trim().isEmpty ? '1 kg' : unitCtrl.text.trim(),
        'quantity': qty,
      });
      await _saveCurrentItems(items);
    }

    searchCtrl.dispose();
    nameCtrl.dispose();
    unitCtrl.dispose();
  }

  Future<void> _addAvailableToCart(bool isHi) async {
    final val = _validationResult;
    if (val == null) return;
    final storeId = val['store_id']?.toString();
    final storeName = val['store_name']?.toString() ?? 'Store';
    final rawItems = (val['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final availableItems = rawItems.where((it) => it['available'] == true && (it['product_id']?.toString().isNotEmpty ?? false)).toList();

    if (storeId == null || availableItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isHi
                ? 'आपके चुने गए पते पर उपलब्ध दुकानों में इस सूची का कोई भी सामान अभी स्टॉक में नहीं है।'
                : 'No items in this list are currently in stock at stores delivering to your address.',
          ),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    final state = AppStateProvider.of(context);
    if (state.currentCartStoreId != null && state.currentCartStoreId != storeId && state.cartItems.isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isHi ? 'कार्ट बदलें?' : 'Replace Existing Cart?'),
          content: Text(
            isHi
                ? 'आपके कार्ट में दूसरी दुकान का सामान है। क्या आप उसे हटाकर $storeName से उपलब्ध राशन सामान जोड़ना चाहते हैं?'
                : 'Your cart contains items from another store. Replace it with available items from $storeName?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(isHi ? 'नहीं' : 'Keep Existing')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(isHi ? 'बदलें व जोड़ें' : 'Replace & Add')),
          ],
        ),
      );
      if (replace != true || !mounted) return;
      state.clearCart();
    }

    final storeLat = (val['store_latitude'] as num?)?.toDouble();
    final storeLng = (val['store_longitude'] as num?)?.toDouble();
    int addedCount = 0;
    for (final it in availableItems) {
      final price = (it['current_price'] as num?)?.toDouble() ?? 0.0;
      final qty = (it['quantity'] as num?)?.toInt() ?? 1;
      final prod = GBProduct(
        id: it['product_id'].toString(),
        storeId: storeId,
        nameEn: it['product_name_en']?.toString() ?? 'Item',
        nameHi: it['product_name_hi']?.toString() ?? (it['product_name_en']?.toString() ?? 'सामान'),
        category: 'Grocery',
        unit: it['unit']?.toString() ?? '1 unit',
        price: price,
        mrp: price,
        imageUrl: it['image_url']?.toString() ?? '',
        inStock: true,
        stockQuantity: 99,
      );
      for (int i = 0; i < qty; i++) {
        state.addToCart(
          prod,
          storeName,
          storeLatitude: storeLat,
          storeLongitude: storeLng,
        );
      }
      addedCount++;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isHi
              ? '$storeName से $addedCount उपलब्ध राशन आइटम कार्ट में जोड़े गए।'
              : 'Added $addedCount available ration items from $storeName to cart.',
        ),
        backgroundColor: GBColors.success,
      ),
    );
    if (widget.onNavigateTab != null) {
      if (!widget.embedded) {
        Navigator.of(context).pop();
      }
      widget.onNavigateTab!(2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHi = AppStateProvider.of(context).preferredLanguage == 'hi';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final items = _currentItems();
    final validatedList = (_validationResult?['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final availableCount = validatedList.where((it) => it['available'] == true).length;
    final estTotal = (_validationResult?['total_estimated_amount'] as num?)?.toDouble() ?? 0.0;
    final storeName = _validationResult?['store_name']?.toString();

    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              title: Text(isHi ? 'मासिक राशन सूची' : 'Monthly Ration List'),
              actions: [
                IconButton(
                  tooltip: isHi ? 'नई सूची' : 'New List',
                  icon: const Icon(Icons.playlist_add),
                  onPressed: _saving ? null : () => _createNewListDialog(isHi),
                ),
                IconButton(
                  tooltip: isHi ? 'उपलब्धता जांचें' : 'Check Availability',
                  icon: const Icon(Icons.refresh),
                  onPressed: _validating ? null : _validateAgainstNearbyStores,
                ),
              ],
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        ElevatedButton(onPressed: _loadLists, child: Text(isHi ? 'पुनः प्रयास करें' : 'Retry')),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    if (widget.embedded)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 12, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                isHi ? 'सहेजी गई मासिक राशन सूचियाँ' : 'Saved Monthly Ration Lists',
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: _saving ? null : () => _createNewListDialog(isHi),
                              icon: const Icon(Icons.playlist_add, size: 18),
                              label: Text(isHi ? 'नई सूची' : 'New List', style: const TextStyle(fontSize: 12)),
                            ),
                            IconButton(
                              tooltip: isHi ? 'उपलब्धता जांचें' : 'Check Availability',
                              icon: const Icon(Icons.refresh, size: 20),
                              onPressed: _validating ? null : _validateAgainstNearbyStores,
                            ),
                          ],
                        ),
                      ),
                    if (_lists.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                        height: 52,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _lists.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            final l = _lists[idx];
                            final selected = l['id']?.toString() == _activeList?['id']?.toString();
                            return ChoiceChip(
                              label: Text(l['name']?.toString() ?? 'Ration List'),
                              selected: selected,
                              onSelected: (_) {
                                setState(() {
                                  _activeList = Map<String, dynamic>.from(l);
                                  _listNameCtrl.text = l['name']?.toString() ?? '';
                                });
                                _validateAgainstNearbyStores();
                              },
                            );
                          },
                        ),
                      ),
                    if (_validationResult != null)
                      Container(
                        margin: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: availableCount > 0
                              ? GBColors.primary.withValues(alpha: 0.08)
                              : Colors.orange.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: availableCount > 0 ? GBColors.primary.withValues(alpha: 0.3) : Colors.orange,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              availableCount > 0 ? Icons.storefront : Icons.info_outline,
                              color: availableCount > 0 ? GBColors.primary : Colors.orange.shade800,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    storeName != null
                                        ? (isHi
                                            ? 'सक्रिय दुकान: $storeName'
                                            : 'Checked against nearby store: $storeName')
                                        : (isHi
                                            ? 'आपके चुने गए पते पर अभी कोई सक्रिय दुकान उपलब्ध नहीं मिली'
                                            : 'No active store currently delivering here'),
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isHi
                                        ? '$availableCount/${items.length} सामान उपलब्ध • अनुमानित कुल ₹${estTotal.toStringAsFixed(0)}'
                                        : '$availableCount/${items.length} available • Estimated ₹${estTotal.toStringAsFixed(0)}',
                                    style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87),
                                  ),
                                ],
                              ),
                            ),
                            if (_validating) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                          ],
                        ),
                      ),
                    Expanded(
                      child: items.isEmpty
                          ? Center(
                              child: Text(
                                isHi ? 'आपकी राशन सूची खाली है। नीचे + बटन से सामान जोड़ें।' : 'Your ration list is empty. Tap Add Item below.',
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                              itemCount: items.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (_, idx) {
                                final item = items[idx];
                                final matchedVal = validatedList.cast<Map<String, dynamic>?>().firstWhere(
                                      (v) =>
                                          v?['global_product_id'] == item['product_id'] ||
                                          v?['product_name_en']?.toString().toLowerCase() ==
                                              item['product_name_en']?.toString().toLowerCase(),
                                      orElse: () => null,
                                    );
                                final isAvail = matchedVal?['available'] == true;
                                final livePrice = (matchedVal?['current_price'] as num?)?.toDouble() ?? 0.0;
                                final qty = (item['quantity'] as num?)?.toInt() ?? 1;
                                final title = isHi
                                    ? (item['product_name_hi']?.toString() ?? item['product_name_en']?.toString() ?? 'Item')
                                    : (item['product_name_en']?.toString() ?? 'Item');
                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: isDark ? GBColors.cardDark : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: isDark ? GBColors.borderDark : GBColors.borderLight),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                                            const SizedBox(height: 2),
                                            Row(
                                              children: [
                                                Text(
                                                  item['unit']?.toString() ?? '1 kg',
                                                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                                                ),
                                                const SizedBox(width: 8),
                                                if (_validationResult != null)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: isAvail
                                                          ? GBColors.success.withValues(alpha: 0.12)
                                                          : Colors.red.withValues(alpha: 0.12),
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(
                                                      isAvail
                                                          ? '₹${livePrice.toStringAsFixed(0)} • ${isHi ? "उपलब्ध" : "In Stock"}'
                                                          : (isHi ? 'अनुपलब्ध' : 'Unavailable'),
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight: FontWeight.w700,
                                                        color: isAvail ? GBColors.success : Colors.red.shade700,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                                        onPressed: _saving
                                            ? null
                                            : () {
                                                final next = _currentItems();
                                                if (qty > 1) {
                                                  next[idx]['quantity'] = qty - 1;
                                                } else {
                                                  next.removeAt(idx);
                                                }
                                                _saveCurrentItems(next);
                                              },
                                      ),
                                      Text('$qty', style: const TextStyle(fontWeight: FontWeight.w800)),
                                      IconButton(
                                        icon: const Icon(Icons.add_circle_outline, size: 20),
                                        onPressed: _saving
                                            ? null
                                            : () {
                                                final next = _currentItems();
                                                next[idx]['quantity'] = qty + 1;
                                                _saveCurrentItems(next);
                                              },
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
                                        onPressed: _saving
                                            ? null
                                            : () {
                                                final next = _currentItems()..removeAt(idx);
                                                _saveCurrentItems(next);
                                              },
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: _saving || _activeList == null ? null : () => _addItemDialog(isHi),
                icon: const Icon(Icons.add),
                label: Text(isHi ? 'सामान जोड़ें' : 'Add Item'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GBColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: (_saving || availableCount == 0) ? null : () => _addAvailableToCart(isHi),
                  icon: const Icon(Icons.shopping_cart_checkout),
                  label: Text(
                    isHi ? 'उपलब्ध सामान कार्ट में डालें' : 'Add Available to Cart',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
