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
  String get stockLabel => unit == 'pcs' ? '$stock' : '$stock $unit';

  Product copyWith({String? name, int? price, num? stock, num? lowStockThreshold}) => Product(
    id: id,
    name: name ?? this.name,
    price: price ?? this.price,
    stock: stock ?? this.stock,
    visual: visual,
    lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
    unit: unit,
    tracksStock: tracksStock,
  );
}
