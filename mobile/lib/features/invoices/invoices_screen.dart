import 'package:material_ui/material_ui.dart';
import '../../ui/latin_digits.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../data/api/api_client.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../ui/biz_icon.dart';
import '../../ui/due_date.dart';
import '../../ui/feedback.dart';
import '../../ui/payment_amount.dart';
import '../../ui/widgets.dart';
import '../returns/return_screen.dart';
import '../../l10n/l10n.dart';

Future<void> openInvoices(BuildContext context, AppState appState) {
  appState.speech.stop();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => InvoicesScreen(appState: appState)),
  );
}

/// A new invoice, or a cash sale ([cashSale]), then its details to share.
Future<void> openNewSaleBill(BuildContext context, AppState appState, {required bool cashSale}) async {
  appState.speech.stop();
  final created = await Navigator.of(context).push<Invoice>(
    MaterialPageRoute(builder: (_) => InvoiceFormScreen(appState: appState, cashSale: cashSale)),
  );
  if (created == null || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => InvoiceDetailScreen(appState: appState, invoice: created)),
  );
}

// ------------------------------------------------------------ Shared bits --

/// "Unpaid", "Paid", … as a coloured chip.
class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key, this.partPaid = false, this.overdue = false});

  final String status;

  /// Still owed after its due date: shown as "Overdue".
  final bool overdue;

  /// Some of it is paid: shown as "Part paid".
  final bool partPaid;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (label, bg, fg) = switch (status) {
      _ when overdue => (tr('Overdue'), p.errorLight, p.error),
      _ when partPaid => (tr('Part paid'), p.blue, p.blueText),
      'paid' => (tr('Paid'), p.successLight, p.success),
      'unpaid' => (tr('Unpaid'), p.yellowLight, p.yellowText),
      'pending' => (tr('New'), p.blue, p.blueText),
      'accepted' => (tr('To pay'), p.yellowLight, p.yellowText),
      'draft' => (tr('Draft'), p.track, p.muted),
      'rejected' => (tr('Rejected'), p.errorLight, p.error),
      'cancelled' => (tr('Cancelled'), p.track, p.muted),
      'withdrawn' => (tr('Withdrawn'), p.track, p.muted),
      'returned' => (tr('Returned'), p.track, p.muted),
      _ => (status, p.track, p.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(color: fg, fontWeight: BizType.bold, fontSize: 13),
      ),
    );
  }
}

String _date(DateTime d) => Fmt.date(d.toLocal());

/// One invoice or bill in a list.
class InvoiceTile extends StatelessWidget {
  const InvoiceTile({super.key, required this.invoice, required this.onTap});

  final Invoice invoice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizCard(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  invoice.party.name,
                  style: TextStyle(
                    fontWeight: BizType.bold,
                    fontSize: BizType.body,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  tr('{title} · {v2}', {'title': invoice.title, 'v2': _date(invoice.date)}),
                  style: TextStyle(color: p.muted, fontSize: BizType.readable),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                Fmt.paisa(invoice.totalPaisa - invoice.returnedPaisa),
                style: TextStyle(
                  fontWeight: BizType.bold,
                  fontSize: BizType.body,
                  color: p.text,
                ),
              ),
              const SizedBox(height: 4),
              StatusChip(invoice.status, partPaid: invoice.isPartPaid, overdue: invoice.isOverdue),
            ],
          ),
        ],
      ),
    );
  }
}

/// Lines, discount and total of an invoice or bill.
class InvoiceLines extends StatelessWidget {
  const InvoiceLines({super.key, required this.invoice});

  final Invoice invoice;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget row(
      String left,
      String right, {
      bool strong = false,
      String? detail,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  left,
                  style: TextStyle(
                    color: p.text,
                    fontSize: BizType.body,
                    fontWeight: strong ? BizType.bold : null,
                  ),
                ),
                if (detail != null)
                  Text(
                    detail,
                    style: TextStyle(
                      color: p.muted,
                      fontSize: BizType.readable,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            right,
            style: TextStyle(
              color: p.text,
              fontSize: BizType.body,
              fontWeight: strong ? BizType.bold : BizType.semibold,
            ),
          ),
        ],
      ),
    );
    return BizCard(
      child: Column(
        children: [
          for (final l in invoice.lines)
            row(
              l.description,
              Fmt.paisa(l.lineTotalPaisa),
              detail:
                  '${Fmt.qty(l.quantity)} ${tr(l.unit)} × ${Fmt.paisa(l.ratePaisa)}'
                  '${l.returnedQuantity == '0' ? '' : ' · ${tr('{qty} {unit} returned', {'qty': Fmt.qty(l.returnedQuantity), 'unit': tr(l.unit)})}'}',
            ),
          Divider(color: p.border),
          if (invoice.discountPaisa > 0) ...[
            row(tr('Subtotal'), Fmt.paisa(invoice.subtotalPaisa)),
            row(
              invoice.discount?.type == 'percent'
                  ? tr('Discount ({pct}%)', {'pct': Fmt.qty(invoice.discount!.value ?? '0')})
                  : tr('Discount'),
              '− ${Fmt.paisa(invoice.discountPaisa)}',
            ),
          ],
          row(
            tr('Total'),
            Fmt.paisa(invoice.totalPaisa),
            strong: invoice.returnedPaisa == 0,
          ),
          if (invoice.returnedPaisa > 0) ...[
            row(tr('Returned'), '− ${Fmt.paisa(invoice.returnedPaisa)}'),
            if (!invoice.isPartPaid)
              row(
                const {'unpaid', 'accepted'}.contains(invoice.status)
                    ? tr('Still to pay')
                    : tr('After returns'),
                Fmt.paisa(invoice.totalPaisa - invoice.returnedPaisa),
                strong: true,
              ),
          ],
          if (invoice.isPartPaid) ...[
            row(tr('Paid so far'), '− ${Fmt.paisa(invoice.paidPaisa)}'),
            row(tr('Still to pay'), Fmt.paisa(invoice.amountDuePaisa), strong: true),
          ],
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 40),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: context.palette.muted, fontSize: BizType.body),
    ),
  );
}

// ------------------------------------------------------------------ List --

enum _Filter { unpaid, overdue, paid, all }

class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> {
  _Filter _filter = _Filter.unpaid;
  List<Invoice>? _invoices;
  String? _error;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await app.backend!.invoices.invoices(
        overdue: _filter == _Filter.overdue,
        status: switch (_filter) {
          _Filter.unpaid || _Filter.overdue => 'unpaid',
          _Filter.paid => 'paid',
          _Filter.all => null,
        },
      );
      if (mounted) {
        setState(() {
          _invoices = list;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(Invoice invoice) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InvoiceDetailScreen(appState: app, invoice: invoice),
      ),
    );
    _load();
  }

  Future<void> _create({bool cashSale = false}) async {
    final created = await Navigator.of(context).push<Invoice>(
      MaterialPageRoute(builder: (_) => InvoiceFormScreen(appState: app, cashSale: cashSale)),
    );
    if (created == null || !mounted) return;
    await _open(created);
  }

  @override
  Widget build(BuildContext context) {
    final invoices = _invoices;
    return BizScaffold(
      appState: app,
      summary:
          '${tr('Invoices.')} ${invoices == null ? tr('Loading.') : tr('{n} shown.', {'n': invoices.length})}',
      body: Column(
        children: [
          PageHeader(
            title: tr('Invoices'),
            subtitle: tr('Bills you send to customers'),
            onBack: () => Navigator.of(context).pop(),
            actions: [
              BizButton(
                label: tr('Cash sale'),
                style: BizButtonStyle.small,
                semanticLabel: tr('New cash sale, paid now'),
                onPressed: () => _create(cashSale: true),
              ),
              SizedBox(width: 6),
              BizButton(
                label: tr('New'),
                icon: BizIcons.plus,
                style: BizButtonStyle.small,
                semanticLabel: tr('New invoice'),
                onPressed: _create,
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              BizSpacing.page,
              14,
              BizSpacing.page,
              0,
            ),
            child: Segmented<_Filter>(
              label: tr('Show'),
              options: [
                (_Filter.unpaid, tr('Unpaid')),
                (_Filter.overdue, tr('Overdue')),
                (_Filter.paid, tr('Paid')),
                (_Filter.all, tr('All')),
              ],
              selected: _filter,
              onChanged: (f) {
                setState(() {
                  _filter = f;
                  _invoices = null;
                });
                _load();
              },
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  BizSpacing.page,
                  14,
                  BizSpacing.page,
                  scrollBottomPadding(context),
                ),
                children: [
                  if (_error != null)
                    _Empty(_error!)
                  else if (invoices == null)
                    const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (invoices.isEmpty)
                    _Empty(
                      tr('No invoices here yet. Tap New to bill a customer.'),
                    )
                  else
                    for (final invoice in invoices) ...[
                      InvoiceTile(
                        invoice: invoice,
                        onTap: () => _open(invoice),
                      ),
                      const SizedBox(height: 10),
                    ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ Form --

class InvoiceFormScreen extends StatefulWidget {
  const InvoiceFormScreen({super.key, required this.appState, this.cashSale = false});

  final AppState appState;

  /// Paid on the spot in cash: no customer details needed, and it is marked
  /// paid as soon as it is saved.
  final bool cashSale;

  @override
  State<InvoiceFormScreen> createState() => _InvoiceFormScreenState();
}

class _InvoiceFormScreenState extends State<InvoiceFormScreen> {
  final _form = GlobalKey<FormState>();
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _discount = TextEditingController();
  // A discount is a percent ("10% off") or a sum of rupees ("रु 50 off", often to round the total).
  bool _discountInRupees = false;
  final _note = TextEditingController();
  DateTime _dueOn = DueDateField.defaultDue;
  final List<InvoiceLineDraft> _lines = [];
  bool _saving = false;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _addLine();
  }

  @override
  void dispose() {
    _customer.dispose();
    _phone.dispose();
    _discount.dispose();
    _note.dispose();
    super.dispose();
  }

  // Each line starts empty: the owner picks the product.
  void _addLine() => setState(() => _lines.add(InvoiceLineDraft()));

  int get _subtotal => _lines.fold(0, (sum, l) => sum + l.totalPaisa);

  int get _discountPaisa {
    final value = double.tryParse(_discount.text.trim()) ?? 0;
    if (_discountInRupees) return (value * 100).round().clamp(0, _subtotal);
    return (_subtotal * value.clamp(0, 100) / 100).round();
  }

  Discount? get _discountToSend {
    final text = _discount.text.trim();
    if (text.isEmpty || (double.tryParse(text) ?? 0) == 0) return null;
    return _discountInRupees
        ? Discount(type: 'amount', valuePaisa: _discountPaisa)
        : Discount(type: 'percent', value: text);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final invoice = await attempt(
      context,
      () => app.backend!.invoices.createInvoice(
        customerName: _customer.text.trim(),
        customerPhone: widget.cashSale ? null : _phone.text,
        cashSale: widget.cashSale,
        lines: _lines,
        discount: _discountToSend,
        note: _note.text,
        dueOn: widget.cashSale ? null : _dueOn,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (invoice == null) return;
    app.refresh();
    Navigator.of(context).pop(invoice);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String? required(String? v) =>
        v == null || v.trim().isEmpty ? tr('Please fill this in') : null;
    return BizScaffold(
      appState: app,
      summary: '${widget.cashSale ? tr('Cash sale') : tr('New invoice')}. ${tr('Total {amount}.', {'amount': Fmt.paisa(_subtotal - _discountPaisa)})}',
      body: Column(
        children: [
          PageHeader(
            title: widget.cashSale ? tr('Cash sale') : tr('New invoice'),
            subtitle: widget.cashSale ? tr('Paid now in cash · a bill for the customer') : tr('Customer, items and total'),
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: Form(
              key: _form,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  BizSpacing.page,
                  BizSpacing.page,
                  BizSpacing.page,
                  scrollBottomPadding(context),
                ),
                children: [
                  if (app.products.isEmpty)
                    BizCard(
                      child: Text(
                        tr('Add your products in Inventory first. Bills are made from what you have in stock.'),
                        style: TextStyle(color: p.muted, fontSize: BizType.readable),
                      ),
                    ),
                  GroupLabel(tr('Customer')),
                  TextFormField(
                    controller: _customer,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: widget.cashSale ? tr('Customer name (optional)') : tr('Customer name'),
                    ),
                    validator: widget.cashSale ? null : required,
                  ),
                  if (!widget.cashSale) ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      inputFormatters: const [LatinDigits()],
                      decoration: InputDecoration(
                        labelText: tr('Mobile number (optional)'),
                        hintText: '98XXXXXXXX',
                      ),
                    ),
                  ],
                  GroupLabel(tr('Items')),
                  for (final (i, line) in _lines.indexed) ...[
                    _LineEditor(
                      key: ObjectKey(line),
                      line: line,
                      products: app.products,
                      onChanged: () => setState(() {}),
                      onRemove: _lines.length == 1
                          ? null
                          : () => setState(() => _lines.removeAt(i)),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Align(
                    alignment: Alignment.centerLeft,
                    child: BizTextButton(
                      label: tr('Add another item'),
                      icon: BizIcons.plus,
                      onPressed: _addLine,
                    ),
                  ),
                  GroupLabel(tr('Discount and note')),
                  Segmented<bool>(
                    label: tr('Discount as'),
                    options: [(false, tr('Percent (%)')), (true, tr('Rupees (रु)'))],
                    selected: _discountInRupees,
                    onChanged: (v) => setState(() {
                      _discountInRupees = v;
                      _discount.clear();
                    }),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    // A new field for each kind, so a percent error does not stay on a rupee amount.
                    key: ValueKey(_discountInRupees),
                    controller: _discount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: const [LatinDigits()],
                    decoration: InputDecoration(
                      labelText: _discountInRupees
                          ? tr('Discount in रु (optional)')
                          : tr('Discount % (optional)'),
                    ),
                    onChanged: (_) => setState(() {}),
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return null;
                      final d = double.tryParse(v.trim());
                      if (_discountInRupees) {
                        return d == null || d < 0 || (d * 100).round() > _subtotal
                            ? tr('Up to the total, {amount}', {'amount': Fmt.paisa(_subtotal)})
                            : null;
                      }
                      return d == null || d < 0 || d > 100
                          ? tr('Enter 0 to 100')
                          : null;
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _note,
                    decoration: InputDecoration(
                      labelText: tr('Note (optional)'),
                    ),
                  ),
                  if (!widget.cashSale) ...[
                    GroupLabel(tr('When to pay')),
                    DueDateField(
                      value: _dueOn,
                      onChanged: (d) => setState(() => _dueOn = d),
                    ),
                  ],
                  const SizedBox(height: 18),
                  BizCard(
                    color: p.tealLight,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('Total'),
                            style: TextStyle(
                              fontWeight: BizType.bold,
                              fontSize: BizType.body,
                              color: p.text,
                            ),
                          ),
                        ),
                        Text(
                          Fmt.paisa(_subtotal - _discountPaisa),
                          style: TextStyle(
                            fontWeight: BizType.heavy,
                            fontSize: 20,
                            color: p.teal,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  BizButton(
                    label: _saving
                        ? tr('Saving…')
                        : widget.cashSale
                        ? tr('Record cash sale')
                        : tr('Save and send invoice'),
                    icon: BizIcons.check,
                    expand: true,
                    onPressed: _saving || app.products.isEmpty ? null : _save,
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

class _LineEditor extends StatefulWidget {
  const _LineEditor({
    super.key,
    required this.line,
    required this.products,
    required this.onChanged,
    this.onRemove,
  });

  final InvoiceLineDraft line;
  final List<Product> products;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  @override
  State<_LineEditor> createState() => _LineEditorState();
}

class _LineEditorState extends State<_LineEditor> {
  late final _quantity = TextEditingController(text: widget.line.quantity);
  late final _rate = TextEditingController(
    text: widget.line.ratePaisa == null
        ? ''
        : Fmt.trimZeros((widget.line.ratePaisa! / 100).toStringAsFixed(2)),
  );

  InvoiceLineDraft get line => widget.line;

  @override
  void dispose() {
    _quantity.dispose();
    _rate.dispose();
    super.dispose();
  }

  Product? get _product => widget.products.where((p) => p.id == line.productId).firstOrNull;

  void _pick(String? productId) {
    final product = widget.products.where((p) => p.id == productId).firstOrNull;
    line.productId = product?.id;
    if (product != null) {
      line.unit = product.unit;
      line.ratePaisa = product.price * 100;
      _rate.text = '${product.price}';
    }
    widget.onChanged();
    setState(() {});
  }

  String? _quantityError(String? v) {
    final q = double.tryParse(v?.trim() ?? '') ?? 0;
    if (q <= 0) return tr('Above 0');
    final product = _product;
    if (product != null && product.tracksStock && q > product.stock) {
      return product.stock <= 0 ? tr('None in stock') : tr('Only {stock}', {'stock': product.stockLabel});
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return BizCard(
      child: Column(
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
                              ? '${product.name} · ${Fmt.rs(product.price)} · ${tr('{stock} left', {'stock': product.stockLabel})}'
                              : '${product.name} · ${Fmt.rs(product.price)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (v) => v == null ? tr('Choose a product') : null,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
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
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: const [LatinDigits()],
                  decoration: InputDecoration(
                    labelText: tr('Quantity ({unit})', {'unit': tr(line.unit)}),
                  ),
                  onChanged: (v) {
                    line.quantity = v.trim();
                    widget.onChanged();
                  },
                  validator: _quantityError,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  controller: _rate,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: const [LatinDigits()],
                  decoration: InputDecoration(
                    labelText: tr('Price each (रु)'),
                  ),
                  onChanged: (v) {
                    final rupees = double.tryParse(v.trim());
                    line.ratePaisa = rupees == null
                        ? null
                        : (rupees * 100).round();
                    widget.onChanged();
                  },
                  validator: (v) => double.tryParse(v?.trim() ?? '') == null
                      ? tr('Enter a price')
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Detail --

class InvoiceDetailScreen extends StatefulWidget {
  const InvoiceDetailScreen({
    super.key,
    required this.appState,
    required this.invoice,
  });

  final AppState appState;
  final Invoice invoice;

  @override
  State<InvoiceDetailScreen> createState() => _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends State<InvoiceDetailScreen> {
  late Invoice _invoice = widget.invoice;
  bool _working = false;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final fresh = await app.backend!.invoices.invoice(_invoice.id);
      if (mounted) setState(() => _invoice = fresh);
    } on ApiException {
      // Keep showing what we have.
    }
  }

  Future<void> _do(Future<Invoice> Function() action, String done) async {
    setState(() => _working = true);
    final result = await attempt(context, action, done: done);
    if (!mounted) return;
    setState(() {
      _working = false;
      if (result != null) _invoice = result;
    });
    if (result != null) app.refresh();
  }

  Future<void> _share() async {
    final shared = await attempt(
      context,
      () => app.backend!.invoices.share(_invoice.id),
    );
    if (shared == null || !mounted) return;
    await SharePlus.instance.share(
      ShareParams(
        text: shared.text,
        subject: '${_invoice.status == 'paid' ? tr('Receipt') : tr('Invoice')} ${_invoice.title}',
      ),
    );
  }

  Future<void> _sendToMessenger() => attempt(
    context,
    () => app.backend!.invoices.share(_invoice.id, demoMessenger: true),
    done: tr('Sent to {name} in the demo messenger.', {'name': _invoice.party.name}),
  );

  Future<void> _return() async {
    final saved = await openReturn(context, app, _invoice, bill: false);
    if (saved == null || !mounted) return;
    setState(() => _invoice = saved.invoice);
    final text = saved.messageText;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved.customerMessaged
              ? tr('Return saved. {name} was told in the demo messenger.', {'name': _invoice.party.name})
              : tr('Return saved.'),
        ),
        // With an action a snack bar stays until closed and holds back later ones.
        persist: false,
        duration: const Duration(seconds: 6),
        action: text == null
            ? null
            : SnackBarAction(
                label: tr('Share message'),
                onPressed: () => SharePlus.instance.share(
                  ShareParams(
                    text: text,
                    subject: tr('Return on {title}', {'title': _invoice.title}),
                  ),
                ),
              ),
      ),
    );
  }

  Future<void> _changeDue() async {
    final picked = await pickDueDate(context, _invoice.dueOn ?? DueDateField.defaultDue);
    if (picked == null || !mounted) return;
    await _do(
      () => app.backend!.invoices.setDueDate(_invoice.id, picked),
      tr('Pay by {date}.', {'date': Fmt.date(picked)}),
    );
  }

  Future<void> _confirm(
    String title,
    String body,
    String yes,
    VoidCallback onYes,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(tr('Not now')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(yes),
          ),
        ],
      ),
    );
    if (ok == true) onYes();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final invoice = _invoice;
    final api = app.backend!.invoices;
    final unpaid = invoice.status == 'unpaid';
    return BizScaffold(
      appState: app,
      summary:
          tr('Invoice {title} for {name}, {v3}, {status}.', {'title': invoice.title, 'name': invoice.party.name, 'v3': Fmt.paisa(invoice.totalPaisa - invoice.returnedPaisa), 'status': invoice.status}),
      body: Column(
        children: [
          PageHeader(
            title: invoice.title,
            subtitle: invoice.party.name,
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  BizSpacing.page,
                  BizSpacing.page,
                  BizSpacing.page,
                  scrollBottomPadding(context),
                ),
                children: [
                  Row(
                    children: [
                      StatusChip(invoice.status, partPaid: invoice.isPartPaid, overdue: invoice.isOverdue),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          [
                            _date(invoice.date),
                            if (invoice.party.phone != null)
                              Fmt.phone(invoice.party.phone!),
                            if (unpaid && invoice.dueOn != null)
                              dueText(invoice.dueOn, invoice.overdueDays),
                            if (invoice.paidAt != null)
                              invoice.paymentMethod == null
                                  ? tr('paid {date}', {'date': _date(invoice.paidAt!)})
                                  : tr('paid {date} by {method}', {
                                      'date': _date(invoice.paidAt!),
                                      'method': invoice.paymentMethod == 'esewa' ? 'eSewa' : tr('Cash'),
                                    }),
                          ].join(' · '),
                          style: TextStyle(
                            color: p.muted,
                            fontSize: BizType.readable,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  InvoiceLines(invoice: invoice),
                  if (invoice.note != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      invoice.note!,
                      style: TextStyle(color: p.muted, fontSize: BizType.body),
                    ),
                  ],
                  if (invoice.returns.isNotEmpty)
                    ReturnHistory(invoice: invoice, bill: false),
                  if (unpaid && invoice.amountDuePaisa > 0) ...[
                    const SizedBox(height: 12),
                    BizCard(
                      color: invoice.isOverdue ? p.errorLight : null,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              invoice.isOverdue
                                  ? '${dueText(invoice.dueOn, invoice.overdueDays)} (${tr('was due {date}', {'date': _date(invoice.dueOn!)})})'
                                  : invoice.dueOn == null
                                  ? tr('No day set to pay by')
                                  : dueText(invoice.dueOn, 0),
                              style: TextStyle(
                                fontWeight: BizType.bold,
                                fontSize: BizType.readable,
                                color: invoice.isOverdue ? p.error : p.text,
                              ),
                            ),
                          ),
                          BizTextButton(
                            label: tr('Change'),
                            onPressed: _working ? null : _changeDue,
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (unpaid && invoice.payUrl != null) ...[
                    GroupLabel(tr('Pay with eSewa')),
                    BizCard(
                      child: Column(
                        children: [
                          Semantics(
                            label: tr('QR code for the pay page'),
                            child: QrImageView(
                              data: invoice.payUrl!,
                              size: 210,
                              backgroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            tr('The customer scans this, or opens the link you share, to pay with eSewa.'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: p.muted,
                              fontSize: BizType.readable,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (invoice.canReturn) ...[
                    BizButton(
                      label: tr('Customer returned items'),
                      icon: BizIcons.arrow,
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working ? null : _return,
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (invoice.status == 'draft')
                    BizButton(
                      label: tr('Send this invoice'),
                      icon: BizIcons.send,
                      expand: true,
                      onPressed: _working
                          ? null
                          : () => _do(
                              () => api.issue(invoice.id),
                              tr('Invoice sent.'),
                            ),
                    ),
                  if (invoice.status == 'paid') ...[
                    BizButton(
                      label: tr('Share receipt'),
                      icon: BizIcons.send,
                      expand: true,
                      semanticLabel: tr('Share the receipt with the customer'),
                      onPressed: _working ? null : _share,
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (unpaid) ...[
                    BizButton(
                      label: tr('Share pay link'),
                      icon: BizIcons.send,
                      expand: true,
                      onPressed: _working ? null : _share,
                    ),
                    if (invoice.party.phone != null) ...[
                      const SizedBox(height: 10),
                      BizButton(
                        label: tr('Send to demo messenger'),
                        style: BizButtonStyle.secondary,
                        expand: true,
                        onPressed: _working ? null : _sendToMessenger,
                      ),
                    ],
                    const SizedBox(height: 10),
                    BizButton(
                      label: tr('Record cash payment'),
                      icon: BizIcons.check,
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working
                          ? null
                          : () async {
                              final amount = await askPaymentAmount(
                                context,
                                title: tr('Cash from {name}', {'name': invoice.party.name}),
                                duePaisa: invoice.amountDuePaisa,
                              );
                              if (amount == null || !context.mounted) return;
                              final all = amount == invoice.amountDuePaisa;
                              setState(() => _working = true);
                              final saved = await savePayment(
                                context,
                                app,
                                path: '/invoices/${invoice.id}/mark-paid',
                                body: {'method': 'cash', if (!all) 'amountPaisa': amount},
                                description: tr('Cash {amount} from {name} for {number}', {
                                  'amount': Fmt.paisa(amount),
                                  'name': invoice.party.name,
                                  'number': invoice.title,
                                }),
                                amountPaisa: amount,
                                moneyIn: true,
                                done: all ? tr('Paid in full.') : tr('{amount} received.', {'amount': Fmt.paisa(amount)}),
                              );
                              if (!mounted) return;
                              setState(() {
                                _working = false;
                                final data = saved?.data;
                                if (data != null) _invoice = Invoice.fromJson(data);
                              });
                              if (saved?.data != null) app.refresh();
                            },
                    ),
                    const SizedBox(height: 4),
                    if (!invoice.isPartPaid) BizButton(
                      label: tr('Cancel invoice'),
                      style: BizButtonStyle.danger,
                      expand: true,
                      onPressed: _working
                          ? null
                          : () => _confirm(
                              tr('Cancel this invoice?'),
                              tr('Its items go back into stock and the pay link stops working.'),
                              tr('Cancel invoice'),
                              () => _do(
                                () => api.cancel(invoice.id),
                                tr('Invoice cancelled.'),
                              ),
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
