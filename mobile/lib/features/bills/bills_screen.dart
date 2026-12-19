import 'dart:async';

import '../../ui/latin_digits.dart';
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
import '../demo/demo_payments.dart';
import '../invoices/invoices_screen.dart';
import '../returns/return_screen.dart';
import '../voice/voice_fill_ui.dart';
import '../voice/voice_form.dart';
import '../../l10n/l10n.dart';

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
          '${tr('Bills from dealers.')} ${bills == null ? tr('Loading.') : tr('{n} need your action.', {'n': open.length})}',
      body: Column(
        children: [
          PageHeader(
            title: tr('Bills'),
            subtitle: tr('From your dealers'),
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
                        tr('No bills yet. When a dealer sends you a bill, it appears here.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: p.muted,
                          fontSize: BizType.body,
                        ),
                      ),
                    )
                  else ...[
                    if (open.isNotEmpty) GroupLabel(tr('Needs your action')),
                    for (final bill in open) ...[
                      InvoiceTile(invoice: bill, onTap: () => _open(bill)),
                      const SizedBox(height: 10),
                    ],
                    if (closed.isNotEmpty) GroupLabel(tr('Done')),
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

class _BillDetailScreenState extends State<BillDetailScreen> with VoiceFill<BillDetailScreen> {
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
                tr('Say how many {unit} of {name} the bill adds.', {'unit': tr(product.unit), 'name': product.name}),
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
      done: payNow ? null : tr('Bill accepted. The items are in your stock.'),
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

  @override
  AppState get voiceApp => app;

  /// Pay now with eSewa (true) or later (false), as said by voice.
  bool? _payNow;

  /// Accepting the bill by voice: where each line goes (into which product, a new product,
  /// or not for stock), how many of the product's unit when the units differ, and whether to
  /// pay now.
  List<VoiceField> _voiceFields() => [
        for (final line in _bill.lines) ...() {
          final choice = _choices[line.id]!;
          final product = _productFor(choice.value);
          return [
            VoiceField(
              id: 'put.${line.id}',
              kind: FieldKind.choice,
              aliases: [line.description],
              label: tr('{description} goes into', {'description': line.description}),
              question: tr('{description}, {qty} {unit}: which product does it go into? Say the product, new product, or not for stock.', {
                'description': line.description,
                'qty': Fmt.qty(line.quantity),
                'unit': tr(line.unit),
              }),
              choices: [
                for (final x in _stockProducts) VoiceChoice<Object?>('p:${x.id}', x.name),
                VoiceChoice<Object?>('new', 'New product', const ['new', 'naya', 'nayan', 'new product', 'naya saman', 'nayan saman']),
                VoiceChoice<Object?>('none', 'Not for stock', const ['not for stock', 'no stock', 'stock hoina', 'stock hoin', 'stock chhain']),
              ],
              value: () => switch (choice.value) {
                'new' => tr('New product: {description}', {'description': line.description}),
                'none' => tr('Not for stock'),
                final v => _productFor(v)?.name,
              },
              apply: (a) {
                setState(() => choice.value = a.choice! as String);
                return null;
              },
            ),
            if (product != null && product.unit != line.unit)
              VoiceField(
                id: 'qty.${line.id}',
                kind: FieldKind.quantity,
                unit: product.unit,
                label: tr('How many {unit} is that?', {'unit': tr(product.unit)}),
                question: '${tr('The bill counts in {unit}; {name} is counted in {v3}.', {'unit': tr(line.unit), 'name': product.name, 'v3': tr(product.unit)})} '
                    '${tr('How many {unit} is that?', {'unit': tr(product.unit)})}',
                value: () => choice.stockQuantity.trim(),
                apply: (a) {
                  if (a.number! <= 0) return tr('Please say a number above zero.');
                  setState(() => choice.stockQuantity = qtyText(a.number!));
                  return null;
                },
              ),
          ];
        }(),
        VoiceField(
          id: 'pay',
          kind: FieldKind.yesNo,
          label: tr('Pay now'),
          question: tr('Pay {amount} now with eSewa? Say yes, or no to pay later.', {'amount': Fmt.paisa(_bill.amountDuePaisa)}),
          value: () => _payNow == null ? null : (_payNow! ? tr('Pay now with eSewa') : tr('Pay later')),
          apply: (a) {
            setState(() => _payNow = a.yes);
            return null;
          },
        ),
      ];

  Future<bool> _acceptByVoice() async {
    if (_acceptLines() == null) return false;
    await _accept(payNow: _payNow ?? false);
    return true;
  }

  Future<void> _reject() async {
    final text = await askTextWithVoice(
      context,
      appState: app,
      title: tr('Reject this bill?'),
      label: tr('Reason for the dealer'),
      question: tr('Why are you rejecting this bill? The dealer is told.'),
      confirm: tr('Reject'),
      cancel: tr('Not now'),
    );
    if (text == null || !mounted) return;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Please give a reason.'))));
      return;
    }
    final rejected = await attempt(
      context,
      () => app.backend!.invoices.reject(_bill.id, text),
      done: tr('Bill rejected.'),
    );
    if (rejected != null && mounted) setState(() => _bill = rejected);
  }

  Future<void> _return() async {
    final saved = await openReturn(context, app, _bill, bill: true);
    if (saved == null || !mounted) return;
    setState(() => _bill = saved.invoice);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Return saved. {name} was told.', {'name': _bill.party.name}))),
    );
  }

  Future<void> _paidInCash() async {
    final amount = await askPaymentAmount(
      context,
      title: tr('Cash paid to {name}', {'name': _bill.party.name}),
      duePaisa: _bill.amountDuePaisa,
      appState: widget.appState,
    );
    if (amount == null || !mounted) return;
    final all = amount == _bill.amountDuePaisa;
    final saved = await savePayment(
      context,
      app,
      path: '/bills/${_bill.id}/mark-paid',
      body: {'method': 'cash', if (!all) 'amountPaisa': amount},
      description: tr('Cash {amount} to {name} for {number}', {
        'amount': Fmt.paisa(amount),
        'name': _bill.party.name,
        'number': _bill.title,
      }),
      amountPaisa: amount,
      moneyIn: false,
      done: all ? tr('Paid in full.') : tr('{amount} paid.', {'amount': Fmt.paisa(amount)}),
    );
    final data = saved?.data;
    if (data == null || !mounted) return;
    setState(() => _bill = Invoice.fromJson(data));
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
    final demo = app.backend!.demo;
    final opened = demo != null
        ? await showDemoEsewa(
            context,
            amountPaisa: _bill.amountDuePaisa,
            payee: _bill.party.name,
            answer: (paid) => demo.completeEsewa(checkout.paymentId, ok: paid),
          )
        : await launchUrl(
            Uri.parse(checkout.url),
            mode: LaunchMode.externalApplication,
          );
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Could not open eSewa.'))));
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
      'complete' => tr('Paid with eSewa. {name} has been told.', {'name': _bill.party.name}),
      'failed' ||
      'canceled' ||
      'expired' => tr('The eSewa payment did not go through.'),
      _ => tr('eSewa has not confirmed the payment yet. It updates here when it does.'),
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
          tr('Bill {title} from {name}, {v3}, {status}.', {'title': bill.title, 'name': bill.party.name, 'v3': Fmt.paisa(bill.totalPaisa - bill.returnedPaisa), 'status': bill.status}),
      body: Column(
        children: [
          PageHeader(
            title: bill.party.name,
            subtitle: tr('Bill {title}', {'title': bill.title}),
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
                      tr('Rejected: {rejectReason}', {'rejectReason': bill.rejectReason}),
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
                    GroupLabel(tr('Into your stock')),
                    if (canSpeak) ...[
                      VoiceFillPanel(session: voice, app: app),
                      const SizedBox(height: 8),
                      VoiceFillButton(
                        running: voiceRunning,
                        onStart: () => fillByVoice(SimpleVoiceForm(_voiceFields, _acceptByVoice)),
                        onStop: stopVoice,
                        help: tr('BizAble asks where each item goes and whether to pay now, reads it back, and accepts when you say yes.'),
                      ),
                      const SizedBox(height: 10),
                    ],
                    for (final line in bill.lines) ...[
                      _LineChoiceCard(
                        // A new card when the choice changes by voice, so the dropdown shows it.
                        key: ValueKey((line.id, _choices[line.id]!.value, _choices[line.id]!.stockQuantity)),
                        line: line,
                        choice: _choices[line.id]!,
                        products: _stockProducts,
                        onChanged: () => setState(() {}),
                      ),
                      const SizedBox(height: 10),
                    ],
                    const SizedBox(height: 8),
                    BizButton(
                      label: tr('Accept and pay with eSewa'),
                      icon: BizIcons.check,
                      expand: true,
                      onPressed: _working ? null : () => _accept(payNow: true),
                    ),
                    const SizedBox(height: 10),
                    BizButton(
                      label: tr('Accept, pay later'),
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working ? null : () => _accept(payNow: false),
                    ),
                    const SizedBox(height: 4),
                    BizButton(
                      label: tr('Reject bill'),
                      style: BizButtonStyle.danger,
                      expand: true,
                      onPressed: _working ? null : _reject,
                    ),
                  ],
                  if (accepted) ...[
                    const SizedBox(height: 16),
                    BizButton(
                      label: tr('Pay {v1} with eSewa', {'v1': Fmt.paisa(bill.amountDuePaisa)}),
                      icon: BizIcons.send,
                      expand: true,
                      onPressed: _working ? null : _pay,
                    ),
                    const SizedBox(height: 10),
                    BizButton(
                      label: tr('I paid in cash'),
                      style: BizButtonStyle.secondary,
                      expand: true,
                      onPressed: _working ? null : _paidInCash,
                    ),
                  ],
                  if (bill.canReturn) ...[
                    SizedBox(height: accepted ? 10 : 16),
                    BizButton(
                      label: tr('Return items to {name}', {'name': bill.party.name}),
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
    super.key,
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
            tr('{description} · {v2} {unit}', {'description': line.description, 'v2': Fmt.qty(line.quantity), 'unit': tr(line.unit)}),
            style: TextStyle(
              fontWeight: BizType.bold,
              fontSize: BizType.body,
              color: p.text,
            ),
          ),
          if (line.match != null)
            Text(
              line.match!.reason == 'previous_bill'
                  ? tr('Last time this went into {product}.', {'product': line.match!.productName})
                  : tr('Looks like your {product}.', {'product': line.match!.productName}),
              style: TextStyle(color: p.muted, fontSize: BizType.readable),
            ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: choice.value,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Put it into')),
            items: [
              for (final x in products)
                DropdownMenuItem(
                  value: 'p:${x.id}',
                  child: Text(tr('Add to {name}', {'name': x.name})),
                ),
              DropdownMenuItem(
                value: 'new',
                child: Text(tr('New product: {description}', {'description': line.description})),
              ),
              DropdownMenuItem(
                value: 'none',
                child: Text(tr('Not for stock')),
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
              inputFormatters: const [LatinDigits()],
              decoration: InputDecoration(
                labelText: tr('How many {unit} is that?', {'unit': tr(product.unit)}),
                helperText:
                    tr('The bill counts in {unit}; {name} is counted in {v3}.', {'unit': tr(line.unit), 'name': product.name, 'v3': tr(product.unit)}),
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
              tr('Finish paying in eSewa, then come back here.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: p.text, fontSize: BizType.body),
            ),
            const SizedBox(height: 16),
            BizButton(
              label: tr('Check now'),
              style: BizButtonStyle.secondary,
              expand: true,
              onPressed: _check,
            ),
            const SizedBox(height: 4),
            BizButton(
              label: tr('Close'),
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
