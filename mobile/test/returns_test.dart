import 'package:biz_able_mobile/domain/invoice.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _invoice({String status = 'paid', String returned = '1'}) => {
  'id': 'i1',
  'number': 'INV-0001',
  'status': status,
  'customer': {'id': 'c1', 'name': 'Sita Gurung', 'phone': '+9779812345678'},
  'lines': [
    {
      'id': 'l1',
      'productId': 'p1',
      'description': 'Jeera masino rice',
      'quantity': '2.5',
      'unit': 'kg',
      'ratePaisa': 12000,
      'lineTotalPaisa': 30000,
      'returnedQuantity': returned,
    },
  ],
  'subtotalPaisa': 30000,
  'discount': null,
  'discountPaisa': 0,
  'totalPaisa': 30000,
  'returnedPaisa': 12000,
  'amountDuePaisa': 18000,
  'returns': [
    {
      'id': 'r1',
      'amountPaisa': 12000,
      'refundMethod': 'cash',
      'reason': 'Too much',
      'createdAt': '2026-12-17T10:00:00+05:45',
      'lines': [
        {'lineId': 'l1', 'description': 'Jeera masino rice', 'quantity': '1', 'unit': 'kg', 'amountPaisa': 12000},
      ],
    },
  ],
  'note': null,
  'issuedAt': '2026-12-17T09:00:00+05:45',
  'paidAt': '2026-12-17T09:30:00+05:45',
  'paymentMethod': 'cash',
  'payUrl': null,
  'createdAt': '2026-12-17T09:00:00+05:45',
};

void main() {
  test('an invoice reads its returns', () {
    final invoice = Invoice.fromJson(_invoice());
    expect(invoice.returnedPaisa, 12000);
    expect(invoice.amountDuePaisa, 18000);
    expect(invoice.returns.single.refundMethod, 'cash');
    expect(invoice.returns.single.lines.single.quantity, '1');
    expect(invoice.lines.single.returnableQty, 1.5);
    expect(invoice.canReturn, isTrue);
  });

  test('nothing left to return', () {
    expect(Invoice.fromJson(_invoice(returned: '2.5')).canReturn, isFalse);
    expect(Invoice.fromJson(_invoice(status: 'returned', returned: '2.5')).canReturn, isFalse);
    expect(Invoice.fromJson(_invoice(status: 'cancelled', returned: '0')).canReturn, isFalse);
  });
}
