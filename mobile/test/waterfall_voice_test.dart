// Filling a form by voice one field at a time (WaterfallVoice): each field is asked in
// order, the answer goes into that field (and anything more it says into the fields below),
// optional fields can be skipped, and the form is read back and saved on yes.

import 'dart:io';
import 'dart:typed_data';

import 'package:biz_able_mobile/app/speech_input.dart';
import 'package:biz_able_mobile/app/voice_session.dart';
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
  Product(id: 'p-rice', name: 'Basmati rice', price: 180, costPrice: 140, stock: 50, unit: 'kg', visual: _v),
];

/// A conversation with the answers given in order; what the app said is kept.
class ScriptedTalk implements VoiceTalk {
  ScriptedTalk(List<String> answers) : _answers = [...answers];
  final List<String> _answers;
  final asked = <String>[];
  final said = <String>[];

  @override
  VoiceProblem? problem;

  @override
  Future<Heard?> ask(String question) async {
    asked.add(question);
    if (_answers.isEmpty) {
      problem = null; // Stopped.
      return null;
    }
    final a = _answers.removeAt(0);
    return Heard(a, toBizAbleCommand(a));
  }

  @override
  Future<void> say(String text) async => said.add(text);

  @override
  String explainProblem(VoiceProblem problem) => 'problem';
}

class _Line {
  Product? product;
  num quantity = 1;
  num? rate;
}

/// A sale, as the Sell screen asks it: items (product, quantity, price each, anything else),
/// paid by, name, mobile number, discount and a note.
class _SaleForm extends VoiceForm {
  final lines = [_Line()];
  PaidBy paidBy = PaidBy.cash;
  String? name, phone, note;
  num? discount;
  bool discountPercent = false;
  var saved = false;

  @override
  List<VoiceField> fields() => [
        for (final (i, l) in lines.indexed) ...[
          VoiceField(
            id: 'l$i.product',
            kind: FieldKind.product,
            label: 'Item ${i + 1}',
            question: 'What did you sell?',
            group: 'l$i',
            value: () => l.product?.name,
            apply: (a) {
              if (a.product == null) return 'not a product';
              l
                ..product = a.product
                ..rate = a.product!.price;
              return null;
            },
          ),
          if (l.product != null) ...[
            VoiceField(
              id: 'l$i.qty',
              kind: FieldKind.quantity,
              label: 'Quantity of ${l.product!.name}',
              question: 'How many?',
              group: 'l$i',
              slot: VoiceSlot.quantity,
              unit: l.product!.unit,
              aliases: [l.product!.name],
              value: () => '${l.quantity}',
              apply: (a) {
                if (a.number! > l.product!.stock) return 'Only ${l.product!.stock} in stock.';
                l.quantity = a.number!;
                return null;
              },
            ),
            VoiceField(
              id: 'l$i.rate',
              kind: FieldKind.money,
              label: 'Price of ${l.product!.name}',
              question: 'Price of one?',
              group: 'l$i',
              slot: VoiceSlot.rate,
              aliases: [l.product!.name],
              value: () => l.rate == null ? null : '${l.rate} rupees',
              apply: (a) {
                l.rate = a.total ? a.number! / l.quantity : a.number!;
                return null;
              },
            ),
            if (i == lines.length - 1)
              VoiceField(
                id: 'l$i.more',
                kind: FieldKind.more,
                label: 'More',
                question: 'Anything else?',
                apply: (a) {
                  if (a.yes == true) lines.add(_Line());
                  return null;
                },
              ),
          ],
        ],
        VoiceField(
          id: 'paid',
          kind: FieldKind.choice,
          label: 'Paid by',
          question: 'Cash, eSewa or credit?',
          slot: VoiceSlot.paidBy,
          aliases: const ['payment', 'esewa', 'cash'],
          choices: const [VoiceChoice(PaidBy.cash, 'Cash'), VoiceChoice(PaidBy.esewa, 'eSewa'), VoiceChoice(PaidBy.credit, 'On credit')],
          match: (h) => _reader.sale.paidBy(h),
          value: () => paidBy.name,
          apply: (a) {
            paidBy = a.choice! as PaidBy;
            return null;
          },
        ),
        VoiceField(
          id: 'name',
          kind: FieldKind.name,
          label: 'Customer name',
          question: 'Customer name?',
          slot: VoiceSlot.name,
          optional: paidBy == PaidBy.cash,
          value: () => name,
          apply: (a) {
            name = a.text;
            return null;
          },
        ),
        VoiceField(
          id: 'phone',
          kind: FieldKind.phone,
          label: 'Mobile number',
          question: 'Mobile number?',
          slot: VoiceSlot.phone,
          optional: paidBy != PaidBy.esewa,
          value: () => phone,
          apply: (a) {
            phone = a.text;
            return null;
          },
        ),
        VoiceField(
          id: 'discount',
          kind: FieldKind.discount,
          label: 'Discount',
          question: 'Any discount?',
          slot: VoiceSlot.discount,
          optional: true,
          value: () => discount == null ? null : '$discount${discountPercent ? '%' : ' rupees'}',
          apply: (a) {
            discount = a.number;
            discountPercent = a.percent;
            return null;
          },
        ),
        VoiceField(
          id: 'note',
          kind: FieldKind.text,
          label: 'Note',
          question: 'Any note?',
          optional: true,
          value: () => note,
          apply: (a) {
            note = a.text;
            return null;
          },
        ),
      ];

  @override
  Future<Set<String>> addItems(List<SpokenItem> items) async {
    final filled = <String>{};
    for (final item in items) {
      final i = lines.last.product == null ? lines.length - 1 : lines.length;
      if (i == lines.length) lines.add(_Line());
      final p = _products.firstWhere((p) => p.id == item.productId);
      lines[i]
        ..product = p
        ..rate = item.rate ?? p.price
        ..quantity = item.quantity ?? 1;
      filled.add('l$i.product');
      if (item.quantity != null) filled.add('l$i.qty');
      if (item.rate != null) filled.add('l$i.rate');
    }
    return filled;
  }

  @override
  Future<bool> save() async => saved = true;
}

final _reader = FieldReader(products: _products, metrics: BusinessMetrics(const [], now: DateTime(2026, 12, 19)));

Future<(_SaleForm, ScriptedTalk)> _run(List<String> answers, {String? first}) async {
  final form = _SaleForm();
  final talk = ScriptedTalk(answers);
  await WaterfallVoice(talk: talk, reader: _reader, form: form, running: () => true)
      .run(first: first == null ? null : Heard(first, toBizAbleCommand(first)));
  return (form, talk);
}

void main() {
  setUpAll(() => FormTagger.current =
      FormTagger.fromBytes(ByteData.sublistView(File('assets/nlu/form_tagger.bin').readAsBytesSync())));

  test('asks each field in turn, in Nepali, and saves on yes', () async {
    final (form, talk) = await _run([
      'बटुवा', // item
      'दुई वटा', // how many
      'हो', // price: keep 550
      'छैन', // anything else
      'ई सेवा', // paid by
      'सीता शर्मा', // name
      '९८४१२३४५६७', // mobile
      'पर्दैन', // discount: skip
      'स्किप', // note: skip
      'हो', // read back: save
    ]);
    expect(form.lines.single.product?.id, 'p-purse');
    expect(form.lines.single.quantity, 2);
    expect(form.lines.single.rate, 550);
    expect(form.paidBy, PaidBy.esewa);
    expect(form.name, 'सीता शर्मा');
    expect(form.phone, '9841234567');
    expect(form.discount, isNull);
    expect(form.saved, isTrue, reason: talk.asked.join('\n'));
    // How to cancel is said once, before the first question.
    expect(talk.asked.first, 'To stop at any time, say cancel. What did you sell?');
  });

  test('English, two items one after the other, a price said, a percent off', () async {
    final (form, talk) = await _run([
      'the tote bag',
      'three',
      '750 rupees',
      'yes a pashmina shawl', // anything else: names the next item ("a": one, not asked)
      'yes', // keep 4500
      'no', // nothing else
      'cash',
      'skip', // name (optional for cash)
      'no', // phone
      '10 percent',
      'no',
      'yes',
    ]);
    expect([for (final l in form.lines) l.product?.id], ['p-tote', 'p-shawl'], reason: talk.asked.join('\n'));
    expect(form.lines[0].quantity, 3);
    expect(form.lines[0].rate, 750);
    expect(form.lines[1].rate, 4500);
    expect(form.lines[1].quantity, 1);
    expect(form.discount, 10);
    expect(form.discountPercent, isTrue);
    expect(form.saved, isTrue);
  });

  test('one answer that says more fills the fields below it, which are not asked', () async {
    final (form, talk) = await _run(
      [
        'no', // anything else
        'no', 'no', 'no', // phone, discount, note
        'yes',
      ],
      first: 'दुई वटा बटुवा ६०० मा नगदमा हरि गुरुङ',
    );
    expect(form.lines.length, 1, reason: talk.asked.join('\n'));
    final line = form.lines.single;
    expect(line.product?.id, 'p-purse');
    expect(line.quantity, 2);
    expect(line.rate, 600);
    expect(form.paidBy, PaidBy.cash);
    expect(form.name, 'हरि गुरुङ');
    expect(talk.asked.any((q) => q.startsWith('How many?')), isFalse, reason: talk.asked.join('\n'));
    expect(talk.asked.any((q) => q.startsWith('Cash, eSewa or credit?')), isFalse);
    expect(form.saved, isTrue);
  });

  test('a total for all of them is divided by the quantity; kilos in grams', () async {
    final (form, _) = await _run([
      'chamal',
      '500 gram',
      'jamma 90', // for all
      'no', 'cash', 'skip', 'skip', 'skip', 'skip', 'yes',
    ]);
    expect(form.lines.single.quantity, 0.5);
    expect(form.lines.single.rate, 180);
    expect(form.saved, isTrue);
  });

  test('more than is in stock is said, and asked again', () async {
    final (form, talk) = await _run(['shawl', '10', '2', 'yes', 'no', 'cash', 'skip', 'skip', 'skip', 'skip', 'yes']);
    expect(talk.asked.any((q) => q.startsWith('Only 6 in stock.')), isTrue, reason: talk.asked.join('\n'));
    expect(form.lines.single.quantity, 2);
  });

  test('at the read back a field is changed by naming it with the new value', () async {
    final (form, talk) = await _run([
      'batuwa', '2', 'yes', 'no', 'cash', 'skip', 'skip', 'skip', 'skip',
      'batuwa ko dar 500', // change
      'yes',
    ]);
    expect(form.lines.single.rate, 500, reason: talk.asked.join('\n'));
    expect(form.saved, isTrue);
  });

  test('changing the payment to eSewa at the read back asks for the mobile number', () async {
    final (form, talk) = await _run([
      'batuwa', '1', 'yes', 'no', 'cash', 'Ram', 'skip', 'skip', 'skip',
      'payment esewa',
      '9812345678', // now needed
      'yes',
    ]);
    expect(form.paidBy, PaidBy.esewa, reason: talk.asked.join('\n'));
    expect(form.phone, '9812345678');
    expect(form.saved, isTrue);
  });

  test('"back" goes to the question before', () async {
    final (form, talk) = await _run(['batuwa', '3', 'back', '4', 'yes', 'no', 'cash', 'skip', 'skip', 'skip', 'skip', 'yes']);
    expect(form.lines.single.quantity, 4, reason: talk.asked.join('\n'));
  });

  test('not understood twice: left for the screen, and the rest goes on', () async {
    final (form, talk) = await _run(['batuwa', 'umm', 'hmm', 'yes', 'no', 'cash', 'skip', 'skip', 'skip', 'skip', 'yes']);
    expect(talk.asked.any((q) => q.contains('for you to fill in on screen')), isTrue, reason: talk.asked.join('\n'));
    expect(form.saved, isTrue);
  });

  // The answers before the read back, for a purse sold for cash.
  const toReadBack = ['batuwa', '2', 'yes', 'no', 'cash', 'skip', 'skip', 'skip', 'skip'];

  test('"something needs changing" at the read back asks what, then changes it', () async {
    final (form, talk) = await _run([
      ...toReadBack,
      'केही चेन्ज गर्नु पर्छ', // something to change
      'दर', // the price
      '६५०',
      'हुन्छ',
    ]);
    expect(talk.asked, contains(startsWith('What should I change?')), reason: talk.asked.join('\n'));
    expect(form.lines.single.rate, 650, reason: talk.asked.join('\n'));
    expect(form.saved, isTrue);
  });

  for (final notOk in ['ठिक छैन', 'मिलेन', 'गलत छ', 'बदल्नु पर्छ', 'it is wrong', 'I need to change something']) {
    test('"$notOk" at the read back is never a yes', () async {
      final (form, talk) = await _run([...toReadBack, notOk]);
      expect(form.saved, isFalse, reason: talk.asked.join('\n'));
      expect(talk.asked.last, startsWith('What should I change?'));
    });
  }

  for (final yes in ['हुन्छ', 'हुन्छ।', 'हो', 'हजुर', 'ठिक छ', 'ओके', 'सेभ गर्नुहोस्', 'okay', 'Oh.']) {
    test('"$yes" at the read back saves', () async {
      final (form, talk) = await _run([...toReadBack, yes]);
      expect(form.saved, isTrue, reason: talk.asked.join('\n'));
    });
  }

  for (final cancel in ['खारेज गर्नुहोस्', 'यो खारेज गर्नुहोस्', 'खारिज गर्नुस्', 'रद्द गर्नुहोस्', 'abort', 'cancel it', 'रोक्नुहोस्']) {
    test('"$cancel" in the middle of the form stops it, nothing saved', () async {
      final (form, talk) = await _run(['batuwa', cancel, '5', 'no', 'cash']);
      expect(form.saved, isFalse);
      expect(form.lines.single.quantity, 1, reason: 'nothing asked after the cancel');
      expect(talk.said.last, 'Okay, cancelled. Nothing was saved; what is filled in stays on screen.');
    });

    test('"$cancel" at the read back stops it, nothing saved', () async {
      final (form, talk) = await _run([...toReadBack, cancel]);
      expect(form.saved, isFalse, reason: talk.asked.join('\n'));
      expect(talk.said.last, 'Okay, cancelled. Nothing was saved; what is filled in stays on screen.');
    });
  }

  test('cancel while asked which of two products it was', () async {
    final (form, talk) = await _run(['bag', 'खारेज गर्नुहोस्', 'cash']);
    expect(form.saved, isFalse);
    expect(talk.said.last, 'Okay, cancelled. Nothing was saved; what is filled in stays on screen.');
  });
}
