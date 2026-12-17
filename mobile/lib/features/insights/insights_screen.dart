import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../domain/business_metrics.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';
import '../../data/api/shop_api.dart';

enum _Focus { overview, revenue, expenses }

class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  _Focus _focus = _Focus.overview;

  /// Profit per product this month, from the server (signed-in shops only).
  List<ProductProfit>? _byProduct;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    final b = app.backend;
    if (b != null) {
      b.shop.productProfit().then((list) {
        if (mounted) setState(() => _byProduct = list);
      }).catchError((Object e) => debugPrint('Profit by product not loaded: $e'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final m = app.metrics;
        final month = m.monthToDate;
        final last = m.lastMonthToDate;
        final top = m.topProductThisMonth(app.products);
        final profitChange = BusinessMetrics.change(last.profit, month.profit);
        final message = _highlight(profitChange, top);
        final range = '${Fmt.month(m.now)} 1–${m.now.day}, ${m.now.year}';
        return BizScaffold(
          appState: app,
          summary: 'Business insights for $range. $message',
          body: Column(
            children: [
              PageHeader(
                title: 'Business insights',
                subtitle: range,
                onBack: () => Navigator.of(context).pop(),
                actions: [
                  BizIconButton(
                    icon: BizIcons.speaker,
                    label: 'Read insights aloud',
                    onPressed: () => app.speak(message),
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
                    _Tabs(
                      selected: _focus,
                      onChanged: (focus) => setState(() => _focus = focus),
                    ),
                    const SizedBox(height: 14),
                    _Highlight(
                      title: _highlightTitle(profitChange),
                      message: message,
                      onHear: () => app.speak(message),
                    ),
                    const SizedBox(height: 13),
                    _Metrics(
                      oneColumn: app.largeText,
                      focus: _focus,
                      month: month,
                      last: last,
                    ),
                    const SizedBox(height: 13),
                    SimplifiedDetails(
                      simple: app.simple,
                      label: 'Six-month chart and explanation',
                      child: _ChartCard(months: m.months(), focus: _focus),
                    ),
                    SectionHeading(
                      title: 'What’s working',
                      subtitle: 'Based on your business data',
                    ),
                    for (final (i, tip) in _tips(top, month).indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _WorkingCard(
                          index: i + 1,
                          title: tip.$1,
                          body: tip.$2,
                        ),
                      ),
                    if (_byProduct != null && _byProduct!.isNotEmpty) ...[
                      SectionHeading(
                        title: 'Profit by product',
                        subtitle: 'This month: what each sold and earned after its cost',
                      ),
                      BizCard(
                        child: Column(
                          children: [
                            for (final (i, row) in _byProduct!.take(8).indexed) ...[
                              if (i > 0) Divider(height: 18, color: context.palette.border),
                              _ProductProfitRow(row: row),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _highlightTitle(double? change) {
    if (change == null) return 'Your first month of records';
    if (change >= 5) return 'Your profit is growing steadily';
    if (change > -5) return 'Your profit is holding steady';
    return 'Your profit dipped this month';
  }

  String _highlight(double? change, TopProduct? top) {
    final driver = top == null
        ? ''
        : ', mostly from ${top.product.name.toLowerCase()} sales';
    if (change == null) {
      return 'Keep recording sales and expenses to see how this month compares$driver.';
    }
    final pct = change.abs().toStringAsFixed(1);
    return change >= 0
        ? 'You earned $pct% more profit than at this point last month$driver.'
        : 'You earned $pct% less profit than at this point last month. '
              'Check your expenses for anything unusual.';
  }

  List<(String, String)> _tips(TopProduct? top, Totals month) {
    final tips = <(String, String)>[];
    if (top != null) {
      final restock = top.product.isLowStock
          ? ' Only ${top.product.stockLabel} left, so consider restocking soon.'
          : '';
      tips.add((
        '${top.product.name} leads sales',
        'They generated ${Fmt.percent(top.share)} of this month’s revenue.$restock',
      ));
    }
    if (month.sales > 0) {
      final margin = month.profit / month.sales;
      tips.add((
        'You keep ${Fmt.percent(margin)} of every sale',
        'After what the goods cost you and your other expenses, that is ${Fmt.rs(month.profit)} '
            'profit so far this month. Stock you bought and have not sold yet is not counted against it.',
      ));
    }
    if (month.uncostedSales > 0) {
      tips.add((
        'Add cost prices for a true profit',
        '${Fmt.rs(month.uncostedSales)} of this month’s sales were of products with no cost price, so the '
            'profit here is higher than it really is. Add what you pay for them in Inventory.',
      ));
    }
    return tips;
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.selected, required this.onChanged});

  final _Focus selected;
  final ValueChanged<_Focus> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    const labels = {
      _Focus.overview: 'Overview',
      _Focus.revenue: 'Revenue',
      _Focus.expenses: 'Expenses',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Wrap(
        spacing: 20,
        children: [
          for (final MapEntry(key: focus, value: label) in labels.entries)
            Semantics(
              button: true,
              selected: focus == selected,
              child: InkWell(
                onTap: () => onChanged(focus),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: focus == selected ? p.teal : Colors.transparent,
                        width: 3,
                      ),
                    ),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: focus == selected ? p.teal : p.muted,
                      fontWeight: BizType.semibold,
                      fontSize: BizType.readable,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Highlight extends StatelessWidget {
  const _Highlight({
    required this.title,
    required this.message,
    required this.onHear,
  });

  final String title;
  final String message;
  final VoidCallback onHear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizCard(
      color: p.teal,
      borderColor: Colors.transparent,
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconTile(
            icon: BizIcons.spark,
            background: Colors.white.withValues(alpha: 0.12),
            foreground: Colors.white,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'BIZABLE INSIGHT',
                  style: TextStyle(
                    color: Color(0xFFB7E3E4),
                    fontSize: BizType.readable,
                    fontWeight: BizType.heavy,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 4),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: BizType.readable,
                    height: 1.5,
                  ),
                ),
                BizTextButton(
                  label: 'Hear explanation',
                  icon: BizIcons.speaker,
                  color: p.yellow,
                  onPressed: onHear,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics({
    required this.oneColumn,
    required this.focus,
    required this.month,
    required this.last,
  });

  final bool oneColumn;
  final _Focus focus;
  final Totals month;
  final Totals last;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget card(
      String label,
      int value,
      int before, {
      required bool higherIsGood,
      required bool emphasised,
    }) {
      final change = BusinessMetrics.change(before, value);
      final good = change == null || (change >= 0) == higherIsGood;
      return BizCard(
        radius: 13,
        borderColor: emphasised ? p.teal : p.border,
        borderWidth: emphasised ? 2 : 1,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 12),
        child: Semantics(
          container: true,
          label:
              '$label ${Fmt.spokenRs(value)}, '
              '${change == null ? 'no comparison yet' : '${change.abs().toStringAsFixed(1)} percent ${change >= 0 ? 'up' : 'down'} on last month'}',
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(color: p.muted, fontSize: BizType.readable),
              ),
              const SizedBox(height: 5),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  Fmt.rs(value),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: BizType.bold,
                    color: p.text,
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                Fmt.change(change),
                style: TextStyle(
                  color: good ? p.success : p.muted,
                  fontSize: BizType.readable,
                  fontWeight: BizType.bold,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final cards = [
      card(
        'Revenue',
        month.sales,
        last.sales,
        higherIsGood: true,
        emphasised: focus == _Focus.revenue,
      ),
      card(
        'Expenses',
        month.expenses,
        last.expenses,
        higherIsGood: false,
        emphasised: focus == _Focus.expenses,
      ),
      card(
        'Profit',
        month.profit,
        last.profit,
        higherIsGood: true,
        emphasised: false,
      ),
    ];
    if (oneColumn) {
      return Column(
        children: [
          for (final c in cards)
            Padding(padding: const EdgeInsets.only(bottom: 7), child: c),
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 7),
            Expanded(child: cards[i]),
          ],
        ],
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.months, required this.focus});

  final List<MonthPoint> months;
  final _Focus focus;

  String _thousands(int v) => '${(v / 1000).round()} thousand';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final showRevenue = focus != _Focus.expenses;
    final showExpenses = focus != _Focus.revenue;
    final expenseColor = p.highContrast
        ? const Color(0xFF785500)
        : const Color(0xFFC49625);
    final first = months.first;
    final lastPoint = months.last;
    final expenses = months.map((m) => m.totals.expenses);
    final lo = expenses.reduce(math.min);
    final hi = expenses.reduce(math.max);
    final revenueTrend = lastPoint.totals.sales >= first.totals.sales
        ? 'rose'
        : 'fell';
    final description = [
      if (showRevenue)
        'Revenue $revenueTrend from ${_thousands(first.totals.sales)} in ${Fmt.monthLong(first.month)} '
            'to an estimated ${_thousands(lastPoint.totals.sales)} in ${Fmt.monthLong(lastPoint.month)}.',
      if (showExpenses)
        'Expenses stayed between ${_thousands(lo)} and ${_thousands(hi)}.',
    ].join(' ');

    Widget legend(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: TextStyle(color: p.muted, fontSize: BizType.readable),
          ),
        ),
      ],
    );

    return BizCard(
      radius: 18,
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(switch (focus) {
                        _Focus.overview => 'Revenue and expenses',
                        _Focus.revenue => 'Revenue',
                        _Focus.expenses => 'Expenses',
                      }, style: TextStyle(fontSize: 15, color: p.text)),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Last 6 months',
                      style: TextStyle(
                        color: p.muted,
                        fontSize: BizType.readable,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 13,
            children: [
              if (showRevenue) legend(p.teal, 'Revenue'),
              if (showExpenses) legend(expenseColor, 'Expenses'),
            ],
          ),
          const SizedBox(height: 10),
          Semantics(
            image: true,
            label: description,
            excludeSemantics: true,
            child: Column(
              children: [
                SizedBox(
                  height: 150,
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _LineChartPainter(
                      revenue: showRevenue
                          ? [for (final m in months) m.totals.sales]
                          : null,
                      expenses: showExpenses
                          ? [for (final m in months) m.totals.expenses]
                          : null,
                      teal: p.teal,
                      expenseColor: expenseColor,
                      grid: const Color(0xFFE8EDEF),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final m in months)
                      Text(
                        m.estimated
                            ? '${Fmt.month(m.month)}*'
                            : Fmt.month(m.month),
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: p.tealLight,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BizIcon(BizIcons.eye, color: p.teal),
                const SizedBox(width: 9),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'Chart description: ',
                          style: TextStyle(
                            color: p.teal,
                            fontWeight: BizType.bold,
                          ),
                        ),
                        TextSpan(
                          text:
                              '$description * This month is estimated from the days so far.',
                        ),
                      ],
                    ),
                    style: TextStyle(
                      color: p.muted,
                      fontSize: BizType.readable,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LineChartPainter extends CustomPainter {
  _LineChartPainter({
    required this.revenue,
    required this.expenses,
    required this.teal,
    required this.expenseColor,
    required this.grid,
  });

  final List<int>? revenue;
  final List<int>? expenses;
  final Color teal;
  final Color expenseColor;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final y in [20.0, 65.0, 110.0]) {
      final dy = y / 150 * size.height;
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), gridPaint);
    }

    final all = [...?revenue, ...?expenses];
    if (all.isEmpty) return;
    final maxValue = all.reduce(math.max).toDouble() * 1.12;
    final top = size.height * 0.1;
    final bottom = size.height * 0.92;

    List<Offset> points(List<int> values) => [
      for (var i = 0; i < values.length; i++)
        Offset(
          values.length == 1 ? 0 : size.width * i / (values.length - 1),
          bottom - (bottom - top) * (maxValue == 0 ? 0 : values[i] / maxValue),
        ),
    ];

    Path smooth(List<Offset> pts) {
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 0; i < pts.length - 1; i++) {
        final a = pts[i];
        final b = pts[i + 1];
        final midX = (a.dx + b.dx) / 2;
        path.cubicTo(midX, a.dy, midX, b.dy, b.dx, b.dy);
      }
      return path;
    }

    if (revenue != null) {
      final pts = points(revenue!);
      final line = smooth(pts);
      final area = Path.from(line)
        ..lineTo(pts.last.dx, size.height)
        ..lineTo(pts.first.dx, size.height)
        ..close();
      canvas.drawPath(area, Paint()..color = teal.withValues(alpha: 0.08));
      canvas.drawPath(
        line,
        Paint()
          ..color = teal
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }

    if (expenses != null) {
      final line = smooth(points(expenses!));
      final paint = Paint()
        ..color = expenseColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;
      // Dashed: 5 on, 4 off, as in the design.
      for (final metric in line.computeMetrics()) {
        var distance = 0.0;
        while (distance < metric.length) {
          canvas.drawPath(metric.extractPath(distance, distance + 5), paint);
          distance += 9;
        }
      }
    }
  }

  @override
  bool shouldRepaint(_LineChartPainter old) =>
      old.revenue != revenue ||
      old.expenses != expenses ||
      old.teal != teal ||
      old.expenseColor != expenseColor;
}

class _WorkingCard extends StatelessWidget {
  const _WorkingCard({
    required this.index,
    required this.title,
    required this.body,
  });

  final int index;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizCard(
      radius: 14,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.tealLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              index.toString().padLeft(2, '0'),
              style: TextStyle(
                color: p.teal,
                fontWeight: BizType.heavy,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: BizType.bold,
                    fontSize: BizType.readable,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: TextStyle(
                    color: p.muted,
                    fontSize: BizType.readable,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductProfitRow extends StatelessWidget {
  const _ProductProfitRow({required this.row});

  final ProductProfit row;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final profit = row.profitPaisa;
    final sold = '${Fmt.qty(row.quantitySold)} ${row.unit == 'pcs' ? 'sold' : '${row.unit} sold'}';
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '${row.name}: $sold for ${Fmt.paisa(row.revenuePaisa)}. '
          '${profit == null ? 'Profit unknown: no cost price.' : 'Profit ${Fmt.paisa(profit)}.'}',
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.name, style: TextStyle(color: p.text, fontWeight: BizType.bold, fontSize: BizType.readable)),
                Text('$sold · ${Fmt.paisa(row.revenuePaisa)}', style: TextStyle(color: p.muted, fontSize: 13)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                profit == null ? 'No cost price' : Fmt.paisa(profit),
                style: TextStyle(
                  color: profit == null ? p.muted : (profit >= 0 ? p.success : p.error),
                  fontWeight: BizType.bold,
                  fontSize: BizType.readable,
                ),
              ),
              if (row.marginPct != null)
                Text('${row.marginPct!.round()}% margin', style: TextStyle(color: p.muted, fontSize: 13)),
            ],
          ),
        ],
      ),
    );
  }
}
