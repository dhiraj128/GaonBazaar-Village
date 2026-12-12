import 'package:customer/services/assistant_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_models/shared_models.dart';

void main() {
  GBProduct milk(String brand, double price,
          {String unit = '500 ml', int stock = 8}) =>
      GBProduct(
          id: brand,
          storeId: 'store',
          nameEn: '$brand Milk',
          nameHi: '$brand दूध',
          brand: brand,
          category: 'Dairy',
          unit: unit,
          price: price,
          imageUrl: '',
          stockQuantity: stock);
  final catalog = [
    milk('Amul', 30),
    milk('Sudha', 25),
    milk('Other', 10, stock: 0)
  ];
  test(
      'keeps brand, available pack count and strict total budget across languages',
      () {
    final search = AssistantSearch();
    final first = search.find('Show me one litre Amul milk', catalog)!;
    expect(first.single.id, 'Amul');
    expect(search.packsFor(first.single), 2);
    expect(search.find('साठ रुपये से कम', catalog), isEmpty);
    expect(search.find('₹60 tak', catalog)!.single.id, 'Amul');
    expect(search.find('Sudha wala', catalog)!.single.id, 'Sudha');
    expect(search.find('Mujhe 5 litre doodh chahiye', catalog), isEmpty);
  });
  test('clarification keeps a previously spoken price limit', () {
    final search = AssistantSearch();
    expect(search.find('Under ₹30', catalog), isNull);
    expect(search.find('milk', catalog)!.single.id, 'Sudha');
    expect(search.find('show me', catalog), isNull);
    expect(search.find('unlisted brand milk', catalog), isEmpty);
  });
  test(
      'rice price follow-up retains the product context and filters live prices',
      () {
    final rice = [
      GBProduct(
          id: 'rice-under',
          storeId: 'store',
          nameEn: 'Basmati Rice',
          nameHi: 'बासमती चावल',
          category: 'Grocery',
          unit: '1 kg',
          price: 90,
          imageUrl: '',
          stockQuantity: 5),
      GBProduct(
          id: 'rice-over',
          storeId: 'store',
          nameEn: 'Premium Rice',
          nameHi: 'प्रीमियम चावल',
          category: 'Grocery',
          unit: '1 kg',
          price: 150,
          imageUrl: '',
          stockQuantity: 5),
    ];
    final search = AssistantSearch();
    expect(search.find('rice', rice)!.map((p) => p.id),
        ['rice-under', 'rice-over']);
    expect(search.find('₹100 के अंदर वाला', rice)!.map((p) => p.id),
        ['rice-under']);
  });
  test('selects reply language for each turn', () {
    expect(turnLanguage('Show me Amul milk', 'en-IN'), TurnLanguage.english);
    expect(turnLanguage('अमूल दूध दिखाओ', 'hi-IN'), TurnLanguage.hindi);
    expect(turnLanguage('Amul milk dikhao', 'en-IN'), TurnLanguage.hinglish);
    expect(turnLanguage('Make it one pack', 'en-IN'), TurnLanguage.english);
    expect(turnLanguage('Ek pack kar do', 'hi-IN'), TurnLanguage.hinglish);
  });

  test(
      'preserves 2 kg rice constraint across follow-up budget turns and returns real alternatives',
      () {
    final rice = [
      GBProduct(
          id: 'sonam',
          storeId: 'store',
          nameEn: 'Sonam Rice',
          nameHi: 'सोनम चावल',
          category: 'Grocery',
          unit: '1 kg Pack',
          price: 45,
          imageUrl: '',
          stockQuantity: 6),
      GBProduct(
          id: 'basmati',
          storeId: 'store',
          nameEn: 'Basmati Rice',
          nameHi: 'बासमती चावल',
          category: 'Grocery',
          unit: '1 kg',
          price: 90,
          imageUrl: '',
          stockQuantity: 5),
    ];
    final search = AssistantSearch();
    final step1 = search.findMatches('Show 2 kg of rice', rice)!;
    expect(step1.map((m) => m.product.id).toList(), ['sonam', 'basmati']);
    expect(step1.first.packs, 2);
    expect(step1.first.totalPrice, 90);

    // Repeating item name with budget keeps active 2 kg constraint
    final step2 = search.findMatches('2 kg rice under ₹100', rice)!;
    expect(step2.single.product.id, 'sonam');
    expect(step2.single.packs, 2);
    expect(step2.single.totalPrice, 90);
    expect(step2.single.availableStock, 6);

    // Tighter budget finds no exact match but returns real alternatives
    final step3 = search.findMatches('under ₹40', rice)!;
    expect(step3, isEmpty);
    final alts = search.alternatives(rice);
    expect(alts.first.product.id, 'sonam');
    expect(alts.first.unitPrice, 45);
    expect(alts.first.availableStock, 6);
  });
}
