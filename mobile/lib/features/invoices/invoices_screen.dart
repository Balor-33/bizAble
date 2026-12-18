import 'package:material_ui/material_ui.dart';
import '../../ui/latin_digits.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../app/speech_input.dart';
import '../../app/voice_session.dart';
import '../../data/api/api_client.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/payment_amount.dart';
import '../../ui/transaction_form_sheet.dart';
import '../../ui/voice_bar.dart';
import '../../ui/widgets.dart';
import '../returns/return_screen.dart';
import '../demo/demo_payments.dart';
import '../assistant/demo_entry_interpreter.dart' show ChoiceReply;
import 'invoice_paper.dart';
import 'voice_fill.dart';
import '../../l10n/l10n.dart';

Future<void> openInvoices(BuildContext context, AppState appState) {
  appState.speech.stop();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => InvoicesScreen(appState: appState)),
  );
}

/// Every "Sell" button. Signed in with Google and online, the Sell screen always makes an
/// invoice: a receipt for cash, or one sent to the customer for eSewa. A guest, or a phone
/// without signal, records a plain sale instead (invoices need both).
///
/// [heard]: what the owner already said in the Assistant ("bill Hari for 2 coin purses");
/// the Sell screen starts filling itself from it and asks by voice for what is missing.
Future<void> openSell(BuildContext context, AppState app, {Heard? heard}) async {
  if (app.canInvoice && !app.offline) return _sellThenShow(context, app, heard: heard);
  final draft = await showTransactionForm(context, appState: app, type: TransactionType.sale);
  if (draft == null || !context.mounted) return;
  await saveRecord(context, app, draft);
}

/// The Sell screen, then the invoice or receipt it made.
Future<void> _sellThenShow(BuildContext context, AppState appState, {Heard? heard}) async {
  appState.speech.stop();
  final created = await Navigator.of(context).push<Invoice>(
    MaterialPageRoute(builder: (_) => SellScreen(appState: appState, startWith: heard)),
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

  Future<void> _create() async {
    final created = await Navigator.of(context).push<Invoice>(
      MaterialPageRoute(builder: (_) => SellScreen(appState: app)),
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
                label: tr('Sell'),
                icon: BizIcons.plus,
                style: BizButtonStyle.small,
                semanticLabel: tr('Sell: a receipt for cash, or an invoice paid with eSewa'),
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
                      tr('No invoices here yet. Tap Sell to make one.'),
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

/// Selling: the items, a discount, and how it is paid. Cash makes a paid receipt at once.
/// eSewa makes an invoice and sends it, with the pay link, to the customer's phone.
class SellScreen extends StatefulWidget {
  const SellScreen({super.key, required this.appState, this.startWith});

  final AppState appState;

  /// Starts filling by voice from this, said in the Assistant.
  final Heard? startWith;

  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  final _form = GlobalKey<FormState>();
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _discount = TextEditingController();
  // A discount is a percent ("10% off") or a sum of rupees ("रु 50 off", often to round the total).
  bool _discountInRupees = false;
  final _note = TextEditingController();
  PaidBy _paidBy = PaidBy.cash;
  final List<InvoiceLineDraft> _lines = [];
  bool _saving = false;

  AppState get app => widget.appState;

  // ---- Filling by voice ----
  late final _voice = VoiceSession(app);
  bool _voiceRunning = false;

  /// The owner said how it is paid (else the app asks, for eSewa needs a customer).
  bool _paidSaid = false;

  /// Speech can be used here at all (not the web demo).
  bool get _canSpeak => app.speechInput.available || app.speechInput.onlineOn;

  @override
  void initState() {
    super.initState();
    _addLine();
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

  bool get _cash => _paidBy == PaidBy.cash;

  /// On credit (उधारो): the customer pays later, so their name is needed, and the bill goes
  /// to Who owes you. Their number only if the owner has it.
  bool get _credit => _paidBy == PaidBy.credit;

  List<InvoiceLineDraft> get _filled => [for (final l in _lines) if (l.productId != null) l];

  Product? _product(String? id) => app.products.where((p) => p.id == id).firstOrNull;

  bool get _phoneOk => RegExp(r'^9[78]\d{8}$').hasMatch(_phone.text.replaceAll(RegExp(r'\D'), ''));

  /// The next thing to ask, or null when the sale is complete.
  String? _nextQuestion(ChoiceReply? choice) {
    if (choice != null) {
      return '${choice.text} ${choice.choices.map((p) => p.name).join(', ')}?';
    }
    if (_filled.isEmpty) return tr('What did you sell? Say each item and how many.');
    if (!_paidSaid) return tr('Is it paid in cash, by eSewa, or on credit?');
    if (_cash) return null;
    if (_customer.text.trim().isEmpty) return tr('What is the customer’s name?');
    if (_credit) return null;
    if (!_phoneOk) return tr('What is the customer’s mobile number?');
    return null;
  }

  /// "2 Woven coin purse, 550 rupees each. 5% off. 1,045 rupees, paid in cash."
  String _readBack() {
    final items = [
      for (final l in _filled)
        tr('{what}, {rate} rupees each', {
          'what': '${_product(l.productId)!.amountLabel(num.tryParse(l.quantity) ?? 0)} ${_product(l.productId)!.name}',
          'rate': Fmt.grouped(((l.ratePaisa ?? 0) / 100).round()),
        }),
    ].join('. ');
    final off = _discountPaisa == 0
        ? ''
        : ' ${tr('Discount {amount} rupees.', {'amount': Fmt.grouped((_discountPaisa / 100).round())})}';
    final total = tr('{total} rupees', {'total': Fmt.grouped(((_subtotal - _discountPaisa) / 100).round())});
    final paid = _cash
        ? tr('paid in cash')
        : _credit
        ? tr('on credit to {name}', {'name': _customer.text.trim()})
        : tr('by eSewa, sent to {name} at {phone}', {
            'name': _customer.text.trim(),
            // Digit by digit, so the number is read as a phone number.
            'phone': _phone.text.replaceAll(RegExp(r'\D'), '').split('').join(' '),
          });
    return '$items.$off $total, $paid.';
  }

  /// What [heard] says for the form, worked out on the phone.
  Future<FormSaid> _understand(Heard heard, String asked, ChoiceReply? choice, SaleFromSpeech reader) async =>
      reader.read(heard, asked: asked, answering: choice);

  /// The item a change without a product name is about: the one last added or changed,
  /// or the only one.
  String? _talkingAbout;

  static String _qty(num q) => q == q.roundToDouble() ? '${q.round()}' : '$q';

  /// [q] said in [unit], in the product's own unit ("500 g" of rice counted in kg is 0.5).
  static num? _inUnit(num q, String? unit, String productUnit) {
    if (unit == null || unit.isEmpty || unit == productUnit) return q;
    const pieces = {'pc', 'pcs', 'piece', 'pieces', 'gota', 'vata', 'wata'};
    if (pieces.contains(unit) && productUnit == 'pcs') return q;
    final f = switch ('$unit>$productUnit') {
      'g>kg' || 'gram>kg' || 'grams>kg' || 'ml>l' => 0.001,
      'kg>g' || 'l>ml' || 'litre>ml' || 'liter>ml' => 1000,
      'litre>l' || 'liter>l' => 1,
      'dozen>pcs' => 12,
      _ => null,
    };
    return f == null ? null : q * f;
  }

  /// Asks the owner [question] and waits for yes or no; false for no, or nothing heard.
  Future<bool> _confirm(String question) async {
    final heard = await _voice.ask(question);
    return heard != null && SaleFromSpeech.yesNo(heard) == true;
  }

  /// Puts what was said into the form. A field that is already filled with something else
  /// is changed only after the owner says yes. Returns what to tell the owner.
  Future<List<String>> _apply(FormSaid said) async {
    final told = <String>[];
    for (final p in said.problems) {
      told.add(tr('Not added: {what}', {'what': p}));
    }
    for (final item in said.items) {
      if (!mounted || !_voiceRunning) return told;
      if (item.productId == null && item.said.isNotEmpty) {
        told.add(tr('Not added: {what}', {'what': tr('“{name}” is not in your inventory.', {'name': item.said})}));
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
      final quantity = item.quantity == null ? null : _inUnit(item.quantity!, item.unit, p.unit);
      if (item.quantity != null && quantity == null) {
        told.add(tr('{name} is counted in {unit}.', {'name': p.name, 'unit': tr(p.unit)}));
        continue;
      }
      if (item.remove) {
        if (i >= 0 && await _confirm(tr('Take {name} off the bill?', {'name': p.name}))) {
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
      num? rate = item.rate;
      if (rate != null && item.rateIsTotal && count > 0) rate = rate / count;
      if (p.tracksStock && count > p.stock) {
        told.add(tr('Only {stock} of {name} in stock.', {'stock': p.stockLabel, 'name': p.name}));
        continue;
      }
      if (i < 0) {
        final ratePaisa = ((rate ?? p.price) * 100).round();
        setState(() {
          _lines.removeWhere((l) => l.productId == null);
          _lines.add(InvoiceLineDraft(productId: id, quantity: _qty(count), unit: p.unit, ratePaisa: ratePaisa));
        });
        told.add(tr('Added {what}, {rate} rupees each.', {
          'what': '${p.amountLabel(count)} ${p.name}',
          'rate': Fmt.grouped((ratePaisa / 100).round()),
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
      final newRate = rate == null ? null : (rate * 100).round();
      if (newRate != null && newRate != line.ratePaisa && mounted && _voiceRunning) {
        if (await _confirm(tr('Change the rate of {name} from {from} to {to} rupees?', {
          'name': p.name,
          'from': Fmt.grouped(((line.ratePaisa ?? 0) / 100).round()),
          'to': Fmt.grouped((newRate / 100).round()),
        }))) {
          line = InvoiceLineDraft(productId: id, quantity: line.quantity, unit: line.unit, ratePaisa: newRate);
          told.add(tr('{name}: {rate} rupees each.', {'name': p.name, 'rate': Fmt.grouped((newRate / 100).round())}));
        }
      }
      if (!identical(line, _lines[i])) setState(() => _lines[i] = line);
    }

    if (!mounted || !_voiceRunning) return told;
    final paid = said.paidBy;
    if (paid != null) {
      final words = {PaidBy.cash: tr('Cash'), PaidBy.esewa: 'eSewa', PaidBy.credit: tr('On credit')};
      if (_paidSaid && paid != _paidBy) {
        if (await _confirm(tr('Change the payment from {from} to {to}?', {'from': words[_paidBy]!, 'to': words[paid]!}))) {
          setState(() => _paidBy = paid);
          told.add(words[paid]!);
        }
      } else if (!_paidSaid) {
        setState(() {
          _paidBy = paid;
          _paidSaid = true;
        });
        told.add(words[paid]!);
      }
    }

    final percent = said.discountPercent, rupees = said.discountRupees;
    if (percent != null || rupees != null) {
      final value = _qty(percent ?? rupees!);
      final inRupees = percent == null;
      final words = inRupees ? tr('{n} rupees off', {'n': value}) : tr('{n}% off', {'n': value});
      final had = _discount.text.trim();
      final same = had == value && _discountInRupees == inRupees;
      if (!same &&
          (had.isEmpty || (double.tryParse(had) ?? 0) == 0 || await _confirm(tr('Change the discount to {what}?', {'what': words})))) {
        setState(() {
          _discount.text = value;
          _discountInRupees = inRupees;
        });
        told.add(words);
      }
    }

    final name = said.name;
    if (name != null && name != _customer.text.trim()) {
      final had = _customer.text.trim();
      if (had.isEmpty ||
          await _confirm(tr('Change the customer’s name from {from} to {to}?', {'from': had, 'to': name}))) {
        setState(() => _customer.text = name);
        told.add(name);
      }
    }

    final phone = said.phone;
    if (phone != null && phone != _phone.text.replaceAll(RegExp(r'\D'), '')) {
      if (!_phoneOk ||
          await _confirm(tr('Change the mobile number to {phone}?', {'phone': phone.split('').join(' ')}))) {
        setState(() => _phone.text = phone);
        told.add(phone.split('').join(' '));
      }
    }
    return told;
  }

  /// Fills the sale from what the owner says, asking only for what is missing. Any answer
  /// may fill or change any field (items, quantity, rate, cash or eSewa, discount, name,
  /// number); a field already filled is changed only after a yes. It reads the sale back,
  /// takes changes, and saves on yes. Only the finished form is sent, as when typed.
  Future<void> _fillByVoice({Heard? first}) async {
    if (_voiceRunning) return;
    setState(() => _voiceRunning = true);
    final reader = SaleFromSpeech(products: app.products, metrics: app.metrics);
    ChoiceReply? choice;
    var misses = 0;
    String? before;
    var answer = first;
    var changing = false;
    // Each question at most twice: then it is left for the screen, never asked on and on.
    final asked = <String, int>{};
    try {
      while (mounted && _voiceRunning) {
        final question = _nextQuestion(choice);
        final last = question == null;
        final prompt = last
            ? (changing
                ? tr('What should I change? Say the item and the new quantity or rate, the discount, or the payment.')
                : '${_readBack()} ${tr('Say yes to save, or say what to change.')}')
            : question;
        if (answer == null && (asked[prompt] = (asked[prompt] ?? 0) + 1) > 2) {
          if (!last && !_paidSaid && _filled.isNotEmpty) {
            // Not understood twice: cash, the usual, and the owner can change it.
            setState(() => _paidSaid = true);
            before = tr('I’ll keep it as cash. Change it on screen if it was eSewa.');
            continue;
          }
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
        setState(() {}); // The voice bar shows it is working it out.
        final said = await _understand(heard, prompt, choice, reader);
        if (!mounted || !_voiceRunning) return;
        choice = said.choice;

        if (last && !said.fills) {
          if (said.answer == true && !changing) {
            if (!await _save()) await _voice.say(tr('Something needs fixing first. It is marked on screen.'));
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
        if (told.isEmpty && !said.fills && choice == null) {
          before = switch (question) {
            _ when question == tr('Is it paid in cash, by eSewa, or on credit?') => tr('Please say cash, eSewa or credit.'),
            _ when question == tr('What is the customer’s name?') => tr('I didn’t get the name.'),
            _ when question == tr('What is the customer’s mobile number?') =>
              tr('I need the 10-digit mobile number, starting with 98 or 97.'),
            _ => tr('I didn’t get that.'),
          };
        } else {
          final joined = told.join(' ');
          before = joined.isEmpty ? null : joined;
        }
      }
    } finally {
      if (mounted) setState(() => _voiceRunning = false);
    }
  }

  Future<void> _stopVoice() async {
    setState(() => _voiceRunning = false);
    await _voice.stop();
  }

  Future<bool> _save() async {
    if (!_form.currentState!.validate()) return false;
    setState(() => _saving = true);
    final api = app.backend!.invoices;
    final invoice = await attempt(
      context,
      () => api.createInvoice(
        customerName: _customer.text.trim(),
        customerPhone: _phone.text,
        cashSale: _cash,
        lines: _lines,
        discount: _discountToSend,
        note: _note.text,
      ),
    );
    if (!mounted) return false;
    if (invoice == null) {
      setState(() => _saving = false);
      return false;
    }
    app.refresh();
    if (_paidBy == PaidBy.esewa) await _send(invoice);
    if (_credit && mounted) {
      final owed = tr('Written as credit to {name}: {amount}.', {'name': invoice.party.name, 'amount': Fmt.paisa(invoice.amountDuePaisa)});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(owed)));
      if (_voiceRunning) await _voice.say(owed);
    }
    if (!mounted) return true;
    setState(() => _saving = false);
    Navigator.of(context).pop(invoice);
    return true;
  }

  /// Sends a new eSewa invoice to the customer's phone in the demo messenger. Where there is
  /// none, the invoice is still made: the owner shares the pay link from it instead.
  Future<void> _send(Invoice invoice) async {
    final messenger = ScaffoldMessenger.of(context);
    String message;
    try {
      await app.backend!.invoices.share(invoice.id, demoMessenger: true);
      message = tr('Sent to {name} with the eSewa pay link.', {'name': invoice.party.name});
    } on ApiException {
      message = tr('Invoice made. Share the pay link with {name}.', {'name': invoice.party.name});
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String? required(String? v) =>
        v == null || v.trim().isEmpty ? tr('Please fill this in') : null;
    return BizScaffold(
      appState: app,
      summary: '${tr('Sell')}. ${tr('Total {amount}.', {'amount': Fmt.paisa(_subtotal - _discountPaisa)})}',
      body: Column(
        children: [
          PageHeader(
            title: tr('Sell'),
            onBack: () => Navigator.of(context).pop(),
          ),
          VoiceBar(session: _voice, language: app.language.label),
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
                      tr('Say what you sold. BizAble asks for anything missing, reads it back, and saves when you say yes.'),
                      style: TextStyle(color: p.muted, fontSize: BizType.readable),
                    ),
                  ],
                  GroupLabel(tr('Items')),
                  for (final (i, line) in _lines.indexed) ...[
                    if (i > 0) Divider(height: 22, color: p.border),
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
                  GroupLabel(tr('Paid by')),
                  Segmented<PaidBy>(
                    label: tr('Paid by'),
                    options: [(PaidBy.cash, tr('Cash')), (PaidBy.esewa, 'eSewa'), (PaidBy.credit, tr('On credit'))],
                    selected: _paidBy,
                    onChanged: (v) => setState(() {
                      _paidBy = v;
                      _paidSaid = true;
                    }),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _cash
                        ? tr('Paid now. You get a receipt to share.')
                        : _credit
                        ? tr('Paid later. It goes in Who owes you, and you can send a reminder with a pay link.')
                        : tr('The customer gets the invoice on their phone, with an eSewa pay link.'),
                    style: TextStyle(color: p.muted, fontSize: BizType.readable),
                  ),
                  GroupLabel(tr('Customer')),
                  TextFormField(
                    // A new field when the choice changes, so an old "fill this in" does not stay.
                    key: ValueKey(('name', _paidBy)),
                    controller: _customer,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: _cash ? tr('Customer name (optional)') : tr('Customer name'),
                    ),
                    validator: _cash ? null : required,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: ValueKey(('phone', _paidBy)),
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    inputFormatters: const [LatinDigits()],
                    decoration: InputDecoration(
                      labelText: _cash || _credit ? tr('Mobile number (optional)') : tr('Mobile number'),
                      hintText: '98XXXXXXXX',
                    ),
                    validator: _cash
                        ? null
                        : _credit
                        ? (v) => (v ?? '').trim().isNotEmpty && (v ?? '').replaceAll(RegExp(r'\D'), '').length < 9
                              ? tr('Enter the mobile number to send it to')
                              : null
                        : (v) => (v ?? '').replaceAll(RegExp(r'\D'), '').length < 9
                              ? tr('Enter the mobile number to send it to')
                              : null,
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
                        : _cash
                        ? tr('Record sale and make receipt')
                        : _credit
                        ? tr('Save on credit')
                        : tr('Send invoice'),
                    icon: _cash || _credit ? BizIcons.check : BizIcons.send,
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
    // No card around a line: the fields stand on their own, and a divider sits between lines.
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
    // Less common than sharing or being paid: after those, before cancelling.
    final returns = BizButton(
      label: tr('Customer returned items'),
      icon: BizIcons.arrow,
      style: BizButtonStyle.secondary,
      expand: true,
      onPressed: _working ? null : _return,
    );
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
                  InvoicePaper(
                    invoice: invoice,
                    shopName: app.business.name,
                    shopLocation: app.business.location,
                  ),
                  if (invoice.returns.isNotEmpty)
                    ReturnHistory(invoice: invoice, bill: false),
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
                          DemoCustomerPays(
                            appState: app,
                            invoice: invoice,
                            onPaid: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              final text = tr('{name} paid with eSewa.', {'name': invoice.party.name});
                              await _reload();
                              messenger.showSnackBar(SnackBar(content: Text(text)));
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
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
                    if (invoice.canReturn) ...[
                      const SizedBox(height: 10),
                      returns,
                    ],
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
                  // Returns on a paid receipt, or one cancelled after part was returned.
                  if (invoice.canReturn && !unpaid) ...[
                    returns,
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
