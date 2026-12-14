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
  });

  final String id;
  final String name;

  /// Selling price per item in whole rupees.
  final int price;

  final int stock;
  final ProductVisual visual;
  final int lowStockThreshold;

  bool get isLowStock => stock <= lowStockThreshold;

  Product copyWith({String? name, int? price, int? stock}) => Product(
    id: id,
    name: name ?? this.name,
    price: price ?? this.price,
    stock: stock ?? this.stock,
    visual: visual,
    lowStockThreshold: lowStockThreshold,
  );
}
