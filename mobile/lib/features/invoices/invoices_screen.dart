import 'package:material_ui/material_ui.dart';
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
import '../../ui/feedback.dart';
import '../../ui/payment_amount.dart';
import '../../ui/widgets.dart';
import '../returns/return_screen.dart';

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
  const StatusChip(this.status, {super.key, this.partPaid = false});

  final String status;

  /// Some of it is paid: shown as "Part paid".
  final bool partPaid;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (label, bg, fg) = switch (status) {
      _ when partPaid => ('Part paid', p.blue, p.blueText),
      'paid' => ('Paid', p.successLight, p.success),
      'unpaid' => ('Unpaid', p.yellowLight, p.yellowText),
      'pending' => ('New', p.blue, p.blueText),
      'accepted' => ('To pay', p.yellowLight, p.yellowText),
      'draft' => ('Draft', p.track, p.muted),
      'rejected' => ('Rejected', p.errorLight, p.error),
      'cancelled' => ('Cancelled', p.track, p.muted),
      'withdrawn' => ('Withdrawn', p.track, p.muted),
      'returned' => ('Returned', p.track, p.muted),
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

String _date(DateTime d) {
  final l = d.toLocal();
  return '${Fmt.month(l)} ${l.day}, ${l.year}';
}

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
                  '${invoice.title} · ${_date(invoice.date)}',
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
              StatusChip(invoice.status, partPaid: invoice.isPartPaid),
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
                  '${Fmt.qty(l.quantity)} ${l.unit} × ${Fmt.paisa(l.ratePaisa)}'
                  '${l.returnedQuantity == '0' ? '' : ' · ${Fmt.qty(l.returnedQuantity)} ${l.unit} returned'}',
            ),
          Divider(color: p.border),
          if (invoice.discountPaisa > 0) ...[
            row('Subtotal', Fmt.paisa(invoice.subtotalPaisa)),
            row(
              invoice.discount?.type == 'percent'
                  ? 'Discount (${Fmt.qty(invoice.discount!.value ?? '0')}%)'
                  : 'Discount',
              '− ${Fmt.paisa(invoice.discountPaisa)}',
            ),
          ],
          row(
            'Total',
            Fmt.paisa(invoice.totalPaisa),
            strong: invoice.returnedPaisa == 0,
          ),
          if (invoice.returnedPaisa > 0) ...[
            row('Returned', '− ${Fmt.paisa(invoice.returnedPaisa)}'),
            if (!invoice.isPartPaid)
              row(
                const {'unpaid', 'accepted'}.contains(invoice.status)
                    ? 'Still to pay'
                    : 'After returns',
                Fmt.paisa(invoice.totalPaisa - invoice.returnedPaisa),
                strong: true,
              ),
          ],
          if (invoice.isPartPaid) ...[
            row('Paid so far', '− ${Fmt.paisa(invoice.paidPaisa)}'),
            row('Still to pay', Fmt.paisa(invoice.amountDuePaisa), strong: true),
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

enum _Filter { unpaid, paid, all }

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
        status: switch (_filter) {
          _Filter.unpaid => 'unpaid',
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
          'Invoices. ${invoices == null ? 'Loading.' : '${invoices.length} shown.'}',
      body: Column(
        children: [
          PageHeader(
            title: 'Invoices',
            subtitle: 'Bills you send to customers',
            onBack: () => Navigator.of(context).pop(),
            actions: [
              BizButton(
                label: 'Cash sale',
                style: BizButtonStyle.small,
                semanticLabel: 'New cash sale, paid now',
                onPressed: () => _create(cashSale: true),
              ),
              const SizedBox(width: 6),
              BizButton(
                label: 'New',
                icon: BizIcons.plus,
                style: BizButtonStyle.small,
                semanticLabel: 'New invoice',
                onPressed: _create,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              BizSpacing.page,
              14,
              BizSpacing.page,
              0,
            ),
            child: Segmented<_Filter>(
              label: 'Show',
              options: const [
                (_Filter.unpaid, 'Unpaid'),
                (_Filter.paid, 'Paid'),
                (_Filter.all, 'All'),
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
                    const _Empty(
                      'No invoices here yet. Tap New to bill a customer.',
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
  final _note = TextEditingController();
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
    final percent = double.tryParse(_discount.text.trim()) ?? 0;
    return (_subtotal * percent.clamp(0, 100) / 100).round();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final percent = _discount.text.trim();
    final invoice = await attempt(
      context,
      () => app.backend!.invoices.createInvoice(
        customerName: _customer.text.trim(),
        customerPhone: widget.cashSale ? null : _phone.text,
        cashSale: widget.cashSale,
        lines: _lines,
        discount: percent.isEmpty || percent == '0'
            ? null
            : Discount(type: 'percent', value: percent),
        note: _note.text,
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
        v == null || v.trim().isEmpty ? 'Please fill this in' : null;
    return BizScaffold(
      appState: app,
      summary: '${widget.cashSale ? 'Cash sale' : 'New invoice'}. Total ${Fmt.paisa(_subtotal - _discountPaisa)}.',
      body: Column(
        children: [
          PageHeader(
            title: widget.cashSale ? 'Cash sale' : 'New invoice',
            subtitle: widget.cashSale ? 'Paid now in cash · a bill for the customer' : 'Customer, items and total',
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
                        'Add your products in Inventory first. Bills are made from what you have in stock.',
                        style: TextStyle(color: p.muted, fontSize: BizType.readable),
                      ),
                    ),
                  const GroupLabel('Customer'),
                  TextFormField(
                    controller: _customer,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: widget.cashSale ? 'Customer name (optional)' : 'Customer name',
                    ),
                    validator: widget.cashSale ? null : required,
                  ),
                  if (!widget.cashSale) ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Mobile number (optional)',
                        hintText: '98XXXXXXXX',
                      ),
                    ),
                  ],
                  const GroupLabel('Items'),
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
                      label: 'Add another item',
                      icon: BizIcons.plus,
                      onPressed: _addLine,
                    ),
                  ),
                  const GroupLabel('Discount and note'),
                  TextFormField(
                    controller: _discount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Discount % (optional)',
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return null;
                      final d = double.tryParse(v.trim());
                      return d == null || d < 0 || d > 100
                          ? 'Enter 0 to 100'
                          : null;
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _note,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                    ),
                  ),
                  const SizedBox(height: 18),
                  BizCard(
                    color: p.tealLight,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Total',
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
                        ? 'Saving…'
                        : widget.cashSale
                        ? 'Record cash sale'
                        : 'Save and send invoice',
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
        : Fmt.qty((widget.line.ratePaisa! / 100).toStringAsFixed(2)),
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
    if (q <= 0) return 'Above 0';
    final product = _product;
    if (product != null && product.tracksStock && q > product.stock) {
      return product.stock <= 0 ? 'None in stock' : 'Only ${product.stockLabel}';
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
                  decoration: const InputDecoration(labelText: 'Item'),
                  hint: const Text('Choose a product'),
                  items: [
                    for (final product in widget.products)
                      DropdownMenuItem(
                        value: product.id,
                        child: Text(
                          product.tracksStock
                              ? '${product.name} · ${Fmt.rs(product.price)} · ${product.stockLabel} left'
                              : '${product.name} · ${Fmt.rs(product.price)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (v) => v == null ? 'Choose a product' : null,
                  onChanged: _pick,
                ),
              ),
              if (widget.onRemove != null)
                BizIconButton(
                  icon: BizIcons.close,
                  label: 'Remove this item',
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
                  decoration: InputDecoration(
                    labelText: 'Quantity (${line.unit})',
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
                  decoration: const InputDecoration(
                    labelText: 'Price each (रु)',
                  ),
                  onChanged: (v) {
                    final rupees = double.tryParse(v.trim());
                    line.ratePaisa = rupees == null
                        ? null
                        : (rupees * 100).round();
                    widget.onChanged();
                  },
                  validator: (v) => double.tryParse(v?.trim() ?? '') == null
                      ? 'Enter a price'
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
        subject: '${_invoice.status == 'paid' ? 'Receipt' : 'Invoice'} ${_invoice.title}',
      ),
    );
  }

  Future<void> _sendToMessenger() => attempt(
    context,
    () => app.backend!.invoices.share(_invoice.id, demoMessenger: true),
    done: 'Sent to ${_invoice.party.name} in the demo messenger.',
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
              ? 'Return saved. ${_invoice.party.name} was told in the demo messenger.'
              : 'Return saved.',
        ),
        // With an action a snack bar stays until closed and holds back later ones.
        persist: false,
        duration: const Duration(seconds: 6),
        action: text == null
            ? null
            : SnackBarAction(
                label: 'Share message',
                onPressed: () => SharePlus.instance.share(
                  ShareParams(
                    text: text,
                    subject: 'Return on ${_invoice.title}',
                  ),
                ),
              ),
      ),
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
            child: const Text('Not now'),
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
          'Invoice ${invoice.title} for ${invoice.party.name}, '
          '${Fmt.paisa(invoice.totalPaisa - invoice.returnedPaisa)}, ${invoice.status}.',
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
                      StatusChip(invoice.status, partPaid: invoice.isPartPaid),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          [
                            _date(invoice.date),
                            if (invoice.party.phone != null)
                              invoice.party.phone!,
                            if (invoice.paidAt != null)
                              'paid ${_date(invoice.paidAt!)}${invoice.paymentMethod == null ? '' : ' by ${invoice.paymentMethod == 'esewa' ? 'eSewa' : invoice.paymentMethod}'}',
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
                  if (unpaid && invoice.payUrl != null) ...[
                    const GroupLabel('Pay with eSewa'),
                    BizCard(
                      child: Column(
                        children: [
                          Semantics(
                            label: 'QR code for the pay page',
                            child: QrImageView(
                              data: invoice.payUrl!,
                              size: 210,
                              backgroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'The customer scans this, or opens the link you share, to pay with eSewa.',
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
                      label: 'Customer returned items',
                      icon: BizIcons.arrow,
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working ? null : _return,
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (invoice.status == 'draft')
                    BizButton(
                      label: 'Send this invoice',
                      icon: BizIcons.send,
                      expand: true,
                      onPressed: _working
                          ? null
                          : () => _do(
                              () => api.issue(invoice.id),
                              'Invoice sent.',
                            ),
                    ),
                  if (invoice.status == 'paid') ...[
                    BizButton(
                      label: 'Share receipt',
                      icon: BizIcons.send,
                      expand: true,
                      semanticLabel: 'Share the receipt with the customer',
                      onPressed: _working ? null : _share,
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (unpaid) ...[
                    BizButton(
                      label: 'Share pay link',
                      icon: BizIcons.send,
                      expand: true,
                      onPressed: _working ? null : _share,
                    ),
                    if (invoice.party.phone != null) ...[
                      const SizedBox(height: 10),
                      BizButton(
                        label: 'Send to demo messenger',
                        style: BizButtonStyle.secondary,
                        expand: true,
                        onPressed: _working ? null : _sendToMessenger,
                      ),
                    ],
                    const SizedBox(height: 10),
                    BizButton(
                      label: 'Record cash payment',
                      icon: BizIcons.check,
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working
                          ? null
                          : () async {
                              final amount = await askPaymentAmount(
                                context,
                                title: 'Cash from ${invoice.party.name}',
                                duePaisa: invoice.amountDuePaisa,
                              );
                              if (amount == null) return;
                              final all = amount == invoice.amountDuePaisa;
                              await _do(
                                () => api.markPaid(invoice.id, amountPaisa: all ? null : amount),
                                all ? 'Paid in full.' : '${Fmt.paisa(amount)} received.',
                              );
                            },
                    ),
                    const SizedBox(height: 4),
                    if (!invoice.isPartPaid) BizButton(
                      label: 'Cancel invoice',
                      style: BizButtonStyle.danger,
                      expand: true,
                      onPressed: _working
                          ? null
                          : () => _confirm(
                              'Cancel this invoice?',
                              'Its items go back into stock and the pay link stops working.',
                              'Cancel invoice',
                              () => _do(
                                () => api.cancel(invoice.id),
                                'Invoice cancelled.',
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
