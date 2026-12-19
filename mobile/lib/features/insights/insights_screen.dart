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
import '../../l10n/l10n.dart';
import '../../data/api/api_client.dart' show ApiException;
import '../voice/voice_fill_ui.dart';
import '../voice/voice_form.dart';
import 'advice_view.dart';

enum _Focus { overview, revenue, expenses }

class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> with VoiceFill<InsightsScreen> {
  _Focus _focus = _Focus.overview;

  /// Profit per product this month, from the server (signed-in shops only).
  List<ProductProfit>? _byProduct;

  /// Advice on the shop, from the server (an AI model, or its rules).
  InsightReport? _advice;
  bool _loadingAdvice = false;
  String? _adviceFailed;
  final _question = TextEditingController();

  AppState get app => widget.appState;

  @override
  AppState get voiceApp => app;

  /// The question, said: asked once, then sent.
  VoiceForm get _askByVoice => SimpleVoiceForm(
        () => [
          VoiceField(
            id: 'question',
            kind: FieldKind.text,
            label: tr('Ask about your business'),
            question: tr('What would you like to know about your business?'),
            value: () => _question.text.trim(),
            apply: (a) {
              setState(() => _question.text = a.text!);
              return null;
            },
          ),
        ],
        () async {
          if (_question.text.trim().isEmpty) return false;
          await _loadAdvice(question: _question.text);
          return true;
        },
        confirm: false,
      );

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  Future<void> _loadAdvice({bool refresh = false, String? question}) async {
    final b = app.backend;
    if (b == null || _loadingAdvice) return;
    setState(() {
      _loadingAdvice = true;
      _adviceFailed = null;
    });
    try {
      final report = await b.shop.insights(language: app.language.code, question: question, refresh: refresh);
      if (!mounted) return;
      setState(() => _advice = report);
      if (app.voice) app.speak(report.speech);
    } on ApiException catch (e) {
      if (mounted) setState(() => _adviceFailed = e.message);
    } catch (_) {
      if (mounted) setState(() => _adviceFailed = tr('Advice could not be loaded. Check the connection and try again.'));
    } finally {
      if (mounted) setState(() => _loadingAdvice = false);
    }
  }

  @override
  void initState() {
    super.initState();
    final b = app.backend;
    if (b != null) {
      _loadAdvice();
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
        final range = '${Fmt.dayMonth(m.monthStart)}–${Fmt.number(m.dayOfMonth)}, ${Fmt.number(BizCalendar.year(m.now))}';
        return BizScaffold(
          appState: app,
          summary: tr('Business insights for {range}. {message}', {'range': range, 'message': message}),
          body: Column(
            children: [
              PageHeader(
                title: tr('Business insights'),
                subtitle: range,
                onBack: () => Navigator.of(context).pop(),
                actions: [
                  BizIconButton(
                    icon: BizIcons.speaker,
                    label: tr('Read insights aloud'),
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
                    if (app.backend != null) ...[
                      SectionHeading(
                        title: tr('Advice for your shop'),
                        subtitle: tr('How to improve, from your last 90 days'),
                        trailing: _advice == null || _loadingAdvice
                            ? null
                            : BizTextButton(
                                label: tr('Ask again'),
                                onPressed: () => _loadAdvice(refresh: true),
                              ),
                      ),
                      if (_loadingAdvice)
                        BizCard(
                          child: Semantics(
                            liveRegion: true,
                            child: Row(
                              children: [
                                if (!MediaQuery.disableAnimationsOf(context))
                                  const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2.5),
                                  ),
                                const SizedBox(width: 12),
                                Expanded(child: Text(tr('Reading your figures… this takes a few seconds.'))),
                              ],
                            ),
                          ),
                        )
                      else if (_adviceFailed != null)
                        BizCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_adviceFailed!),
                              BizTextButton(label: tr('Try again'), onPressed: () => _loadAdvice()),
                            ],
                          ),
                        )
                      else if (_advice != null)
                        AdviceView(report: _advice!, onReadAloud: () => app.speak(_advice!.speech)),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _question,
                        textInputAction: TextInputAction.send,
                        decoration: InputDecoration(
                          labelText: tr('Ask about your business'),
                          hintText: tr('How can I sell more shawls?'),
                          suffixIcon: IconButton(
                            tooltip: tr('Ask'),
                            icon: const BizIcon(BizIcons.send),
                            onPressed: _loadingAdvice ? null : () => _loadAdvice(question: _question.text),
                          ),
                        ),
                        onSubmitted: (q) => _loadAdvice(question: q),
                      ),
                      if (canSpeak) ...[
                        VoiceFillPanel(session: voice, app: app, maxHeight: 120),
                        const SizedBox(height: 8),
                        BizButton(
                          label: voiceRunning ? tr('Stop voice') : tr('Ask by voice'),
                          icon: voiceRunning ? BizIcons.close : BizIcons.mic,
                          style: BizButtonStyle.secondary,
                          expand: true,
                          onPressed: voiceRunning ? stopVoice : () => fillByVoice(_askByVoice),
                        ),
                      ],
                    ],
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
                      label: tr('Six-month chart and explanation'),
                      child: _ChartCard(months: m.months(), focus: _focus),
                    ),
                    SectionHeading(
                      title: tr('What’s working'),
                      subtitle: tr('Based on your business data'),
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
                        title: tr('Profit by product'),
                        subtitle: tr('This month: what each sold and earned after its cost'),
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
    if (change == null) return tr('Your first month of records');
    if (change >= 5) return tr('Your profit is growing steadily');
    if (change > -5) return tr('Your profit is holding steady');
    return tr('Your profit dipped this month');
  }

  String _highlight(double? change, TopProduct? top) {
    final driver = top == null
        ? ''
        : tr(', mostly from {product} sales', {'product': top.product.name});
    if (change == null) {
      return tr('Keep recording sales and expenses to see how this month compares{driver}.', {'driver': driver});
    }
    final pct = L.digits(change.abs().toStringAsFixed(1));
    return change >= 0
        ? tr('You earned {pct}% more profit than at this point last month{driver}.', {'pct': pct, 'driver': driver})
        : tr('You earned {pct}% less profit than at this point last month. '
              'Check your expenses for anything unusual.', {'pct': pct});
  }

  List<(String, String)> _tips(TopProduct? top, Totals month) {
    final tips = <(String, String)>[];
    if (top != null) {
      final restock = top.product.isLowStock
          ? ' ${tr('Only {stock} left, so consider restocking soon.', {'stock': top.product.stockLabel})}'
          : '';
      tips.add((
        tr('{product} leads sales', {'product': top.product.name}),
        tr('It brought in {pct} of this month’s revenue.', {'pct': Fmt.percent(top.share)}) + restock,
      ));
    }
    if (month.sales > 0) {
      final margin = month.profit / month.sales;
      tips.add((
        tr('You keep {pct} of every sale', {'pct': Fmt.percent(margin)}),
        tr('After what the goods cost you and your other expenses, that is {amount} '
            'profit so far this month. Stock you bought and have not sold yet is not counted against it.',
            {'amount': Fmt.rs(month.profit)}),
      ));
    }
    if (month.uncostedSales > 0) {
      tips.add((
        tr('Add cost prices for a true profit'),
        tr('{amount} of this month’s sales were of products with no cost price, so the '
            'profit here is higher than it really is. Add what you pay for them in Inventory.',
            {'amount': Fmt.rs(month.uncostedSales)}),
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
    final labels = {
      _Focus.overview: tr('Overview'),
      _Focus.revenue: tr('Revenue'),
      _Focus.expenses: tr('Expenses'),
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
                  padding: const EdgeInsets.fromLTRB(3, 10, 3, 7),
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
                Text(
                  tr('BIZABLE INSIGHT'),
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
                  label: tr('Hear explanation'),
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
              '${change == null ? tr('no comparison yet') : change >= 0 ? tr('{pct} percent up on last month', {'pct': change.abs().toStringAsFixed(1)}) : tr('{pct} percent down on last month', {'pct': change.abs().toStringAsFixed(1)})}',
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
        tr('Revenue'),
        month.sales,
        last.sales,
        higherIsGood: true,
        emphasised: focus == _Focus.revenue,
      ),
      card(
        tr('Expenses'),
        month.expenses,
        last.expenses,
        higherIsGood: false,
        emphasised: focus == _Focus.expenses,
      ),
      card(
        tr('Profit'),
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

  String _thousands(int v) => tr('{n} thousand', {'n': (v / 1000).round()});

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
    final trend = {
      'from': _thousands(first.totals.sales),
      'first': Fmt.monthLong(first.month),
      'to': _thousands(lastPoint.totals.sales),
      'last': Fmt.monthLong(lastPoint.month),
    };
    final description = [
      if (showRevenue) tr('Revenue went from {from} in {first} to {to} so far in {last}.', trend),
      if (showExpenses)
        tr('Expenses stayed between {lo} and {hi}.', {'lo': _thousands(lo), 'hi': _thousands(hi)}),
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
                        _Focus.overview => tr('Revenue and expenses'),
                        _Focus.revenue => tr('Revenue'),
                        _Focus.expenses => tr('Expenses'),
                      }, style: TextStyle(fontSize: 15, color: p.text)),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      tr('Last 6 months'),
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
              if (showRevenue) legend(p.teal, tr('Revenue')),
              if (showExpenses) legend(expenseColor, tr('Expenses')),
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
                        m.soFar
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
                          text: '${tr('Chart description:')} ',
                          style: TextStyle(
                            color: p.teal,
                            fontWeight: BizType.bold,
                          ),
                        ),
                        TextSpan(
                          text:
                              '$description ${tr('* This month so far.')}',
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
    final sold = row.unit == 'pcs'
        ? tr('{qty} sold', {'qty': Fmt.qty(row.quantitySold)})
        : tr('{qty} {unit} sold', {'qty': Fmt.qty(row.quantitySold), 'unit': tr(row.unit)});
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '${tr('{name}: {sold} for {amount}.', {'name': row.name, 'sold': sold, 'amount': Fmt.paisa(row.revenuePaisa)})} '
          '${profit == null ? tr('Profit unknown: no cost price.') : tr('Profit {amount}.', {'amount': Fmt.paisa(profit)})}',
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.name, style: TextStyle(color: p.text, fontWeight: BizType.bold, fontSize: BizType.readable)),
                Text(tr('{sold} · {v2}', {'sold': sold, 'v2': Fmt.paisa(row.revenuePaisa)}), style: TextStyle(color: p.muted, fontSize: 13)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                profit == null ? tr('No cost price') : Fmt.paisa(profit),
                style: TextStyle(
                  color: profit == null ? p.muted : (profit >= 0 ? p.success : p.error),
                  fontWeight: BizType.bold,
                  fontSize: BizType.readable,
                ),
              ),
              if (row.marginPct != null)
                Text(tr('{v1}% margin', {'v1': row.marginPct!.round()}), style: TextStyle(color: p.muted, fontSize: 13)),
            ],
          ),
        ],
      ),
    );
  }
}
