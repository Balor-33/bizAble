import 'package:biz_able_mobile/domain/product.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('quantities are sent without float noise', () {
    expect(qtyText(0.3 - 0.1), '0.2');
    expect(qtyText(2.5), '2.5');
    expect(qtyText(10), '10');
    expect(qtyText(1.0), '1');
    expect(roundQty(0.3 - 0.1), 0.2);
    expect(roundQty(4.0), isA<int>());
  });

  test('stock label uses the unit', () {
    const rice = Product(
      id: 'r',
      name: 'Rice',
      price: 145,
      stock: 12.5,
      unit: 'kg',
      visual: ProductVisual.bag,
    );
    expect(rice.stockLabel, '12.5 kg');
  });
}
