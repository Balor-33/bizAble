import 'package:flutter/services.dart';
import 'latin_digits.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../app/biz_able_theme.dart';
import '../app/format.dart';
import '../domain/business_transaction.dart';
import '../domain/product.dart';
import '../domain/transaction_draft.dart';
import 'biz_icon.dart';
import 'widgets.dart';
import '../l10n/l10n.dart';

/// Opens a sheet to add or correct a sale, a purchase or an expense. Returns
/// the edited draft, or null if the person cancels. Nothing is saved here.
///
/// A sale is always of a product in the inventory, and never more than is in
/// stock. A purchase of a product puts it into stock and sets its cost price;
/// anything else bought (rent, transport) is a plain expense.
Future<TransactionDraft?> showTransactionForm(
  BuildContext context, {
  required AppState appState,
  TransactionDraft? initial,
  TransactionType? type,
  String? productId,
  String? title,
  String? submitLabel,
}) {
  return showModalBottomSheet<TransactionDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (_) => _TransactionForm(
      appState: appState,
      initial: initial,
      type: type,
      productId: productId,
      title: title ?? tr('Add a record'),
      submitLabel: submitLabel ?? tr('Save record'),
    ),
  );
}

/// The dropdown's choice for something that is not a stock item.
const _other = '_other';

class _TransactionForm extends StatefulWidget {
  const _TransactionForm({
    required this.appState,
    required this.initial,
    required this.type,
    required this.productId,
    required this.title,
    required this.submitLabel,
  });

  final AppState appState;
  final TransactionDraft? initial;
  final TransactionType? type;
  final String? productId;
  final String title;
  final String submitLabel;

  @override
  State<_TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends State<_TransactionForm> {
  final _form = GlobalKey<FormState>();
  late TransactionType _type;

  /// A product id, [_other] (a purchase of something else), or null (not chosen yet).
  String? _choice;
  late String _method;
  late final TextEditingController _description;
  late final TextEditingController _quantity;
  late final TextEditingController _price;
  late final TextEditingController _amount;

  @override
  void initState() {
    super.initState();
    final d = widget.initial;
    _type = d?.type ?? widget.type ?? TransactionType.sale;
    final id = d?.productId ?? widget.productId;
    _choice = id != null && widget.appState.productById(id) != null
        ? id
        : (d != null && d.type == TransactionType.expense ? _other : null);
    _method = d?.paymentMethod == 'eSewa' ? 'eSewa' : 'Cash';
    _description = TextEditingController(text: d?.productId == null ? d?.description ?? '' : '');
    _quantity = TextEditingController(text: d?.quantity == null ? '' : qtyText(d!.quantity!));
    _price = TextEditingController(text: '${d?.unitPrice ?? _defaultPrice(_product) ?? ''}');
    _amount = TextEditingController(text: d == null || d.amount == 0 ? '' : '${d.amount}');
  }

  @override
  void dispose() {
    _description.dispose();
    _quantity.dispose();
    _price.dispose();
    _amount.dispose();
    super.dispose();
  }

  Product? get _product => _choice == null || _choice == _other ? null : widget.appState.productById(_choice);

  bool get _isSale => _type == TransactionType.sale;

  num? get _qty => num.tryParse(_quantity.text.trim());

  int get _lineTotal => ((_qty ?? 0) * (int.tryParse(_price.text) ?? 0)).round();

  int? _defaultPrice(Product? p) => p == null ? null : (_isSale ? p.price : p.costPrice);

  List<Product> get _products => widget.appState.products;

  void _choose(String? choice) => setState(() {
    _choice = choice;
    final price = _defaultPrice(_product);
    _price.text = price == null ? '' : '$price';
  });

  void _switchType(TransactionType type) => setState(() {
    _type = type;
    if (_isSale && _choice == _other) _choice = null;
    final price = _defaultPrice(_product);
    _price.text = price == null ? '' : '$price';
  });

  String? _quantityError(String? value) {
    final n = num.tryParse((value ?? '').trim());
    if (n == null || n <= 0) return tr('Enter an amount above zero.');
    // More than the stock count is allowed after a question on Save: the count may be wrong,
    // and a sale that happened must not be lost.
    return null;
  }

  /// True when this sale is of more than the product's stock count.
  bool get _beyondStock {
    final p = _product;
    final n = num.tryParse(_quantity.text.trim());
    return _isSale && p != null && p.tracksStock && n != null && n > p.stock;
  }

  /// "Only 25 kg of Rice in stock. Record 30 kg anyway?" True to record it.
  Future<bool> _confirmBeyondStock(Product p, num quantity) async {
    final left = roundQty(p.stock - quantity)!;
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(p.stock <= 0
            ? tr('No {name} left in stock', {'name': p.name})
            : tr('Only {stock} of {name} in stock', {'stock': p.stockLabel, 'name': p.name})),
        content: Text(tr(
          'Record {amount} anyway? Stock will show {left} until you count it and correct it in Inventory.',
          {'amount': p.amountLabel(quantity), 'left': p.amountLabel(left)},
        )),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: Text(tr('Go back'))),
          FilledButton(onPressed: () => Navigator.of(dialog).pop(true), child: Text(tr('Record anyway'))),
        ],
      ),
    );
    return answer ?? false;
  }

  String? _positive(String? value) {
    final n = int.tryParse((value ?? '').trim());
    return n == null || n <= 0 ? tr('Enter a whole number above zero.') : null;
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final TransactionDraft draft;
    final p = _product;
    if (p != null) {
      final quantity = roundQty(_qty)!;
      final anyway = _beyondStock;
      if (anyway && !await _confirmBeyondStock(p, quantity)) return;
      if (!mounted) return;
      final price = int.parse(_price.text.trim());
      draft = TransactionDraft(
        type: _type,
        description: '${p.amountLabel(quantity)} × ${p.name}',
        category: _isSale ? 'Sale' : 'Stock purchase',
        amount: (quantity * price).round(),
        quantity: quantity,
        unit: p.unit,
        unitPrice: price,
        paymentMethod: _method,
        productId: p.id,
        allowNegativeStock: anyway,
      );
    } else {
      final initial = widget.initial;
      draft = TransactionDraft(
        type: TransactionType.expense,
        description: _description.text.trim(),
        category: initial != null && initial.productId == null && initial.type == TransactionType.expense
            ? initial.category
            : 'Other expenses',
        amount: int.parse(_amount.text.trim()),
        paymentMethod: _method,
      );
    }
    Navigator.of(context).pop(draft);
  }

  InputDecoration _decoration(String label, {String? prefix, String? hint, String? helper}) =>
      InputDecoration(labelText: label, prefixText: prefix, hintText: hint, helperText: helper);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final product = _product;
    final noProducts = _isSale && _products.isEmpty;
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
                    child: Text(widget.title, style: TextStyle(fontSize: 22, color: p.text)),
                  ),
                ),
                BizIconButton(
                  icon: BizIcons.close,
                  label: tr('Close'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Segmented<TransactionType>(
              label: tr('Record type'),
              options: [
                (TransactionType.sale, tr('Sale')),
                (TransactionType.expense, tr('Purchase or expense')),
              ],
              selected: _type,
              onChanged: _switchType,
            ),
            const SizedBox(height: 16),
            if (noProducts)
              BizCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('Add your products in Inventory first. A sale is always of something in your stock.'),
                      style: TextStyle(color: p.muted, fontSize: BizType.readable),
                    ),
                    const SizedBox(height: 12),
                    // A new shop's first stop: without this the sheet is a dead end.
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.appState.selectTab(MainTab.inventory);
                      },
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: Text(tr('Open Inventory')),
                    ),
                  ],
                ),
              )
            else ...[
              DropdownButtonFormField<String>(
                // A new field when the type changes, so the choice resets with it.
                key: ValueKey(_type),
                initialValue: _choice,
                isExpanded: true,
                decoration: _decoration(_isSale ? tr('What did you sell?') : tr('What did you buy or pay for?')),
                hint: Text(_isSale ? tr('Choose a product') : tr('Choose a product or “Something else”')),
                items: [
                  for (final item in _products)
                    DropdownMenuItem(
                      value: item.id,
                      child: Text(
                        _isSale && item.tracksStock
                            ? '${item.name} · ${tr('{stock} left', {'stock': item.stockLabel})}'
                            : item.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (!_isSale)
                    DropdownMenuItem(
                      value: _other,
                      child: Text(tr('Something else (rent, transport, bills…)')),
                    ),
                ],
                validator: (value) =>
                    value == null ? (_isSale ? tr('Choose a product.') : tr('Choose what it was for.')) : null,
                // Checked again on each choice, so "Choose a product." goes once one is chosen.
                autovalidateMode: AutovalidateMode.onUserInteraction,
                onChanged: _choose,
              ),
              const SizedBox(height: 12),
              if (product != null) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _quantity,
                        decoration: _decoration(
                          product.unit == 'pcs' ? tr('How many?') : tr('How many {unit}?', {'unit': tr(product.unit)}),
                          helper: _isSale && product.tracksStock
                              ? _beyondStock
                                  ? tr('More than the {stock} in stock', {'stock': product.stockLabel})
                                  : tr('{stock} in stock', {'stock': product.stockLabel})
                              : null,
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [const LatinDigits(), FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
                        validator: _quantityError,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        controller: _price,
                        decoration: _decoration(
                          _isSale
                              ? tr('Price {per}', {'per': product.perUnit})
                              : tr('Cost {per}', {'per': product.perUnit}),
                          prefix: 'रु ',
                        ),
                        keyboardType: TextInputType.number,
                        inputFormatters: [const LatinDigits(), FilteringTextInputFormatter.digitsOnly],
                        validator: _positive,
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                _QuantityHints(
                  product: product,
                  forSale: _isSale,
                  onPick: (q) => setState(() => _quantity.text = qtyText(q)),
                ),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    tr('Total {v1}', {'v1': Fmt.rs(_lineTotal)}),
                    style: TextStyle(color: p.teal, fontWeight: BizType.bold, fontSize: 18),
                  ),
                ),
                if (!_isSale)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      product.tracksStock
                          ? tr('Adds to your stock. The cost price becomes the average of old and new stock.')
                          : tr('Sets the cost price.'),
                      style: TextStyle(color: p.muted, fontSize: BizType.readable),
                    ),
                  ),
              ] else if (_choice == _other) ...[
                TextFormField(
                  controller: _description,
                  decoration: _decoration(tr('What was it for?'), hint: tr('For example: shop rent')),
                  textCapitalization: TextCapitalization.sentences,
                  validator: (value) => (value ?? '').trim().isEmpty ? tr('Describe the expense.') : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _amount,
                  decoration: _decoration(tr('Amount'), prefix: 'रु '),
                  keyboardType: TextInputType.number,
                  inputFormatters: [const LatinDigits(), FilteringTextInputFormatter.digitsOnly],
                  validator: _positive,
                ),
              ],
              const SizedBox(height: 14),
              Segmented<String>(
                label: _isSale ? tr('Paid by') : tr('You paid by'),
                options: [('Cash', tr('Cash')), ('eSewa', 'eSewa')],
                selected: _method,
                onChanged: (m) => setState(() => _method = m),
              ),
              const SizedBox(height: 20),
              BizButton(
                label: widget.submitLabel,
                icon: BizIcons.check,
                expand: true,
                onPressed: _submit,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Usually: 2 kg, 1 kg" chips from past sales, and for a purchase the
/// suggested amount to order.
class _QuantityHints extends StatelessWidget {
  const _QuantityHints({required this.product, required this.forSale, required this.onPick});

  final Product product;
  final bool forSale;
  final ValueChanged<num> onPick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final picks = <(num, String)>[
      if (forSale)
        for (final q in product.usualQuantities)
          if (!product.tracksStock || q <= product.stock) (q, product.amountLabel(q)),
      if (!forSale && product.suggestedOrder != null)
        (product.suggestedOrder!, product.amountLabel(product.suggestedOrder!)),
    ];
    if (picks.isEmpty) return const SizedBox(height: 4);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(forSale ? tr('Usually:') : tr('Suggested:'), style: TextStyle(color: p.muted, fontSize: BizType.readable)),
          for (final (q, label) in picks)
            ActionChip(
              label: Text(label),
              tooltip: tr('Use {v1}', {'v1': product.amountLabel(q)}),
              onPressed: () => onPick(q),
            ),
        ],
      ),
    );
  }
}
