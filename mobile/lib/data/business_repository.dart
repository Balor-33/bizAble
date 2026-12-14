import '../domain/business_profile.dart';
import '../domain/business_transaction.dart';
import '../domain/product.dart';

/// Everything the app reads and writes about the business.
///
/// [DemoBusinessRepository] keeps sample data in memory. A future
/// `ApiBusinessRepository` implements the same interface on top of the
/// backend described in BACKEND_API.md.
abstract interface class BusinessRepository {
  BusinessProfile get business;

  /// Newest first.
  List<BusinessTransaction> get transactions;

  List<Product> get products;

  void addTransaction(BusinessTransaction transaction);

  void updateProduct(Product product);
}
