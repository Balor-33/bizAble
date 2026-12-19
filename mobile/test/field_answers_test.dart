// One answer to one question of a voice form, as speech to text writes it, read for the
// field that was asked (FieldReader, with BizAble's own model): Nepali in Devanagari, English,
// and romanized Nepali.

import 'dart:io';
import 'dart:typed_data';

import 'package:biz_able_mobile/app/speech_input.dart';
import 'package:biz_able_mobile/domain/business_metrics.dart';
import 'package:biz_able_mobile/domain/product.dart';
import 'package:biz_able_mobile/features/assistant/speech_bridge.dart';
import 'package:biz_able_mobile/features/invoices/form_tagger.dart';
import 'package:biz_able_mobile/features/invoices/voice_fill.dart';
import 'package:biz_able_mobile/features/voice/voice_form.dart';
import 'package:flutter_test/flutter_test.dart';

const _v = ProductVisual.bag;
const _products = [
  Product(id: 'p-tote', name: 'Dhaka tote bag', price: 800, costPrice: 480, stock: 30, visual: _v),
  Product(id: 'p-purse', name: 'Woven coin purse', price: 550, costPrice: 300, stock: 40, visual: _v),
  Product(id: 'p-shawl', name: 'Pashmina shawl', price: 4500, costPrice: 2900, stock: 6, visual: _v),
  Product(id: 'p-journal', name: 'Lokta paper journal', price: 650, costPrice: 380, stock: 12, visual: _v),
  Product(id: 'p-rice', name: 'Basmati rice', price: 180, costPrice: 140, stock: 50, unit: 'kg', visual: _v),
  Product(id: 'p-oil', name: 'Mustard oil', price: 320, costPrice: 260, stock: 40, unit: 'l', visual: _v),
];

VoiceField _field(FieldKind kind, {String? unit, num? max, List<VoiceChoice<Object?>> choices = const []}) =>
    VoiceField(id: 'f', kind: kind, label: 'f', question: 'f', unit: unit, max: max, choices: choices, apply: (_) => null);

void main() {
  setUpAll(() => FormTagger.current =
      FormTagger.fromBytes(ByteData.sublistView(File('assets/nlu/form_tagger.bin').readAsBytesSync())));
  final reader = FieldReader(products: _products, metrics: BusinessMetrics(const [], now: DateTime(2026, 12, 19)));
  FieldAnswer? read(FieldKind kind, String said, {String? unit, num? max, List<VoiceChoice<Object?>> choices = const []}) =>
      reader.read(_field(kind, unit: unit, max: max, choices: choices), Heard(said, toBizAbleCommand(said)));

  group('the item', () {
    for (final (said, id) in [
      ('बटुवा', 'p-purse'),
      ('झोला नि', 'p-tote'),
      ('एउटा पस्मिना', 'p-shawl'),
      ('हजुर डायरी', 'p-journal'),
      ('the tote bag', 'p-tote'),
      ('coin purse', 'p-purse'),
      ('um the journal', 'p-journal'),
      ('chamal', 'p-rice'),
      ('tori ko tel', 'p-oil'),
      ('बासमती चामल', 'p-rice'),
    ]) {
      test(said, () => expect(read(FieldKind.product, said)?.product?.id, id));
    }
  });

  group('how many', () {
    for (final (said, unit, want) in [
      ('दुई वटा', 'pcs', 2),
      ('तीन', 'pcs', 3),
      ('एउटा मात्र', 'pcs', 1),
      ('पाँच वटा दिनुहोस्', 'pcs', 5),
      ('बाह्र', 'pcs', 12),
      ('डेढ किलो', 'kg', 1.5),
      ('५०० ग्राम', 'kg', 0.5),
      ('अढाई केजी', 'kg', 2.5),
      ('two pieces', 'pcs', 2),
      ('just one', 'pcs', 1),
      ('make it 4', 'pcs', 4),
      ('ten', 'pcs', 10),
      ('3 liter', 'l', 3),
      ('char wata', 'pcs', 4),
      ('हजुर ६ वटा', 'pcs', 6),
    ]) {
      test(said, () => expect(read(FieldKind.quantity, said, unit: unit)?.number, want));
    }
    test('all, up to the most', () => expect(read(FieldKind.quantity, 'सबै', max: 7)?.number, 7));
    test('none', () => expect(read(FieldKind.quantity, 'कुनै पनि छैन', max: 7)?.number, 0));
  });

  group('rupees', () {
    for (final (said, want, total) in [
      ('५५०', 550, false),
      ('पाँच सय पचास', 550, false),
      ('एउटाको ६०० रुपैयाँ', 600, false),
      ('रु १२००', 1200, false),
      ('जम्मा ११००', 1100, true),
      ('सबैको ३००० पर्‍यो', 3000, true),
      ('550 rupees', 550, false),
      ('rs 720 each', 720, false),
      ('one thousand two hundred', 1200, false),
      ('1500 in total', 1500, true),
      ('eutako 450', 450, false),
      ('um 80', 80, false),
    ]) {
      test(said, () {
        final a = read(FieldKind.money, said);
        expect(a?.number, want);
        expect(a?.total, total);
      });
    }
  });

  group('a mobile number', () {
    for (final said in ['९८४१२३४५६७', '98 41 23 45 67', 'नौ आठ चार एक दुई तीन चार पाँच छ सात', 'nine eight four one two three four five six seven']) {
      test(said, () => expect(read(FieldKind.phone, said)?.text, '9841234567'));
    }
  });

  group('a name', () {
    for (final (said, want) in [('सीता शर्मा', 'सीता शर्मा'), ('उहाँको नाम हरि गुरुङ हो', 'हरि गुरुङ'), ('his name is Ram Thapa', 'Ram Thapa'), ('Maya', 'Maya')]) {
      test(said, () => expect(read(FieldKind.name, said)?.text, want));
    }
  });

  group('a discount', () {
    for (final (said, want, percent) in [
      ('१० प्रतिशत', 10, true),
      ('५० रुपैयाँ छुट', 50, false),
      ('5 percent off', 5, true),
      ('100 rupees off', 100, false),
    ]) {
      test(said, () {
        final a = read(FieldKind.discount, said);
        expect(a?.number, want);
        expect(a?.percent, percent);
      });
    }
  });

  group('a choice', () {
    const units = [
      VoiceChoice<Object?>('pcs', 'Pieces', ['wata', 'gota', 'वटा']),
      VoiceChoice<Object?>('kg', 'Kilograms (kg)', ['kilo', 'keji', 'केजी', 'किलो']),
      VoiceChoice<Object?>('l', 'Litres (l)', ['litre', 'liter', 'लिटर']),
      VoiceChoice<Object?>('job', 'A service, per job', ['job', 'kaam', 'काम']),
    ];
    for (final (said, want) in [('किलो', 'kg'), ('वटा', 'pcs'), ('litres', 'l'), ('it is a service per job', 'job'), ('the first one', 'pcs')]) {
      test(said, () => expect(read(FieldKind.choice, said, choices: units)?.choice, want));
    }
  });

  group('anything else', () {
    for (final (said, yes, product) in [
      ('छैन', false, null),
      ('अरू केही छैन', false, null),
      ('पुग्यो', false, null),
      ("no that's all", false, null),
      ('हो', true, null),
      ('हो एउटा झोला पनि', true, 'p-tote'),
      ('yes two journals', true, 'p-journal'),
      ('दुई केजी चामल', true, 'p-rice'),
    ]) {
      test(said, () {
        final a = read(FieldKind.more, said);
        expect(a?.yes, yes);
        expect(a?.product?.id, product);
      });
    }
  });

  group('words kept as said', () {
    for (final (said, want) in [('ठमेल, काठमाडौं', 'ठमेल, काठमाडौं'), ('Sita Handicrafts', 'Sita Handicrafts'), ('it is wrong size', 'Wrong size')]) {
      test(said, () => expect(read(FieldKind.text, said)?.text, want));
    }
  });

  test('paid by: cash, eSewa or credit', () {
    final sale = SaleFromSpeech(products: _products, metrics: BusinessMetrics(const [], now: DateTime(2026, 12, 19)));
    PaidBy? by(String said) => sale.paidBy(Heard(said, toBizAbleCommand(said)));
    expect(by('नगद'), PaidBy.cash);
    expect(by('ई सेवा'), PaidBy.esewa);
    expect(by('उधारो'), PaidBy.credit);
    expect(by('by esewa'), PaidBy.esewa);
  });
}
