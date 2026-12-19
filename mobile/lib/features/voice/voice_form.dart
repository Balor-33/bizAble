/// Filling any form by voice, one field at a time, top to bottom: the app asks for a field,
/// hears the answer, puts it in, and goes on to the next, until every field has been asked.
/// Then it reads the form back and saves when the owner says yes, or changes what they name.
///
/// Every form in the app is filled the same way, by [WaterfallVoice] and the same reader
/// ([FieldReader], with BizAble's own model on the phone). A form only says what its fields
/// are ([VoiceForm.fields]): what each one is (a product, a quantity, rupees, a name...), the
/// question, and how to put an answer in.
///
/// An answer may say more than was asked ("दुई वटा बटुवा ५५० मा" when asked for the item):
/// what it says for fields further down is put in too, and those are not asked again.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../app/speech_input.dart';
import '../../data/api/api_client.dart' show ApiException;
import '../../app/voice_session.dart';
import '../../domain/business_metrics.dart';
import '../../domain/product.dart';
import '../../l10n/l10n.dart';
import '../../l10n/ne.dart';
import '../assistant/speech_bridge.dart';
import '../invoices/form_tagger.dart';
import '../invoices/voice_fill.dart';

/// What a field holds, which decides how an answer is read.
enum FieldKind {
  /// A product from the inventory.
  product,

  /// A product, or else words saying what it was (an expense: "पसलको भाडा").
  productOrText,

  /// How many: a number, with a unit if said ("डेढ किलो"), or "all" when there is a most.
  quantity,

  /// Rupees.
  money,

  /// A discount: in percent ("१० प्रतिशत") or rupees ("५० रुपैयाँ").
  discount,

  /// A Nepal mobile number.
  phone,

  /// A person's name.
  name,

  /// Words, kept as they were said: a note, a reason, a place.
  text,

  /// One of a few choices.
  choice,

  /// Yes or no.
  yesNo,

  /// "Anything else?": no, yes, or the next item said straight away.
  more,
}

/// A field that an answer to another field may fill on the way ("२ वटा बटुवा" asked for the
/// item fills the quantity too).
enum VoiceSlot { quantity, rate, paidBy, name, phone, discount }

/// One of a [FieldKind.choice] field's choices, and the words that name it.
class VoiceChoice<T> {
  const VoiceChoice(this.value, this.label, [this.words = const []]);
  final T value;

  /// As shown (English; its Nepali comes from the translations).
  final String label;

  /// More ways to say it, in any language.
  final List<String> words;
}

/// What an answer said for a field.
class FieldAnswer {
  const FieldAnswer({
    this.product,
    this.number,
    this.total = false,
    this.percent = false,
    this.text,
    this.choice,
    this.yes,
    this.said,
  });

  final Product? product;

  /// A quantity (in the field's unit) or rupees.
  final num? number;

  /// [number] is rupees for all of them, not each ("जम्मा ११००").
  final bool total;

  /// A discount in percent (else rupees).
  final bool percent;
  final String? text;
  final Object? choice;
  final bool? yes;

  /// Everything the sentence said, for the fields further down.
  final FormSaid? said;
}

/// A form field, as a voice form sees it.
class VoiceField {
  VoiceField({
    required this.id,
    required this.kind,
    required this.label,
    required this.question,
    required this.apply,
    this.value,
    this.optional = false,
    this.group,
    this.slot,
    this.choices = const [],
    this.match,
    this.unit,
    this.max,
    this.buying = false,
    this.aliases = const [],
  });

  /// Stays the same while the form is filled ("l0.qty").
  final String id;
  final FieldKind kind;

  /// Its name, as said back and as the owner names it to change it ("Price of Woven coin purse").
  final String label;
  final String question;

  /// Puts an answer in. Returns what to tell the owner when it can't ("Only 3 in stock."), or null.
  final FutureOr<String?> Function(FieldAnswer answer) apply;

  /// What it holds now, as said back ("2 pieces"); null or empty when nothing.
  final String? Function()? value;

  /// The owner may skip it.
  final bool optional;

  /// Fields of one item share a group: an answer fills only its own item's fields, or ones
  /// with no group (how it is paid, the customer).
  final String? group;
  final VoiceSlot? slot;
  final List<VoiceChoice<Object?>> choices;

  /// For a choice: works out the choice from the answer, in place of the choices' words.
  final Object? Function(Heard heard)? match;

  /// For a quantity: the product's unit, so "500 ग्राम" of something counted in kg is 0.5.
  final String? unit;

  /// For a quantity or rupees: the most it can be ("all" means this).
  final num? max;

  /// For a product: one being bought (found even when none are left).
  final bool buying;

  /// More words that name the field, to change it ("dar", "price").
  final List<String> aliases;

  String? get now {
    final v = value?.call();
    return v == null || v.trim().isEmpty ? null : v;
  }
}

/// A form that can be filled by voice.
abstract class VoiceForm {
  /// The fields, in order, as the form is now: an item added, or a field shown because of an
  /// earlier answer (the mobile number once eSewa is chosen), changes the list.
  List<VoiceField> fields();

  /// The whole form, said back before saving.
  String readBack() => [
        for (final f in fields())
          if (f.kind != FieldKind.more && f.now != null) '${f.label}: ${f.now}',
      ].join('. ');

  /// Reads the form back and waits for yes before saving. Off for a one-field form.
  bool get confirmFirst => true;

  /// Saves, as the form's own button does. False when something must be fixed first.
  Future<bool> save();

  /// More items said in one answer than were asked for ("बटुवा र झोला"): forms with a list
  /// of items add them. Returns the ids of the fields filled so.
  Future<Set<String>> addItems(List<SpokenItem> items) async => const {};
}

/// Fills a [VoiceForm] one field at a time (see the top of this file).
class WaterfallVoice {
  WaterfallVoice({required this.talk, required this.reader, required this.form, required this.running});

  final VoiceTalk talk;
  final FieldReader reader;
  final VoiceForm form;

  /// False once the owner stopped, or the screen closed.
  final bool Function() running;

  /// Fields asked (or filled by another answer), not to be asked again.
  final _settled = <String>{};

  /// Optional fields the owner skipped: asked again if a later answer makes them needed (the
  /// mobile number, once the payment is changed to eSewa).
  final _skipped = <String>{};

  /// To say before the next question: what was filled, or why not.
  String? _before;

  /// The answer heard and not yet used: the first sentence (from the Assistant), or an answer
  /// to "anything else?" that named the next item.
  Heard? _carry;

  var _misses = 0;

  /// Cancelled in a question asked inside an answer ("Which one:").
  var _over = false;
  final _tries = <String, int>{};

  /// Runs the conversation to the end: saved, left on screen, or stopped. [first]: something
  /// already said, taken as the answer to the first question.
  Future<void> run({Heard? first}) async {
    _carry = first;
    // Once, before the first question: how to stop at any time.
    if (first == null) _before = tr('To stop at any time, say cancel.');
    if (!await _fillAll()) return;
    if (!form.confirmFirst) {
      await _save();
      return;
    }
    await _confirm();
  }

  /// Saves the form. When it can't be (something to fix, no connection, the server said no),
  /// says so; what was filled in stays on screen to save with the button.
  Future<void> _save() async {
    String? why;
    try {
      if (await form.save()) return;
    } on ApiException catch (e) {
      why = e.message;
    } catch (e) {
      debugPrint('Saving by voice failed: $e');
      why = tr('Something went wrong.');
    }
    if (!running()) return;
    await talk.say(why == null
        ? tr('It isn’t saved yet. Check what is marked on screen, then tap the button below to save.')
        : tr('It couldn’t be saved: {reason} What you said stays on screen; tap the button below to try again.', {'reason': why}));
  }

  VoiceField? get _next => form
      .fields()
      .where((f) => !_settled.contains(f.id) || (_skipped.contains(f.id) && !f.optional && f.now == null))
      .firstOrNull;

  /// Asks every field not yet asked, in order. False when the conversation ended.
  Future<bool> _fillAll() async {
    while (running() && !_over) {
      final field = _next;
      if (field == null) return true;
      final heard = _carry ?? await _hear(_question(field));
      _carry = null;
      if (heard == null) {
        if (!running() || talk.problem == null) return false;
        if (talk.problem == VoiceProblem.nothingHeard && ++_misses < 2) continue;
        await talk.say('${talk.explainProblem(talk.problem!)} ${tr('Fill in the rest on screen.')}');
        return false;
      }
      _misses = 0;
      if (_cancels(heard)) {
        await _cancelled();
        return false;
      }
      if (_says(heard, _backWords) && _words(heard).length <= 3) {
        _back(field);
        continue;
      }
      await _answer(field, heard);
    }
    return false;
  }

  String _question(VoiceField f) {
    final now = f.now;
    if (now != null && f.kind != FieldKind.more) {
      return '${f.question} ${tr('Now: {value}. Say a new one, or yes to keep it.', {'value': now})}';
    }
    if (f.optional) return '${f.question} ${tr('Or say skip.')}';
    return f.question;
  }

  Future<Heard?> _hear(String question) async {
    final before = _before;
    _before = null;
    return talk.ask(before == null ? question : '$before $question');
  }

  /// Back to the field asked before [field].
  void _back(VoiceField field) {
    final all = form.fields();
    final at = all.indexWhere((f) => f.id == field.id);
    for (var i = at - 1; i >= 0; i--) {
      if (_settled.remove(all[i].id)) {
        _before = tr('Going back.');
        return;
      }
    }
    _before = tr('This is the first question.');
  }

  /// Puts [heard] into [field] (and anything else it says into the fields further down).
  Future<void> _answer(VoiceField field, Heard heard) async {
    final now = field.now;
    final yesNo = reader.yesNo(heard);
    final short = _words(heard).length <= 3 && FieldReader._numbers(heard).isEmpty;
    final asksYesNo = field.kind == FieldKind.yesNo || field.kind == FieldKind.more;
    // "skip", "छैन": an optional field is left empty.
    if (field.optional && !asksYesNo && (_says(heard, _skipWords) || (yesNo == false && short))) {
      _settled.add(field.id);
      _skipped.add(field.id);
      _before = tr('Skipped.');
      return;
    }
    // "yes", "ठिक छ": what is there already stays.
    if (now != null && !asksYesNo && yesNo == true && short) {
      _settled.add(field.id);
      _skipped.remove(field.id);
      return;
    }
    var answer = reader.read(field, heard);
    if (answer != null && answer.choice is List<Product>) {
      answer = await _which(answer.choice! as List<Product>, field);
      if (answer == null) return;
    }
    if (answer == null) {
      _missed(field, _hint(field, heard));
      return;
    }
    if (answer.text == _notInStock) {
      _missed(field, tr('“{name}” is not in your inventory.', {'name': answer.said?.items.firstOrNull?.said ?? ''}));
      return;
    }
    final problem = await field.apply(answer);
    if (!running()) return;
    if (problem != null) {
      _missed(field, problem);
      return;
    }
    _settled.add(field.id);
    _skipped.remove(field.id);
    final told = <String>[if (field.kind != FieldKind.more && field.now != null) field.now!];
    told.addAll(await _alsoFill(field, answer, heard));
    // "हो, झोला पनि" to "anything else?": the new item's question is answered already.
    if (field.kind == FieldKind.more && answer.product != null) _carry = heard;
    _before = told.isEmpty ? null : '${told.join('. ')}.';
  }

  /// Not understood, or not possible: said, and asked again; after the second time the field
  /// is left for the screen.
  void _missed(VoiceField field, String why) {
    final tries = _tries[field.id] = (_tries[field.id] ?? 0) + 1;
    if (tries >= 2 && field.kind != FieldKind.more) {
      _settled.add(field.id);
      _before = '$why ${tr('I’ll leave {field} for you to fill in on screen.', {'field': field.label})}';
      return;
    }
    if (tries >= 2) {
      // "Anything else?" not understood twice: taken as no.
      _settled.add(field.id);
      _before = null;
      return;
    }
    _before = why;
  }

  /// Two or more products fit what was said: asks which.
  Future<FieldAnswer?> _which(List<Product> choices, VoiceField field) async {
    final names = choices.map((p) => p.name).toList();
    final list = names.length == 2
        ? tr('{a} or {b}?', {'a': names[0], 'b': names[1]})
        : '${names.sublist(0, names.length - 1).join(', ')} ${tr('or')} ${names.last}?';
    final heard = await _hear('${tr('Which one:')} $list');
    if (heard == null) return null;
    if (_cancels(heard)) {
      _over = true;
      await _cancelled();
      return null;
    }
    final picked = reader.sale.pick(choices, heard) ?? reader.read(field, heard)?.product;
    if (picked == null || !choices.contains(picked)) {
      _missed(field, tr('I didn’t get which one.'));
      return null;
    }
    return FieldAnswer(product: picked);
  }

  String _hint(VoiceField field, Heard heard) => switch (field.kind) {
        FieldKind.product => tr('Say the name of a product from your inventory.'),
        FieldKind.quantity => tr('Please say a number, like 2 or 1.5.'),
        FieldKind.money => tr('Please say the amount in rupees, like 550.'),
        FieldKind.discount => tr('Say a percent, like 10 percent, or rupees, like 50 rupees.'),
        FieldKind.phone => tr('I need the 10-digit mobile number, starting with 98 or 97.'),
        FieldKind.name => tr('I didn’t get the name.'),
        FieldKind.choice => tr('Please say one of: {choices}.', {'choices': [for (final c in field.choices) tr(c.label)].join(', ')}),
        FieldKind.yesNo || FieldKind.more => tr('Please say yes or no.'),
        _ => tr('I didn’t get that.'),
      };

  /// What [heard] says for the fields after [field]: its own item's quantity and price, how
  /// it is paid, the customer; and more items, for a form with a list of them.
  Future<List<String>> _alsoFill(VoiceField field, FieldAnswer answer, Heard heard) async {
    const reads = {FieldKind.product, FieldKind.quantity, FieldKind.money, FieldKind.more, FieldKind.name, FieldKind.choice};
    if (!reads.contains(field.kind)) return const [];
    final said = answer.said ?? reader.formSaid(field, heard);
    if (said == null) return const [];
    final told = <String>[];
    final items = said.items;
    if ((field.kind == FieldKind.product || field.kind == FieldKind.more) && items.length > 1) {
      final extra = items.skip(1).where((i) => i.productId != null).toList();
      if (extra.isNotEmpty) {
        final filled = await form.addItems(extra);
        _settled.addAll(filled);
        if (filled.isNotEmpty) told.add([for (final i in extra) i.said].join(', '));
      }
    }
    final all = form.fields();
    final at = all.indexWhere((f) => f.id == field.id);
    final item = items.firstOrNull;
    // A discount only when it is said as one ("छुट", "off", "प्रतिशत").
    final discountSaid = SaleFromSpeech.discount(heard.command).$3 != null;
    for (final f in all.skip(at + 1)) {
      if (_settled.contains(f.id) || f.slot == null || (f.group != null && f.group != field.group)) continue;
      final FieldAnswer? a = switch (f.slot!) {
        VoiceSlot.quantity when item?.quantity != null => () {
            final q = f.unit == null ? item!.quantity : SaleFromSpeech.inUnit(item!.quantity!, item.unit, f.unit!);
            return q == null ? null : FieldAnswer(number: q);
          }(),
        VoiceSlot.rate when item?.rate != null => FieldAnswer(number: item!.rate, total: item.rateIsTotal),
        VoiceSlot.paidBy when said.paidBy != null => FieldAnswer(choice: said.paidBy),
        VoiceSlot.name when said.name != null && field.kind != FieldKind.name => FieldAnswer(text: said.name),
        VoiceSlot.phone when said.phone != null => FieldAnswer(text: said.phone),
        VoiceSlot.discount when said.discountPercent != null && discountSaid => FieldAnswer(number: said.discountPercent, percent: true),
        VoiceSlot.discount when said.discountRupees != null && discountSaid => FieldAnswer(number: said.discountRupees),
        _ => null,
      };
      if (a == null) continue;
      final problem = await f.apply(a);
      if (problem != null) {
        told.add(problem);
        continue;
      }
      _settled.add(f.id);
      if (f.now != null) told.add(f.now!);
    }
    return told;
  }

  /// Reads the form back; saves on yes; on a field named, changes it (straight away when the
  /// new value was said with it: "दर ६००"), then reads it back again.
  Future<void> _confirm() async {
    var asking = '';
    for (var round = 0; round < 8 && running(); round++) {
      final back = form.readBack().trim();
      final question = asking.isNotEmpty
          ? asking
          : '${back.isEmpty || back.endsWith('.') ? back : '$back.'} ${tr('Say yes to save, or say what to change.')}'.trim();
      asking = '';
      final heard = await _hear(question);
      if (heard == null) {
        if (!running() || talk.problem == null) return;
        if (talk.problem == VoiceProblem.nothingHeard && ++_misses < 2) continue;
        await talk.say(tr('I’ll leave it on screen. Check it, then tap the button below to save.'));
        return;
      }
      _misses = 0;
      if (_cancels(heard)) {
        await _cancelled();
        return;
      }
      final target = _named(heard);
      // "केही चेन्ज गर्नु पर्छ", "मिलेन", "ठिक छैन": something to change, never a yes.
      final change = _says(heard, _changeWords);
      final yes = change ? false : reader.yesNo(heard);
      if (target == null) {
        if (yes == true) {
          await _save();
          return;
        }
        if (yes == false) {
          asking = tr('What should I change? Say its name, like quantity, price or payment.');
        } else {
          _before = tr('I didn’t get that.');
        }
        continue;
      }
      // The new value said with the name: put in at once.
      const direct = {FieldKind.quantity, FieldKind.money, FieldKind.phone, FieldKind.choice, FieldKind.discount};
      if (direct.contains(target.kind)) {
        final answer = reader.read(target, heard);
        if (answer != null && await target.apply(answer) == null) {
          _before = target.now == null ? null : '${target.label}: ${target.now}.';
          // A field it made needed (the mobile number for eSewa) is asked now.
          if (!await _fillAll()) return;
          continue;
        }
      }
      _settled.remove(target.id);
      _tries.remove(target.id);
      if (!await _fillAll()) return;
    }
  }

  /// The field the owner named ("quantity of the purse", "दर", "payment"), or null.
  VoiceField? _named(Heard heard) {
    // Nepali words for goods count as the product's English name: "batuwa" is a purse.
    final heardWords = _words(heard);
    final said = ' ${[...heardWords, for (final w in heardWords) ...?nepaliGoods[w]?.split(' ')].join(' ')} ';
    VoiceField? best;
    var bestScore = 0;
    for (final f in form.fields()) {
      if (f.kind == FieldKind.more) continue;
      var score = 0;
      for (final name in [f.label, ...f.aliases, ..._kindWords[f.kind] ?? const <String>[]]) {
        for (final variant in {name, ne[name] ?? name}) {
          final words = _romanWords(variant);
          if (words.isEmpty) continue;
          if (said.contains(' ${words.join(' ')} ')) score += words.length * 2;
        }
      }
      // One word of a product's name is enough to say which item: "purse".
      for (final alias in f.aliases) {
        for (final w in _romanWords(alias)) {
          if (w.length >= 4 && said.contains(' $w ')) score += 1;
        }
      }
      if (score > bestScore) {
        best = f;
        bestScore = score;
      }
    }
    return best;
  }

  static const _kindWords = <FieldKind, List<String>>{
    FieldKind.quantity: ['quantity', 'how many', 'qty', 'kati', 'sankhya', 'matra', 'number of'],
    FieldKind.money: ['price', 'rate', 'dar', 'mol', 'cost', 'amount', 'rakam', 'paisa', 'rupees'],
    FieldKind.phone: ['phone', 'mobile', 'number', 'nambar', 'mobail'],
    FieldKind.name: ['name', 'naam', 'nam'],
    FieldKind.discount: ['discount', 'chhut', 'chut'],
    FieldKind.product: ['item', 'product', 'saman', 'maal'],
    FieldKind.text: ['note', 'reason', 'karan'],
  };

  static const _skipWords = ['skip', 'next', 'pardaina', 'pardain', 'chaidaina', 'chahidaina', 'chahindain', 'chaindaina',
      'chaindain', 'chhaina', 'chhain', 'kehi chhaina', 'kei chhaina', 'kunai pani chhain', 'nothing', 'none', 'no need',
      'not needed', 'chhodnus', 'chhodnuhos', 'chhodidinus', 'chhod'];
  static const _stopWords = ['stop', 'roknus', 'roknuhos', 'rok', 'roka', 'band garnus', 'band garnuhos', 'pugyo bas'];
  // Never part of an answer, so they cancel however they are said: "यो खारेज गर्नुहोस्".
  static const _cancelWords = ['cancel', 'abort', 'ebort', 'kyansal', 'kansal', 'kharej', 'kharij', 'khaarej', 'khaarij',
      'radd', 'radda', 'rad garnus', 'rad garnuhos', 'kharej garnus', 'kharij garnuhos'];
  static const _changeWords = ['change', 'chenj', 'chainj', 'chenja', 'pariwartan', 'badal', 'badalnu', 'badalnus',
      'badalnuhos', 'sachyau', 'sachyaunu', 'sachyaunus', 'sachyaunuhos', 'milaunu', 'milaunus', 'milaunuhos', 'milen',
      'milena', 'galat', 'wrong', 'edit', 'fix', 'thik chhain', 'thik chhaina', 'thik bhaena', 'thik bhayen', 'not right',
      'not correct', 'mistake'];

  /// Cancel ("खारेज गर्नुहोस्", abort) said at any question, or stop said alone.
  static bool _cancels(Heard heard) =>
      _says(heard, _cancelWords) || (_says(heard, _stopWords) && _words(heard).length <= 3);

  Future<void> _cancelled() =>
      talk.say(tr('Okay, cancelled. Nothing was saved; what is filled in stays on screen.'));
  static const _backWords = ['back', 'go back', 'previous', 'pachhadi', 'agadiko', 'aghillo', 'pahileko'];

  static List<String> _romanWords(String text) =>
      toRomanTranscript(text.toLowerCase()).toLowerCase().split(RegExp(r'[^a-z0-9.]+')).where((w) => w.isNotEmpty).toList();

  static List<String> _words(Heard heard) => _romanWords(heard.said.trim().isEmpty ? heard.command : heard.said);

  static bool _says(Heard heard, List<String> words) {
    final said = ' ${_words(heard).join(' ')} ';
    return words.any((w) => said.contains(' $w '));
  }
}

/// A marker: the answer named a product that is not in the inventory.
const _notInStock = '\u0000not-in-inventory';

/// Reads one answer for one field, on the phone: BizAble's own model ([FormTagger]), told
/// what was asked, marks the words; the rules read what it leaves.
class FieldReader {
  FieldReader({required this.products, required BusinessMetrics metrics})
      : sale = SaleFromSpeech(products: products, metrics: metrics);

  final List<Product> products;
  final SaleFromSpeech sale;

  /// What the model is told was asked, for [field].
  static Asked askedFor(VoiceField field) => switch (field.kind) {
        FieldKind.product || FieldKind.productOrText => Asked.items,
        FieldKind.quantity => Asked.qty,
        FieldKind.money => Asked.rate,
        FieldKind.discount => Asked.change,
        FieldKind.phone => Asked.phone,
        FieldKind.name => Asked.name,
        FieldKind.choice => field.slot == VoiceSlot.paidBy ? Asked.payment : Asked.none,
        FieldKind.yesNo => Asked.confirm,
        FieldKind.more => Asked.more,
        FieldKind.text => Asked.none,
      };

  /// Everything [heard] says, as the model reads it after [field]'s question.
  FormSaid? formSaid(VoiceField field, Heard heard, {bool? buying}) =>
      sale.read(heard, askedAs: askedFor(field), buying: buying ?? field.buying);

  bool? yesNo(Heard heard) {
    final t = ' ${WaterfallVoice._words(heard).join(' ')} ';
    // Not okay first: "ठिक छैन" has "ठिक" in it, as "होइन" has "हो".
    if (RegExp(r' (?:chhaina|chhain|chaina|hoina|hoin|haina|hain|pugyo|sakiyo|bas|nothing else|thats all|that is all|'
            r'enough|aru chhaina|arko chhaina|thik chhain|thik bhaena|milen|milena) ')
        .hasMatch(t)) {
      return false;
    }
    final yes = SaleFromSpeech.yesNo(heard);
    if (yes != null) return yes;
    // "हुन्छ" is written "hunchh"; "ओके", "सेभ गर्नुहोस्" as said.
    if (RegExp(r' (?:thik|thikai|hunchh|hunchha|huncha|hunx|hunchaa|hajur|ho|hoo|oke|okay|ok|sebh|save) ').hasMatch(t)) {
      return true;
    }
    // A short "हो" that speech to text wrote as English "Oh".
    if (t.trim() == 'oh') return true;
    return null;
  }

  /// What [heard] says for [field]; null when nothing for it was heard.
  FieldAnswer? read(VoiceField field, Heard heard) => switch (field.kind) {
        FieldKind.product => _product(field, heard),
        FieldKind.productOrText => _product(field, heard, orText: true),
        FieldKind.quantity => _quantity(field, heard),
        FieldKind.money => _money(field, heard),
        FieldKind.discount => _discount(heard),
        FieldKind.phone => _phone(heard),
        FieldKind.name => _name(heard),
        FieldKind.text => _text(heard),
        FieldKind.choice => _choice(field, heard),
        FieldKind.yesNo => switch (yesNo(heard)) { null => null, final yes => FieldAnswer(yes: yes) },
        FieldKind.more => _more(field, heard),
      };

  FieldAnswer? _product(VoiceField field, Heard heard, {bool orText = false}) {
    var said = formSaid(field, heard)!;
    // None left to sell: found as if buying, so the form can say so.
    if (!field.buying && said.choice == null && !said.items.any((i) => i.productId != null)) {
      final asBought = formSaid(field, heard, buying: true)!;
      if (asBought.items.any((i) => i.productId != null) || asBought.choice != null) said = asBought;
    }
    if (said.choice != null) return FieldAnswer(choice: said.choice!.choices, said: said);
    final item = said.items.where((i) => i.productId != null).firstOrNull;
    if (item != null) {
      return FieldAnswer(product: products.firstWhere((p) => p.id == item.productId), said: said);
    }
    final text = _text(heard)?.text;
    if (orText) return text == null ? null : FieldAnswer(text: text, said: said);
    if (said.items.any((i) => i.said.isNotEmpty)) return FieldAnswer(text: _notInStock, said: said);
    // Said just as it sounds, alone: "ल्यापटप स्लिभ".
    final byName = products.where((p) => p.name.toLowerCase() == (text ?? '').toLowerCase()).firstOrNull;
    return byName == null ? null : FieldAnswer(product: byName, said: said);
  }

  static final _numberRe = RegExp(r'(?<![\w.])(\d+(?:\.\d+)?)(?![\w.])');
  static final _phoneRe = RegExp(r'9[78]\d{8}');

  /// The numbers said, not counting a phone number.
  static List<num> _numbers(Heard heard) => [
        for (final m in _numberRe.allMatches(heard.command.replaceAll(_phoneRe, ' '))) num.parse(m.group(1)!),
      ];

  static final _allRe = RegExp(r'\b(?:all|sabai|sabbai|sabbi|everything|purai|pura|jati|all of it|sab)\b');

  FieldAnswer? _quantity(VoiceField field, Heard heard) {
    final roman = WaterfallVoice._words(heard).join(' ');
    if (field.max != null && _allRe.hasMatch(roman) && _numbers(heard).isEmpty) return FieldAnswer(number: field.max);
    final said = formSaid(field, heard)!;
    final item = said.items.where((i) => i.quantity != null).firstOrNull;
    num? q = item?.quantity;
    String? unit = item?.unit;
    if (q == null) {
      final numbers = _numbers(heard);
      if (numbers.isEmpty) {
        // "एउटा", "one", "a piece".
        if (RegExp(r'\b(?:euta|eutai|ek|one|a single|single|just one)\b').hasMatch(roman)) q = 1;
        if (RegExp(r'\b(?:aadha|adha|half)\b').hasMatch(roman)) q = 0.5;
        if (RegExp(r'\b(?:none|zero|nothing|shunya|sunya|kehi chhaina|kei chhaina|chhaina|chhain)\b').hasMatch(roman)) q = 0;
      } else {
        q = numbers.first;
      }
      final u = RegExp(r'\b(kg|g|l|ml|pcs|dozen|packet|box|bottle)\b').firstMatch(heard.command);
      unit = u?.group(1);
    }
    if (q == null || q < 0) return null;
    if (field.unit != null) {
      final inUnit = SaleFromSpeech.inUnit(q, unit, field.unit!);
      q = inUnit ?? q;
    }
    return FieldAnswer(number: q, said: said);
  }

  static final _totalRe = RegExp(r'\b(?:jamma|jammai|total|kul|altogether|sabaiko|sabai garera|in all|for all|for both|dubaiko|dubai ko)\b');

  FieldAnswer? _money(VoiceField field, Heard heard) {
    final roman = WaterfallVoice._words(heard).join(' ');
    if (field.max != null && _allRe.hasMatch(roman) && _numbers(heard).isEmpty) return FieldAnswer(number: field.max);
    final said = formSaid(field, heard)!;
    final total = _totalRe.hasMatch(roman);
    final item = said.items.where((i) => i.rate != null).firstOrNull;
    num? rupees = item?.rate ?? said.amount;
    if (rupees == null) {
      final numbers = _numbers(heard);
      if (numbers.isEmpty) return null;
      rupees = numbers.last;
    }
    if (rupees <= 0) return null;
    return FieldAnswer(number: rupees, total: total || (item?.rateIsTotal ?? false), said: said);
  }

  FieldAnswer? _discount(Heard heard) {
    final (pct, rs, _) = SaleFromSpeech.discount(heard.command);
    if (pct != null) return FieldAnswer(number: pct, percent: true);
    if (rs != null) return FieldAnswer(number: rs);
    final roman = WaterfallVoice._words(heard).join(' ');
    final numbers = _numbers(heard);
    if (numbers.isEmpty) return null;
    final percent = RegExp(r'\b(?:percent|pratishat|pratisat|pratishet|parsent)\b').hasMatch(roman) || heard.said.contains('%');
    return FieldAnswer(number: numbers.last, percent: percent && numbers.last <= 100);
  }

  FieldAnswer? _phone(Heard heard) {
    final digits = sale.phone(heard) ?? formSaid(_phoneField, heard)?.phone;
    return digits == null ? null : FieldAnswer(text: digits);
  }

  static final _phoneField = VoiceField(id: '', kind: FieldKind.phone, label: '', question: '', apply: (_) => null);

  FieldAnswer? _name(Heard heard) {
    final n = sale.read(heard, asked: tr('What is the customer’s name?')).name ?? sale.name(heard);
    return n == null || n.trim().isEmpty ? null : FieldAnswer(text: n.trim());
  }

  /// The words as said: "it is", "नाम" in front and "हो", "please" after left off.
  FieldAnswer? _text(Heard heard) {
    var t = heard.said
        .replaceAll(RegExp(r'^\s*(?:it is|it’s|it' "'" r's|this is|write|लेख्नुहोस्|लेख)\s+', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+(?:हो|लेख्नुहोस्|please)\s*[।.!]?\s*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'[।.]$'), '');
    if (t.isEmpty) return null;
    if (RegExp(r'^[a-z]').hasMatch(t)) t = '${t[0].toUpperCase()}${t.substring(1)}';
    return FieldAnswer(text: t);
  }

  FieldAnswer? _choice(VoiceField field, Heard heard) {
    final custom = field.match?.call(heard);
    if (custom != null) return FieldAnswer(choice: custom);
    // Plurals said as one: "litres", "packets".
    String one(String w) => w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.substring(0, w.length - 1) : w;
    final heardWords = WaterfallVoice._words(heard).map(one).toList();
    final said = ' ${heardWords.join(' ')} ';
    final keys = heardWords.map(SaleFromSpeech.soundKey).where((k) => k.length >= 2).toSet();
    Object? best;
    var bestScore = 0;
    var tie = false;
    for (final c in field.choices) {
      var score = 0;
      for (final name in {c.label, ne[c.label] ?? c.label, ...c.words}) {
        final words = WaterfallVoice._romanWords(name).map(one).toList();
        if (words.isEmpty) continue;
        if (said.contains(' ${words.join(' ')} ')) {
          score = score < words.length * 2 ? words.length * 2 : score;
        } else if (words.length == 1 && SaleFromSpeech.soundKey(words.single).length >= 3 &&
            keys.contains(SaleFromSpeech.soundKey(words.single))) {
          score = score < 1 ? 1 : score;
        }
      }
      if (score > bestScore) {
        best = c.value;
        bestScore = score;
        tie = false;
      } else if (score == bestScore && score > 0) {
        tie = true;
      }
    }
    // "the first one", "दोस्रो".
    if (bestScore == 0) {
      const ordinals = [
        ['first', 'pahilo'],
        ['second', 'dosro'],
        ['third', 'tesro'],
      ];
      for (final (i, words) in ordinals.indexed) {
        if (i < field.choices.length && words.any((w) => said.contains(' $w '))) return FieldAnswer(choice: field.choices[i].value);
      }
    }
    return bestScore == 0 || tie ? null : FieldAnswer(choice: best);
  }

  FieldAnswer? _more(VoiceField field, Heard heard) {
    final said = formSaid(field, heard)!;
    final item = said.items.where((i) => i.productId != null).firstOrNull;
    if (item != null) return FieldAnswer(yes: true, product: products.firstWhere((p) => p.id == item.productId), said: said);
    // A plain "no" ("छैन", "पुग्यो") is no, even where it sounds a little like a product.
    final yes = yesNo(heard);
    if (yes == false) return FieldAnswer(yes: false);
    if (said.choice != null) return FieldAnswer(yes: true, product: said.choice!.choices.first, said: said);
    return yes == null ? null : FieldAnswer(yes: yes);
  }
}
