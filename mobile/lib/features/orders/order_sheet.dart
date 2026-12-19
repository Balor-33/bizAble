import 'package:flutter/services.dart';
import '../../ui/latin_digits.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/format.dart';
import '../../data/api/shop_api.dart';
import '../../domain/product.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/widgets.dart';
import '../voice/voice_fill_ui.dart';
import '../voice/voice_form.dart';
import '../../l10n/l10n.dart';

/// Order more of [product] from a dealer. With a Google account the order
/// goes to the dealer (a demo dealer sees it in the dealer portal); a guest
/// can share it as a message.
///
/// [quantity]: how much the owner said to order ("२५ केजी चामल मगाउनुहोस्"), in place of the suggestion.
Future<void> openOrder(BuildContext context, AppState appState, Product product, {num? quantity}) async {
  final messenger = ScaffoldMessenger.of(context);
  final sent = await showModalBottomSheet<DealerOrder>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (_) => _OrderSheet(appState: appState, product: product, quantity: quantity),
  );
  if (sent == null) return;
  await appState.refreshProducts();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        sent.inPortal
            ? tr('Order sent to {dealer}. Their bill will come to Bills.', {'dealer': sent.dealerName})
            : tr('Order saved. Share it with {dealer}.', {'dealer': sent.dealerName}),
      ),
      persist: false,
      action: SnackBarAction(
        label: tr('Share'),
        onPressed: () => SharePlus.instance.share(ShareParams(text: sent.messageText)),
      ),
    ),
  );
  if (!sent.inPortal) await SharePlus.instance.share(ShareParams(text: sent.messageText));
}

/// How much to suggest: the server's suggestion, or enough to get well above
/// the low-stock line.
num suggestedAmount(Product p) {
  if (p.suggestedOrder != null) return p.suggestedOrder!;
  final gap = p.lowStockThreshold * 2 - p.stock;
  return gap > 1 ? gap.ceil() : 1;
}

class _OrderSheet extends StatefulWidget {
  const _OrderSheet({required this.appState, required this.product, this.quantity});

  final AppState appState;
  final Product product;
  final num? quantity;

  @override
  State<_OrderSheet> createState() => _OrderSheetState();
}

class _OrderSheetState extends State<_OrderSheet> with VoiceFill<_OrderSheet> {
  final _form = GlobalKey<FormState>();
  late final _quantity = TextEditingController(text: qtyText(widget.quantity ?? suggestedAmount(widget.product)));
  final _note = TextEditingController();
  List<Dealer>? _dealers;
  String? _dealerId;
  String? _error;
  bool _sending = false;

  AppState get app => widget.appState;
  Product get product => widget.product;

  @override
  void initState() {
    super.initState();
    if (app.canInvoice) _load();
  }

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final dealers = await app.backend!.shop.dealers();
      if (!mounted) return;
      setState(() {
        _dealers = dealers;
        // The dealer who supplied it before, else the first.
        _dealerId = (dealers.where((d) => d.productIds.contains(product.id)).firstOrNull ?? dealers.firstOrNull)?.id;
      });
    } catch (e) {
      if (mounted) setState(() => _error = tr('Could not load your dealers. Check the connection.'));
    }
  }

  String _message() {
    final amount = product.amountLabel(num.tryParse(_quantity.text.trim()) ?? 0);
    final note = _note.text.trim();
    return [
      tr('Namaste,'),
      tr('{shop} would like to order {amount} of {product}.', {'shop': app.business.name, 'amount': amount, 'product': product.name}),
      if (note.isNotEmpty) note,
      tr('Please send the bill. Thank you.'),
    ].join('\n');
  }

  @override
  AppState get voiceApp => app;

  bool get _canSend => app.canInvoice && (_dealers?.isNotEmpty ?? false);

  /// The order's fields in order, for filling by voice one at a time.
  List<VoiceField> _voiceFields() => [
        if (_canSend)
          VoiceField(
            id: 'dealer',
            kind: FieldKind.choice,
            label: tr('Order from'),
            question: tr('Which dealer should it go to: {dealers}?', {'dealers': [for (final d in _dealers!) d.name].join(', ')}),
            choices: [for (final d in _dealers!) VoiceChoice<Object?>(d.id, d.name)],
            value: () => _dealers!.where((d) => d.id == _dealerId).firstOrNull?.name,
            apply: (a) {
              setState(() => _dealerId = a.choice! as String);
              return null;
            },
          ),
        VoiceField(
          id: 'qty',
          kind: FieldKind.quantity,
          unit: product.unit,
          label: tr('Quantity'),
          question: product.unit == 'pcs'
              ? tr('How many {name} should I order?', {'name': product.name})
              : tr('How many {unit} of {name} should I order?', {'unit': tr(product.unit), 'name': product.name}),
          value: () => product.amountLabel(num.tryParse(_quantity.text.trim()) ?? 0),
          apply: (a) {
            if (a.number! <= 0) return tr('Please say a number above zero.');
            setState(() => _quantity.text = qtyText(roundQty(a.number!)!));
            return null;
          },
        ),
        VoiceField(
          id: 'note',
          kind: FieldKind.text,
          optional: true,
          label: tr('Note for the dealer'),
          question: tr('Any note for the dealer?'),
          value: () => _note.text.trim(),
          apply: (a) {
            setState(() => _note.text = a.text!);
            return null;
          },
        ),
      ];

  Future<bool> _saveByVoice() async {
    if (!_form.currentState!.validate()) return false;
    if (_canSend) {
      await _send();
    } else {
      await SharePlus.instance.share(ShareParams(text: _message()));
    }
    return true;
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate() || _dealerId == null) return;
    setState(() => _sending = true);
    final order = await attempt(
      context,
      () => app.backend!.shop.order(
        dealerId: _dealerId!,
        productId: product.id,
        quantity: qtyText(roundQty(num.parse(_quantity.text.trim()))!),
        note: _note.text,
      ),
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (order != null) Navigator.of(context).pop(order);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dealers = _dealers;
    final perDay = product.soldLast30Days / 30;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Form(
        key: _form,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(tr('Order {name}', {'name': product.name}), style: TextStyle(fontSize: 22, color: p.text)),
                  ),
                ),
                BizIconButton(icon: BizIcons.close, label: tr('Close'), onPressed: () => Navigator.of(context).pop()),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              [
                tr('{stock} left', {'stock': product.stockLabel}),
                if (product.soldLast30Days > 0)
                  tr('you sell about {amount} a week', {'amount': product.amountLabel(_round(perDay * 7))}),
                if (product.onOrder != null)
                  tr('{amount} already ordered', {'amount': product.amountLabel(product.onOrder!)}),
              ].join(' · '),
              style: TextStyle(color: p.muted, fontSize: BizType.readable),
            ),
            VoiceFillPanel(session: voice, app: app),
            if (canSpeak) ...[
              const SizedBox(height: 12),
              VoiceFillButton(
                running: voiceRunning,
                onStart: () => fillByVoice(_OrderVoice(this)),
                onStop: stopVoice,
              ),
            ],
            const SizedBox(height: 16),
            if (app.canInvoice) ...[
              if (_error != null)
                Text(_error!, style: TextStyle(color: p.error))
              else if (dealers == null)
                const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
              else if (dealers.isEmpty)
                Text(
                  tr('No dealers yet. A dealer is added when they send you a bill.'),
                  style: TextStyle(color: p.muted),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _dealerId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('Order from')),
                  items: [
                    for (final d in dealers)
                      DropdownMenuItem(
                        value: d.id,
                        child: Text(
                          d.productIds.contains(product.id) ? '${d.name} · ${tr('supplied this before')}' : d.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => setState(() => _dealerId = id),
                ),
              if (dealers != null)
                for (final d in dealers.where((d) => d.id == _dealerId && d.owedPaisa > 0))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      tr('You still owe {dealer} {amount} on {bills}.', {
                        'dealer': d.name,
                        'amount': Fmt.paisa(d.owedPaisa),
                        'bills': plural(d.openBills, '{n} bill', '{n} bills'),
                      }),
                      style: TextStyle(color: p.yellowText, fontSize: BizType.readable),
                    ),
                  ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _quantity,
              decoration: InputDecoration(
                labelText: product.unit == 'pcs' ? tr('How many?') : tr('How many {unit}?', {'unit': tr(product.unit)}),
                helperText: product.suggestedOrder != null
                    ? tr('Suggested: enough for about two weeks of sales.')
                    : null,
              ),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [const LatinDigits(), FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
              validator: (v) => (num.tryParse((v ?? '').trim()) ?? 0) <= 0 ? tr('Enter an amount above zero.') : null,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _note,
              decoration: InputDecoration(labelText: tr('Note for the dealer (optional)'), hintText: tr('For example: before Friday')),
              maxLength: 300,
            ),
            const SizedBox(height: 8),
            if (app.canInvoice && (dealers?.isNotEmpty ?? false))
              BizButton(
                label: _sending ? tr('Sending…') : tr('Send order'),
                icon: BizIcons.check,
                expand: true,
                onPressed: _sending ? null : _send,
              ),
            const SizedBox(height: 8),
            BizButton(
              label: tr('Share as a message'),
              style: BizButtonStyle.secondary,
              expand: true,
              onPressed: () {
                if (!_form.currentState!.validate()) return;
                SharePlus.instance.share(ShareParams(text: _message()));
              },
            ),
          ],
        ),
      ),
    );
  }

  static num _round(num n) => n >= 10 ? n.round() : (n * 10).round() / 10;
}

/// The order sheet as a voice form: asked one field at a time ([WaterfallVoice]).
class _OrderVoice extends VoiceForm {
  _OrderVoice(this.sheet);
  final _OrderSheetState sheet;

  @override
  List<VoiceField> fields() => sheet._voiceFields();

  @override
  Future<bool> save() => sheet._saveByVoice();
}
