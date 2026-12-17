import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../domain/product.dart';
import '../../ui/feedback.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';
import '../data/data_screen.dart';
import '../orders/order_sheet.dart';

/// Placeholder image tint per product, from the design.
Color productTint(ProductVisual visual) => switch (visual) {
  ProductVisual.bag => const Color(0xFFD4E4DE),
  ProductVisual.sleeve => const Color(0xFFECE3D7),
  ProductVisual.purse => const Color(0xFFE5DBEF),
  ProductVisual.journal => const Color(0xFFE4D6C4),
};

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  String _query = '';
  bool _lowOnly = false;

  AppState get app => widget.appState;

  Future<void> _edit(Product? product) async {
    final saved = await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => _ProductSheet(product: product),
    );
    if (saved == null || !mounted) return;
    await attempt(
      context,
      () => app.saveProduct(saved),
      done: '${saved.name} saved.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final low = app.lowStockProducts;
    final q = _query.trim().toLowerCase();
    final products = app.products
        .where((product) => !_lowOnly || product.isLowStock)
        .where((product) => q.isEmpty || product.name.toLowerCase().contains(q))
        .toList();
    final oneColumn = app.simple || app.largeText;

    return Column(
      children: [
        PageHeader(
          title: 'Inventory',
          subtitle: '${app.products.length} ${app.products.length == 1 ? 'product' : 'products'} · ${low.length} low stock',
          actions: [
            if (app.connected) ...[
              BizButton(
                label: 'CSV',
                style: BizButtonStyle.small,
                semanticLabel: 'Import or export products as a CSV file',
                onPressed: () => openData(context, app),
              ),
              const SizedBox(width: 6),
            ],
            BizButton(
              label: 'Add',
              icon: BizIcons.plus,
              semanticLabel: 'Add a product',
              onPressed: () => _edit(null),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              BizSpacing.page,
              BizSpacing.page,
              BizSpacing.page,
              scrollBottomPadding(context),
            ),
            children: [
              SearchRow(
                hint: 'Search products',
                onChanged: (value) => setState(() => _query = value),
                onFilter: () => setState(() => _lowOnly = !_lowOnly),
                filterLabel: _lowOnly
                    ? 'Show all products'
                    : 'Show only low stock products',
                filterActive: _lowOnly,
              ),
              if (low.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 14, bottom: 3),
                  child: BizCard(
                    color: p.yellowLight,
                    borderColor: const Color(0xFFEFD58D),
                    radius: 14,
                    padding: const EdgeInsets.all(13),
                    onTap: () => setState(() => _lowOnly = !_lowOnly),
                    child: Semantics(
                      button: true,
                      label:
                          '${low.length} products are running low. ${_lowOnly ? 'Showing low stock only. Tap to show all.' : 'Tap to show them.'}',
                      excludeSemantics: true,
                      child: Row(
                        children: [
                          IconTile(
                            icon: BizIcons.bell,
                            background: p.yellow,
                            foreground: p.yellowText,
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${low.length} ${low.length == 1 ? 'product is' : 'products are'} running low',
                                  style: TextStyle(
                                    fontWeight: BizType.bold,
                                    fontSize: BizType.readable,
                                    color: p.text,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _lowOnly
                                      ? 'Showing low stock only.'
                                      : 'Order from your dealer to avoid missed sales.',
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: BizType.readable,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          BizIcon(
                            BizIcons.arrow,
                            color: p.text,
                            turns: _lowOnly ? 0.25 : 0,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              if (products.isEmpty)
                BizCard(
                  child: Text(
                    app.products.isEmpty
                        ? 'No products yet. Tap Add to put in what you sell, or bring in a list with CSV.'
                        : 'No matching products.',
                    style: TextStyle(color: p.muted),
                  ),
                )
              else
                for (var i = 0; i < products.length; i += oneColumn ? 1 : 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 11),
                    child: oneColumn
                        ? _ProductCard(
                            product: products[i],
                            onEdit: () => _edit(products[i]),
                            onOrder: () => openOrder(context, app, products[i]),
                          )
                        : IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: _ProductCard(
                                    product: products[i],
                                    onEdit: () => _edit(products[i]),
                                    onOrder: () => openOrder(context, app, products[i]),
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: i + 1 < products.length
                                      ? _ProductCard(
                                          product: products[i + 1],
                                          onEdit: () => _edit(products[i + 1]),
                                          onOrder: () => openOrder(context, app, products[i + 1]),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

String _stockWords(Product product) => product.tracksStock
    ? '${product.stockLabel} in stock, ${product.isLowStock ? 'low stock' : 'in stock'}'
    : 'a service, charged per ${product.unit}';

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.product, required this.onEdit, required this.onOrder});

  final Product product;
  final VoidCallback onEdit;
  final VoidCallback onOrder;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final low = product.isLowStock;
    final stockColor = low ? p.error : p.success;
    return BizCard(
      padding: EdgeInsets.zero,
      shadow: true,
      child: Semantics(
        container: true,
        label:
            '${product.name}, sells for ${Fmt.spokenRs(product.price)}'
            '${product.costPrice == null ? '' : ', costs ${Fmt.spokenRs(product.costPrice!)}'}, ${_stockWords(product)}.'
            '${product.onOrder == null ? '' : ' ${product.amountLabel(product.onOrder!)} on order.'}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 130,
              color: productTint(product.visual),
              child: Stack(
                children: [
                  Center(
                    child: Transform.rotate(
                      angle: -0.07,
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.35),
                          border: Border.all(
                            color: p.teal.withValues(alpha: 0.4),
                            width: 2,
                          ),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(18),
                            bottom: Radius.circular(25),
                          ),
                        ),
                        child: Center(
                          child: BizIcon(BizIcons.box, size: 34, color: p.teal),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Semantics(
                      button: true,
                      label: 'Edit ${product.name}',
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: onEdit,
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox.square(
                          dimension: 44,
                          child: Center(
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.9),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Center(
                                child: BizIcon(
                                  BizIcons.edit,
                                  size: 17,
                                  color: p.teal,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: TextStyle(
                        fontWeight: BizType.bold,
                        fontSize: BizType.readable,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      product.costPrice == null
                          ? 'Sells ${Fmt.rs(product.price)} ${product.perUnit}'
                          : 'Sells ${Fmt.rs(product.price)} · costs ${Fmt.rs(product.costPrice!)}',
                      style: TextStyle(
                        color: p.muted,
                        fontSize: BizType.readable,
                      ),
                    ),
                    if (product.margin != null)
                      Text(
                        'Profit ${Fmt.rs(product.margin!)} ${product.perUnit}',
                        style: TextStyle(
                          color: product.margin! >= 0 ? p.success : p.error,
                          fontSize: BizType.readable,
                          fontWeight: BizType.semibold,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: stockColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            product.tracksStock
                                ? '${product.stockLabel} in stock · ${low ? 'Low stock' : 'In stock'}'
                                : 'Service · per ${product.unit}',
                            style: TextStyle(
                              color: stockColor,
                              fontSize: BizType.readable,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (product.onOrder != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${product.amountLabel(product.onOrder!)} ordered',
                          style: TextStyle(color: p.muted, fontSize: BizType.readable),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (product.tracksStock && (low || product.suggestedOrder != null))
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: BizButton(
                  label: product.suggestedOrder != null
                      ? 'Order ${product.amountLabel(product.suggestedOrder!)}'
                      : 'Order more',
                  icon: BizIcons.plus,
                  style: BizButtonStyle.small,
                  expand: true,
                  semanticLabel: 'Order more ${product.name} from a dealer',
                  onPressed: onOrder,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Add a product, or change a product's price and stock.
class _ProductSheet extends StatefulWidget {
  const _ProductSheet({required this.product});

  final Product? product;

  @override
  State<_ProductSheet> createState() => _ProductSheetState();
}

class _ProductSheetState extends State<_ProductSheet> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _cost;
  late final TextEditingController _stock;
  late final TextEditingController _low;
  late String _unit;

  bool get _isNew => widget.product == null;

  bool get _tracksStock => widget.product?.tracksStock ?? !isServiceUnit(_unit);

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.product?.name ?? '');
    _price = TextEditingController(
      text: widget.product == null ? '' : '${widget.product!.price}',
    );
    _cost = TextEditingController(
      text: widget.product?.costPrice == null ? '' : '${widget.product!.costPrice}',
    );
    _stock = TextEditingController(text: qtyText(widget.product?.stock ?? 0));
    _low = TextEditingController(text: qtyText(widget.product?.lowStockThreshold ?? 5));
    _unit = widget.product?.unit ?? 'pcs';
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _cost.dispose();
    _stock.dispose();
    _low.dispose();
    super.dispose();
  }

  num? get _stockValue => roundQty(num.tryParse(_stock.text.trim()));

  String get _unitWord => _unit == 'pcs' ? 'items' : _unit;

  void _step(int by) {
    final next = (_stockValue ?? 0) + by;
    setState(() => _stock.text = qtyText(next < 0 ? 0 : next));
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final existing = widget.product;
    final price = int.parse(_price.text.trim());
    final cost = int.tryParse(_cost.text.trim());
    final stock = _tracksStock ? _stockValue! : 0;
    final low = _tracksStock ? roundQty(num.tryParse(_low.text.trim())) ?? 0 : 0;
    Navigator.of(context).pop(
      existing?.copyWith(
            name: _name.text.trim(),
            price: price,
            stock: stock,
            lowStockThreshold: low,
            costPrice: () => cost,
          ) ??
          Product(
            id: 'product-${DateTime.now().microsecondsSinceEpoch}',
            name: _name.text.trim(),
            price: price,
            costPrice: cost,
            stock: stock,
            lowStockThreshold: low,
            unit: _unit,
            tracksStock: _tracksStock,
            visual: ProductVisual.values[DateTime.now().second % 4],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final stock = _stockValue;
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
                      _isNew
                          ? 'Add a product'
                          : 'Update ${widget.product!.name}',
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
            const SizedBox(height: 16),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Product name'),
              textCapitalization: TextCapitalization.sentences,
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Enter a name.' : null,
            ),
            const SizedBox(height: 12),
            if (_isNew) ...[
              DropdownButtonFormField<String>(
                initialValue: _unit,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Counted in'),
                items: [
                  for (final (value, words) in [...stockUnits, ...serviceUnits])
                    DropdownMenuItem(value: value, child: Text(words)),
                ],
                onChanged: (value) => setState(() => _unit = value ?? 'pcs'),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _price,
                    decoration: InputDecoration(
                      labelText: _unit == 'pcs' ? 'Selling price each' : 'Selling price per $_unit',
                      prefixText: 'रु ',
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    validator: (v) => (int.tryParse((v ?? '').trim()) ?? 0) <= 0
                        ? 'Enter a price above zero.'
                        : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _cost,
                    decoration: const InputDecoration(
                      labelText: 'Cost price',
                      helperText: 'Optional · what you pay',
                      prefixText: 'रु ',
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            Builder(
              builder: (context) {
                final price = int.tryParse(_price.text.trim());
                final cost = int.tryParse(_cost.text.trim());
                if (price == null || cost == null) return const SizedBox.shrink();
                final margin = price - cost;
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      margin >= 0
                          ? 'Profit ${Fmt.rs(margin)} ${_unit == 'pcs' ? 'on each' : 'per $_unit'}${price > 0 ? ' (${(margin * 100 / price).round()}%)' : ''}'
                          : 'You lose ${Fmt.rs(-margin)} ${_unit == 'pcs' ? 'on each' : 'per $_unit'} at this price',
                      style: TextStyle(
                        color: margin >= 0 ? p.success : p.error,
                        fontWeight: BizType.semibold,
                      ),
                    ),
                  ),
                );
              },
            ),
            if (_tracksStock) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: BizIconButton(
                      icon: BizIcons.minus,
                      label: 'One less in stock',
                      onPressed: (stock ?? 0) > 0 ? () => _step(-1) : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _stock,
                      decoration: InputDecoration(
                        labelText: 'In stock ($_unitWord)',
                        helperText: _isNew
                            ? null
                            : 'Was ${widget.product!.stockLabel}. Type the new count.',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,3}'),
                        ),
                      ],
                      onChanged: (_) => setState(() {}),
                      validator: (v) => num.tryParse((v ?? '').trim()) == null
                          ? 'Enter a number, such as 12 or 2.5.'
                          : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: BizIconButton(
                      icon: BizIcons.plus,
                      label: 'One more in stock',
                      onPressed: () => _step(1),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  'In stock: ${stock == null ? '–' : qtyText(stock)} $_unitWord',
                  style: TextStyle(
                    color: p.teal,
                    fontWeight: BizType.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _low,
                decoration: InputDecoration(
                  labelText: 'Warn me when stock is at or below ($_unitWord)',
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,3}'))],
              ),
            ],
            const SizedBox(height: 20),
            BizButton(
              label: 'Save product',
              icon: BizIcons.check,
              expand: true,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}
