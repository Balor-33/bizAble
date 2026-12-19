/// BizAble's own small model for spoken forms. It reads one sentence, as
/// [toBizAbleCommand] writes it ("2 pcs batuwa dar 600 esewa bata sold"), and marks each
/// word: an item, its quantity, unit, rate (each) or total, a discount in percent or
/// rupees, cash or eSewa, the customer's name or mobile number, taking an item off, yes,
/// no, on credit. It also says what the sentence is for (sell, buy, expense, stock, question,
/// a customer paying back, who owes, a reminder, an order, other).
///
/// The model is a bidirectional GRU of about 1.1 million numbers, trained by
/// `tool/nlu/train.py` on sentences made by `tool/nlu/generate.dart`. It runs here, in
/// plain Dart, on the phone: nothing is sent anywhere, and it works offline. It is
/// BizAble's own: no outside model or data went into it.
///
/// No Flutter imports: the generator runs this file with `dart run`, so the words are
/// turned into features exactly as on the phone.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// What the app asked just before the sentence: it changes what an answer means ("Hari"
/// after "What is the customer's name?"). The last three are the one-field questions of a
/// voice form: how many (qty), the price of one (rate), and whether there is anything more
/// to add (more).
enum Asked { none, items, name, phone, payment, confirm, change, what, amount, qty, rate, more }

/// The marks the model gives words. `B-` starts a span, `I-` continues it.
const formTags = [
  'O',
  'B-ITEM', 'I-ITEM',
  'B-QTY', 'B-UNIT',
  'B-RATE', 'B-TOTAL', 'B-MONEY',
  'B-DPCT', 'B-DRS',
  'B-CASH', 'I-CASH', 'B-ESEWA', 'I-ESEWA', 'B-CREDIT', 'I-CREDIT',
  'B-NAME', 'I-NAME',
  'B-PHONE', 'I-PHONE',
  'B-REMOVE', 'B-YES', 'B-NO',
];

/// What a sentence is for. collect: a customer paid back what they owed; owing: who owes, or
/// how much someone does; remind: ask a customer to pay; order: order stock from a dealer.
const formIntents = ['sell', 'buy', 'expense', 'stock', 'question', 'other', 'collect', 'owing', 'remind', 'order'];

/// One sentence, marked.
class Tagged {
  const Tagged(this.words, this.tags, this.intent, this.intentScore);

  final List<String> words;
  final List<String> tags;
  final String intent;

  /// How sure the model is of [intent], 0 to 1.
  final double intentScore;

  @override
  String toString() => [for (var i = 0; i < words.length; i++) '${words[i]}/${tags[i]}'].join(' ');
}

/// The words of [command] as the model reads them, with what was asked in front.
List<String> taggerWords(String command, Asked asked) =>
    ['q_${asked.name}', ...command.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)];

/// Nepali words for common goods, as romanized from speech or typed, and the English
/// words in product names they stand for (several, space-separated, when it could be any).
const nepaliGoods = <String, String>{
  'batuwa': 'purse', 'pars': 'purse', 'jhola': 'bag', 'byag': 'bag backpack', 'dayari': 'journal diary',
  'kapi': 'notebook journal', 'pasmina': 'pashmina shawl', 'sal': 'shawl', 'chamal': 'rice', 'tel': 'oil',
  'chini': 'sugar', 'nun': 'salt', 'waiwai': 'noodles', 'chauchau': 'noodles', 'dal': 'lentil', 'chiya': 'tea',
  'dudh': 'milk', 'anda': 'egg', 'phul': 'egg', 'biskut': 'biscuit', 'sabun': 'soap', 'pitho': 'flour', 'ata': 'flour',
  'aata': 'flour', 'ghyu': 'ghee', 'ghiu': 'ghee', 'mah': 'honey', 'maha': 'honey', 'sari': 'saree', 'jutta': 'shoes',
  'moja': 'socks', 'kalam': 'pen', 'sisakalam': 'pencil', 'kok': 'cola', 'siment': 'cement', 'lungadar': 'flags',
  'lungdar': 'flags', 'dhup': 'incense', 'agarbatti': 'incense', 'gyas': 'gas', 'alu': 'potato', 'aalu': 'potato',
  'pyaj': 'onion', 'golabheda': 'tomato', 'golbheda': 'tomato', 'chiken': 'chicken', 'kukhura': 'chicken',
  'pauroti': 'bread', 'charjar': 'charger', 'chhata': 'umbrella', 'mala': 'garland', 'chhurpi': 'cheese', 'mam': 'momo',
  'masala': 'spice', 'topi': 'topi cap hat', 'tori': 'mustard',
};

/// The words of the shop's product names, and the Nepali words for them, so the model can
/// see which words name something in the inventory.
Set<String> productWordsOf(Iterable<String> names, {Map<String, String> nepali = nepaliGoods}) {
  final words = <String>{};
  for (final name in names) {
    for (final w in name.toLowerCase().split(RegExp(r'[^a-z0-9]+'))) {
      if (w.length >= 3) words.add(_stem(w));
    }
  }
  for (final e in nepali.entries) {
    if (e.value.split(' ').any((v) => words.contains(_stem(v)))) words.add(e.key);
  }
  return words;
}

String _stem(String w) {
  if (w.length > 4 && w.endsWith('ies')) return '${w.substring(0, w.length - 3)}y';
  if (w.length > 4 && w.endsWith('es') && !w.endsWith('ses')) return w.substring(0, w.length - 2);
  if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) return w.substring(0, w.length - 1);
  return w;
}

/// The features of each word, as numbers below [buckets]: the word, its letter
/// triples, its shape if it is a number, and whether it names a product.
List<List<int>> taggerFeatures(List<String> words, Set<String> productWords, {int buckets = 1 << 15}) {
  int h(String s) {
    // FNV-1a, 32 bits.
    var x = 0x811c9dc5;
    for (final c in s.codeUnits) {
      x ^= c;
      x = (x * 0x01000193) & 0xffffffff;
    }
    return x % buckets;
  }

  final out = <List<int>>[];
  for (final w in words) {
    final f = <String>['w:$w'];
    final number = RegExp(r'^\d+(\.\d+)?$').hasMatch(w);
    if (number) {
      final digits = w.split('.').first.length;
      final v = num.parse(w);
      f
        ..add('n:len$digits')
        ..add(w.contains('.') ? 'n:dec' : 'n:int')
        ..add(v <= 12 ? 'n:small' : v <= 100 ? 'n:mid' : v <= 20000 ? 'n:big' : 'n:huge');
      if (RegExp(r'^9[78]\d{8}$').hasMatch(w)) f.add('n:mobile');
      if (v % 50 == 0 && v >= 50) f.add('n:round');
    } else {
      final padded = '<$w>';
      for (var i = 0; i + 3 <= padded.length && i < 24; i++) {
        f.add('c:${padded.substring(i, i + 3)}');
      }
      if (w.length >= 3 && (productWords.contains(w) || productWords.contains(_stem(w)))) f.add('inv');
      if (RegExp(r'[^a-z\-]').hasMatch(w)) f.add('s:odd');
    }
    out.add([for (final s in f) h(s)]);
  }
  return out;
}

/// The trained model, read from `assets/nlu/form_tagger.bin`.
class FormTagger {
  FormTagger._(this._buckets, this._dim, this._hidden, this._tags, this._intents, this._emb, this._embScale,
      this._fwd, this._bwd, this._tagW, this._tagB, this._intW, this._intB);

  /// The model the app uses; null until [load] has run (the rules are used meanwhile).
  static FormTagger? current;

  final int _buckets, _dim, _hidden;
  final List<String> _tags, _intents;
  final Int8List _emb;
  final Float32List _embScale;
  final _Gru _fwd, _bwd;
  final Float32List _tagW, _tagB, _intW, _intB;

  /// From the file `tool/nlu/train.py` wrote: "BZT1", the header's length, the header
  /// (JSON), then the numbers, little-endian.
  factory FormTagger.fromBytes(ByteData data) {
    var at = 0;
    final magic = String.fromCharCodes([for (var i = 0; i < 4; i++) data.getUint8(i)]);
    if (magic != 'BZT1') throw const FormatException('Not a BizAble form model');
    at = 4;
    final headerLength = data.getUint32(at, Endian.little);
    at += 4;
    final header = jsonDecode(utf8.decode(data.buffer.asUint8List(data.offsetInBytes + at, headerLength)))
        as Map<String, dynamic>;
    at += headerLength;
    at = (at + 3) & ~3;
    Float32List floats(int n) {
      final list = Float32List(n);
      for (var i = 0; i < n; i++) {
        list[i] = data.getFloat32(at + i * 4, Endian.little);
      }
      at += n * 4;
      return list;
    }

    final buckets = header['buckets'] as int, dim = header['dim'] as int, hidden = header['hidden'] as int;
    final tags = (header['tags'] as List).cast<String>(), intents = (header['intents'] as List).cast<String>();
    _Gru gru() => _Gru(hidden, dim, floats(3 * hidden * dim), floats(3 * hidden * hidden), floats(3 * hidden),
        floats(3 * hidden));
    final embScale = floats(buckets);
    final fwd = gru(), bwd = gru();
    final tagW = floats(tags.length * 2 * hidden), tagB = floats(tags.length);
    final intW = floats(intents.length * 2 * hidden), intB = floats(intents.length);
    final emb = Int8List(buckets * dim);
    for (var i = 0; i < emb.length; i++) {
      emb[i] = data.getInt8(at + i);
    }
    return FormTagger._(buckets, dim, hidden, tags, intents, emb, embScale, fwd, bwd, tagW, tagB, intW, intB);
  }

  /// Marks the words of [command] (as [toBizAbleCommand] wrote it).
  Tagged tag(String command, {Asked asked = Asked.none, Set<String> productWords = const {}}) {
    final words = taggerWords(command, asked);
    final features = taggerFeatures(words, productWords, buckets: _buckets);
    final n = words.length;
    // A word's vector: the sum of its features' vectors.
    final x = <Float32List>[];
    for (final ids in features) {
      final v = Float32List(_dim);
      for (final id in ids) {
        final s = _embScale[id];
        for (var d = 0; d < _dim; d++) {
          v[d] += _emb[id * _dim + d] * s;
        }
      }
      x.add(v);
    }
    final forward = _fwd.run(x);
    final backward = _bwd.run(x.reversed.toList()).reversed.toList();
    final tags = <String>[];
    final pooled = Float32List(2 * _hidden)..fillRange(0, 2 * _hidden, -1e9);
    for (var t = 0; t < n; t++) {
      final h = Float32List(2 * _hidden)
        ..setAll(0, forward[t])
        ..setAll(_hidden, backward[t]);
      for (var k = 0; k < h.length; k++) {
        if (h[k] > pooled[k]) pooled[k] = h[k];
      }
      var best = 0;
      var bestScore = -double.infinity;
      for (var c = 0; c < _tags.length; c++) {
        var s = _tagB[c];
        for (var k = 0; k < h.length; k++) {
          s += _tagW[c * h.length + k] * h[k];
        }
        if (s > bestScore) {
          bestScore = s;
          best = c;
        }
      }
      tags.add(_tags[best]);
    }
    final scores = [
      for (var c = 0; c < _intents.length; c++)
        _intB[c] + [for (var k = 0; k < pooled.length; k++) _intW[c * pooled.length + k] * pooled[k]].fold<double>(0, (a, b) => a + b),
    ];
    final top = scores.reduce(math.max);
    final sum = scores.map((s) => math.exp(s - top)).fold<double>(0, (a, b) => a + b);
    final intent = scores.indexOf(top);
    // The first word is what was asked: not part of the sentence.
    return Tagged(words.sublist(1), tags.sublist(1), _intents[intent], 1 / sum);
  }
}

/// One direction of the GRU, as PyTorch computes it (gates in the order r, z, n).
class _Gru {
  _Gru(this.h, this.d, this.wIh, this.wHh, this.bIh, this.bHh);

  final int h, d;
  final Float32List wIh, wHh, bIh, bHh;

  List<Float32List> run(List<Float32List> xs) {
    var state = Float32List(h);
    final out = <Float32List>[];
    final gi = Float32List(3 * h), gh = Float32List(3 * h);
    for (final x in xs) {
      for (var r = 0; r < 3 * h; r++) {
        var a = bIh[r];
        for (var k = 0; k < d; k++) {
          a += wIh[r * d + k] * x[k];
        }
        gi[r] = a;
        var b = bHh[r];
        for (var k = 0; k < h; k++) {
          b += wHh[r * h + k] * state[k];
        }
        gh[r] = b;
      }
      final next = Float32List(h);
      for (var k = 0; k < h; k++) {
        final r = _sigmoid(gi[k] + gh[k]);
        final z = _sigmoid(gi[h + k] + gh[h + k]);
        final nn = _tanh(gi[2 * h + k] + r * gh[2 * h + k]);
        next[k] = (1 - z) * nn + z * state[k];
      }
      state = next;
      out.add(next);
    }
    return out;
  }

  static double _sigmoid(double x) => 1 / (1 + math.exp(-x));
  static double _tanh(double x) {
    final e = math.exp(2 * x.clamp(-20, 20));
    return (e - 1) / (e + 1);
  }
}
