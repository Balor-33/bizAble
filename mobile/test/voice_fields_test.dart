// Spoken sentences for Sell and Buy stock, each with the fields it must fill: English,
// Nepali in Devanagari and in Latin letters, as speech to text writes them. The phone's own
// reader (BizAble's model and rules) must get every field of every sentence right.
//
// The sentences are in test/fixtures/voice_fields: a handicraft shop, more for it, and a
// grocery shop with kilos and litres. "want" lists only what was said: items as [product,
// quantity, rupees each] (null: not said), paid (cash, esewa, credit), name, phone,
// discount_percent, discount_rupees, answer (yes or no). "asked" is the app's question.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:biz_able_mobile/app/speech_input.dart';
import 'package:biz_able_mobile/domain/business_metrics.dart';
import 'package:biz_able_mobile/domain/product.dart';
import 'package:biz_able_mobile/features/assistant/speech_bridge.dart';
import 'package:biz_able_mobile/features/invoices/form_tagger.dart';
import 'package:biz_able_mobile/features/invoices/voice_fill.dart';
import 'package:flutter_test/flutter_test.dart';

const _v = ProductVisual.bag;
const _handicrafts = [
  Product(id: 'p-tote', name: 'Dhaka tote bag', price: 800, costPrice: 480, stock: 30, visual: _v),
  Product(id: 'p-sleeve', name: 'Felt laptop sleeve', price: 1800, costPrice: 1100, stock: 18, visual: _v),
  Product(id: 'p-purse', name: 'Woven coin purse', price: 550, costPrice: 300, stock: 40, visual: _v),
  Product(id: 'p-journal', name: 'Lokta paper journal', price: 650, costPrice: 380, stock: 12, visual: _v),
  Product(id: 'p-shawl', name: 'Pashmina shawl', price: 4500, costPrice: 2900, stock: 6, visual: _v),
  Product(id: 'p-bowl', name: 'Singing bowl (small)', price: 2200, costPrice: 1300, stock: 5, visual: _v),
  Product(id: 'p-garland', name: 'Felt ball garland', price: 350, costPrice: 180, stock: 24, visual: _v),
  Product(id: 'p-wrap', name: 'Gift wrapping', price: 100, unit: 'job', tracksStock: false, stock: 0, visual: _v),
];

String _norm(String? s) => (s ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

void main() {
  setUpAll(() => FormTagger.current =
      FormTagger.fromBytes(ByteData.sublistView(File('assets/nlu/form_tagger.bin').readAsBytesSync())));

  for (final set in ['handicrafts', 'handicrafts_more', 'grocery']) {
    group(set, () {
      final file = jsonDecode(File('test/fixtures/voice_fields/$set.json').readAsStringSync());
      final products = file is Map
          ? [
              for (final p in file['products'] as List)
                Product(
                    id: p['id'] as String,
                    name: p['name'] as String,
                    price: p['price'] as int,
                    costPrice: p['cost'] as int?,
                    unit: p['unit'] as String,
                    stock: 500,
                    visual: _v),
            ]
          : _handicrafts;
      final cases = (file is Map ? file['cases'] : file) as List;
      final reader = SaleFromSpeech(products: products, metrics: BusinessMetrics(const [], now: DateTime(2026, 12, 19)));

      for (final c in cases.cast<Map<String, dynamic>>()) {
        final said = c['said'] as String;
        test(c['asked'] == null ? said : '${c['asked']} → $said', () {
          final f = reader.read(Heard(said, toBizAbleCommand(said)), asked: c['asked'] as String?, buying: c['form'] == 'buy');
          // As Sell and Buy stock take them: in the product's own unit, rupees each.
          final got = [
            for (final i in f.items)
              () {
                final p = products.where((p) => p.id == i.productId).firstOrNull;
                final q = p == null || i.quantity == null
                    ? i.quantity
                    : (SaleFromSpeech.inUnit(i.quantity!, i.unit, p.unit) ?? i.quantity);
                return (i.productId, q, i.rate != null && i.rateIsTotal ? i.rate! / (q ?? 1) : i.rate);
              }(),
          ];
          final want = c['want'] as Map<String, dynamic>;
          for (final MapEntry(:key, :value) in want.entries) {
            switch (key) {
              case 'items':
                final items = (value as List).cast<List>();
                expect(got.length, items.length, reason: 'items: $got');
                for (final [product, quantity, rate] in items) {
                  expect(
                    got.any((g) =>
                        g.$1 == product &&
                        (quantity == null || (g.$2 != null && (g.$2! - (quantity as num)).abs() < 1e-6)) &&
                        (rate == null || (g.$3 != null && (g.$3! - (rate as num)).abs() < 1))),
                    isTrue,
                    reason: 'want $product × $quantity at $rate, got $got',
                  );
                }
              case 'paid':
                expect(f.paidBy?.name, value);
              case 'name':
                expect(_norm(f.name), _norm(value as String));
              case 'phone':
                expect(f.phone, value);
              case 'discount_percent':
                expect(f.discountPercent, value);
              case 'discount_rupees':
                expect(f.discountRupees, value);
              case 'answer':
                expect(f.answer, value);
            }
          }
        });
      }
    });
  }
}
