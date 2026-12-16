import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../app/biz_able_theme.dart';
import '../app/format.dart';
import '../domain/business_transaction.dart';
import '../domain/product.dart';
import '../domain/transaction_draft.dart';
import 'biz_icon.dart';
import 'widgets.dart';

/// Opens a sheet to add or correct a sale or expense. Returns the edited
/// draft, or null if the person cancels. Nothing is saved here.
Future<TransactionDraft?> showTransactionForm(
  BuildContext context, {
  required AppState appState,
  TransactionDraft? initial,
  String title = 'Add a record',
  String submitLabel = 'Save record',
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
      title: title,
      submitLabel: submitLabel,
    ),
  );
}

class _TransactionForm extends StatefulWidget {
  const _TransactionForm({
    required this.appState,
    required this.initial,
    required this.title,
    required this.submitLabel,
  });

  final AppState appState;
  final TransactionDraft? initial;
  final String title;
  final String submitLabel;

  @override
  State<_TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends State<_TransactionForm> {
  final _form = GlobalKey<FormState>();
  late TransactionType _type;
  late String? _productId;
  late final TextEditingController _description;
  late final TextEditingController _quantity;
  late final TextEditingController _price;
  late final TextEditingController _amount;

  @override
  void initState() {
    super.initState();
    final d = widget.initial;
    _type = d?.type ?? TransactionType.sale;
    _productId = d?.productId ?? widget.appState.products.firstOrNull?.id;
    _description = TextEditingController(text: d?.description ?? '');
    _quantity = TextEditingController(text: '${d?.quantity ?? 1}');
    _price = TextEditingController(
      text: '${d?.unitPrice ?? _product?.price ?? ''}',
    );
    _amount = TextEditingController(
      text: d == null || d.amount == 0 ? '' : '${d.amount}',
    );
  }

  @override
  void dispose() {
    _description.dispose();
    _quantity.dispose();
    _price.dispose();
    _amount.dispose();
    super.dispose();
  }

  Product? get _product => widget.appState.productById(_productId);

  bool get _isSale => _type == TransactionType.sale;

  num? get _qty => num.tryParse(_quantity.text.trim());

  int get _saleTotal => ((_qty ?? 0) * (int.tryParse(_price.text) ?? 0)).round();

  String? _positiveQty(String? value) {
    final n = num.tryParse((value ?? '').trim());
    return n == null || n <= 0 ? 'Enter an amount above zero.' : null;
  }

  String? _positive(String? value) {
    final n = int.tryParse((value ?? '').trim());
    return n == null || n <= 0 ? 'Enter a whole number above zero.' : null;
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final TransactionDraft draft;
    if (_isSale) {
      final product = _product!;
      final quantity = _qty!;
      final price = int.parse(_price.text.trim());
      final shown = product.unit == 'pcs' ? '$quantity' : '$quantity ${product.unit}';
      draft = TransactionDraft(
        type: TransactionType.sale,
        description: '$shown × ${product.name}',
        category: 'Sale',
        amount: (quantity * price).round(),
        quantity: quantity,
        unit: product.unit,
        unitPrice: price,
        paymentMethod: 'Cash',
        productId: product.id,
      );
    } else {
      draft = TransactionDraft(
        type: TransactionType.expense,
        description: _description.text.trim(),
        category: widget.initial?.category ?? 'Supplies',
        amount: int.parse(_amount.text.trim()),
        paymentMethod: 'Cash',
      );
    }
    Navigator.of(context).pop(draft);
  }

  InputDecoration _decoration(String label, {String? prefix}) =>
      InputDecoration(labelText: label, prefixText: prefix);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final products = widget.appState.products;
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
                    child: Text(
                      widget.title,
                      style: TextStyle(fontSize: 22, color: p.text),
                    ),
                  ),
                ),
                BizIconButton(
                  icon: BizIcons.close,
                  label: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Segmented<TransactionType>(
              label: 'Record type',
              options: const [
                (TransactionType.sale, 'Sale'),
                (TransactionType.expense, 'Expense'),
              ],
              selected: _type,
              onChanged: (type) => setState(() => _type = type),
            ),
            const SizedBox(height: 16),
            if (_isSale) ...[
              DropdownButtonFormField<String>(
                initialValue: _productId,
                decoration: _decoration('Product'),
                items: [
                  for (final product in products)
                    DropdownMenuItem(
                      value: product.id,
                      child: Text('${product.name} · ${Fmt.rs(product.price)}'),
                    ),
                ],
                validator: (value) =>
                    value == null ? 'Choose a product.' : null,
                onChanged: (id) => setState(() {
                  _productId = id;
                  _price.text = '${_product?.price ?? ''}';
                }),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _quantity,
                      decoration: _decoration(
                        _product == null || _product!.unit == 'pcs'
                            ? 'Quantity'
                            : 'Quantity (${_product!.unit})',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}')),
                      ],
                      validator: _positiveQty,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _price,
                      decoration: _decoration('Price each', prefix: 'रु '),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      validator: _positive,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  'Total ${Fmt.rs(_saleTotal)}',
                  style: TextStyle(
                    color: p.teal,
                    fontWeight: BizType.bold,
                    fontSize: 18,
                  ),
                ),
              ),
            ] else ...[
              TextFormField(
                controller: _description,
                decoration: _decoration('What was it for?'),
                textCapitalization: TextCapitalization.sentences,
                validator: (value) => (value ?? '').trim().isEmpty
                    ? 'Describe the expense.'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amount,
                decoration: _decoration('Amount', prefix: 'रु '),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                validator: _positive,
              ),
            ],
            const SizedBox(height: 20),
            BizButton(
              label: widget.submitLabel,
              icon: BizIcons.check,
              expand: true,
              onPressed: _submit,
            ),
          ],
        ),
      ),
    );
  }
}
