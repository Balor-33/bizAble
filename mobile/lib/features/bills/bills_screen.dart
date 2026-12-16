import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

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
import '../invoices/invoices_screen.dart';
import '../returns/return_screen.dart';

Future<void> openBills(
  BuildContext context,
  AppState appState, {
  String? billId,
}) {
  appState.speech.stop();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => BillsScreen(appState: appState, openBillId: billId),
    ),
  );
}

/// On a phone, eSewa's app (Intent); elsewhere, the eSewa website (ePay).
bool get _useEsewaApp =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

// ------------------------------------------------------------------ List --

class BillsScreen extends StatefulWidget {
  const BillsScreen({super.key, required this.appState, this.openBillId});

  final AppState appState;

  /// Opened from a "bill received" notification.
  final String? openBillId;

  @override
  State<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends State<BillsScreen> {
  List<Invoice>? _bills;
  String? _error;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      final id = widget.openBillId;
      final bill = _bills?.where((b) => b.id == id).firstOrNull;
      if (bill != null && mounted) _open(bill);
    });
  }

  Future<void> _load() async {
    try {
      final bills = await app.backend!.invoices.bills();
      if (mounted) {
        setState(() {
          _bills = bills;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(Invoice bill) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BillDetailScreen(appState: app, bill: bill),
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bills = _bills;
    final open =
        bills
            ?.where((b) => b.status == 'pending' || b.status == 'accepted')
            .toList() ??
        [];
    final closed = bills?.where((b) => !open.contains(b)).toList() ?? [];
    return BizScaffold(
      appState: app,
      summary:
          'Bills from dealers. ${bills == null ? 'Loading.' : '${open.length} need your action.'}',
      body: Column(
        children: [
          PageHeader(
            title: 'Bills',
            subtitle: 'From your dealers',
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  BizSpacing.page,
                  BizSpacing.page,
                  BizSpacing.page,
                  scrollBottomPadding(context),
                ),
                children: [
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(color: p.error, fontSize: BizType.body),
                    )
                  else if (bills == null)
                    const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (bills.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        'No bills yet. When a dealer sends you a bill, it appears here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: p.muted,
                          fontSize: BizType.body,
                        ),
                      ),
                    )
                  else ...[
                    if (open.isNotEmpty) const GroupLabel('Needs your action'),
                    for (final bill in open) ...[
                      InvoiceTile(invoice: bill, onTap: () => _open(bill)),
                      const SizedBox(height: 10),
                    ],
                    if (closed.isNotEmpty) const GroupLabel('Done'),
                    for (final bill in closed) ...[
                      InvoiceTile(invoice: bill, onTap: () => _open(bill)),
                      const SizedBox(height: 10),
                    ],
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

// ---------------------------------------------------------------- Detail --

/// What to do with one line when accepting: `p:<productId>`, `new` or `none`.
class _LineChoice {
  _LineChoice(this.value);

  String value;
  String stockQuantity = '';
}

class BillDetailScreen extends StatefulWidget {
  const BillDetailScreen({
    super.key,
    required this.appState,
    required this.bill,
  });

  final AppState appState;
  final Invoice bill;

  @override
  State<BillDetailScreen> createState() => _BillDetailScreenState();
}

class _BillDetailScreenState extends State<BillDetailScreen> {
  late Invoice _bill = widget.bill;
  late final Map<String, _LineChoice> _choices = _defaultChoices();
  bool _working = false;

  AppState get app => widget.appState;
  List<Product> get _stockProducts =>
      app.products.where((p) => p.tracksStock).toList();

  Map<String, _LineChoice> _defaultChoices() => {
    for (final line in _bill.lines)
      line.id: _LineChoice(
        line.match != null &&
                _stockProducts.any((p) => p.id == line.match!.productId)
            ? 'p:${line.match!.productId}'
            : 'new',
      ),
  };

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final fresh = await app.backend!.invoices.bill(_bill.id);
      if (!mounted) return;
      setState(() {
        _bill = fresh;
        for (final line in fresh.lines) {
          final match = line.match;
          final choice = _choices[line.id];
          if (choice != null &&
              match != null &&
              _stockProducts.any((p) => p.id == match.productId)) {
            choice.value = 'p:${match.productId}';
          }
        }
      });
    } on ApiException {
      // Keep showing what we have.
    }
  }

  Product? _productFor(String value) =>
      value.startsWith('p:') ? app.productById(value.substring(2)) : null;

  List<AcceptLine>? _acceptLines() {
    final lines = <AcceptLine>[];
    for (final line in _bill.lines) {
      final choice = _choices[line.id]!;
      final product = _productFor(choice.value);
      if (product != null) {
        final needsQuantity = product.unit != line.unit;
        final quantity = choice.stockQuantity.trim();
        if (needsQuantity && (double.tryParse(quantity) ?? 0) <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Say how many ${product.unit} of ${product.name} the bill adds.',
              ),
            ),
          );
          return null;
        }
        lines.add(
          AcceptLine(
            lineId: line.id,
            action: AcceptAction.addToProduct,
            productId: product.id,
            stockQuantity: needsQuantity ? quantity : null,
          ),
        );
      } else {
        lines.add(
          AcceptLine(
            lineId: line.id,
            action: choice.value == 'new'
                ? AcceptAction.createProduct
                : AcceptAction.noStock,
          ),
        );
      }
    }
    return lines;
  }

  Future<void> _accept({required bool payNow}) async {
    final lines = _acceptLines();
    if (lines == null) return;
    setState(() => _working = true);
    final result = await attempt(
      context,
      () => app.backend!.invoices.accept(_bill.id, lines, payNow: false),
      done: payNow ? null : 'Bill accepted. The items are in your stock.',
    );
    if (!mounted) return;
    setState(() {
      _working = false;
      if (result != null) _bill = result.bill;
    });
    if (result == null) return;
    app.refresh();
    if (payNow) await _pay();
  }

  Future<void> _reject() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Reject this bill?'),
        content: TextField(
          controller: reason,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Reason for the dealer'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (ok != true || !mounted) return;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Please give a reason.')));
      return;
    }
    final rejected = await attempt(
      context,
      () => app.backend!.invoices.reject(_bill.id, text),
      done: 'Bill rejected.',
    );
    if (rejected != null && mounted) setState(() => _bill = rejected);
  }

  Future<void> _return() async {
    final saved = await openReturn(context, app, _bill, bill: true);
    if (saved == null || !mounted) return;
    setState(() => _bill = saved.invoice);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Return saved. ${_bill.party.name} was told.')),
    );
  }

  Future<void> _paidInCash() async {
    final amount = await askPaymentAmount(
      context,
      title: 'Cash paid to ${_bill.party.name}',
      duePaisa: _bill.amountDuePaisa,
    );
    if (amount == null || !mounted) return;
    final all = amount == _bill.amountDuePaisa;
    final paid = await attempt(
      context,
      () => app.backend!.invoices.markBillPaid(_bill.id, amountPaisa: all ? null : amount),
      done: all ? 'Paid in full.' : '${Fmt.paisa(amount)} paid.',
    );
    if (paid == null || !mounted) return;
    setState(() => _bill = paid);
    app.refresh();
  }

  /// Opens eSewa, then waits here for the payment to finish.
  Future<void> _pay() async {
    setState(() => _working = true);
    final checkout = await attempt(
      context,
      () => app.backend!.invoices.payBill(_bill.id, intent: _useEsewaApp),
    );
    if (!mounted) return;
    setState(() => _working = false);
    if (checkout == null) return;
    final opened = await launchUrl(
      Uri.parse(checkout.url),
      mode: LaunchMode.externalApplication,
    );
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not open eSewa.')));
      return;
    }
    final status = await showModalBottomSheet<String>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) =>
          _PaymentWait(appState: app, paymentId: checkout.paymentId),
    );
    if (!mounted) return;
    await _reload();
    app.refresh();
    app.refreshNotifications();
    if (!mounted) return;
    final message = switch (status) {
      'complete' => 'Paid with eSewa. ${_bill.party.name} has been told.',
      'failed' ||
      'canceled' ||
      'expired' => 'The eSewa payment did not go through.',
      _ => 'eSewa has not confirmed the payment yet. It updates here when it does.',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bill = _bill;
    final pending = bill.status == 'pending';
    final accepted = bill.status == 'accepted';
    return BizScaffold(
      appState: app,
      summary:
          'Bill ${bill.title} from ${bill.party.name}, '
          '${Fmt.paisa(bill.totalPaisa - bill.returnedPaisa)}, ${bill.status}.',
      body: Column(
        children: [
          PageHeader(
            title: bill.party.name,
            subtitle: 'Bill ${bill.title}',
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
                  Row(children: [StatusChip(bill.status, partPaid: bill.isPartPaid)]),
                  if (bill.rejectReason != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Rejected: ${bill.rejectReason}',
                      style: TextStyle(color: p.muted, fontSize: BizType.body),
                    ),
                  ],
                  const SizedBox(height: 14),
                  InvoiceLines(invoice: bill),
                  if (bill.note != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      bill.note!,
                      style: TextStyle(color: p.muted, fontSize: BizType.body),
                    ),
                  ],
                  if (bill.returns.isNotEmpty)
                    ReturnHistory(invoice: bill, bill: true),
                  if (pending) ...[
                    const GroupLabel('Into your stock'),
                    for (final line in bill.lines) ...[
                      _LineChoiceCard(
                        line: line,
                        choice: _choices[line.id]!,
                        products: _stockProducts,
                        onChanged: () => setState(() {}),
                      ),
                      const SizedBox(height: 10),
                    ],
                    const SizedBox(height: 8),
                    BizButton(
                      label: 'Accept and pay with eSewa',
                      icon: BizIcons.check,
                      expand: true,
                      onPressed: _working ? null : () => _accept(payNow: true),
                    ),
                    const SizedBox(height: 10),
                    BizButton(
                      label: 'Accept, pay later',
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working ? null : () => _accept(payNow: false),
                    ),
                    const SizedBox(height: 4),
                    BizButton(
                      label: 'Reject bill',
                      style: BizButtonStyle.danger,
                      expand: true,
                      onPressed: _working ? null : _reject,
                    ),
                  ],
                  if (accepted) ...[
                    const SizedBox(height: 16),
                    BizButton(
                      label: 'Pay ${Fmt.paisa(bill.amountDuePaisa)} with eSewa',
                      icon: BizIcons.send,
                      expand: true,
                      onPressed: _working ? null : _pay,
                    ),
                    const SizedBox(height: 10),
                    BizButton(
                      label: 'I paid in cash',
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working ? null : _paidInCash,
                    ),
                  ],
                  if (bill.canReturn) ...[
                    SizedBox(height: accepted ? 10 : 16),
                    BizButton(
                      label: 'Return items to ${bill.party.name}',
                      icon: BizIcons.arrow,
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working ? null : _return,
                    ),
                  ],
                  if (_working) ...[
                    const SizedBox(height: 16),
                    Center(child: CircularProgressIndicator(color: p.teal)),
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

class _LineChoiceCard extends StatelessWidget {
  const _LineChoiceCard({
    required this.line,
    required this.choice,
    required this.products,
    required this.onChanged,
  });

  final InvoiceLine line;
  final _LineChoice choice;
  final List<Product> products;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final product = choice.value.startsWith('p:')
        ? products.where((x) => x.id == choice.value.substring(2)).firstOrNull
        : null;
    return BizCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${line.description} · ${Fmt.qty(line.quantity)} ${line.unit}',
            style: TextStyle(
              fontWeight: BizType.bold,
              fontSize: BizType.body,
              color: p.text,
            ),
          ),
          if (line.match != null)
            Text(
              line.match!.reason == 'previous_bill'
                  ? 'Last time this went into ${line.match!.productName}.'
                  : 'Looks like your ${line.match!.productName}.',
              style: TextStyle(color: p.muted, fontSize: BizType.readable),
            ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: choice.value,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Put it into'),
            items: [
              for (final x in products)
                DropdownMenuItem(
                  value: 'p:${x.id}',
                  child: Text('Add to ${x.name}'),
                ),
              DropdownMenuItem(
                value: 'new',
                child: Text('New product: ${line.description}'),
              ),
              const DropdownMenuItem(
                value: 'none',
                child: Text('Not for stock'),
              ),
            ],
            onChanged: (v) {
              if (v == null) return;
              choice.value = v;
              onChanged();
            },
          ),
          if (product != null && product.unit != line.unit) ...[
            const SizedBox(height: 8),
            TextFormField(
              initialValue: choice.stockQuantity,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'How many ${product.unit} is that?',
                helperText:
                    'The bill counts in ${line.unit}; ${product.name} is counted in ${product.unit}.',
              ),
              onChanged: (v) => choice.stockQuantity = v,
            ),
          ],
        ],
      ),
    );
  }
}

/// Polls the payment while the person pays in eSewa.
class _PaymentWait extends StatefulWidget {
  const _PaymentWait({required this.appState, required this.paymentId});

  final AppState appState;
  final String paymentId;

  @override
  State<_PaymentWait> createState() => _PaymentWaitState();
}

class _PaymentWaitState extends State<_PaymentWait> {
  Timer? _timer;
  String _status = 'initiated';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final status = await widget.appState.backend!.invoices.paymentStatus(
        widget.paymentId,
      );
      if (!mounted) return;
      _status = status;
      if (status != 'initiated' && status != 'ambiguous') {
        Navigator.of(context).pop(status);
      }
    } on ApiException {
      // Try again on the next tick.
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: p.teal),
            const SizedBox(height: 16),
            Text(
              'Finish paying in eSewa, then come back here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.text, fontSize: BizType.body),
            ),
            const SizedBox(height: 16),
            BizButton(
              label: 'Check now',
              style: BizButtonStyle.secondary,
              expand: true,
              onPressed: _check,
            ),
            const SizedBox(height: 4),
            BizButton(
              label: 'Close',
              style: BizButtonStyle.ghost,
              expand: true,
              onPressed: () => Navigator.of(context).pop(_status),
            ),
          ],
        ),
      ),
    );
  }
}
