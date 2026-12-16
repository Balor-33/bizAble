import '../domain/business_profile.dart';
import '../domain/business_transaction.dart';
import '../domain/invoice.dart';
import '../domain/product.dart';
import '../domain/transaction_draft.dart';

/// Everything the app reads and writes about the business.
///
/// The getters return what was last loaded, so screens can read them while
/// building. [ApiBusinessRepository] loads from the backend;
/// [DemoBusinessRepository] keeps sample data in memory (tests and
/// `--dart-define=DEMO=true`).
abstract interface class BusinessRepository {
  BusinessProfile get business;

  /// Newest first.
  List<BusinessTransaction> get transactions;

  List<Product> get products;

  /// Home's "To collect" and "To pay".
  Outstanding get outstanding;

  /// Reload everything.
  Future<void> refresh();

  /// Saves a sale or expense. A product sale takes the items out of stock.
  Future<BusinessTransaction> recordDraft(TransactionDraft draft, DateTime now);

  /// Adds [product] when [isNew], otherwise saves changes to it.
  Future<Product> saveProduct(Product product, {required bool isNew});
}
