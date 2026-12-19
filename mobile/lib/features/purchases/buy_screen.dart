import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../app/speech_input.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../../l10n/l10n.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/latin_digits.dart';
import '../../ui/transaction_form_sheet.dart';
import '../../ui/widgets.dart';
import '../invoices/voice_fill.dart';
import '../voice/voice_fill_ui.dart';
import '../voice/voice_form.dart';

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

class _BuyScreenState extends State<BuyScreen> with VoiceFill<BuyScreen> {
  final _form = GlobalKey<FormState>();

  /// Each line: the product, quantity in its unit, and the cost of one ([InvoiceLineDraft.ratePaisa]).
  final List<InvoiceLineDraft> _lines = [InvoiceLineDraft()];
  bool _esewa = false;
  bool _saving = false;

  AppState get app => widget.appState;

  @override
  AppState get voiceApp => app;

  @override
  void initState() {
    super.initState();
    final heard = widget.startWith;
    if (heard != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) fillByVoice(_BuyVoice(this), first: heard);
      });
    }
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
    if (voiceRunning) await voice.say(text);
    if (mounted) Navigator.of(context).pop(true);
    return true;
  }

  // ---- Filling by voice: one field at a time ----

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
  InvoiceLineDraft? _lineAt(int i) => i < _lines.length ? _lines[i] : null;

  String? _setProduct(int i, Product p) {
    final line = _lineAt(i);
    if (line == null || line.productId == p.id) return null;
    if (_lines.indexed.any((e) => e.$1 != i && e.$2.productId == p.id)) {
      return tr('{name} is already on the list. Say another item.', {'name': p.name});
    }
    setState(() => _lines[i] = InvoiceLineDraft(
          productId: p.id,
          quantity: '1',
          unit: p.unit,
          ratePaisa: p.costPrice == null ? null : p.costPrice! * 100,
        ));
    return null;
  }

  String? _setQuantity(int i, num q) {
    final line = _lineAt(i);
    if (line == null || line.productId == null) return null;
    if (q <= 0) return tr('Please say a number above zero.');
    setState(() => _lines[i] = InvoiceLineDraft(productId: line.productId, quantity: _qty(q), unit: line.unit, ratePaisa: line.ratePaisa));
    return null;
  }

  String? _setCost(int i, num rupees, {bool total = false}) {
    final line = _lineAt(i);
    if (line == null || line.productId == null) return null;
    final q = num.tryParse(line.quantity) ?? 1;
    final each = total && q > 0 ? rupees / q : rupees;
    setState(() => _lines[i] = InvoiceLineDraft(
          productId: line.productId, quantity: line.quantity, unit: line.unit, ratePaisa: (each * 100).round()));
    return null;
  }

  Set<String> _addSpokenItems(List<SpokenItem> items) {
    final filled = <String>{};
    for (final item in items) {
      final p = _product(item.productId);
      if (p == null || _lines.any((l) => l.productId == p.id)) continue;
      if (_lines.isEmpty || _lines.last.productId != null) setState(() => _lines.add(InvoiceLineDraft()));
      final i = _lines.length - 1;
      if (_setProduct(i, p) != null) continue;
      filled.add('l$i.product');
      final q = item.quantity == null ? null : SaleFromSpeech.inUnit(item.quantity!, item.unit, p.unit);
      if (q != null && _setQuantity(i, q) == null) filled.add('l$i.qty');
      if (item.rate != null && _setCost(i, item.rate!, total: item.rateIsTotal) == null) filled.add('l$i.rate');
    }
    return filled;
  }

  /// The purchase's fields in order: each item (what, how many, the cost of one, then
  /// "anything else?"), and how it was paid.
  List<VoiceField> _voiceFields() => [
        for (var i = 0; i < _lines.length; i++) ...() {
          final p = _product(_lines[i].productId);
          final g = 'l$i';
          return [
            VoiceField(
              id: '$g.product',
              kind: FieldKind.product,
              group: g,
              buying: true,
              label: tr('Item {n}', {'n': '${i + 1}'}),
              question: i == 0 ? tr('What did you buy?') : tr('What else did you buy?'),
              value: () => _product(_lineAt(i)?.productId)?.name,
              apply: (a) => _setProduct(i, a.product!),
            ),
            if (p != null) ...[
              VoiceField(
                id: '$g.qty',
                kind: FieldKind.quantity,
                group: g,
                slot: VoiceSlot.quantity,
                unit: p.unit,
                aliases: [p.name],
                label: tr('Quantity of {name}', {'name': p.name}),
                question: tr('How many {name} did you buy?', {'name': p.name}),
                value: () => p.amountLabel(num.tryParse(_lineAt(i)?.quantity ?? '') ?? 0),
                apply: (a) => _setQuantity(i, a.number!),
              ),
              VoiceField(
                id: '$g.rate',
                kind: FieldKind.money,
                group: g,
                slot: VoiceSlot.rate,
                buying: true,
                aliases: [p.name],
                label: tr('Cost of {name}', {'name': p.name}),
                question: tr('What did one {name} cost, in rupees? Or say the total.', {'name': p.name}),
                value: () {
                  final paisa = _lineAt(i)?.ratePaisa;
                  return paisa == null ? null : tr('{rate} rupees', {'rate': Fmt.grouped((paisa / 100).round())});
                },
                apply: (a) => _setCost(i, a.number!, total: a.total),
              ),
              if (i == _lines.length - 1)
                VoiceField(
                  id: '$g.more',
                  kind: FieldKind.more,
                  label: tr('Anything else'),
                  question: tr('Anything else? Say the next item, or say no.'),
                  apply: (a) {
                    if (a.yes == true) setState(() => _lines.add(InvoiceLineDraft()));
                    return null;
                  },
                ),
            ],
          ];
        }(),
        VoiceField(
          id: 'paid',
          kind: FieldKind.choice,
          slot: VoiceSlot.paidBy,
          label: tr('Paid by'),
          question: tr('Did you pay in cash or by eSewa?'),
          aliases: const ['payment', 'paid', 'cash', 'nagad', 'esewa'],
          choices: const [VoiceChoice(false, 'Cash'), VoiceChoice(true, 'eSewa')],
          match: (h) => switch (SaleFromSpeech(products: app.products, metrics: app.metrics).paidBy(h)) {
            PaidBy.esewa => true,
            PaidBy.cash => false,
            _ => null,
          },
          value: () => _esewa ? 'eSewa' : tr('Cash'),
          apply: (a) {
            if (a.choice is PaidBy) {
              if (a.choice == PaidBy.credit) return tr('Please say cash or eSewa.');
              setState(() => _esewa = a.choice == PaidBy.esewa);
            } else {
              setState(() => _esewa = a.choice == true);
            }
            return null;
          },
        ),
      ];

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
          VoiceFillPanel(session: voice, app: app),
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
                  if (canSpeak && app.products.isNotEmpty)
                    VoiceFillButton(
                      running: voiceRunning,
                      onStart: () => fillByVoice(_BuyVoice(this)),
                      onStop: stopVoice,
                    ),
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

/// The Buy stock screen as a voice form: asked one field at a time ([WaterfallVoice]).
class _BuyVoice extends VoiceForm {
  _BuyVoice(this.screen);
  final _BuyScreenState screen;

  @override
  List<VoiceField> fields() => screen._voiceFields();

  @override
  String readBack() => screen._readBack();

  @override
  Future<bool> save() => screen._save();

  @override
  Future<Set<String>> addItems(List<SpokenItem> items) async => screen._addSpokenItems(items);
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
