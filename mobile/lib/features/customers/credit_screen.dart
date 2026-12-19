import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../data/api/api_client.dart';
import '../../data/api/shop_api.dart';
import '../../ui/due_date.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/payment_amount.dart';
import '../../ui/widgets.dart';
import '../invoices/invoices_screen.dart';
import '../../l10n/l10n.dart';

/// Customers who bought on credit (udharo) and still owe the shop.
Future<void> openCredit(BuildContext context, AppState appState) => Navigator.of(context).push(
  MaterialPageRoute<void>(builder: (_) => CreditScreen(appState: appState)),
);

class CreditScreen extends StatefulWidget {
  const CreditScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<CreditScreen> createState() => _CreditScreenState();
}

class _CreditScreenState extends State<CreditScreen> {
  List<CustomerBalance>? _customers;
  String? _error;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await app.backend!.shop.owing();
      if (mounted) {
        setState(() {
          _customers = list;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(CustomerBalance c) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => StatementScreen(appState: app, customer: c)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final customers = _customers;
    final total = customers?.fold<int>(0, (sum, c) => sum + c.owedPaisa) ?? 0;
    final overdue = customers?.fold<int>(0, (sum, c) => sum + c.overduePaisa) ?? 0;
    final overdueCount = customers?.where((c) => c.overduePaisa > 0).length ?? 0;
    return BizScaffold(
      appState: app,
      summary: customers == null
          ? tr('Who owes you. Loading.')
          : tr(customers.length == 1 ? '{n} customer owes you {amount} in all.' : '{n} customers owe you {amount} in all.',
              {'n': customers.length, 'amount': Fmt.paisa(total)}),
      body: Column(
        children: [
          PageHeader(
            title: tr('Who owes you'),
            subtitle: customers == null || customers.isEmpty
                ? tr('Customers who bought on credit')
                : tr('{amount} from {who}', {
                    'amount': Fmt.paisa(total),
                    'who': plural(customers.length, '{n} customer', '{n} customers'),
                  }),
            onBack: () => Navigator.of(context).pop(),
            actions: [
              BizButton(
                label: tr('Invoices'),
                style: BizButtonStyle.small,
                semanticLabel: tr('All invoices'),
                onPressed: () async {
                  await openInvoices(context, app);
                  _load();
                },
              ),
            ],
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
                    Text(_error!, style: TextStyle(color: p.error, fontSize: BizType.body))
                  else if (customers == null)
                    Center(child: CircularProgressIndicator(color: p.teal))
                  else if (customers.isEmpty)
                    Text(
                      tr('Nobody owes you anything. When you give an invoice and it is not paid yet, the customer shows up here.'),
                      style: TextStyle(color: p.muted, fontSize: BizType.body),
                    )
                  else ...[
                    if (overdue > 0) ...[
                      BizCard(
                        color: p.errorLight,
                        child: Text(
                          tr('{amount} is past its due date, from {who}. They are listed first.', {
                            'amount': Fmt.paisa(overdue),
                            'who': plural(overdueCount, '{n} customer', '{n} customers'),
                          }),
                          style: TextStyle(color: p.error, fontWeight: BizType.bold, fontSize: BizType.readable),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    for (final c in customers) ...[
                      BizCard(
                        onTap: () => _open(c),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.name,
                                    style: TextStyle(color: p.text, fontWeight: BizType.bold, fontSize: BizType.body),
                                  ),
                                  if (c.overduePaisa > 0)
                                    Text(
                                      tr('Overdue {v1}', {'v1': Fmt.paisa(c.overduePaisa)}),
                                      style: TextStyle(color: p.error, fontWeight: BizType.bold, fontSize: BizType.readable),
                                    )
                                  else if (c.phone != null)
                                    Text(Fmt.phone(c.phone!), style: TextStyle(color: p.muted, fontSize: BizType.readable)),
                                ],
                              ),
                            ),
                            Text(
                              Fmt.paisa(c.owedPaisa),
                              style: TextStyle(color: p.yellowText, fontWeight: BizType.bold, fontSize: BizType.body),
                            ),
                            const SizedBox(width: 6),
                            BizIcon(BizIcons.arrow, color: p.muted, size: 18),
                          ],
                        ),
                      ),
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

/// One customer's bills, payments and balance, with cash payments toward
/// the balance and a reminder to share.
class StatementScreen extends StatefulWidget {
  const StatementScreen({super.key, required this.appState, required this.customer});

  final AppState appState;
  final CustomerBalance customer;

  @override
  State<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends State<StatementScreen> {
  Statement? _statement;
  String? _error;
  bool _working = false;

  AppState get app => widget.appState;
  ShopApi get shop => app.backend!.shop;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await shop.statement(widget.customer.id);
      if (mounted) {
        setState(() {
          _statement = s;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _pay() async {
    final s = _statement!;
    final amount = await askPaymentAmount(
      context,
      title: tr('Cash from {name}', {'name': s.customer.name}),
      duePaisa: s.balancePaisa,
      appState: app,
    );
    if (amount == null || !mounted) return;
    setState(() => _working = true);
    final saved = await savePayment(
      context,
      app,
      path: '/customers/${s.customer.id}/payments',
      body: {'amountPaisa': amount, 'method': 'cash'},
      description: tr('Cash {amount} from {name}', {'amount': Fmt.paisa(amount), 'name': s.customer.name}),
      amountPaisa: amount,
      moneyIn: true,
      done: tr('{v1} received from {name}.', {'v1': Fmt.paisa(amount), 'name': s.customer.name}),
    );
    final data = saved?.data;
    final updated = data == null ? null : Statement.fromJson(data);
    if (!mounted) return;
    setState(() {
      _working = false;
      if (updated != null) _statement = updated;
    });
    if (updated != null) app.refresh().catchError((Object _) {});
  }

  Future<void> _remind() async {
    setState(() => _working = true);
    final text = await attempt(context, () => shop.reminder(widget.customer.id));
    if (mounted) setState(() => _working = false);
    if (text == null || !mounted) return;
    await SharePlus.instance.share(ShareParams(text: text));
  }

  Future<void> _openBill(StatementBill bill) async {
    final invoice = await attempt(context, () => app.backend!.invoices.invoice(bill.id));
    if (invoice == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => InvoiceDetailScreen(appState: app, invoice: invoice)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = _statement;
    final owed = s?.balancePaisa ?? widget.customer.owedPaisa;
    return BizScaffold(
      appState: app,
      summary: tr('{name} owes {v2}.', {'name': widget.customer.name, 'v2': Fmt.spokenRs(owed ~/ 100)}),
      body: Column(
        children: [
          PageHeader(
            title: widget.customer.name,
            subtitle: owed > 0 ? tr('Owes {amount}', {'amount': Fmt.paisa(owed)}) : tr('Owes nothing'),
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
                    Text(_error!, style: TextStyle(color: p.error, fontSize: BizType.body))
                  else if (s == null)
                    Center(child: CircularProgressIndicator(color: p.teal))
                  else ...[
                    if (s.balancePaisa > 0) ...[
                      BizButton(
                        label: tr('Record cash payment'),
                        icon: BizIcons.check,
                        expand: true,
                        semanticLabel: tr('Record cash from {name} toward what they owe', {'name': s.customer.name}),
                        onPressed: _working ? null : _pay,
                      ),
                      const SizedBox(height: 10),
                      BizButton(
                        label: tr('Share a reminder'),
                        icon: BizIcons.send,
                        style: BizButtonStyle.secondary,
                        expand: true,
                        onPressed: _working ? null : _remind,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr('A payment goes to the oldest bills first.'),
                        style: TextStyle(color: p.muted, fontSize: BizType.readable),
                      ),
                    ],
                    GroupLabel(tr('Bills')),
                    for (final b in s.bills) ...[
                      BizCard(
                        onTap: () => _openBill(b),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(b.number, style: TextStyle(color: p.text, fontWeight: BizType.bold)),
                                  Text(
                                    [
                                      if (b.issuedAt != null) Fmt.when(b.issuedAt!),
                                      Fmt.paisa(b.totalPaisa),
                                      if (b.paidPaisa > 0 && b.amountDuePaisa > 0) tr('{amount} paid', {'amount': Fmt.paisa(b.paidPaisa)}),
                                    ].join(' · '),
                                    style: TextStyle(color: p.muted, fontSize: BizType.readable),
                                  ),
                                  // No pay-by date is shown, only when it is late.
                                  if (b.amountDuePaisa > 0 && b.overdueDays > 0)
                                    Text(
                                      dueText(b.dueOn, b.overdueDays),
                                      style: TextStyle(
                                        color: b.overdueDays > 0 ? p.error : p.muted,
                                        fontWeight: b.overdueDays > 0 ? BizType.bold : null,
                                        fontSize: BizType.readable,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (b.amountDuePaisa > 0)
                              Text(
                                Fmt.paisa(b.amountDuePaisa),
                                style: TextStyle(color: p.yellowText, fontWeight: BizType.bold),
                              )
                            else
                              StatusChip(b.status),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (s.payments.isNotEmpty) ...[
                      GroupLabel(tr('Payments')),
                      for (final pay in s.payments)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  [
                                    Fmt.when(pay.at),
                                    if (pay.invoiceNumber != null) pay.invoiceNumber!,
                                    if (pay.method != null) pay.method!,
                                  ].join(' · '),
                                  style: TextStyle(color: p.muted, fontSize: BizType.readable),
                                ),
                              ),
                              Text(
                                pay.amountPaisa < 0
                                    ? tr('− {amount} back', {'amount': Fmt.paisa(-pay.amountPaisa)})
                                    : Fmt.paisa(pay.amountPaisa),
                                style: TextStyle(
                                  color: pay.amountPaisa < 0 ? p.error : p.success,
                                  fontWeight: BizType.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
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
