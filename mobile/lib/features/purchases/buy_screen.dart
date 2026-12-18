import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../app/speech_input.dart';
import '../../app/voice_session.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../../l10n/l10n.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/latin_digits.dart';
import '../../ui/transaction_form_sheet.dart';
import '../../ui/voice_bar.dart';
import '../../ui/voice_conversation.dart';
import '../../ui/widgets.dart';
import '../assistant/demo_entry_interpreter.dart' show ChoiceReply;
import '../invoices/voice_fill.dart';

/// Buying stock: [BuyScreen], filling itself from [heard] when the owner said it in the
/// Assistant.
Future<void> openBuy(BuildContext context, AppState app, {Heard? heard}) async {
  app.speech.stop();
  await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => BuyScreen(appState: app, startWith: heard)),
  );
}

/// Stock bought from a dealer: each item from the inventory, how many, and what it cost.
/// Saving adds the stock and updates each product's cost price. It can be filled by voice,
/// as a conversation: BizAble asks for what is missing, reads it back, and saves on yes.
class BuyScreen extends StatefulWidget {
  const BuyScreen({super.key, required this.appState, this.startWith});

  final AppState appState;

  /// Starts filling by voice from this, said in the Assistant.
  final Heard? startWith;

  @override
  State<BuyScreen> createState() => _BuyScreenState();
}

class _BuyScreenState extends State<BuyScreen> {
  final _form = GlobalKey<FormState>();

  /// Each line: the product, quantity in its unit, and the cost of one ([InvoiceLineDraft.ratePaisa]).
  final List<InvoiceLineDraft> _lines = [InvoiceLineDraft()];
  bool _esewa = false;
  bool _saving = false;

  /// A conversation: its questions are said even without Voice Assisted, and shown.
  late final _voice = VoiceSession(app, conversation: true);
  bool _voiceRunning = false;

  AppState get app => widget.appState;
  bool get _canSpeak => app.speechInput.available || app.speechInput.onlineOn;

  @override
  void initState() {
    super.initState();
    final heard = widget.startWith;
    if (heard != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fillByVoice(first: heard);
      });
    }
  }

  @override
  void dispose() {
    _voice.stop();
    _voice.dispose();
    super.dispose();
  }

  Product? _product(String? id) => app.products.where((p) => p.id == id).firstOrNull;
  List<InvoiceLineDraft> get _filled => [for (final l in _lines) if (l.productId != null) l];
  int get _totalPaisa => _filled.fold(0, (sum, l) => sum + l.totalPaisa);
  static String _qty(num q) => q == q.roundToDouble() ? '${q.round()}' : '$q';

  // ---- Saving ----

  Future<bool> _save() async {
    if (!_form.currentState!.validate() || _filled.isEmpty) return false;
    setState(() => _saving = true);
    var pending = false;
    var saved = 0;
    for (final l in _filled) {
      final p = _product(l.productId)!;
      final q = num.parse(l.quantity);
      final each = ((l.ratePaisa ?? 0) / 100).round();
      final draft = TransactionDraft(
        type: TransactionType.expense,
        description: '${p.amountLabel(q)} × ${p.name}',
        category: 'Stock purchase',
        amount: (l.totalPaisa / 100).round(),
        quantity: q,
        unit: p.unit,
        unitPrice: each,
        paymentMethod: _esewa ? 'eSewa' : 'Cash',
        productId: p.id,
      );
      final record = await attempt(context, () => app.recordDraft(draft));
      if (!mounted) return false;
      if (record == null) break;
      pending |= record.isPending;
      saved++;
    }
    setState(() => _saving = false);
    if (saved < _filled.length) {
      // What was saved stays saved; the rest stays on screen to try again.
      setState(() => _lines.removeRange(0, saved));
      return false;
    }
    final text = pending
        ? tr('Purchase saved on this phone. It will be sent when you are back online.')
        : tr('Purchase saved: {total}. The stock and cost prices are updated.', {'total': Fmt.paisa(_totalPaisa)});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    if (_voiceRunning) await _voice.say(text);
    if (mounted) Navigator.of(context).pop(true);
    return true;
  }

  // ---- Filling by voice ----

  static String get _itemsQuestion => tr('What did you buy? Say each item, how many, and the price.');
  static String get _changeQuestion => tr('What should I change? Say the item and the new quantity or price, or the payment.');
  static String get _yesOrChange => tr('Say yes to save, or say what to change.');

  /// The line whose cost was asked for.
  String? _costOf;

  /// The line a change without a product name is about.
  String? _talkingAbout;

  String? _nextQuestion(ChoiceReply? choice) {
    if (choice != null) return '${choice.text} ${choice.choices.map((p) => p.name).join(', ')}?';
    if (_filled.isEmpty) return _itemsQuestion;
    final noCost = _filled.where((l) => l.ratePaisa == null).firstOrNull;
    if (noCost != null) {
      final p = _product(noCost.productId)!;
      _costOf = p.id;
      return tr('How much did {what} cost, in all?', {'what': '${p.amountLabel(num.parse(noCost.quantity))} ${p.name}'});
    }
    _costOf = null;
    return null;
  }

  String _readBack() {
    final items = [
      for (final l in _filled)
        tr('{what} for {total} rupees', {
          'what': '${_product(l.productId)!.amountLabel(num.parse(l.quantity))} ${_product(l.productId)!.name}',
          'total': Fmt.grouped((l.totalPaisa / 100).round()),
        }),
    ].join('. ');
    final total = tr('{total} rupees', {'total': Fmt.grouped((_totalPaisa / 100).round())});
    return '$items. ${tr('Total {total}, paid {how}.', {'total': total, 'how': _esewa ? tr('by eSewa') : tr('in cash')})}';
  }

  Future<bool> _confirm(String question) async {
    final heard = await _voice.ask(question);
    return heard != null && SaleFromSpeech.yesNo(heard) == true;
  }

  /// Puts what was said into the form; a filled field is changed only after a yes.
  Future<List<String>> _apply(FormSaid said) async {
    final told = <String>[];
    // The answer to "How much did it cost?": rupees for that line, in all.
    if (_costOf != null && !said.namesItems && said.amount != null) {
      final i = _lines.indexWhere((l) => l.productId == _costOf);
      if (i >= 0) {
        final q = num.parse(_lines[i].quantity);
        final each = (said.amount! * 100 / (q > 0 ? q : 1)).round();
        setState(() => _lines[i] = InvoiceLineDraft(
              productId: _lines[i].productId, quantity: _lines[i].quantity, unit: _lines[i].unit, ratePaisa: each));
        told.add(tr('{rate} rupees each.', {'rate': Fmt.grouped((each / 100).round())}));
      }
    } else {
      for (final item in said.items) {
        if (!mounted || !_voiceRunning) return told;
        if (item.productId == null && item.said.isNotEmpty) {
          told.add(tr('“{name}” is not in your inventory. Add it in Inventory first.', {'name': item.said}));
          continue;
        }
        final id = item.productId ??
            (_filled.any((l) => l.productId == _talkingAbout)
                ? _talkingAbout
                : (_filled.length == 1 ? _filled.single.productId : null));
        if (id == null) {
          if (_filled.isNotEmpty) told.add(tr('Say which item to change.'));
          continue;
        }
        final p = _product(id);
        if (p == null) continue;
        _talkingAbout = id;
        final i = _lines.indexWhere((l) => l.productId == id);
        final quantity = item.quantity == null ? null : SaleFromSpeech.inUnit(item.quantity!, item.unit, p.unit);
        if (item.quantity != null && quantity == null) {
          told.add(tr('{name} is counted in {unit}.', {'name': p.name, 'unit': tr(p.unit)}));
          continue;
        }
        if (item.remove) {
          if (i >= 0 && await _confirm(tr('Take {name} off the purchase?', {'name': p.name}))) {
            setState(() {
              _lines.removeAt(i);
              if (_lines.isEmpty) _lines.add(InvoiceLineDraft());
            });
            told.add(tr('{name} taken off.', {'name': p.name}));
          }
          continue;
        }
        final have = i < 0 ? null : num.tryParse(_lines[i].quantity);
        final count = quantity ?? have ?? 1;
        int? each;
        final rate = item.rate;
        if (rate != null) {
          final lineTotal = i < 0 ? null : _lines[i].totalPaisa / 100;
          final oldEach = i < 0 || _lines[i].ratePaisa == null ? null : _lines[i].ratePaisa! / 100;
          // Rupees alone, for a line already there: the total if nearer the old total than the old price each.
          final total = item.rateIsTotal ||
              (item.quantity == null &&
                  count > 1 &&
                  lineTotal != null &&
                  oldEach != null &&
                  (rate - lineTotal).abs() < (rate - oldEach).abs());
          each = ((total ? rate / count : rate) * 100).round();
        }
        if (i < 0) {
          setState(() {
            _lines.removeWhere((l) => l.productId == null);
            _lines.add(InvoiceLineDraft(productId: id, quantity: _qty(count), unit: p.unit, ratePaisa: each));
          });
          told.add(each == null
              ? tr('Added {what}.', {'what': '${p.amountLabel(count)} ${p.name}'})
              : tr('Added {what}, {rate} rupees each.', {
                  'what': '${p.amountLabel(count)} ${p.name}',
                  'rate': Fmt.grouped((each / 100).round()),
                }));
          continue;
        }
        var line = _lines[i];
        if (quantity != null && quantity != have) {
          if (await _confirm(tr('Change the quantity of {name} from {from} to {to}?',
              {'name': p.name, 'from': p.amountLabel(have ?? 0), 'to': p.amountLabel(quantity)}))) {
            line = InvoiceLineDraft(productId: id, quantity: _qty(quantity), unit: line.unit, ratePaisa: line.ratePaisa);
            told.add(tr('{name}: {amount}.', {'name': p.name, 'amount': p.amountLabel(quantity)}));
          }
        }
        if (each != null && each != line.ratePaisa && mounted && _voiceRunning) {
          final from = line.ratePaisa == null ? null : Fmt.grouped((line.ratePaisa! / 100).round());
          if (from == null ||
              await _confirm(tr('Change the price of {name} from {from} to {to} rupees each?',
                  {'name': p.name, 'from': from, 'to': Fmt.grouped((each / 100).round())}))) {
            line = InvoiceLineDraft(productId: id, quantity: line.quantity, unit: line.unit, ratePaisa: each);
            told.add(tr('{name}: {rate} rupees each.', {'name': p.name, 'rate': Fmt.grouped((each / 100).round())}));
          }
        }
        if (!identical(line, _lines[i])) setState(() => _lines[i] = line);
      }
    }
    if (!mounted || !_voiceRunning) return told;
    final paid = said.paidBy;
    if (paid == PaidBy.cash || paid == PaidBy.esewa) {
      final esewa = paid == PaidBy.esewa;
      if (esewa != _esewa) {
        setState(() => _esewa = esewa);
        told.add(esewa ? 'eSewa' : tr('Cash'));
      }
    }
    return told;
  }

  /// Fills the purchase from what the owner says, as a conversation: asks for what is
  /// missing (the items, then any cost not said), reads it back, takes changes, and saves
  /// on yes.
  Future<void> _fillByVoice({Heard? first}) async {
    if (_voiceRunning) return;
    setState(() => _voiceRunning = true);
    final reader = SaleFromSpeech(products: app.products, metrics: app.metrics);
    ChoiceReply? choice;
    var answer = first;
    var changing = false;
    var misses = 0;
    String? before;
    final asked = <String, int>{};
    try {
      while (mounted && _voiceRunning) {
        final question = _nextQuestion(choice);
        final last = question == null;
        final prompt = last ? (changing ? _changeQuestion : '${_readBack()} $_yesOrChange') : question;
        if (answer == null && (asked[prompt] = (asked[prompt] ?? 0) + 1) > 2) {
          await _voice.say(last
              ? tr('I’ll leave it on screen. Check it, then tap the button below to save.')
              : tr('Fill in the rest on screen.'));
          return;
        }
        if (answer == null) {
          answer = await _voice.ask(before == null ? prompt : '$before $prompt');
          before = null;
          if (!mounted || !_voiceRunning) return;
          if (answer == null) {
            final problem = _voice.problem;
            if (problem == null) return; // Stopped.
            if (problem == VoiceProblem.nothingHeard && ++misses < 2) continue;
            await _voice.say('${VoiceSession.explain(problem, app.speechInput)} ${tr('Fill in the rest on screen.')}');
            return;
          }
        }
        final heard = answer;
        answer = null;
        misses = 0;
        final said = reader.read(heard, asked: prompt, answering: choice, buying: true);
        if (!mounted || !_voiceRunning) return;
        choice = said.choice;
        if (last && !said.fills) {
          if (said.answer == true && !changing) {
            if (!await _save() && mounted) await _voice.say(tr('Something needs fixing first. It is marked on screen.'));
            return;
          }
          if (said.answer == false && !changing) {
            changing = true;
            continue;
          }
          if (changing && said.answer == false) {
            await _voice.say(tr('Okay. Check it on screen, then tap the button below to save.'));
            return;
          }
          before = tr('I didn’t get that.');
          continue;
        }
        final told = await _apply(said);
        if (!mounted || !_voiceRunning) return;
        changing = false;
        before = told.isEmpty && choice == null ? tr('I didn’t get that.') : (told.isEmpty ? null : told.join(' '));
      }
    } finally {
      if (mounted) setState(() => _voiceRunning = false);
    }
  }

  Future<void> _stopVoice() async {
    setState(() => _voiceRunning = false);
    await _voice.stop();
  }

  // ---- Screen ----

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizScaffold(
      appState: app,
      summary: '${tr('Buy stock')}. ${tr('Total {amount}.', {'amount': Fmt.paisa(_totalPaisa)})}',
      body: Column(
        children: [
          PageHeader(title: tr('Buy stock'), onBack: () => Navigator.of(context).pop()),
          VoiceConversation(session: _voice, maxHeight: 200),
          VoiceBar(session: _voice, language: app.language.label, showPrompt: false),
          Expanded(
            child: Form(
              key: _form,
              child: ListView(
                padding: EdgeInsets.fromLTRB(BizSpacing.page, BizSpacing.page, BizSpacing.page, scrollBottomPadding(context)),
                children: [
                  if (app.products.isEmpty)
                    BizCard(
                      child: Text(
                        tr('Add your products in Inventory first. A purchase adds to their stock.'),
                        style: TextStyle(color: p.muted, fontSize: BizType.readable),
                      ),
                    ),
                  if (_canSpeak && app.products.isNotEmpty) ...[
                    BizButton(
                      label: _voiceRunning ? tr('Stop voice') : tr('Fill by voice'),
                      icon: _voiceRunning ? BizIcons.close : BizIcons.mic,
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _voiceRunning ? _stopVoice : () => _fillByVoice(),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('Say what you bought and what it cost. BizAble asks for anything missing, reads it back, and saves when you say yes.'),
                      style: TextStyle(color: p.muted, fontSize: BizType.readable),
                    ),
                  ],
                  GroupLabel(tr('Items')),
                  for (final (i, line) in _lines.indexed) ...[
                    if (i > 0) Divider(height: 22, color: p.border),
                    _BuyLine(
                      key: ObjectKey(line),
                      line: line,
                      products: app.products,
                      onChanged: () => setState(() {}),
                      onRemove: _lines.length == 1 ? null : () => setState(() => _lines.removeAt(i)),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Align(
                    alignment: Alignment.centerLeft,
                    child: BizTextButton(
                      label: tr('Add another item'),
                      icon: BizIcons.plus,
                      onPressed: () => setState(() => _lines.add(InvoiceLineDraft())),
                    ),
                  ),
                  GroupLabel(tr('Paid by')),
                  Segmented<bool>(
                    label: tr('Paid by'),
                    options: [(false, tr('Cash')), (true, 'eSewa')],
                    selected: _esewa,
                    onChanged: (v) => setState(() => _esewa = v),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Text(tr('Total'), style: TextStyle(color: p.text, fontWeight: BizType.bold, fontSize: 18)),
                      ),
                      Text(
                        Fmt.paisa(_totalPaisa),
                        style: TextStyle(fontWeight: BizType.heavy, fontSize: 20, color: p.teal),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  BizButton(
                    label: _saving ? tr('Saving…') : tr('Save purchase'),
                    icon: BizIcons.check,
                    expand: true,
                    onPressed: _saving || _filled.isEmpty ? null : _save,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One item bought: the product, how many, and the cost of one.
class _BuyLine extends StatefulWidget {
  const _BuyLine({super.key, required this.line, required this.products, required this.onChanged, this.onRemove});

  final InvoiceLineDraft line;
  final List<Product> products;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  @override
  State<_BuyLine> createState() => _BuyLineState();
}

class _BuyLineState extends State<_BuyLine> {
  late final _quantity = TextEditingController(text: widget.line.productId == null ? '' : widget.line.quantity);
  late final _cost = TextEditingController(
    text: widget.line.ratePaisa == null ? '' : Fmt.trimZeros((widget.line.ratePaisa! / 100).toStringAsFixed(2)),
  );

  InvoiceLineDraft get line => widget.line;

  @override
  void dispose() {
    _quantity.dispose();
    _cost.dispose();
    super.dispose();
  }

  void _pick(String? id) {
    final product = widget.products.where((p) => p.id == id).firstOrNull;
    line.productId = product?.id;
    if (product != null) {
      line.unit = product.unit;
      // The last cost price, to start from.
      if (line.ratePaisa == null && product.costPrice != null) {
        line.ratePaisa = product.costPrice! * 100;
        _cost.text = '${product.costPrice}';
      }
      if (_quantity.text.trim().isEmpty) _quantity.text = line.quantity;
    }
    widget.onChanged();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: line.productId,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('Item')),
                hint: Text(tr('Choose a product')),
                items: [
                  for (final product in widget.products)
                    DropdownMenuItem(
                      value: product.id,
                      child: Text(
                        product.tracksStock
                            ? '${product.name} · ${tr('{stock} left', {'stock': product.stockLabel})}'
                            : product.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                validator: (v) => v == null ? tr('Choose a product') : null,
                onChanged: _pick,
              ),
            ),
            if (widget.onRemove != null)
              BizIconButton(
                icon: BizIcons.close,
                label: tr('Remove this item'),
                size: 44,
                bordered: false,
                onPressed: widget.onRemove!,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _quantity,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: const [LatinDigits()],
                decoration: InputDecoration(labelText: tr('Quantity ({unit})', {'unit': tr(line.unit)})),
                onChanged: (v) {
                  line.quantity = v.trim();
                  widget.onChanged();
                },
                validator: (v) => (double.tryParse(v?.trim() ?? '') ?? 0) <= 0 ? tr('Above 0') : null,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                controller: _cost,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: const [LatinDigits()],
                decoration: InputDecoration(labelText: tr('Cost each (रु)')),
                onChanged: (v) {
                  final rupees = double.tryParse(v.trim());
                  line.ratePaisa = rupees == null ? null : (rupees * 100).round();
                  widget.onChanged();
                },
                validator: (v) => double.tryParse(v?.trim() ?? '') == null ? tr('Enter the cost') : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// "Purchase or expense": stock bought (the [BuyScreen], which can be filled by voice) or
/// any other expense (the record form).
Future<void> openPurchaseOrExpense(BuildContext context, AppState app) async {
  final stock = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const BizIcon(BizIcons.box),
              title: Text(tr('Buy stock')),
              subtitle: Text(tr('Adds to the stock of your products')),
              minTileHeight: 56,
              onTap: () => Navigator.of(sheet).pop(true),
            ),
            ListTile(
              leading: const BizIcon(BizIcons.minus),
              title: Text(tr('Expense')),
              subtitle: Text(tr('Rent, transport, bills and other costs')),
              minTileHeight: 56,
              onTap: () => Navigator.of(sheet).pop(false),
            ),
          ],
        ),
      ),
    ),
  );
  if (stock == null || !context.mounted) return;
  if (stock) return openBuy(context, app);
  final draft = await showTransactionForm(context, appState: app, type: TransactionType.expense);
  if (draft == null || !context.mounted) return;
  await saveRecord(context, app, draft);
}
