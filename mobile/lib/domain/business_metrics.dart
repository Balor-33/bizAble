import '../l10n/l10n.dart';
import 'business_transaction.dart';
import 'product.dart';

class Totals {
  const Totals({
    this.sales = 0,
    this.expenses = 0,
    this.saleCount = 0,
    this.costOfSales = 0,
    this.stockBought = 0,
    this.uncostedSales = 0,
  });

  final int sales;
  final int expenses;
  final int saleCount;

  /// What the goods sold cost the shop, where known.
  final int costOfSales;

  /// The part of [expenses] that bought stock.
  final int stockBought;

  /// Sales of products with no cost price: [profit] is too high by their cost.
  final int uncostedSales;

  /// Money in less money out.
  int get net => sales - expenses;

  /// Sales less what the goods cost less the expenses that did not buy stock.
  int get profit => sales - costOfSales - (expenses - stockBought);

  Totals add(BusinessTransaction t) => t.type == TransactionType.sale
      ? Totals(
          sales: sales + t.amount,
          expenses: expenses,
          // A refund (a minus sale) lowers the money but is not a sale.
          saleCount: t.amount > 0 ? saleCount + 1 : saleCount,
          costOfSales: costOfSales + (t.cost ?? 0),
          stockBought: stockBought,
          uncostedSales: uncostedSales + (t.cost == null ? t.amount : 0),
        )
      : Totals(
          sales: sales,
          expenses: expenses + t.amount,
          saleCount: saleCount,
          costOfSales: costOfSales,
          stockBought: stockBought + t.stockPart,
          uncostedSales: uncostedSales,
        );

  Totals scaled(double factor) => Totals(
    sales: (sales * factor).round(),
    expenses: (expenses * factor).round(),
    saleCount: saleCount,
    costOfSales: (costOfSales * factor).round(),
    stockBought: (stockBought * factor).round(),
    uncostedSales: (uncostedSales * factor).round(),
  );
}

class MonthPoint {
  const MonthPoint(this.month, this.totals, {this.estimated = false});

  final DateTime month;
  final Totals totals;

  /// True for the current month, scaled up from the days so far.
  final bool estimated;
}

class DayPoint {
  const DayPoint(this.day, this.totals);

  final DateTime day;
  final Totals totals;
}

class TopProduct {
  const TopProduct(this.product, this.revenue, this.share);

  final Product product;
  final int revenue;

  /// Fraction (0–1) of this month's sales revenue.
  final double share;
}

/// Read-only business numbers computed from the transaction list.
///
/// Everything is relative to [now] so screens and tests agree. The backend
/// can later return these from a summary endpoint instead.
class BusinessMetrics {
  BusinessMetrics(this.transactions, {DateTime? now})
    : now = now ?? DateTime.now();

  final List<BusinessTransaction> transactions;
  final DateTime now;

  DateTime get today => DateTime(now.year, now.month, now.day);

  Totals between(DateTime start, DateTime endExclusive) {
    var totals = const Totals();
    for (final t in transactions) {
      if (!t.occurredAt.isBefore(start) &&
          t.occurredAt.isBefore(endExclusive)) {
        totals = totals.add(t);
      }
    }
    return totals;
  }

  Totals get todayTotals => between(today, today.add(const Duration(days: 1)));

  List<BusinessTransaction> get todayTransactions => transactions
      .where(
        (t) =>
            !t.occurredAt.isBefore(today) &&
            t.occurredAt.isBefore(today.add(const Duration(days: 1))),
      )
      .toList();

  /// The first day of this month, in the owner's calendar (Bikram Sambat or Gregorian).
  DateTime get monthStart => BizCalendar.monthStart(today);

  /// Day of the month today, 1 on the first.
  int get dayOfMonth => BizCalendar.dayOfMonth(today);

  /// From the 1st of this month up to the end of today.
  Totals get monthToDate => between(monthStart, today.add(const Duration(days: 1)));

  /// The same days of last month, for a like-for-like comparison.
  Totals get lastMonthToDate {
    final start = BizCalendar.addMonths(monthStart, -1);
    final days = dayOfMonth.clamp(1, BizCalendar.daysInMonth(start));
    return between(start, DateTime(start.year, start.month, start.day + days));
  }

  /// Percentage change from [before] to [after]; null when there is no base.
  static double? change(int before, int after) =>
      before == 0 ? null : (after - before) * 100 / before.abs();

  int get daysInMonth => BizCalendar.daysInMonth(monthStart);

  /// The last [count] months, oldest first. The current month is projected
  /// from the days so far and marked [MonthPoint.estimated].
  List<MonthPoint> months({int count = 6}) {
    final points = <MonthPoint>[];
    for (var back = count - 1; back >= 0; back--) {
      final start = BizCalendar.addMonths(monthStart, -back);
      if (back == 0) {
        final soFar = monthToDate;
        final factor = daysInMonth / dayOfMonth;
        points.add(MonthPoint(start, soFar.scaled(factor), estimated: true));
      } else {
        points.add(
          MonthPoint(
            start,
            between(start, BizCalendar.addMonths(start, 1)),
          ),
        );
      }
    }
    return points;
  }

  /// The last 7 days including today, oldest first.
  List<DayPoint> lastSevenDays() => [
    for (var back = 6; back >= 0; back--)
      DayPoint(
        today.subtract(Duration(days: back)),
        between(
          today.subtract(Duration(days: back)),
          today.subtract(Duration(days: back - 1)),
        ),
      ),
  ];

  Totals get thisWeek => between(
    today.subtract(const Duration(days: 6)),
    today.add(const Duration(days: 1)),
  );

  Totals get previousWeek => between(
    today.subtract(const Duration(days: 13)),
    today.subtract(const Duration(days: 6)),
  );

  TopProduct? topProductThisMonth(List<Product> products) {
    final start = monthStart;
    final byProduct = <String, int>{};
    var total = 0;
    for (final t in transactions) {
      if (t.type != TransactionType.sale || t.occurredAt.isBefore(start)) {
        continue;
      }
      total += t.amount;
      final id = t.productId;
      if (id != null) byProduct[id] = (byProduct[id] ?? 0) + t.amount;
    }
    if (byProduct.isEmpty || total == 0) return null;
    final best = byProduct.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final product = products.where((p) => p.id == best.key).firstOrNull;
    if (product == null) return null;
    return TopProduct(product, best.value, best.value / total);
  }
}
