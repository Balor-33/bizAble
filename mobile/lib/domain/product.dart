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
  });

  final String id;
  final String name;

  /// Selling price per unit in whole rupees.
  final int price;

  /// How many are in stock, in [unit]. Can be a decimal (2.5 kg); a whole
  /// number is an `int`, so it reads "3", not "3.0".
  final num stock;
  final ProductVisual visual;
  final num lowStockThreshold;

  /// pcs, kg, l, hour, … (the backend's units).
  final String unit;

  /// False for services such as an hour of work.
  final bool tracksStock;

  bool get isLowStock => tracksStock && stock <= lowStockThreshold;

  /// "3" for pieces, "2.5 kg" otherwise.
  String get stockLabel =>
      unit == 'pcs' ? qtyText(stock) : '${qtyText(stock)} $unit';

  Product copyWith({
    String? name,
    int? price,
    num? stock,
    num? lowStockThreshold,
    String? unit,
  }) => Product(
    id: id,
    name: name ?? this.name,
    price: price ?? this.price,
    stock: stock ?? this.stock,
    visual: visual,
    lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
    unit: unit ?? this.unit,
    tracksStock: tracksStock,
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
