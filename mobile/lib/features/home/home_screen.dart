import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../domain/business_metrics.dart';
import '../../domain/business_transaction.dart';
import '../../domain/product.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/transaction_form_sheet.dart';
import '../../ui/transaction_row.dart';
import '../../ui/widgets.dart';
import '../bills/bills_screen.dart';
import '../customers/credit_screen.dart';
import '../invoices/invoices_screen.dart';
import '../inventory/inventory_screen.dart' show productTint;
import '../notifications/notifications_screen.dart';
import '../orders/order_sheet.dart';
import '../../l10n/l10n.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final m = appState.metrics;
    final simple = appState.simple;
    final today = m.todayTotals;
    final month = m.monthToDate;
    final lastMonth = m.lastMonthToDate;
    final months = m.months();
    final low = appState.lowStockProducts;
    final recent = m.todayTransactions.take(3).toList();

    final list = ListView(
      padding: EdgeInsets.only(bottom: scrollBottomPadding(context)),
      children: [
        _Header(appState: appState, months: months, lastMonthSoFar: lastMonth.profit),
        Transform.translate(
          offset: const Offset(0, -17),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: BizSpacing.page),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SimplifiedDetails(
                  simple: simple,
                  label: tr('Sales, revenue, and expenses'),
                  child: _MetricGrid(
                    oneColumn: appState.largeText,
                    cards: [
                      _MetricCard(
                        icon: BizIcons.transactions,
                        tint: (p.blue, p.blueText),
                        label: tr('Today’s sales'),
                        value: Fmt.rs(today.sales),
                        note: plural(today.saleCount, '{n} sale', '{n} sales'),
                      ),
                      _MetricCard(
                        icon: BizIcons.chart,
                        tint: (p.yellowLight, const Color(0xFF815E08)),
                        label: tr('Monthly revenue'),
                        value: Fmt.rs(month.sales),
                        note: Fmt.change(
                          BusinessMetrics.change(lastMonth.sales, month.sales),
                        ),
                        positive: month.sales >= lastMonth.sales,
                      ),
                      _MetricCard(
                        icon: BizIcons.minus,
                        tint: (p.errorLight, p.error),
                        label: tr('Expenses'),
                        value: Fmt.rs(month.expenses),
                        note: tr('This month'),
                        wide: true,
                      ),
                    ],
                  ),
                ),
                if (appState.connected) ...[
                  const SizedBox(height: 14),
                  _MoneyCards(appState: appState),
                ],
                const SizedBox(height: 14),
                _AssistantBanner(
                  simple: simple,
                  onTap: () => appState.selectTab(MainTab.assistant),
                ),
                SectionHeading(
                  title: tr('Quick actions'),
                  subtitle: tr('Common business tasks'),
                ),
                _QuickActions(appState: appState),
                SimplifiedDetails(
                  simple: simple,
                  label: tr('Stock alerts and recent activity'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionHeading(
                        title: tr('Inventory alerts'),
                        subtitle: low.isEmpty
                            ? tr('All products are in stock')
                            : plural(low.length, '{n} item needs attention', '{n} items need attention'),
                        trailing: BizTextButton(
                          label: tr('View all'),
                          onPressed: () =>
                              appState.selectTab(MainTab.inventory),
                        ),
                      ),
                      for (final product in low.take(3))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _AlertCard(
                            product: product,
                            onOrder: () => openOrder(context, appState, product),
                          ),
                        ),
                      SectionHeading(
                        title: tr('Recent sales and purchases'),
                        subtitle: tr('Today'),
                        trailing: BizTextButton(
                          label: tr('See all'),
                          onPressed: () =>
                              appState.selectTab(MainTab.transactions),
                        ),
                      ),
                      if (recent.isEmpty)
                        BizCard(
                          child: Text(
                            tr('Nothing sold or bought yet today.'),
                            style: TextStyle(color: p.muted),
                          ),
                        )
                      else
                        GroupedList(
                          children: [
                            for (final t in recent)
                              TransactionRow(transaction: t),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    if (!appState.connected) return list;
    return RefreshIndicator(
      onRefresh: () async {
        await appState.refresh();
        await appState.refreshNotifications();
      },
      child: list,
    );
  }
}

/// "To collect" from customers and "To pay" to dealers.
class _MoneyCards extends StatelessWidget {
  const _MoneyCards({required this.appState});

  final AppState appState;

  void _open(BuildContext context, bool invoices) {
    if (!appState.canInvoice) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Invoices and dealer bills need a Google account.')),
          persist: false,
          action: SnackBarAction(
            label: tr('Profile'),
            onPressed: () => appState.selectTab(MainTab.profile),
          ),
        ),
      );
      return;
    }
    // "To collect" is what customers owe: show it by customer.
    invoices ? openCredit(context, appState) : openBills(context, appState);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final o = appState.outstanding;
    Widget card(String label, int paisa, String note, (Color, Color) tint, BizIcons icon, bool invoices,
            {String? alert}) =>
        Expanded(
          child: Semantics(
            button: true,
            label: '$label, ${Fmt.paisa(paisa)}, $note${alert == null ? '' : ', $alert'}',
            excludeSemantics: true,
            child: BizCard(
              shadow: true,
              onTap: () => _open(context, invoices),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconTile(icon: icon, background: tint.$1, foreground: tint.$2, size: 34, iconSize: 19),
                  const SizedBox(height: 10),
                  Text(label, style: TextStyle(color: p.muted, fontSize: BizType.readable)),
                  const SizedBox(height: 2),
                  Text(
                    Fmt.paisa(paisa),
                    style: TextStyle(color: p.text, fontSize: 19, fontWeight: BizType.bold),
                  ),
                  const SizedBox(height: 2),
                  Text(note, style: TextStyle(color: p.muted, fontSize: 13)),
                  if (alert != null)
                    Text(alert, style: TextStyle(color: p.error, fontWeight: BizType.bold, fontSize: 13)),
                ],
              ),
            ),
          ),
        );
    final collect = card(
      tr('To collect'),
      o.toCollectPaisa,
      plural(o.invoiceCount, '{n} unpaid invoice', '{n} unpaid invoices'),
      (p.successLight, p.success),
      BizIcons.send,
      true,
      alert: o.overduePaisa > 0 ? tr('{amount} overdue', {'amount': Fmt.paisa(o.overduePaisa)}) : null,
    );
    final pay = card(
      tr('To pay'),
      o.toPayPaisa,
      plural(o.billCount, '{n} bill from dealers', '{n} bills from dealers'),
      (p.yellowLight, p.yellowText),
      BizIcons.box,
      false,
    );
    if (appState.largeText) {
      return Column(children: [Row(children: [collect]), const SizedBox(height: 10), Row(children: [pay])]);
    }
    return Row(children: [collect, const SizedBox(width: 10), pay]);
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.appState, required this.months, required this.lastMonthSoFar});

  final AppState appState;
  final List<MonthPoint> months;

  /// Profit over the same days of last month: a fair comparison while this month is under way.
  final int lastMonthSoFar;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final current = months.last.totals.profit;
    final change = BusinessMetrics.change(lastMonthSoFar, current);
    // Sales of products with no cost price make the profit look higher.
    final uncosted = months.last.totals.uncostedSales > 0;
    final maxProfit = months
        .map((m) => m.totals.profit)
        .fold<int>(1, (a, b) => b > a ? b : a);
    const white78 = Color(0xC7FFFFFF);
    return Container(
      decoration: BoxDecoration(
        color: p.teal,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: p.yellow,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Text(
                      appState.business.initials,
                      style: const TextStyle(
                        color: Color(0xFF172B3A),
                        fontWeight: BizType.heavy,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          !appState.connected
                              ? tr('Guest mode · Sample business')
                              : appState.isGuest
                              ? tr('Guest · {name}', {'name': appState.business.name})
                              : appState.business.name,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: BizType.readable,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Semantics(
                          header: true,
                          child: Text(
                            appState.simple
                                ? tr('Your dashboard')
                                : tr('Here’s your business today'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  BizIconButton(
                    icon: BizIcons.bell,
                    label: tr('Notifications'),
                    light: true,
                    badge: appState.connected
                        ? appState.unreadNotifications > 0
                        : appState.lowStockProducts.isNotEmpty,
                    onPressed: () => appState.connected
                        ? openNotifications(context, appState)
                        : ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          appState.lowStockProducts.isEmpty
                              ? tr('No new notifications.')
                              : plural(appState.lowStockProducts.length, '{n} product is running low.', '{n} products are running low.'),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Semantics(
                      container: true,
                      label:
                          '${tr('Profit this month so far, {amount}.', {'amount': Fmt.spokenRs(current)})} '
                          '${change == null ? '' : change >= 0 ? tr('{pct} percent more than this time last month.', {'pct': change.abs().toStringAsFixed(1)}) : tr('{pct} percent less than this time last month.', {'pct': change.abs().toStringAsFixed(1)})}'
                          '${uncosted ? ' ${tr('Some products have no cost price, so it may be lower.')}' : ''}',
                      excludeSemantics: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('Profit this month'),
                            style: TextStyle(
                              color: white78,
                              fontSize: BizType.readable,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            Fmt.rs(current),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 31,
                              fontWeight: BizType.bold,
                              letterSpacing: -0.6,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              const BizIcon(
                                BizIcons.insights,
                                size: 16,
                                color: Color(0xFFC3EBD0),
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  change == null
                                      ? tr('First month of records')
                                      : change >= 0
                                      ? tr('{pct}% more than this time last month', {'pct': L.digits(change.abs().toStringAsFixed(1))})
                                      : tr('{pct}% less than this time last month', {'pct': L.digits(change.abs().toStringAsFixed(1))}),
                                  style: const TextStyle(
                                    color: Color(0xFFC3EBD0),
                                    fontSize: BizType.readable,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (uncosted) ...[
                            const SizedBox(height: 4),
                            Text(
                              tr('Add cost prices for a true figure'),
                              style: TextStyle(color: white78, fontSize: 13),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  ExcludeSemantics(
                    child: SizedBox(
                      height: 65,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < months.length; i++) ...[
                            if (i > 0) const SizedBox(width: 5),
                            Container(
                              width: 8,
                              height: (62 * months[i].totals.profit / maxProfit)
                                  .clamp(8, 62)
                                  .toDouble(),
                              decoration: BoxDecoration(
                                color: i == months.length - 1
                                    ? p.yellow
                                    : (p.highContrast
                                          ? Colors.white
                                          : Colors.white.withValues(
                                              alpha: 0.3,
                                            )),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(5),
                                  bottom: Radius.circular(2),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricGrid extends StatelessWidget {
  const _MetricGrid({required this.cards, required this.oneColumn});

  final List<_MetricCard> cards;
  final bool oneColumn;

  @override
  Widget build(BuildContext context) {
    if (oneColumn) {
      return Column(
        children: [
          for (final c in cards)
            Padding(padding: const EdgeInsets.only(bottom: 10), child: c),
        ],
      );
    }
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: cards[0]),
              const SizedBox(width: 10),
              Expanded(child: cards[1]),
            ],
          ),
        ),
        const SizedBox(height: 10),
        cards[2],
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.tint,
    required this.label,
    required this.value,
    required this.note,
    this.positive,
    this.wide = false,
  });

  final BizIcons icon;
  final (Color, Color) tint;
  final String label;
  final String value;
  final String note;
  final bool? positive;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tile = IconTile(icon: icon, background: tint.$1, foreground: tint.$2);
    final noteStyle = TextStyle(
      fontSize: BizType.readable,
      color: positive == null ? p.muted : (positive! ? p.success : p.error),
      fontWeight: positive == null ? FontWeight.w400 : BizType.bold,
    );
    final labelText = Text(
      label,
      style: TextStyle(color: p.muted, fontSize: BizType.readable),
    );
    final valueText = Text(
      value,
      style: TextStyle(fontSize: 19, fontWeight: BizType.bold, color: p.text),
    );
    return BizCard(
      shadow: true,
      child: Semantics(
        container: true,
        label: tr('{label}, {value}, {note}', {'label': label, 'value': value, 'note': note}),
        excludeSemantics: true,
        child: wide
            ? ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 62),
                child: Row(
                  children: [
                    tile,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [labelText, valueText],
                      ),
                    ),
                    Text(note, style: noteStyle),
                  ],
                ),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 106),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tile,
                    const SizedBox(height: 12),
                    labelText,
                    const SizedBox(height: 2),
                    valueText,
                    const SizedBox(height: 4),
                    Text(note, style: noteStyle),
                  ],
                ),
              ),
      ),
    );
  }
}

class _AssistantBanner extends StatelessWidget {
  const _AssistantBanner({required this.simple, required this.onTap});

  final bool simple;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label:
          '${tr('BizAble AI Assistant.')} ${simple ? tr('Get help') : tr('What can I help you with?')}',
      excludeSemantics: true,
      child: BizCard(
        onTap: onTap,
        color: p.teal,
        borderColor: Colors.transparent,
        radius: 18,
        padding: const EdgeInsets.all(15),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 66),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.15),
                  ),
                ),
                child: const Center(
                  child: BizIcon(BizIcons.spark, size: 28, color: Colors.white),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('BIZABLE AI ASSISTANT'),
                      style: TextStyle(
                        color: Color(0xFFBFE2E4),
                        fontSize: BizType.readable,
                        fontWeight: BizType.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      simple ? tr('Get help') : tr('What can I help you with?'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: BizType.bold,
                      ),
                    ),
                    if (!simple) ...[
                      const SizedBox(height: 3),
                      Text(
                        tr('Speak or type in नेपाली or English'),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: BizType.readable,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: p.yellow,
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: BizIcon(BizIcons.mic, color: Color(0xFF172B3A)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Future<void> record(TransactionType type) async {
      final draft = await showTransactionForm(context, appState: appState, type: type);
      if (draft == null || !context.mounted) return;
      await saveRecord(context, appState, draft);
    }

    void needsGoogle(VoidCallback go) {
      if (appState.canInvoice) return go();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Bills for customers need a Google account.')),
          persist: false,
          action: SnackBarAction(label: tr('Profile'), onPressed: () => appState.selectTab(MainTab.profile)),
        ),
      );
    }

    final actions = [
      (BizIcons.plus, tr('Add sale'), () => record(TransactionType.sale)),
      (BizIcons.minus, tr('Add purchase or expense'), () => record(TransactionType.expense)),
      (
        BizIcons.transactions,
        tr('Cash sale bill'),
        () => needsGoogle(() => openNewSaleBill(context, appState, cashSale: true)),
      ),
      (
        BizIcons.edit,
        tr('New invoice'),
        () => needsGoogle(() => openNewSaleBill(context, appState, cashSale: false)),
      ),
    ];
    Widget tile((BizIcons, String, VoidCallback) a) => BizCard(
      shadow: true,
      radius: BizRadius.sm,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      onTap: a.$3,
      child: Semantics(
        button: true,
        label: a.$2,
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconTile(
                icon: a.$1,
                background: p.tealLight,
                foreground: p.teal,
                size: 36,
              ),
              const SizedBox(height: 6),
              Text(
                a.$2,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: BizType.semibold,
                  fontSize: BizType.readable,
                  color: p.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (appState.simple) {
      return Column(
        children: [
          for (final a in actions)
            Padding(padding: const EdgeInsets.only(bottom: 6), child: tile(a)),
        ],
      );
    }
    return Column(
      children: [
        for (var i = 0; i < actions.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: tile(actions[i])),
                  const SizedBox(width: 6),
                  Expanded(child: tile(actions[i + 1])),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.product, required this.onOrder});

  final Product product;
  final VoidCallback onOrder;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizCard(
      color: p.yellowLight,
      borderColor: const Color(0xFFEEDB9E),
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          IconTile(
            icon: BizIcons.box,
            background: productTint(product.visual),
            foreground: p.teal,
            size: 48,
            radius: 12,
          ),
          const SizedBox(width: 12),
          Expanded(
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
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: tr('Only {stock} left', {'stock': product.stockLabel}),
                        style: TextStyle(
                          color: p.yellowText,
                          fontWeight: BizType.bold,
                        ),
                      ),
                      TextSpan(
                        text: product.onOrder != null
                            ? ' · ${tr('{amount} ordered', {'amount': product.amountLabel(product.onOrder!)})}'
                            : ' · ${tr('Low stock')}',
                      ),
                    ],
                  ),
                  style: TextStyle(color: p.muted, fontSize: BizType.readable),
                ),
              ],
            ),
          ),
          BizButton(
            label: tr('Order'),
            style: BizButtonStyle.small,
            semanticLabel: tr('Order more {name} from a dealer', {'name': product.name}),
            onPressed: onOrder,
          ),
        ],
      ),
    );
  }
}
