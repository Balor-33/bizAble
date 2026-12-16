import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/widgets.dart';

/// What a saved return sends back to the invoice or bill screen.
typedef ReturnSaved = ({
  Invoice invoice,
  ReturnRecord record,
  String? messageText,
  bool customerMessaged,
});

/// Opens the return form for an invoice ([bill] false: a customer brings goods back) or a
/// bill ([bill] true: goods go back to the dealer). Returns what was saved, or null.
Future<ReturnSaved?> openReturn(
  BuildContext context,
  AppState appState,
  Invoice invoice, {
  required bool bill,
}) => Navigator.of(context).push<ReturnSaved>(
  MaterialPageRoute(
    builder: (_) =>
        ReturnScreen(appState: appState, invoice: invoice, bill: bill),
  ),
);

class ReturnScreen extends StatefulWidget {
  const ReturnScreen({
    super.key,
    required this.appState,
    required this.invoice,
    required this.bill,
  });

  final AppState appState;
  final Invoice invoice;
  final bool bill;

  @override
  State<ReturnScreen> createState() => _ReturnScreenState();
}

class _ReturnScreenState extends State<ReturnScreen> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  late final List<InvoiceLine> _lines = widget.invoice.lines
      .where((l) => l.returnableQty > 0)
      .toList();
  late final Map<String, TextEditingController> _qty = {
    for (final l in _lines) l.id: TextEditingController(text: '0'),
  };
  String _method = 'Cash';
  bool _saving = false;

  Invoice get _inv => widget.invoice;
  bool get _paid => _inv.status == 'paid';
  String get _who => _inv.party.name;

  @override
  void dispose() {
    _reason.dispose();
    for (final c in _qty.values) {
      c.dispose();
    }
    super.dispose();
  }

  num _q(InvoiceLine l) => roundQty(num.tryParse(_qty[l.id]!.text.trim())) ?? 0;

  void _set(InvoiceLine l, num value) {
    final clamped = value < 0
        ? 0
        : (value > l.returnableQty ? l.returnableQty : value);
    setState(() => _qty[l.id]!.text = qtyText(clamped));
  }

  /// The same sum the server makes: each line's share of its total, less the same share of
  /// the discount; returning everything that is left takes exactly what is left.
  int get _amount {
    var share = 0;
    var everything = true;
    for (final l in _inv.lines) {
      final q = _lines.contains(l) ? _q(l) : 0;
      if (q != l.returnableQty) everything = false;
      final qty = num.tryParse(l.quantity) ?? 1;
      share += (l.lineTotalPaisa * q / qty).round();
    }
    final left = _inv.totalPaisa - _inv.returnedPaisa;
    if (everything) return left;
    if (_inv.subtotalPaisa == 0) return 0;
    final amount = (share * _inv.totalPaisa / _inv.subtotalPaisa).round();
    return amount > left ? left : amount;
  }

  bool get _anything => _lines.any((l) => _q(l) > 0);

  String get _explain {
    final amount = Fmt.paisa(_amount);
    final how = _method == 'eSewa' ? 'by eSewa' : 'in cash';
    if (!widget.bill) {
      return _paid
          ? 'You give $_who $amount back $how. It comes off your sales, and the items go back into stock. '
                '$_who gets a message.'
          : '$amount comes off what $_who owes, so they now owe ${Fmt.paisa(_inv.amountDuePaisa - _amount)}. '
                'The items go back into stock and $_who gets a message.';
    }
    return _paid
        ? '$_who gives you $amount back $how. It comes off your expenses, and the items leave your stock. '
              '$_who is told.'
        : '$amount comes off what you owe $_who, so you now owe ${Fmt.paisa(_inv.amountDuePaisa - _amount)}. '
              'The items leave your stock and $_who is told.';
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (!_anything) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose how much comes back.')),
      );
      return;
    }
    setState(() => _saving = true);
    final saved = await attempt(
      context,
      () => widget.appState.backend!.invoices.createReturn(
        _inv.id,
        bill: widget.bill,
        lines: {
          for (final l in _lines)
            if (_q(l) > 0) l.id: qtyText(_q(l)),
        },
        refundMethod: _paid ? _method : null,
        reason: _reason.text,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved == null) return;
    widget.appState.refresh();
    Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizScaffold(
      appState: widget.appState,
      summary: widget.bill
          ? 'Return items to $_who on bill ${_inv.title}.'
          : 'Return items from $_who on invoice ${_inv.title}.',
      body: Column(
        children: [
          PageHeader(
            title: widget.bill ? 'Return to dealer' : 'Customer return',
            subtitle: '${_inv.title} · $_who',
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
                  GroupLabel(widget.bill ? 'What goes back' : 'What came back'),
                  for (final l in _lines) ...[
                    _LineCard(
                      line: l,
                      controller: _qty[l.id]!,
                      onStep: (by) => _set(l, _q(l) + by),
                      onAll: () => _set(l, l.returnableQty),
                      onChanged: () => setState(() {}),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_paid) ...[
                    GroupLabel(
                      widget.bill
                          ? 'How the dealer pays you back'
                          : 'How you pay them back',
                    ),
                    Segmented<String>(
                      label: 'Refund method',
                      options: const [('Cash', 'Cash'), ('eSewa', 'eSewa')],
                      selected: _method,
                      onChanged: (m) => setState(() => _method = m),
                    ),
                  ],
                  const GroupLabel('Reason (optional)'),
                  TextFormField(
                    controller: _reason,
                    maxLength: 300,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: widget.bill ? 'Why is it going back?' : 'Why is it coming back?',
                      hintText: widget.bill
                          ? 'Damaged in delivery'
                          : 'Wrong size',
                    ),
                  ),
                  const SizedBox(height: 8),
                  BizCard(
                    color: p.tealLight,
                    child: Semantics(
                      liveRegion: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _paid ? 'Refund' : 'Comes off the bill',
                                  style: TextStyle(
                                    fontWeight: BizType.bold,
                                    fontSize: BizType.body,
                                    color: p.text,
                                  ),
                                ),
                              ),
                              Text(
                                Fmt.paisa(_amount),
                                style: TextStyle(
                                  fontWeight: BizType.heavy,
                                  fontSize: 20,
                                  color: p.teal,
                                ),
                              ),
                            ],
                          ),
                          if (_anything) ...[
                            const SizedBox(height: 6),
                            Text(
                              _explain,
                              style: TextStyle(
                                color: p.text,
                                fontSize: BizType.readable,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  BizButton(
                    label: _saving ? 'Saving…' : 'Record return',
                    icon: BizIcons.check,
                    expand: true,
                    onPressed: _saving || !_anything ? null : _save,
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

class _LineCard extends StatelessWidget {
  const _LineCard({
    required this.line,
    required this.controller,
    required this.onStep,
    required this.onAll,
    required this.onChanged,
  });

  final InvoiceLine line;
  final TextEditingController controller;
  final void Function(int by) onStep;
  final VoidCallback onAll;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = line.unit == 'pcs' ? '' : ' ${line.unit}';
    final returned = num.tryParse(line.returnedQuantity) ?? 0;
    final max = line.returnableQty;
    final q = num.tryParse(controller.text.trim()) ?? 0;
    return BizCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            line.description,
            style: TextStyle(
              fontWeight: BizType.bold,
              fontSize: BizType.body,
              color: p.text,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${Fmt.qty(line.quantity)}$unit × ${Fmt.paisa(line.ratePaisa)}'
            '${returned > 0 ? ' · ${qtyText(returned)}$unit already returned' : ''}',
            style: TextStyle(color: p.muted, fontSize: BizType.readable),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: BizIconButton(
                  icon: BizIcons.minus,
                  label: 'One less of ${line.description}',
                  onPressed: q > 0 ? () => onStep(-1) : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  controller: controller,
                  decoration: InputDecoration(
                    labelText: line.unit == 'pcs'
                        ? 'How many'
                        : 'How many (${line.unit})',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'^\d*\.?\d{0,3}'),
                    ),
                  ],
                  onChanged: (_) => onChanged(),
                  validator: (v) {
                    final n = num.tryParse((v ?? '').trim());
                    if (n == null) return 'Enter a number, such as 1 or 0.5.';
                    if (n > max) return 'At most ${qtyText(max)}$unit.';
                    return null;
                  },
                ),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: BizIconButton(
                  icon: BizIcons.plus,
                  label: 'One more of ${line.description}',
                  onPressed: q < max ? () => onStep(1) : null,
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: BizTextButton(
              label: 'All ${qtyText(max)}$unit',
              onPressed: onAll,
            ),
          ),
        ],
      ),
    );
  }
}

/// The returns made on an invoice or bill, newest last.
class ReturnHistory extends StatelessWidget {
  const ReturnHistory({super.key, required this.invoice, required this.bill});

  final Invoice invoice;
  final bool bill;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const GroupLabel('Returns'),
        for (final r in invoice.returns) ...[
          BizCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        r.lines
                            .map(
                              (l) => l.unit == 'pcs'
                                  ? '${Fmt.qty(l.quantity)} ${l.description}'
                                  : '${Fmt.qty(l.quantity)} ${l.unit} ${l.description}',
                            )
                            .join(', '),
                        style: TextStyle(
                          fontWeight: BizType.bold,
                          fontSize: BizType.body,
                          color: p.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '− ${Fmt.paisa(r.amountPaisa)}',
                      style: TextStyle(
                        fontWeight: BizType.bold,
                        fontSize: BizType.body,
                        color: p.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    '${Fmt.month(r.createdAt.toLocal())} ${r.createdAt.toLocal().day}',
                    switch (r.refundMethod) {
                      'none' =>
                        bill ? 'taken off the bill' : 'taken off what they owe',
                      'esewa' =>
                        bill ? 'refunded to you by eSewa' : 'refunded by eSewa',
                      _ =>
                        bill ? 'refunded to you in cash' : 'refunded in cash',
                    },
                    if (r.reason != null) r.reason!,
                  ].join(' · '),
                  style: TextStyle(color: p.muted, fontSize: BizType.readable),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}
