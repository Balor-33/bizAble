import 'package:flutter/services.dart';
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

/// Order more of [product] from a dealer. With a Google account the order
/// goes to the dealer (a demo dealer sees it in the dealer portal); a guest
/// can share it as a message.
Future<void> openOrder(BuildContext context, AppState appState, Product product) async {
  final messenger = ScaffoldMessenger.of(context);
  final sent = await showModalBottomSheet<DealerOrder>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (_) => _OrderSheet(appState: appState, product: product),
  );
  if (sent == null) return;
  await appState.refreshProducts();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        sent.inPortal
            ? 'Order sent to ${sent.dealerName}. Their bill will come to Bills.'
            : 'Order saved. Share it with ${sent.dealerName}.',
      ),
      persist: false,
      action: SnackBarAction(
        label: 'Share',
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
  const _OrderSheet({required this.appState, required this.product});

  final AppState appState;
  final Product product;

  @override
  State<_OrderSheet> createState() => _OrderSheetState();
}

class _OrderSheetState extends State<_OrderSheet> {
  final _form = GlobalKey<FormState>();
  late final _quantity = TextEditingController(text: qtyText(suggestedAmount(widget.product)));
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
      if (mounted) setState(() => _error = 'Could not load your dealers. Check the connection.');
    }
  }

  String _message() {
    final amount = product.amountLabel(num.tryParse(_quantity.text.trim()) ?? 0);
    final note = _note.text.trim();
    return [
      'Namaste,',
      '${app.business.name} would like to order $amount of ${product.name}.',
      if (note.isNotEmpty) note,
      'Please send the bill. Thank you.',
    ].join('\n');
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
                    child: Text('Order ${product.name}', style: TextStyle(fontSize: 22, color: p.text)),
                  ),
                ),
                BizIconButton(icon: BizIcons.close, label: 'Close', onPressed: () => Navigator.of(context).pop()),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              [
                '${product.stockLabel} left',
                if (product.soldLast30Days > 0) 'you sell about ${product.amountLabel(_round(perDay * 7))} a week',
                if (product.onOrder != null) '${product.amountLabel(product.onOrder!)} already ordered',
              ].join(' · '),
              style: TextStyle(color: p.muted, fontSize: BizType.readable),
            ),
            const SizedBox(height: 16),
            if (app.canInvoice) ...[
              if (_error != null)
                Text(_error!, style: TextStyle(color: p.error))
              else if (dealers == null)
                const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
              else if (dealers.isEmpty)
                Text(
                  'No dealers yet. A dealer is added when they send you a bill.',
                  style: TextStyle(color: p.muted),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _dealerId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Order from'),
                  items: [
                    for (final d in dealers)
                      DropdownMenuItem(
                        value: d.id,
                        child: Text(
                          d.productIds.contains(product.id) ? '${d.name} · supplied this before' : d.name,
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
                      'You still owe ${d.name} ${Fmt.paisa(d.owedPaisa)} on '
                      '${d.openBills} ${d.openBills == 1 ? 'bill' : 'bills'}.',
                      style: TextStyle(color: p.yellowText, fontSize: BizType.readable),
                    ),
                  ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _quantity,
              decoration: InputDecoration(
                labelText: product.unit == 'pcs' ? 'How many?' : 'How many ${product.unit}?',
                helperText: product.suggestedOrder != null
                    ? 'Suggested: enough for about two weeks of sales.'
                    : null,
              ),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
              validator: (v) => (num.tryParse((v ?? '').trim()) ?? 0) <= 0 ? 'Enter an amount above zero.' : null,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'Note for the dealer (optional)', hintText: 'For example: before Friday'),
              maxLength: 300,
            ),
            const SizedBox(height: 8),
            if (app.canInvoice && (dealers?.isNotEmpty ?? false))
              BizButton(
                label: _sending ? 'Sending…' : 'Send order',
                icon: BizIcons.check,
                expand: true,
                onPressed: _sending ? null : _send,
              ),
            const SizedBox(height: 8),
            BizButton(
              label: 'Share as a message',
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
