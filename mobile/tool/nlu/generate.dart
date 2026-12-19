// Makes the sentences BizAble's form model learns from: what a shopkeeper says to the
// Sell screen and the Assistant, in Nepali (as the speech models write it, in
// Devanagari), in English and in romanized Nepali, with every word marked.
//
//   dart run tool/nlu/generate.dart <out.jsonl> <count> [seed]
//
// Each sentence is built from pieces (an item, a quantity, a rate, cash or eSewa...), and
// each piece is romanized as the app does it ([toRomanTranscript]), so the marks line up
// with the words the model will see on the phone. A sentence where they can't be lined
// up for certain is left out.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:biz_able_mobile/features/assistant/speech_bridge.dart';
import 'package:biz_able_mobile/features/invoices/form_tagger.dart';

late Random rnd;

T pick<T>(List<T> xs) => xs[rnd.nextInt(xs.length)];
bool chance(double p) => rnd.nextDouble() < p;

/// A piece of a sentence and what it is.
class Seg {
  Seg(this.text, [this.label = 'O']);
  final String text;
  final String label;
}

/// Styles: Nepali in Devanagari, English, romanized Nepali, Nepali with English words.
enum Style { ne, en, rn, mix }

Style style() {
  final r = rnd.nextDouble();
  return r < 0.42 ? Style.ne : r < 0.67 ? Style.en : r < 0.82 ? Style.rn : Style.mix;
}

bool dev(Style s) => s == Style.ne || s == Style.mix;

// ---- Products ----

class Good {
  const Good(this.name, this.ne, this.rn);
  final String name;
  final List<String> ne;
  final List<String> rn;
}

const goods = [
  Good('Woven coin purse', ['बटुवा', 'पर्स'], ['batuwa', 'purse']),
  Good('Dhaka tote bag', ['झोला', 'ढाका झोला'], ['jhola', 'dhaka jhola']),
  Good('Felt laptop sleeve', ['ल्यापटप कभर'], ['laptop cover', 'sleeve']),
  Good('Lokta paper journal', ['डायरी', 'लोक्ता कापी'], ['diary', 'journal']),
  Good('Pashmina shawl', ['पस्मिना', 'सल'], ['pashmina', 'shawl']),
  Good('Dhaka topi', ['टोपी', 'ढाका टोपी'], ['topi', 'dhaka topi']),
  Good('Singing bowl', ['सिङ्गिङ बोल'], ['singing bowl', 'bowl']),
  Good('Basmati rice', ['चामल', 'बासमती चामल'], ['chamal', 'basmati']),
  Good('Mustard oil', ['तेल', 'तोरीको तेल'], ['tel', 'tori tel']),
  Good('Sugar', ['चिनी'], ['chini', 'sugar']),
  Good('Salt', ['नुन'], ['nun', 'salt']),
  Good('Wai Wai noodles', ['वाइवाइ', 'चाउचाउ'], ['waiwai', 'chauchau', 'wai wai']),
  Good('Red lentil', ['दाल', 'मसुरो दाल'], ['dal', 'masuro dal']),
  Good('Tea leaves', ['चिया', 'चिया पत्ती'], ['chiya', 'chiya patti']),
  Good('Milk', ['दूध'], ['dudh', 'milk']),
  Good('Eggs', ['अण्डा', 'फुल'], ['anda', 'egg']),
  Good('Biscuit', ['बिस्कुट'], ['biskut', 'biscuit']),
  Good('Bathing soap', ['साबुन'], ['sabun', 'soap']),
  Good('Wheat flour', ['पिठो', 'आटा'], ['pitho', 'aata']),
  Good('Chiura', ['चिउरा'], ['chiura']),
  Good('Ghee', ['घ्यू'], ['ghiu', 'ghee']),
  Good('Honey', ['मह'], ['maha', 'honey']),
  Good('Cotton kurta', ['कुर्ता'], ['kurta']),
  Good('Silk saree', ['सारी'], ['saree', 'sari']),
  Good('Leather shoes', ['जुत्ता'], ['jutta', 'shoes']),
  Good('Wool socks', ['मोजा'], ['moja', 'socks']),
  Good('Notebook', ['कापी'], ['kapi', 'notebook']),
  Good('Ball pen', ['कलम'], ['kalam', 'pen']),
  Good('Pencil', ['सिसाकलम'], ['sisakalam', 'pencil']),
  Good('Mineral water', ['मिनरल वाटर'], ['mineral water', 'water bottle']),
  Good('Coca cola', ['कोक'], ['coke', 'cola']),
  Good('Recharge card', ['रिचार्ज कार्ड'], ['recharge card']),
  Good('Cement bag', ['सिमेन्ट'], ['cement']),
  Good('Thangka painting', ['थाङ्का'], ['thangka']),
  Good('Prayer flags', ['लुङदार'], ['lungdar', 'prayer flag']),
  Good('Incense sticks', ['धूप'], ['dhup', 'agarbatti']),
  Good('Hemp backpack', ['ब्याग'], ['backpack', 'bag']),
  Good('Khukuri knife', ['खुकुरी'], ['khukuri']),
  Good('Cooking gas', ['ग्यास'], ['gas', 'gyas']),
  Good('Potato', ['आलु'], ['aalu', 'alu']),
  Good('Onion', ['प्याज'], ['pyaj', 'onion']),
  Good('Tomato', ['गोलभेडा'], ['golbheda', 'tomato']),
  Good('Chicken', ['कुखुराको मासु', 'चिकेन'], ['kukhura', 'chicken']),
  Good('Bread', ['पाउरोटी'], ['pauroti', 'bread']),
  Good('Phone charger', ['चार्जर'], ['charger']),
  Good('Umbrella', ['छाता'], ['chhata', 'umbrella']),
  Good('Felt ball garland', ['माला'], ['mala', 'garland']),
  Good('Copper water bottle', ['तामाको बोतल'], ['tamako bottle', 'copper bottle']),
  Good('Yak cheese', ['छुर्पी'], ['chhurpi', 'cheese']),
  Good('Momo', ['मम'], ['momo']),
];

/// How the item is said in [s]: its Nepali word, its English name or part of it.
String mention(Good g, Style s) {
  final words = g.name.toLowerCase().split(' ');
  String english() {
    final r = rnd.nextDouble();
    var e = r < 0.35 ? g.name.toLowerCase() : r < 0.75 ? words.last : words.sublist(max(0, words.length - 2)).join(' ');
    if (chance(0.2) && !e.endsWith('s')) e = '${e}s';
    return e;
  }

  switch (s) {
    case Style.ne:
      return chance(0.85) ? pick(g.ne) : english();
    case Style.mix:
      return chance(0.4) ? pick(g.ne) : english();
    case Style.rn:
      return chance(0.7) ? pick(g.rn) : english();
    case Style.en:
      return chance(0.85) ? english() : pick(g.rn);
  }
}

// ---- Numbers ----

const neSmall = {
  1: 'एक', 2: 'दुई', 3: 'तीन', 4: 'चार', 5: 'पाँच', 6: 'छ', 7: 'सात', 8: 'आठ', 9: 'नौ', 10: 'दस',
  11: 'एघार', 12: 'बाह्र', 13: 'तेह्र', 14: 'चौध', 15: 'पन्ध्र', 16: 'सोह्र', 17: 'सत्र', 18: 'अठार',
  19: 'उन्नाइस', 20: 'बीस', 25: 'पच्चीस', 30: 'तीस', 40: 'चालीस', 45: 'पैँतालीस', 50: 'पचास', 60: 'साठी',
  70: 'सत्तरी', 75: 'पचहत्तर', 80: 'असी', 90: 'नब्बे',
};
const enOnes = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven',
  'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen'];
const enTens = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];
const rnSmall = {1: 'ek', 2: 'dui', 3: 'tin', 4: 'char', 5: 'panch', 7: 'saat', 8: 'aath', 9: 'nau', 10: 'das',
  20: 'bis', 25: 'pachchis', 50: 'pachas'};
const devDigits = '०१२३४५६७८९';

String devDigitsOf(String s) => s.split('').map((c) => RegExp(r'\d').hasMatch(c) ? devDigits[int.parse(c)] : c).join();

String fmt(num n) => n == n.roundToDouble() ? '${n.round()}' : '$n';

String? neWords(num n) {
  if (n is double && n != n.roundToDouble()) {
    if (n == 0.5) return 'आधा';
    if (n == 1.5) return 'डेढ';
    if (n == 2.5) return 'अढाई';
    final whole = n.floor();
    if (n - whole == 0.5 && neSmall.containsKey(whole)) return 'साढे ${neSmall[whole]}';
    return null;
  }
  final i = n.round();
  if (neSmall.containsKey(i)) return neSmall[i];
  if (i % 100 == 0 && i < 10000) {
    final h = i ~/ 100;
    if (h % 10 == 0 && neSmall.containsKey(h ~/ 10)) return '${neSmall[h ~/ 10]} हजार';
    if (neSmall.containsKey(h)) return '${neSmall[h]} सय';
    final th = h ~/ 10, rest = h % 10;
    if (neSmall.containsKey(th) && neSmall.containsKey(rest)) return '${neSmall[th]} हजार ${neSmall[rest]} सय';
  }
  if (i > 100 && i < 1000 && neSmall.containsKey(i ~/ 100) && neSmall.containsKey(i % 100)) {
    return '${neSmall[i ~/ 100]} सय ${neSmall[i % 100]}';
  }
  return null;
}

String? enWords(num n) {
  if (n != n.roundToDouble()) return n == 0.5 ? 'half' : n == 1.5 ? 'one and a half' : null;
  final i = n.round();
  String under100(int x) => x < 20 ? enOnes[x] : '${enTens[x ~/ 10]}${x % 10 == 0 ? '' : ' ${enOnes[x % 10]}'}';
  if (i < 100) return under100(i);
  if (i < 1000) return '${enOnes[i ~/ 100]} hundred${i % 100 == 0 ? '' : ' ${under100(i % 100)}'}';
  if (i < 100000 && i % 100 == 0) {
    final th = i ~/ 1000, h = (i % 1000) ~/ 100;
    if (th >= 20) return null;
    return '${enOnes[th]} thousand${h == 0 ? '' : ' ${enOnes[h]} hundred'}';
  }
  return null;
}

String? rnWords(num n) {
  if (n != n.roundToDouble()) return n == 1.5 ? 'dedh' : n == 0.5 ? 'aadha' : null;
  final i = n.round();
  if (rnSmall.containsKey(i)) return rnSmall[i];
  if (i % 100 == 0 && i < 1000 && rnSmall.containsKey(i ~/ 100)) return '${rnSmall[i ~/ 100]} saya';
  if (i % 1000 == 0 && rnSmall.containsKey(i ~/ 1000)) return '${rnSmall[i ~/ 1000]} hajar';
  if (i % 100 == 0) return '${i ~/ 100} saya';
  return null;
}

/// [n] as it might be said in [s].
String number(num n, Style s) {
  final r = rnd.nextDouble();
  switch (s) {
    case Style.ne:
    case Style.mix:
      if (r < 0.45) return neWords(n) ?? devDigitsOf(fmt(n));
      if (r < 0.85 || s == Style.ne) return devDigitsOf(fmt(n));
      return fmt(n);
    case Style.en:
      return r < 0.35 ? (enWords(n) ?? fmt(n)) : fmt(n);
    case Style.rn:
      return r < 0.3 ? (rnWords(n) ?? fmt(n)) : fmt(n);
  }
}

num quantity() {
  final r = rnd.nextDouble();
  if (r < 0.55) return 1 + rnd.nextInt(5);
  if (r < 0.8) return 1 + rnd.nextInt(12);
  if (r < 0.9) return pick([0.5, 1.5, 2.5, 3.5]);
  return pick([15, 20, 24, 25, 30, 50, 100]);
}

num price() {
  final r = rnd.nextDouble();
  if (r < 0.3) return (1 + rnd.nextInt(20)) * 10;
  if (r < 0.7) return (1 + rnd.nextInt(40)) * 50;
  if (r < 0.9) return (1 + rnd.nextInt(30)) * 100 + pick([0, 0, 50]);
  return 5 + rnd.nextInt(300);
}

// ---- Words ----

const unitsNe = {'pcs': ['वटा', 'ओटा', 'गोटा', 'थान', 'पिस'], 'kg': ['केजी', 'किलो'], 'l': ['लिटर'],
  'packet': ['प्याकेट', 'पोका'], 'dozen': ['दर्जन'], 'g': ['ग्राम'], 'bottle': ['बोतल']};
const unitsEn = {'pcs': ['pcs', 'pieces', 'piece'], 'kg': ['kg', 'kilo', 'kilos'], 'l': ['litre', 'liters', 'l'],
  'packet': ['packets', 'packet'], 'dozen': ['dozen'], 'g': ['grams', 'gram'], 'bottle': ['bottles', 'bottle'],
  'box': ['boxes', 'box']};
const unitsRn = {'pcs': ['wata', 'ota', 'gota', 'pcs'], 'kg': ['kg', 'kilo'], 'l': ['liter'], 'packet': ['packet', 'poka'],
  'dozen': ['dozen', 'darjan'], 'g': ['gram'], 'bottle': ['botal']};

String unitWord(String u, Style s) {
  final table = dev(s) ? unitsNe : s == Style.en ? unitsEn : unitsRn;
  return pick(table[u] ?? table['pcs']!);
}

String unitFor(num q) => q != q.roundToDouble() ? pick(['kg', 'l', 'kg']) : chance(0.75) ? 'pcs' : pick(unitsEn.keys.toList());

/// A phrase with `{n}` where the number goes: the number gets [label], the rest O.
List<Seg> phrase(String template, String label, num n, Style s) {
  final parts = template.split('{n}');
  return [
    if (parts[0].trim().isNotEmpty) Seg(parts[0].trim()),
    Seg(number(n, s), label),
    if (parts.length > 1 && parts[1].trim().isNotEmpty) Seg(parts[1].trim()),
  ];
}

/// A phrase with `[...]` around the words that get [label]. An ending written on with no
/// space ("[N]को लागि", "[N]ले") is part of that word, as it is said: "सीताले".
List<Seg> marked(String template, String label) {
  final out = <Seg>[];
  for (final m in RegExp(r'\[([^\]]+)\]([^\s\[]*)|([^\[]+)').allMatches(template)) {
    if (m.group(1) != null) {
      out.add(Seg('${m.group(1)!.trim()}${m.group(2)}', label));
    } else if (m.group(3)!.trim().isNotEmpty) {
      out.add(Seg(m.group(3)!.trim()));
    }
  }
  return out;
}

/// [parts] of a template, with an ending written on to a name with no space ("[N]ले") moved
/// into the name's part: "[N]ले {n} तिरिन्" is ["[N]ले", "{n}", " तिरिन्"].
List<String> glued(List<String> parts) {
  final out = <String>[];
  for (var i = 0; i < parts.length; i++) {
    final p = parts[i];
    if (p == '[N]' && i + 1 < parts.length && RegExp(r'^[^\s\[{]').hasMatch(parts[i + 1])) {
      final m = RegExp(r'^\S+').firstMatch(parts[i + 1])!;
      out.add('[N]${m.group(0)}');
      parts[i + 1] = parts[i + 1].substring(m.end);
      continue;
    }
    out.add(p);
  }
  return out;
}

List<Seg> rate(num each, num qty, Style s) {
  final r = rnd.nextDouble();
  if (r < 0.5) {
    final t = dev(s)
        ? pick(['दर {n}', '{n} को दर', '{n} रुपैयाँ दरले', 'एउटाको {n}', 'एउटाको {n} रुपैयाँ', 'प्रति गोटा {n}', '{n} रुपैयाँ प्रति गोटा',
            'गोटाको {n}', 'दर {n} रुपैयाँ', 'प्रति पिस {n}', '{n} रुपैयाँको दरले', 'रेट {n}'])
        : s == Style.en
            ? pick(['at {n}', '{n} each', '@ {n}', 'rate {n}', '{n} rupees each', 'for {n} each', '{n} per piece', 'at rs {n}',
                '{n} a piece', 'price {n}', 'at {n} rupees each', '{n} rs each'])
            : pick(['dar {n}', '{n} ko dar', 'eutako {n}', 'prati gota {n}', '{n} rs dar le', 'rate {n}', '{n} each']);
    return phrase(t, 'RATE', each, s);
  }
  if (r < 0.8) {
    final t = dev(s)
        ? pick(['जम्मा {n}', '{n} रुपैयाँमा', '{n} मा', 'जम्मा {n} रुपैयाँ', 'सबै गरेर {n}', '{n} रुपैयाँ जम्मा', 'टोटल {n}'])
        : s == Style.en
            ? pick(['for {n}', 'total {n}', 'for {n} in total', 'for {n} rupees', 'for rs {n} total', 'altogether {n}'])
            : pick(['jamma {n}', '{n} ma', '{n} rs ma', 'sabai garera {n}', 'total {n}']);
    return phrase(t, 'TOTAL', each * qty, s);
  }
  final t = dev(s) ? pick(['{n} रुपैयाँ', 'रु {n}', '{n} रुपियाँ']) : s == Style.en ? pick(['{n} rupees', 'rs {n}', '{n} rs']) : pick(['{n} rs', '{n} rupaiya']);
  return phrase(t, 'MONEY', chance(0.5) ? each : each * qty, s);
}

/// "उधारो", "on credit", "khata ma": the customer pays later.
List<Seg> credit(Style s) => marked(
    dev(s)
        ? pick(['[उधारो]', '[उधारो] मा', '[उधारोमा]', '[उधार]', '[पछि दिने] गरी', '[खातामा] लेख्नुहोस्', '[बाँकी] राख्नुहोस्', '[क्रेडिट] मा',
            '[उधारो] दिएँ', '[उधारो] लेख', '[उधारो] राख्नुहोस्'])
        : s == Style.en
            ? pick(['on [credit]', '[credit]', 'on [account]', 'pay [later]', 'put it on [credit]', 'on [udharo]', 'on [credit] please'])
            : pick(['[udharo]', '[udharo] ma', '[credit] ma', '[khata] ma', '[pachhi dine]', '[udharo] lekha']),
    'CREDIT');

List<Seg> payment(Style s, {bool? esewa}) {
  if (esewa == null && chance(0.2)) return credit(s);
  esewa ??= chance(0.6);
  if (esewa) {
    if (dev(s)) {
      return [
        ...marked(pick(['[इसेवाबाट]', '[ई-सेवाबाट]', '[ई सेवा] बाट', '[इ-सेवा] मार्फत', '[ईसेवा]', '[इसेबा] बाट', '[अनलाइन]',
            '[क्यूआर] बाट', '[ई सेवा]', '[इसेवा] मा', '[इ सेवा] बाट', '[e-sewa] बाट', '[esewa] बाट', '[इसेवा] बाट तिर्यो']), 'ESEWA'),
      ];
    }
    if (s == Style.en) {
      return marked(pick(['by [esewa]', 'via [e-sewa]', 'through [esewa]', 'paid by [esewa]', 'on [esewa]', '[esewa]', 'by [e sewa]',
          'paid [online]', 'with [esewa qr]', 'by [e-sewa]']), 'ESEWA');
    }
    return marked(pick(['[esewa] bata', '[e-sewa] ma', '[isewa] bata', '[e sewa] le', '[esewa]', '[i sewa] bata']), 'ESEWA');
  }
  if (dev(s)) return marked(pick(['[नगद]', '[नगदमा]', '[नगद] मा', '[क्यास]', '[हातमा]', '[नगदै]', '[क्यास] मा', '[नगद] दियो']), 'CASH');
  if (s == Style.en) return marked(pick(['[cash]', 'in [cash]', 'by [cash]', 'paid in [cash]', '[cash] payment']), 'CASH');
  return marked(pick(['[nagad]', '[nagad] ma', '[cash]', '[cash] ma', '[nagadma]']), 'CASH');
}

List<Seg> discount(Style s) {
  if (chance(0.5)) {
    final n = pick([2, 3, 5, 5, 10, 10, 12, 15, 20, 25, 30, 50]);
    final t = dev(s)
        ? pick(['{n} प्रतिशत छुट', 'छुट {n} प्रतिशत', '{n}% छुट', '{n} प्रतिशत छुट दिनुहोस्', '{n} प्रतिशत घटाउनुहोस्', '{n} प्रतिशत कम गर्नुहोस्',
            '{n} प्रतिशत डिस्काउन्ट', '{n} पर्सेन्ट छुट'])
        : s == Style.en
            ? pick(['{n} percent discount', '{n}% off', 'discount {n} percent', 'give {n} percent discount', '{n} percent off',
                'with {n}% discount', 'discount of {n} percent'])
            : pick(['{n} pratishat chhut', 'chhut {n} pratishat', '{n} percent chhut', '{n}% chhut']);
    return phrase(t, 'DPCT', n, s);
  }
  final n = pick([5, 10, 20, 25, 30, 50, 50, 60, 100, 100, 150, 200, 500]);
  final t = dev(s)
      ? pick(['छुट {n} रुपैयाँ', '{n} रुपैयाँ छुट', '{n} रुपे छुट दिनुस्', '{n} रुपैयाँ कम गर्नुहोस्', '{n} रुपैयाँ घटाउनुहोस्',
          '{n} रुपैयाँ डिस्काउन्ट', '{n} रुपैयाँ छुट दिनुहोस्', 'छुट {n}'])
      : s == Style.en
          ? pick(['{n} rupees discount', '{n} rs off', 'discount of {n}', 'discount {n} rupees', '{n} rupees off', 'minus {n}',
              'less {n} rupees', '{n} rupee discount'])
          : pick(['{n} rs chhut', 'chhut {n}', '{n} rupe chhut', '{n} rupaiya kam garnu', 'chhut {n} rupaiya']);
  return phrase(t, 'DRS', n, s);
}

const namesNe = ['हरि गुरुङ', 'सीता शर्मा', 'राम थापा', 'गीता केसी', 'मीना तामाङ', 'प्रकाश श्रेष्ठ', 'सुनिता राई', 'बिकास लिम्बु',
  'अनिता मगर', 'दीपक अधिकारी', 'कमला पौडेल', 'सुरेश यादव', 'रमेश', 'सीता', 'हरि', 'पूजा', 'विष्णु भट्टराई', 'लक्ष्मी कार्की',
  'नविन', 'सन्तोष घिमिरे', 'राजेश हमाल', 'सरिता', 'उषा', 'मनोज', 'आशा गुरुङ', 'कृष्ण बहादुर', 'सबिना', 'दिलिप'];
const namesEn = ['Hari Gurung', 'Sita Sharma', 'Ram Thapa', 'Gita KC', 'Mina Tamang', 'Prakash Shrestha', 'Sunita Rai',
  'Bikash Limbu', 'Anita Magar', 'Deepak Adhikari', 'Kamala Poudel', 'Suresh Yadav', 'Ramesh', 'Sita', 'Hari', 'Puja',
  'John', 'Maya', 'Rojina', 'Sanjay', 'Nabin Karki', 'Asha', 'Krishna'];

String personName(Style s) => dev(s) ? (chance(0.9) ? pick(namesNe) : pick(namesEn)) : pick(namesEn);

/// First names alone, as a shopkeeper says a regular customer's: "सीताले ३०० तिरिन्".
const firstNe = ['सीता', 'हरि', 'राम', 'गीता', 'मीना', 'श्याम', 'गोपाल', 'बिमला', 'राधा', 'शान्ति', 'कुमार', 'अर्जुन', 'सुमन',
  'दुर्गा', 'गणेश', 'मोहन', 'पार्वती', 'सरस्वती', 'बिनोद', 'रबिन', 'निर्मला', 'अमृत', 'बसन्त', 'तारा', 'इन्द्र', 'गंगा', 'केशव',
  'माया', 'रिता', 'सुशीला', 'कमला', 'प्रकाश', 'सुनिता', 'दीपक', 'अनिता', 'सुरेश', 'रमेश', 'पूजा', 'लक्ष्मी', 'नविन', 'सरिता',
  'उषा', 'मनोज', 'आशा', 'सबिना', 'दिलिप', 'बिष्णु', 'कृष्ण', 'सन्तोष', 'राजेश', 'भीम', 'नारायण', 'सागर', 'अञ्जु'];
const firstEn = ['Sita', 'Hari', 'Ram', 'Gita', 'Mina', 'Shyam', 'Gopal', 'Bimala', 'Radha', 'Shanti', 'Kumar', 'Arjun', 'Suman',
  'Durga', 'Ganesh', 'Mohan', 'Parbati', 'Binod', 'Rabin', 'Nirmala', 'Amrit', 'Basanta', 'Tara', 'Indra', 'Ganga', 'Keshav',
  'Maya', 'Rita', 'Sushila', 'Kamala', 'Prakash', 'Sunita', 'Deepak', 'Anita', 'Suresh', 'Ramesh', 'Puja', 'Laxmi', 'Nabin'];

/// A customer, by full name or (half the time) the first name alone.
String customerName(Style s) =>
    chance(0.5) ? personName(s) : (dev(s) ? (chance(0.9) ? pick(firstNe) : pick(firstEn)) : pick(firstEn));

List<Seg> nameInPassing(Style s) {
  final n = personName(s);
  final t = dev(s)
      ? pick(['ग्राहक [N]', '[N]को लागि', '[N] को लागि', 'ग्राहकको नाम [N]', '[N]लाई', '[N] लाई', 'ग्राहक [N] हुनुहुन्छ'])
      : s == Style.en
          ? pick(['customer [N]', 'for [N]', 'to [N]', 'customer name [N]', 'customer is [N]', 'bill to [N]', 'for customer [N]'])
          : pick(['grahak [N]', '[N] ko lagi', '[N] lai', 'customer [N]']);
  return marked(t.replaceAll('N', n), 'NAME');
}

List<Seg> nameAnswer(Style s) {
  final n = personName(s);
  final t = dev(s)
      ? pick(['[N]', '[N]', '[N] हो', 'उहाँको नाम [N] हो', 'नाम [N]', '[N] भन्ने', 'ग्राहकको नाम [N]', '[N] हुनुहुन्छ'])
      : s == Style.en
          ? pick(['[N]', '[N]', 'his name is [N]', 'her name is [N]', 'name is [N]', 'it is [N]', '[N] please', 'the name is [N]'])
          : pick(['[N]', '[N] ho', 'naam [N]', '[N] hun']);
  return marked(t.replaceAll('N', n), 'NAME');
}

String mobile() => '${pick(['98', '97'])}${List.generate(8, (_) => rnd.nextInt(10)).join()}';

String sayPhone(String p, Style s) {
  final r = rnd.nextDouble();
  final digits = p.split('');
  String grouped(List<int> sizes) {
    final out = <String>[];
    var i = 0;
    for (final g in sizes) {
      out.add(p.substring(i, min(p.length, i + g)));
      i += g;
    }
    return out.join(' ');
  }

  String plain() {
    if (r < 0.45) return p;
    if (r < 0.6) return grouped([2, 2, 2, 2, 2]);
    if (r < 0.7) return grouped([3, 3, 4]);
    if (r < 0.75) return grouped([5, 5]);
    return '';
  }

  final base = plain();
  if (base.isNotEmpty) {
    final withCode = chance(0.08) ? '+977 $base' : base;
    return dev(s) && chance(0.8) ? devDigitsOf(withCode) : withCode;
  }
  if (dev(s)) return digits.map((d) => d == '6' ? '६' : neSmall[int.parse(d)] ?? 'शून्य').join(' ');
  return digits.map((d) => enOnes[int.parse(d)]).join(' ');
}

List<Seg> phone(Style s, {bool bare = false}) {
  final p = sayPhone(mobile(), s);
  if (bare && chance(0.6)) return [Seg(p, 'PHONE')];
  final t = dev(s)
      ? pick(['नम्बर', 'मोबाइल नम्बर', 'फोन', 'उहाँको नम्बर', 'फोन नम्बर', ''])
      : s == Style.en
          ? pick(['number', 'phone', 'mobile', 'his number is', 'the number is', 'mobile number', ''])
          : pick(['number', 'mobile', 'phone', '']);
  return [if (t.isNotEmpty) Seg(t), Seg(p, 'PHONE')];
}

// ---- Sentences ----

class Example {
  Example(this.asked, this.segs, this.intent);
  late Shop shop;
  final Asked asked;
  final List<Seg> segs;
  final String intent;
}

class Shop {
  Shop(this.stock);
  final List<Good> stock;
}

Good itemFrom(Shop shop) => chance(0.88) ? pick(shop.stock) : pick(goods);

/// One item: "दुई वटा बटुवा एउटाको ६००", "2 coin purses at 550 each".
List<Seg> itemClause(Shop shop, Style s, {bool price = true, bool needQty = false}) {
  final g = itemFrom(shop);
  final q = quantity();
  final u = unitFor(q);
  final sayQty = needQty || chance(0.85);
  final sayUnit = sayQty && chance(dev(s) || s == Style.rn ? 0.75 : 0.4);
  final item = Seg(mention(g, s), 'ITEM');
  final qty = <Seg>[
    if (sayQty) Seg(q == 1 && dev(s) && chance(0.3) ? 'एउटा' : number(q, s), 'QTY'),
    if (sayUnit) Seg(unitWord(u, s), 'UNIT'),
  ];
  final money = price && chance(0.55) ? rate(price0(), q, s) : <Seg>[];
  final r = rnd.nextDouble();
  if (s == Style.en && r < 0.15 && sayQty) return [item, Seg(pick(['x', 'times'])), Seg(number(q, s), 'QTY'), ...money];
  if (r < 0.8 || !sayQty) return [...qty, item, ...money];
  return [item, ...qty, ...money];
}

num price0() => price();

List<Seg> joinClauses(List<List<Seg>> clauses, Style s) {
  final out = <Seg>[];
  for (var i = 0; i < clauses.length; i++) {
    if (i > 0) out.add(Seg(dev(s) ? pick(['र', 'अनि', 'र', 'अनि फेरि']) : s == Style.en ? pick(['and', 'and', 'plus']) : pick(['ra', 'ani'])));
    out.addAll(clauses[i]);
  }
  return out;
}

Example sale(Shop shop, Asked asked) {
  final s = style();
  final n = chance(0.7) ? 1 : chance(0.7) ? 2 : 3;
  final items = joinClauses([for (var i = 0; i < n; i++) itemClause(shop, s)], s);
  final pay = chance(0.5) ? payment(s) : <Seg>[];
  final onCredit = pay.any((x) => x.label == 'CREDIT');
  final extras = <List<Seg>>[
    if (pay.isNotEmpty) pay,
    if (chance(0.15)) discount(s),
    if (chance(onCredit ? 0.75 : 0.15)) nameInPassing(s),
    if (chance(0.08)) phone(s),
  ]..shuffle(rnd);
  final verbNe = pick(['बेचें', 'बेचेँ', 'बेचेको', 'बिक्री गरें', 'बेच्यो', 'बिक्री भयो', 'बिल बनाउनुहोस्', 'बिल काट्नुहोस्', 'बेचेको छ']);
  final verbEn = pick(['sold', 'i sold', 'sell', 'we sold', 'make a bill for', 'bill', 'sale of', 'invoice for']);
  final verbRn = pick(['bechen', 'becheko', 'bikri gare', 'bechyo', 'sold', 'bill banau']);
  final say = asked == Asked.items ? chance(0.4) : chance(0.9);
  final List<Seg> segs;
  if (dev(s)) {
    segs = [if (chance(0.25)) Seg(pick(['मैले', 'आज', 'मैले आज', 'हजुर'])), ...items, for (final e in extras) ...e, if (say) Seg(verbNe)];
  } else if (s == Style.en) {
    segs = [if (say) Seg(verbEn), ...items, for (final e in extras) ...e];
  } else {
    segs = [if (chance(0.2)) Seg(pick(['maile', 'aaja'])), ...items, for (final e in extras) ...e, if (say) Seg(verbRn)];
  }
  return Example(asked, segs, 'sell');
}

Example buy(Shop shop) {
  final s = style();
  final n = chance(0.8) ? 1 : 2;
  final items = joinClauses([for (var i = 0; i < n; i++) itemClause(shop, s, needQty: true)], s);
  final verb = dev(s)
      ? pick(['किनें', 'किनेको', 'ल्याएँ', 'खरिद गरें', 'किनेँ', 'स्टक थपें'])
      : s == Style.en
          ? pick(['bought', 'i bought', 'purchased', 'restocked', 'bought in'])
          : pick(['kineko', 'kine', 'lyaye', 'kharid gare']);
  final from = chance(0.2) ? [Seg(dev(s) ? '${pick(namesNe)} बाट' : 'from ${pick(namesEn)}')] : <Seg>[];
  final pay = chance(0.25) ? payment(s) : <Seg>[];
  final segs = dev(s) || s == Style.rn ? [...items, ...from, ...pay, Seg(verb)] : [Seg(verb), ...items, ...from, ...pay];
  return Example(chance(0.8) ? Asked.none : Asked.what, segs, 'buy');
}

Example expense() {
  final s = style();
  final thing = dev(s)
      ? pick(['बिजुली बिल', 'पसलको भाडा', 'भाडा', 'पानीको बिल', 'इन्टरनेट', 'यातायात', 'कर्मचारीको तलब', 'चिया खाजा', 'पेट्रोल', 'ढुवानी', 'फोन रिचार्ज'])
      : s == Style.en
          ? pick(['electricity bill', 'shop rent', 'rent', 'water bill', 'internet', 'transport', 'staff salary', 'tea and snacks', 'petrol', 'delivery'])
          : pick(['bijuli bill', 'bhada', 'pani bill', 'internet', 'yatayat', 'talab', 'khaja', 'petrol']);
  final amount = phrase(pick(dev(s) ? ['{n} रुपैयाँ', '{n}', 'रु {n}'] : ['{n} rupees', '{n}', 'rs {n}']), 'TOTAL', price() * pick([1, 1, 2, 5, 10]), s);
  final verb = dev(s)
      ? pick(['तिरें', 'तिरेको', 'खर्च भयो', 'भुक्तानी गरें', 'तिर्यो', 'खर्च गरें'])
      : s == Style.en
          ? pick(['paid', 'spent', 'i paid', 'paid for'])
          : pick(['tireko', 'tiren', 'kharcha bhayo']);
  final segs = dev(s) || s == Style.rn ? [Seg(thing), ...amount, Seg(verb)] : [Seg(verb), Seg(thing), ...amount];
  return Example(chance(0.85) ? Asked.none : Asked.what, segs, 'expense');
}

Example stock(Shop shop) {
  final s = style();
  final g = itemFrom(shop);
  final t = dev(s)
      ? pick(['[I] कति बाँकी छ', '[I] कति वटा छ', '[I]को स्टक कति छ', 'स्टक हेर्नुहोस्', 'के के सकिँदैछ', 'कुन सामान कम छ', '[I] छ कि छैन',
          '[I] कति बाँकी', 'स्टक कति छ', 'मौज्दात हेर्नु'])
      : s == Style.en
          ? pick(['how many [I] left', 'stock of [I]', 'check stock', 'what is low in stock', 'do we have [I]', 'how much [I] is left',
              'is [I] in stock', 'show stock'])
          : pick(['[I] kati baki cha', 'stock kati cha', '[I] kati wata cha', 'stock check garnu']);
  return Example(chance(0.85) ? Asked.none : Asked.what, marked(t.replaceAll('I', mention(g, s)), 'ITEM'), 'stock');
}

/// Rupees on someone's credit, with no goods: "हरिलाई ५०० उधारो", "Hari took 500 on credit".
Example creditAmount() {
  final s = style();
  final n = customerName(s);
  final amount = price() * pick([1, 1, 2, 5]);
  final t = dev(s)
      ? pick(['[N]लाई {n} [उधारो]', '[N] लाई {n} रुपैयाँ [उधारो] दिएँ', '{n} रुपैयाँ [N]को नाममा [उधारो]', '[N]को खातामा {n} [उधारो] लेख्नुहोस्',
          '[N]ले {n} रुपैयाँ [उधारो] लग्नुभयो', '[N] को {n} [उधारो]'])
      : s == Style.en
          ? pick(['[N] took {n} on [credit]', 'put {n} on [N] [credit]', 'give [N] {n} on [credit]', '{n} rupees [credit] to [N]',
              '[N] {n} [udharo]'])
          : pick(['[N] lai {n} [udharo]', '[N] ko {n} [udharo]', '[N] lai {n} rs [udharo] diye']);
  final segs = <Seg>[];
  for (final p in glued(t.split(RegExp(r'(?=\[N\])|(?<=\[N\])|(?=\[[^N\]][^\]]*\])|(?<=\])|(?=\{n\})|(?<=\{n\})')))) {
    if (p.startsWith('[N]')) {
      segs.add(Seg('$n${p.substring(3)}', 'NAME'));
    } else if (p == '{n}') {
      segs.add(Seg(number(amount, s), 'TOTAL'));
    } else if (p.startsWith('[') && p.endsWith(']')) {
      segs.add(Seg(p.substring(1, p.length - 1), 'CREDIT'));
    } else if (p.trim().isNotEmpty) {
      segs.add(Seg(p.trim()));
    }
  }
  return Example(Asked.none, segs, 'sell');
}

/// The words between [N] (a name), {n} (an amount, as [label]) and the rest.
List<Seg> fill(String t, String n, num amount, Style s, {String label = 'TOTAL', String? item}) {
  final segs = <Seg>[];
  for (final p in glued(t.split(RegExp(r'(?=\[N\])|(?<=\[N\])|(?=\[I\])|(?<=\[I\])|(?=\{n\})|(?<=\{n\})|(?=\[P\])|(?<=\[P\])')))) {
    switch (p) {
      case _ when p.startsWith('[N]'):
        segs.add(Seg('$n${p.substring(3)}', 'NAME'));
      case '[I]':
        segs.add(Seg(item!, 'ITEM'));
      case '{n}':
        segs.add(Seg(number(amount, s), label));
      case '[P]':
        segs.addAll(payment(s, esewa: chance(0.5)));
      default:
        if (p.trim().isNotEmpty) segs.add(Seg(p.trim()));
    }
  }
  return segs;
}

/// A customer paid back what they owed: "सीताले ३०० तिरिन", "got 500 from Hari by eSewa".
Example collect() {
  final s = style();
  final n = customerName(s);
  final t = dev(s)
      ? pick(['[N]ले {n} तिरिन्', '[N]ले {n} रुपैयाँ तिर्नुभयो', '[N]ले {n} [P] तिर्यो', '[N]बाट {n} आयो', '[N] बाट {n} रुपैयाँ पाएँ',
          '[N]ले उधारो {n} तिर्यो', '[N]ले {n} फिर्ता गरिन्', '[N]ले {n} [P] पठायो', '[N]ले सबै तिर्यो', '[N]ले बाँकी तिर्यो',
          '[N] ले {n} रुपैयाँ बुझायो', '[N]ले {n} दियो'])
      : s == Style.en
          ? pick(['[N] paid {n}', '[N] paid me {n}', 'got {n} from [N]', '[N] paid back {n} [P]', 'received {n} from [N]',
              '[N] paid {n} [P]', '[N] paid everything', '[N] cleared the credit', '[N] gave {n}'])
          : pick(['[N] le {n} tiryo', '[N] bata {n} aayo', '[N] le {n} [P] pathayo', '[N] le sabai tiryo']);
  return Example(chance(0.85) ? Asked.none : Asked.what, fill(t, n, price() * pick([1, 1, 2, 3]), s), 'collect');
}

/// Who owes, or how much one customer does.
Example owing() {
  final s = style();
  final n = customerName(s);
  final t = dev(s)
      ? pick(['कसले कति तिर्न बाँकी छ', 'कसको उधारो बाँकी छ', 'उधारो कति छ', 'मलाई कसले पैसा दिन बाँकी छ', '[N]को कति बाँकी छ', '[N]को उधारो कति छ',
          '[N]ले कति तिर्न बाँकी छ', '[N] को हिसाब', 'उधारो सूची'])
      : s == Style.en
          ? pick(['who owes me', 'who owes me money', 'how much credit is outstanding', 'how much does [N] owe', "[N]'s balance",
              'what does [N] owe', 'show who owes'])
          : pick(['kasle kati tirna baki cha', 'udharo kati cha', '[N] ko kati baki cha', '[N] ko udharo kati']);
  return Example(chance(0.85) ? Asked.none : Asked.what, fill(t, n, 0, s), 'owing');
}

/// Ask a customer to pay.
Example remind() {
  final s = style();
  final n = customerName(s);
  final t = dev(s)
      ? pick(['[N]लाई सम्झाउनुहोस्', '[N]लाई पैसा माग्नुहोस्', '[N]लाई तिर्न भन्नुहोस्', '[N]लाई सम्झना पठाउनुहोस्', '[N] लाई रिमाइन्डर पठाउ',
          '[N]लाई उधारो तिर्न सम्झाउ'])
      : s == Style.en
          ? pick(['remind [N]', 'send [N] a reminder', 'ask [N] to pay', 'remind [N] to pay', 'send a reminder to [N]'])
          : pick(['[N] lai samjhaunus', '[N] lai paisa magnus', '[N] lai reminder pathau']);
  return Example(chance(0.85) ? Asked.none : Asked.what, fill(t, n, 0, s), 'remind');
}

/// Order stock from a dealer.
Example order(Shop shop) {
  final s = style();
  final g = itemFrom(shop);
  final q = pick([5, 10, 12, 20, 24, 25, 30, 50, 100]);
  final u = unitWord(unitFor(q), s);
  final t = dev(s)
      ? pick(['[I] {n} [U] मगाउनुहोस्', '{n} [U] [I] अर्डर गर्नुहोस्', '[I] मगाउनु पर्यो {n} [U]', '[I] अर्डर गर', '{n} [U] [I] मगाउ',
          '[I] सकियो {n} [U] मगाउनुहोस्'])
      : s == Style.en
          ? pick(['order {n} [U] [I]', 'order [I]', 'reorder [I]', 'order {n} more [I]', 'get {n} [U] of [I] from the dealer'])
          : pick(['[I] {n} [U] magaunus', '[I] order garnu', '{n} [U] [I] magau']);
  final segs = <Seg>[];
  for (final p in t.split(RegExp(r'(?=\[I\])|(?<=\[I\])|(?=\[U\])|(?<=\[U\])|(?=\{n\})|(?<=\{n\})'))) {
    switch (p) {
      case '[I]':
        segs.add(Seg(mention(g, s), 'ITEM'));
      case '[U]':
        segs.add(Seg(u, 'UNIT'));
      case '{n}':
        segs.add(Seg(number(q, s), 'QTY'));
      default:
        if (p.trim().isNotEmpty) segs.add(Seg(p.trim()));
    }
  }
  return Example(chance(0.85) ? Asked.none : Asked.what, segs, 'order');
}

/// An amount asked for: "How much did Hari pay?"
Example amountAnswer() {
  final s = style();
  final t = dev(s) ? pick(['{n}', '{n} रुपैयाँ', 'रु {n}', '{n} तिर्यो', 'सबै']) : pick(['{n}', '{n} rupees', 'rs {n}', 'all of it', '{n} only']);
  return Example(Asked.amount, t.contains('{n}') ? phrase(t, 'TOTAL', price(), s) : [Seg(t)], 'other');
}

Example question() {
  final s = style();
  final t = dev(s)
      ? pick(['आज कति बिक्री भयो', 'यो महिना कति नाफा भयो', 'हिजो कति बेचें', 'कसले पैसा दिन बाँकी छ', 'सबैभन्दा धेरै के बिक्यो',
          'यो हप्ता कति खर्च भयो', 'मेरो नाफा कति छ', 'आजको हिसाब देखाउनुहोस्', 'उधारो कति छ', 'यो महिनाको बिक्री कति'])
      : s == Style.en
          ? pick(['how much did i sell today', 'what is my profit this month', 'who owes me money', 'what sold the most',
              'how much did i spend this week', 'show my sales', 'what are my expenses', 'how is business this month'])
          : pick(['aaja kati bikri bhayo', 'naafa kati bhayo', 'udharo kati cha', 'yo mahina kati becheko']);
  return Example(Asked.none, [Seg(t)], 'question');
}

Example other() {
  final s = style();
  final t = dev(s)
      ? pick(['नमस्ते', 'के गर्न सकिन्छ', 'मद्दत चाहियो', 'एक छिन', 'ठिकै छ', 'धन्यवाद', 'हेलो', 'के हो यो', 'अँ', 'पख्नुहोस्'])
      : s == Style.en
          ? pick(['hello', 'hi', 'help', 'what can you do', 'thank you', 'wait a moment', 'um', 'hmm', 'good morning'])
          : pick(['namaste', 'dhanyabad', 'ek chin', 'k ho']);
  return Example(pick([Asked.none, Asked.none, Asked.what]), [Seg(t)], 'other');
}

Example whatFor() {
  final s = style();
  final (t, intent) = dev(s)
      ? pick([('बेच्ने', 'sell'), ('बिक्री', 'sell'), ('बेच्नु छ', 'sell'), ('बिल बनाउने', 'sell'), ('किन्ने', 'buy'), ('सामान किन्ने', 'buy'),
          ('खर्च', 'expense'), ('पैसा तिर्ने', 'expense'), ('स्टक हेर्ने', 'stock'), ('मौज्दात', 'stock'), ('हिसाब हेर्ने', 'question'),
          ('उधारो उठाउने', 'collect'), ('पैसा आयो', 'collect'), ('उधारो हेर्ने', 'owing'), ('सामान मगाउने', 'order'), ('अर्डर', 'order'),
          ('उधारोमा बेच्ने', 'sell')])
      : s == Style.en
          ? pick([('sell', 'sell'), ('sale', 'sell'), ('i want to sell', 'sell'), ('make a bill', 'sell'), ('buy', 'buy'),
              ('purchase', 'buy'), ('expense', 'expense'), ('pay a bill', 'expense'), ('check stock', 'stock'), ('stock', 'stock'),
              ('see my profit', 'question'), ('collect credit', 'collect'), ('someone paid me', 'collect'), ('who owes me', 'owing'),
              ('order stock', 'order'), ('sell on credit', 'sell')])
          : pick([('bechne', 'sell'), ('kinne', 'buy'), ('kharcha', 'expense'), ('stock herne', 'stock')]);
  return Example(Asked.what, [Seg(t)], intent);
}

List<Seg> yes(Style s) => marked(
    dev(s)
        ? pick(['[हो]', '[हजुर]', '[हुन्छ]', '[ठिक] छ', '[हो] सेभ गर्नुहोस्', '[हुन्छ] पठाउनुहोस्', '[हो] [हो]', '[ठीक] छ सेभ गर', '[सेभ] गर्नुहोस्', '[हो] ठिक छ', '[हजुर] हो'])
        : s == Style.en
            ? pick(['[yes]', '[yes] save it', '[okay]', '[ok]', '[yeah]', '[sure]', '[correct]', '[save] it', '[yes] that is right', '[confirm]'])
            : pick(['[ho]', '[hajur]', '[huncha]', '[thik] cha', '[ho] save garnus']),
    'YES');

List<Seg> no(Style s) => marked(
    dev(s)
        ? pick(['[होइन]', '[हैन]', '[पर्दैन]', '[होइन] [होइन]', 'अहिले [होइन]', '[होइन] पख्नुहोस्', '[नाइँ]', '[होइन] त'])
        : s == Style.en
            ? pick(['[no]', '[no] wait', '[nope]', '[not] now', '[no] thanks', '[wait]', '[cancel]'])
            : pick(['[hoina]', '[haina]', '[pardaina]', '[hoina] hoina']),
    'NO');

/// A change to a form already filled: a rate, a quantity, the payment, the discount, the
/// name or number, or an item taken off.
List<Seg> change(Shop shop, Style s) {
  final g = pick(shop.stock);
  final it = mention(g, s);
  final r = rnd.nextDouble();
  if (r < 0.25) {
    final n = price();
    final t = dev(s)
        ? pick(['[I]को दर {n} बनाउ', '[I]को दर {n} बनाउनुहोस्', '[I] को दर {n} गर्नुहोस्', 'दर {n} बनाउनुहोस्', 'दर {n}', '[I] {n} रुपैयाँ गोटा',
            'एउटाको {n} बनाउनुहोस्', '[I]को रेट {n} बनाउ', '{n} को दरले गर्नुहोस्'])
        : s == Style.en
            ? pick(['make the rate of [I] {n}', 'change [I] rate to {n}', 'rate {n}', '[I] at {n} each', 'price {n} instead',
                'make it {n} each', 'change the price to {n}', 'the rate is {n}'])
            : pick(['[I] ko dar {n} banau', 'dar {n} banaunus', 'rate {n} garnu', '[I] {n} ma']);
    final segs = <Seg>[];
    for (final p in t.split(RegExp(r'(?=\[I\])|(?<=\[I\])'))) {
      if (p == '[I]') {
        segs.add(Seg(it, 'ITEM'));
      } else {
        segs.addAll(p.contains('{n}') ? phrase(p, 'RATE', n, s) : [if (p.trim().isNotEmpty) Seg(p.trim())]);
      }
    }
    return segs;
  }
  if (r < 0.45) {
    final q = quantity();
    final u = unitWord(unitFor(q), s);
    final old = max(1, q.round() - 1 - rnd.nextInt(2));
    final t = dev(s)
        ? pick(['{q} [U] बनाउनुहोस्', '[I] {q} [U] बनाउ', '[I] {q} [U] गर्नुहोस्', 'संख्या {q}', '{o} होइन {q} [U]', '[I] {q} [U]', '{q} [U] मात्र'])
        : s == Style.en
            ? pick(['make it {q}', 'quantity {q}', 'change [I] to {q} [U]', '{q} [U] not {o}', 'make [I] {q}', '{q} [U] of [I]'])
            : pick(['{q} [U] banau', '[I] {q} [U]', 'quantity {q} garnu', '{o} hoina {q} [U]']);
    final segs = <Seg>[];
    for (final p in t.split(RegExp(r'(?=\[I\])|(?<=\[I\])|(?=\[U\])|(?<=\[U\])|(?=\{q\})|(?<=\{q\})|(?=\{o\})|(?<=\{o\})'))) {
      switch (p) {
        case '[I]':
          segs.add(Seg(it, 'ITEM'));
        case '[U]':
          segs.add(Seg(u, 'UNIT'));
        case '{q}':
          segs.add(Seg(number(q, s), 'QTY'));
        case '{o}':
          segs.add(Seg(number(old, s)));
        default:
          if (p.trim().isNotEmpty) segs.add(Seg(p.trim()));
      }
    }
    return segs;
  }
  if (r < 0.58) {
    final t = dev(s)
        ? pick(['[I] हटाउनुहोस्', '[I] हटाउ', 'बिलबाट [I] हटाउनुहोस्', '[I] चाहिँदैन', '[I] नहाल्नुहोस्', '[I] निकाल्नुहोस्', '[I] हटाइदिनुहोस्'])
        : s == Style.en
            ? pick(['remove [I]', 'remove the [I]', 'delete [I]', 'take off the [I]', 'no [I]', 'drop the [I]'])
            : pick(['[I] hatau', '[I] hataunuhos', '[I] chahidaina', '[I] nahalnu']);
    final segs = <Seg>[];
    for (final p in t.split(RegExp(r'(?=\[I\])|(?<=\[I\])'))) {
      if (p == '[I]') {
        segs.add(Seg(it, 'ITEM'));
      } else if (p.trim().isNotEmpty) {
        final words = p.trim().split(' ');
        for (final w in words) {
          final remove = RegExp(r'हटा|चाहिँदैन|नहाल|निकाल|remove|delete|take|drop|hata|chahidaina|nahal|^no$').hasMatch(w);
          segs.add(Seg(w, remove ? 'REMOVE' : 'O'));
        }
      }
    }
    return segs;
  }
  if (r < 0.7) {
    final p = payment(s);
    return [...p, if (chance(0.5)) Seg(dev(s) ? pick(['गर्नुहोस्', 'बनाउनुहोस्', 'मा गर्नुहोस्']) : s == Style.en ? pick(['instead', 'please']) : 'garnus')];
  }
  if (r < 0.82) return discount(s);
  if (r < 0.92) return chance(0.6) ? nameAnswer(s) : nameInPassing(s);
  return phone(s);
}

Example answer(Shop shop) {
  final r = rnd.nextDouble();
  final s = style();
  if (r < 0.2) return Example(Asked.name, [...nameAnswer(s), if (chance(0.1)) ...phone(s)], 'other');
  if (r < 0.35) return Example(Asked.phone, phone(s, bare: true), 'other');
  if (r < 0.45) {
    final pay = payment(s);
    final onCredit = pay.any((x) => x.label == 'CREDIT');
    return Example(Asked.payment, [...pay, if (!onCredit && chance(0.2)) Seg(dev(s) ? pick(['बाट तिर्नुभयो', 'हो']) : 'please')], 'other');
  }
  if (r < 0.62) return Example(pick([Asked.confirm, Asked.confirm, Asked.change]), chance(0.5) ? yes(s) : no(s), 'other');
  if (r < 0.75) return Example(Asked.confirm, [...no(s), ...change(shop, s)], 'other');
  return Example(pick([Asked.change, Asked.confirm, Asked.change]), change(shop, s), 'other');
}

// ---- One field at a time (a voice form's questions) ----

/// What people say before an answer, as speech to text writes it: "हजुर", "अँ", "um".
List<Seg> filler(Style s) => chance(0.2)
    ? [Seg(dev(s) ? pick(['हजुर', 'अँ', 'उम्', 'ए', 'ल', 'हेर्नुस्', 'अब']) : s == Style.en ? pick(['um', 'uh', 'ok', 'so', 'well', 'hmm']) : pick(['hajur', 'la', 'aba', 'um']))]
    : const [];

/// "How many?": "दुई वटा", "३ केजी", "just one", "एउटा मात्र", sometimes with the item or its
/// price too ("दुई वटा, एउटाको ५५०").
Example qtyAnswer(Shop shop) {
  final s = style();
  final q = quantity();
  final u = unitFor(q);
  final qty = Seg(q == 1 && dev(s) && chance(0.4) ? pick(['एउटा', 'एक']) : number(q, s), 'QTY');
  final unit = chance(dev(s) || s == Style.rn ? 0.6 : 0.35) ? [Seg(unitWord(u, s), 'UNIT')] : <Seg>[];
  final after = chance(0.25)
      ? [Seg(dev(s) ? pick(['मात्र', 'दिनुहोस्', 'हो', 'वटा मात्र']) : s == Style.en ? pick(['only', 'please', 'just that']) : pick(['matra', 'dinus']))]
      : <Seg>[];
  final before = s == Style.en && chance(0.2) ? [Seg(pick(['just', 'make it', 'i need']))] : <Seg>[];
  final item = chance(0.15) ? [Seg(mention(itemFrom(shop), s), 'ITEM')] : <Seg>[];
  final money = chance(0.12) ? rate(price(), q, s) : <Seg>[];
  return Example(Asked.qty, [...filler(s), ...before, qty, ...unit, ...item, ...after, ...money], 'other');
}

/// "Price of one?": "५५०", "एउटाको ५५० रुपैयाँ", "rs 550 each", "जम्मा ११००" (for all of them).
Example rateAnswer() {
  final s = style();
  final n = price();
  final r = rnd.nextDouble();
  List<Seg> segs;
  if (r < 0.35) {
    segs = [Seg(number(n, s), 'RATE')];
  } else if (r < 0.75) {
    final t = dev(s)
        ? pick(['{n} रुपैयाँ', 'रु {n}', 'एउटाको {n}', 'एउटाको {n} रुपैयाँ', '{n} पर्छ', '{n} रुपैयाँ पर्छ', 'गोटाको {n}', '{n} को दरले', 'दर {n}', '{n} रुपैयाँ हो'])
        : s == Style.en
            ? pick(['{n} rupees', 'rs {n}', '{n} each', '{n} rupees each', 'it is {n}', '{n} a piece', 'price {n}', '{n} rs'])
            : pick(['{n} rs', '{n} rupaiya', 'eutako {n}', '{n} parchha', 'dar {n}']);
    segs = phrase(t, 'RATE', n, s);
  } else {
    final t = dev(s)
        ? pick(['जम्मा {n}', 'सबैको {n}', 'जम्मा {n} रुपैयाँ', 'सबै गरेर {n}', 'दुवैको {n}', '{n} जम्मा'])
        : s == Style.en
            ? pick(['{n} in total', 'total {n}', '{n} for all', '{n} altogether', 'all for {n}'])
            : pick(['jamma {n}', 'sabaiko {n}', 'sabai garera {n}']);
    segs = phrase(t, 'TOTAL', n * pick([2, 3, 4, 5, 10]), s);
  }
  return Example(Asked.rate, [...filler(s), ...segs], 'other');
}

/// "Anything else?": no ("छैन", "that's all"), yes, or the next item said straight away.
Example moreAnswer(Shop shop) {
  final s = style();
  final r = rnd.nextDouble();
  if (r < 0.45) {
    final t = dev(s)
        ? pick(['[छैन]', 'अरू [छैन]', '[पुग्यो]', '[सकियो]', '[होइन]', 'अरू केही [छैन]', '[छैन] अरू', 'बस [पुग्यो]', '[होइन] त्यति नै हो', '[छैन] धन्यवाद'])
        : s == Style.en
            ? pick(['[no]', '[nothing] else', "that's [all]", '[no] that is all', '[none]', '[no] thanks', '[done]', '[nope]'])
            : pick(['[chhaina]', 'aru [chhaina]', '[pugyo]', '[sakiyo]', '[hoina]']);
    return Example(Asked.more, marked(t, 'NO'), 'other');
  }
  if (r < 0.6) return Example(Asked.more, [...filler(s), ...yes(s)], 'other');
  final lead = chance(0.5)
      ? marked(dev(s) ? pick(['[हो]', '[हजुर]', '[छ]', '[हो] अनि']) : s == Style.en ? pick(['[yes]', '[yes] also', '[yeah]', 'and']) : pick(['[ho]', '[cha]']), 'YES')
      : <Seg>[];
  final also = chance(0.3) ? [Seg(dev(s) ? pick(['पनि', 'पनि थियो']) : s == Style.en ? pick(['too', 'as well']) : 'pani')] : <Seg>[];
  return Example(Asked.more, [...lead, ...itemClause(shop, s), ...also], 'sell');
}

/// The item asked for alone: "बटुवा", "the tote bag", "झोला नि", "एउटा झोला".
Example productAnswer(Shop shop) {
  final s = style();
  final g = itemFrom(shop);
  // "एउटा झोला" / "one bag" is still a quantity; "यो", "the" are not.
  final before = chance(0.15)
      ? [Seg(dev(s) && chance(0.5) ? 'एउटा' : number(1, s), 'QTY')]
      : chance(0.2)
          ? [Seg(dev(s) ? pick(['यो', 'त्यो']) : s == Style.en ? 'the' : pick(['yo', 'tyo']))]
          : <Seg>[];
  final after = chance(0.25) ? [Seg(dev(s) ? pick(['नि', 'हो', 'बेचें', 'दिनुहोस्']) : s == Style.en ? pick(['please', 'sold']) : pick(['ho', 'ni']))] : <Seg>[];
  return Example(Asked.items, [...filler(s), ...before, Seg(mention(g, s), 'ITEM'), ...after], 'sell');
}

Example example() {
  final shop = Shop((goods.toList()..shuffle(rnd)).take(3 + rnd.nextInt(7)).toList());
  // One-field answers (a voice form asking one field at a time): about a fifth.
  final f = rnd.nextDouble();
  if (f < 0.2) {
    final e = f < 0.07
        ? qtyAnswer(shop)
        : f < 0.13
            ? rateAnswer()
            : f < 0.17
                ? moreAnswer(shop)
                : productAnswer(shop);
    return e..shop = shop;
  }
  final r = rnd.nextDouble();
  final e = r < 0.24
      ? sale(shop, Asked.none)
      : r < 0.34
          ? sale(shop, Asked.items)
          : r < 0.58
              ? answer(shop)
              : r < 0.65
                  ? buy(shop)
                  : r < 0.70
                      ? expense()
                      : r < 0.75
                          ? stock(shop)
                          : r < 0.78
                              ? question()
                              : r < 0.80
                                  ? other()
                                  : r < 0.82
                                      ? whatFor()
                                      : r < 0.865
                                          ? creditAmount()
                                          : r < 0.91
                                              ? collect()
                                              : r < 0.93
                                                  ? owing()
                                                  : r < 0.95
                                                      ? remind()
                                                      : r < 0.98
                                                          ? order(shop)
                                                          : amountAnswer();
  return e..shop = shop;
}

// ---- Words and marks ----

List<String> roman(String text) => toRomanTranscript(text).toLowerCase().split(' ').where((w) => w.isNotEmpty).toList();

const single = {'QTY', 'UNIT', 'RATE', 'TOTAL', 'MONEY', 'DPCT', 'DRS', 'REMOVE', 'YES', 'NO'};
const numeric = {'QTY', 'RATE', 'TOTAL', 'MONEY', 'DPCT', 'DRS'};

/// The words of [e] and their marks, or null when they can't be lined up for certain.
(List<String>, List<String>)? render(Example e) {
  var words = <String>[];
  final tags = <String>[];
  var text = '';
  for (final seg in e.segs) {
    if (seg.text.trim().isEmpty) continue;
    text = text.isEmpty ? seg.text : '$text ${seg.text}';
    final now = roman(text);
    if (now.length < words.length) return null;
    for (var i = 0; i < words.length; i++) {
      if (now[i] != words[i]) return null;
    }
    final added = now.sublist(words.length);
    if (seg.label != 'O' && added.isEmpty) return null;
    var marked = false;
    for (final w in added) {
      final isNumber = RegExp(r'^\d+(\.\d+)?$').hasMatch(w);
      if (seg.label == 'O') {
        tags.add('O');
      } else if (numeric.contains(seg.label)) {
        tags.add(isNumber && !marked ? 'B-${seg.label}' : 'O');
        if (isNumber) marked = true;
      } else if (single.contains(seg.label)) {
        tags.add(marked ? 'O' : 'B-${seg.label}');
        marked = true;
      } else {
        tags.add(marked ? 'I-${seg.label}' : 'B-${seg.label}');
        marked = true;
      }
    }
    if (numeric.contains(seg.label) && !marked) return null;
    words = now;
  }
  if (words.isEmpty || words.join(' ') != roman(text).join(' ')) return null;
  return (words, tags);
}

void main(List<String> args) {
  final out = File(args[0]);
  final count = int.parse(args[1]);
  rnd = Random(args.length > 2 ? int.parse(args[2]) : 1);
  final sink = out.openWrite();
  var made = 0, dropped = 0;
  while (made < count) {
    final e = example();
    final r = render(e);
    if (r == null) {
      dropped++;
      continue;
    }
    final (words, tags) = r;
    // Which words name a product in this shop: as on the phone, from the product names.
    final productWords = productWordsOf(e.shop.stock.map((g) => g.name));
    final all = ['q_${e.asked.name}', ...words];
    final features = taggerFeatures(all, productWords);
    sink.writeln(jsonEncode({
      'w': all,
      'f': features,
      't': [0, ...tags.map(formTags.indexOf)],
      'i': formIntents.indexOf(e.intent),
    }));
    made++;
  }
  sink.close();
  File('${args[0]}.meta.json').writeAsStringSync(jsonEncode({'tags': formTags, 'intents': formIntents}));
  stderr.writeln('made $made, dropped $dropped');
}
