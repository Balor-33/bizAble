import '../l10n/l10n.dart';
/// Background tint for a product's placeholder image (from the design).
enum ProductVisual { bag, sleeve, purse, journal }

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.price,
    required this.stock,
    required this.visual,
    this.lowStockThreshold = 5,
    this.unit = 'pcs',
    this.tracksStock = true,
    this.costPrice,
    this.soldLast30Days = 0,
    this.usualQuantities = const [],
    this.suggestedOrder,
    this.onOrder,
  });

  final String id;
  final String name;

  /// Selling price per unit in whole rupees.
  final int price;

  /// What the shop pays per unit in whole rupees, when known. Set by
  /// purchases and accepted dealer bills.
  final int? costPrice;

  /// How many are in stock, in [unit]. Can be a decimal (2.5 kg); a whole
  /// number is an `int`, so it reads "3", not "3.0".
  final num stock;
  final ProductVisual visual;
  final num lowStockThreshold;

  /// pcs, kg, l, hour, … (the backend's units).
  final String unit;

  /// False for services such as an hour of work.
  final bool tracksStock;

  /// Sold in the last 30 days, in [unit].
  final num soldLast30Days;

  /// The amounts most often sold at once, most common first.
  final List<num> usualQuantities;

  /// How much to order from a dealer, when it is low or soon will be.
  final num? suggestedOrder;

  /// Ordered from a dealer and not billed yet.
  final num? onOrder;

  bool get isLowStock => tracksStock && stock <= lowStockThreshold;

  /// More was sold than the stock count showed ("Record anyway"): the shelf needs counting.
  bool get belowZero => tracksStock && stock < 0;

  /// Profit on one unit, when the cost is known.
  int? get margin => costPrice == null ? null : price - costPrice!;

  /// "3" for pieces, "2.5 kg" otherwise.
  String get stockLabel => amountLabel(stock);

  /// [n] in this product's unit: "3" for pieces, "2.5 kg" otherwise.
  String amountLabel(num n) =>
      unit == 'pcs' ? L.digits(qtyText(n)) : '${L.digits(qtyText(n))} ${tr(unit)}';

  /// "kg", or "" for pieces: for "Price per kg".
  String get perUnit => unit == 'pcs' ? tr('each') : tr('per {unit}', {'unit': tr(unit)});

  Product copyWith({
    String? name,
    int? price,
    num? stock,
    num? lowStockThreshold,
    String? unit,
    int? Function()? costPrice,
  }) => Product(
    id: id,
    name: name ?? this.name,
    price: price ?? this.price,
    stock: stock ?? this.stock,
    visual: visual,
    lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
    unit: unit ?? this.unit,
    tracksStock: tracksStock,
    costPrice: costPrice == null ? this.costPrice : costPrice(),
    soldLast30Days: soldLast30Days,
    usualQuantities: usualQuantities,
    suggestedOrder: suggestedOrder,
    onOrder: onOrder,
  );
}

/// Units a stocked product can be counted in, with the words the form shows.
const stockUnits = <(String, String)>[
  ('pcs', 'Pieces'),
  ('dozen', 'Dozen'),
  ('packet', 'Packets'),
  ('kg', 'Kilograms (kg)'),
  ('g', 'Grams (g)'),
  ('l', 'Litres (l)'),
  ('ml', 'Millilitres (ml)'),
  ('m', 'Metres (m)'),
];

/// Units for a service: no stock is kept.
const serviceUnits = <(String, String)>[
  ('hour', 'A service, per hour'),
  ('job', 'A service, per job'),
  ('session', 'A service, per session'),
];

bool isServiceUnit(String unit) => serviceUnits.any((u) => u.$1 == unit);

/// 2.5 → "2.5", 3.0 → "3": at most 3 decimal places, no float noise.
String qtyText(num n) {
  final text = n.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  return text == '-0' ? '0' : text;
}

/// Parses a typed quantity, rounded to 3 decimal places; a whole number is an int.
num? roundQty(num? n) {
  if (n == null) return null;
  final r = (n * 1000).round() / 1000;
  return r == r.roundToDouble() ? r.toInt() : r;
}

/// The selling price when only what the shop pays is known: the cost plus 25%, to the
/// rupee (half a rupee up). The server does the same.
int markedUp(int cost) => (cost * 1.25).round();
