import 'package:flutter/services.dart';
import '../../ui/latin_digits.dart';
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
import '../voice/voice_fill_ui.dart';
import '../voice/voice_form.dart';
import '../../l10n/l10n.dart';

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

class _ReturnScreenState extends State<ReturnScreen> with VoiceFill<ReturnScreen> {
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
    final how = _method == 'eSewa' ? tr('by eSewa') : tr('in cash');
    final args = {'who': _who, 'amount': amount, 'how': how, 'left': Fmt.paisa(_inv.amountDuePaisa - _amount)};
    if (!widget.bill) {
      return _paid
          ? tr('You give {who} {amount} back {how}. It comes off your sales, and the items go back into stock. '
                '{who} gets a message.', args)
          : tr('{amount} comes off what {who} owes, so they now owe {left}. '
                'The items go back into stock and {who} gets a message.', args);
    }
    return _paid
        ? tr('{who} gives you {amount} back {how}. It comes off your expenses, and the items leave your stock. '
              '{who} is told.', args)
        : tr('{amount} comes off what you owe {who}, so you now owe {left}. '
              'The items leave your stock and {who} is told.', args);
  }

  @override
  AppState get voiceApp => widget.appState;

  /// The return's fields in order: how much of each item comes back, how the money goes
  /// back (when it was paid), and why.
  List<VoiceField> _voiceFields() => [
        for (final l in _lines)
          VoiceField(
            id: 'line.${l.id}',
            kind: FieldKind.quantity,
            unit: l.unit,
            max: l.returnableQty,
            aliases: [l.description],
            label: tr('{name} back', {'name': l.description}),
            question: widget.bill
                ? tr('How many {name} go back? Up to {max}. Say a number, all, or none.', {'name': l.description, 'max': qtyText(l.returnableQty)})
                : tr('How many {name} came back? Up to {max}. Say a number, all, or none.', {'name': l.description, 'max': qtyText(l.returnableQty)}),
            value: () => _q(l) == 0 ? null : qtyText(_q(l)),
            apply: (a) {
              if (a.number! > l.returnableQty) return tr('At most {max}.', {'max': qtyText(l.returnableQty)});
              _set(l, a.number!);
              return null;
            },
          ),
        if (_paid)
          VoiceField(
            id: 'method',
            kind: FieldKind.choice,
            label: tr('Refund method'),
            question: widget.bill ? tr('Does the dealer pay you back in cash or by eSewa?') : tr('Do you pay them back in cash or by eSewa?'),
            aliases: const ['refund', 'cash', 'esewa'],
            choices: const [VoiceChoice('Cash', 'Cash', ['nagad', 'नगद']), VoiceChoice('eSewa', 'eSewa', ['esewa', 'isewa', 'इसेवा'])],
            value: () => _method == 'eSewa' ? 'eSewa' : tr('Cash'),
            apply: (a) {
              setState(() => _method = a.choice! as String);
              return null;
            },
          ),
        VoiceField(
          id: 'reason',
          kind: FieldKind.text,
          optional: true,
          label: tr('Reason'),
          question: widget.bill ? tr('Why is it going back?') : tr('Why is it coming back?'),
          value: () => _reason.text.trim(),
          apply: (a) {
            setState(() => _reason.text = a.text!);
            return null;
          },
        ),
      ];

  String _returnReadBack() => [
        for (final l in _lines)
          if (_q(l) > 0) '${qtyText(_q(l))} ${l.description}',
        '${_paid ? tr('Refund') : tr('Comes off the bill')}: ${Fmt.paisa(_amount)}',
        if (_paid) _method == 'eSewa' ? tr('by eSewa') : tr('in cash'),
        if (_reason.text.trim().isNotEmpty) _reason.text.trim(),
      ].join('. ');

  Future<bool> _saveByVoice() async {
    if (!_anything) return false;
    await _save();
    return true;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (!_anything) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Choose how much comes back.'))),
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
          ? tr('Return items to {who} on bill {number}.', {'who': _who, 'number': _inv.title})
          : tr('Return items from {who} on invoice {number}.', {'who': _who, 'number': _inv.title}),
      body: Column(
        children: [
          PageHeader(
            title: widget.bill ? tr('Return to dealer') : tr('Customer return'),
            subtitle: tr('{title} · {_who}', {'title': _inv.title, '_who': _who}),
            onBack: () => Navigator.of(context).pop(),
          ),
          VoiceFillPanel(session: voice, app: widget.appState),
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
                  if (canSpeak) ...[
                    VoiceFillButton(
                      running: voiceRunning,
                      onStart: () => fillByVoice(_ReturnVoice(this)),
                      onStop: stopVoice,
                    ),
                    const SizedBox(height: 8),
                  ],
                  GroupLabel(widget.bill ? tr('What goes back') : tr('What came back')),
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
                          ? tr('How the dealer pays you back')
                          : tr('How you pay them back'),
                    ),
                    Segmented<String>(
                      label: tr('Refund method'),
                      options: [('Cash', tr('Cash')), ('eSewa', 'eSewa')],
                      selected: _method,
                      onChanged: (m) => setState(() => _method = m),
                    ),
                  ],
                  GroupLabel(tr('Reason (optional)')),
                  TextFormField(
                    controller: _reason,
                    maxLength: 300,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: widget.bill ? tr('Why is it going back?') : tr('Why is it coming back?'),
                      hintText: widget.bill
                          ? tr('Damaged in delivery')
                          : tr('Wrong size'),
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
                                  _paid ? tr('Refund') : tr('Comes off the bill'),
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
                    label: _saving ? tr('Saving…') : tr('Record return'),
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

/// The return form as a voice form: asked one field at a time ([WaterfallVoice]).
class _ReturnVoice extends VoiceForm {
  _ReturnVoice(this.screen);
  final _ReturnScreenState screen;

  @override
  List<VoiceField> fields() => screen._voiceFields();

  @override
  String readBack() => screen._returnReadBack();

  @override
  Future<bool> save() => screen._saveByVoice();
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
    final unit = line.unit == 'pcs' ? '' : ' ${tr(line.unit)}';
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
            '${returned > 0 ? ' · ${tr('{qty} already returned', {'qty': '${L.digits(qtyText(returned))}$unit'})}' : ''}',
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
                  label: tr('One less of {description}', {'description': line.description}),
                  onPressed: q > 0 ? () => onStep(-1) : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  controller: controller,
                  decoration: InputDecoration(
                    labelText: line.unit == 'pcs'
                        ? tr('How many')
                        : tr('How many ({unit})', {'unit': tr(line.unit)}),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [const LatinDigits(), 
                    FilteringTextInputFormatter.allow(
                      RegExp(r'^\d*\.?\d{0,3}'),
                    ),
                  ],
                  onChanged: (_) => onChanged(),
                  validator: (v) {
                    final n = num.tryParse((v ?? '').trim());
                    if (n == null) return tr('Enter a number, such as 1 or 0.5.');
                    if (n > max) return tr('At most {qty}.', {'qty': '${L.digits(qtyText(max))}$unit'});
                    return null;
                  },
                ),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: BizIconButton(
                  icon: BizIcons.plus,
                  label: tr('One more of {description}', {'description': line.description}),
                  onPressed: q < max ? () => onStep(1) : null,
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: BizTextButton(
              label: tr('All {v1}{unit}', {'v1': L.digits(qtyText(max)), 'unit': unit}),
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
        GroupLabel(tr('Returns')),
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
                                  : '${Fmt.qty(l.quantity)} ${tr(l.unit)} ${l.description}',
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
                      tr('− {v1}', {'v1': Fmt.paisa(r.amountPaisa)}),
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
                    Fmt.dayMonth(r.createdAt.toLocal()),
                    switch (r.refundMethod) {
                      'none' =>
                        bill ? tr('taken off the bill') : tr('taken off what they owe'),
                      'esewa' =>
                        bill ? tr('refunded to you by eSewa') : tr('refunded by eSewa'),
                      _ =>
                        bill ? tr('refunded to you in cash') : tr('refunded in cash'),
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
