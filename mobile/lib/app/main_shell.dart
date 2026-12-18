import 'package:material_ui/material_ui.dart';

import '../features/assistant/assistant_screen.dart';
import '../features/home/home_screen.dart';
import '../features/inventory/inventory_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/transactions/transactions_screen.dart';
import '../ui/biz_icon.dart';
import 'app_state.dart';
import 'biz_scaffold.dart';
import 'floating_nav_bar.dart';
import '../l10n/l10n.dart';

/// The five main pages. They can be swiped between, and the bar's highlight
/// follows the pages as they move.
class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.appState});

  final AppState appState;

  /// Left to right in the bar; the assistant sits in the middle.
  static const order = [
    MainTab.home,
    MainTab.transactions,
    MainTab.assistant,
    MainTab.inventory,
    MainTab.profile,
  ];

  static const items = <MainTab, FloatingNavItem>{
    MainTab.home: FloatingNavItem('Home', BizIcons.home),
    MainTab.transactions: FloatingNavItem('Sales & Purchases', BizIcons.transactions),
    MainTab.inventory: FloatingNavItem('Inventory', BizIcons.box),
    MainTab.assistant: FloatingNavItem('Assistant', BizIcons.spark),
    MainTab.profile: FloatingNavItem('Profile', BizIcons.profile),
  };

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  static const tabs = MainShell.order;

  AppState get appState => widget.appState;

  late final PageController _pages = PageController(initialPage: tabs.indexOf(appState.tab));
  late final ValueNotifier<double> _position = ValueNotifier(tabs.indexOf(appState.tab).toDouble());

  /// The tab the pages are showing, so a change made elsewhere (Home's "View all") is told
  /// apart from a swipe.
  late MainTab _shown;

  /// True while the pages move to a tab chosen in the bar: the pages passed on the way
  /// don't count as chosen.
  bool _moving = false;

  @override
  void initState() {
    super.initState();
    _shown = appState.tab;
    _pages.addListener(_follow);
    appState.addListener(_tabChanged);
    // An updated app with new speech models, or setup that was cut short: finish it.
    appState.speechInput.prepare();
  }

  @override
  void dispose() {
    appState.removeListener(_tabChanged);
    _pages.removeListener(_follow);
    _pages.dispose();
    _position.dispose();
    super.dispose();
  }

  void _follow() {
    if (_pages.hasClients && _pages.position.haveDimensions) {
      _position.value = _pages.page ?? _position.value;
    }
  }

  void _tabChanged() {
    if (appState.tab == _shown || !mounted) return;
    _shown = appState.tab;
    _goTo(tabs.indexOf(appState.tab));
  }

  Future<void> _goTo(int index) async {
    if (!_pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(index);
      return;
    }
    _moving = true;
    final distance = ((_pages.page ?? index) - index).abs();
    await _pages.animateToPage(
      index,
      duration: Duration(milliseconds: (220 + 60 * distance).round()),
      curve: Curves.easeOutCubic,
    );
    _moving = false;
  }

  void _swiped(int index) {
    if (_moving) return;
    _shown = tabs[index];
    appState.selectTab(tabs[index]);
  }

  String _summary() {
    final low = appState.lowStockProducts;
    return switch (appState.tab) {
      MainTab.home => tr('Dashboard. Review your profit, see stock alerts, or choose a quick action.'),
      MainTab.transactions => tr('Sales and purchases. Review your weekly net income and everything you sold, bought and paid for.'),
      MainTab.inventory =>
        low.isEmpty
            ? tr('Inventory. All products are in stock.')
            : tr(low.length == 1 ? 'Inventory. {n} product is running low: {names}.' : 'Inventory. {n} products are running low: {names}.', {
                'n': low.length,
                'names': low.map((p) => p.name).join(tr(' and ')),
              }),
      MainTab.assistant => tr('BizAble Assistant. Tell it what you sold or bought, or ask about your stock.'),
      MainTab.profile => tr('Profile. Open accessibility settings, business insights, or import and export your data.'),
    };
  }

  @override
  Widget build(BuildContext context) {
    return BizScaffold(
      appState: appState,
      summary: _summary(),
      bottomNavigationBar: FloatingNavBar(
        items: [for (final tab in tabs) MainShell.items[tab]!],
        selectedIndex: tabs.indexOf(appState.tab),
        featuredIndex: tabs.indexOf(MainTab.assistant),
        position: _position,
        onSelected: (index) => appState.selectTab(tabs[index]),
      ),
      body: PageView(
        controller: _pages,
        onPageChanged: _swiped,
        children: [
          for (final tab in tabs)
            switch (tab) {
              MainTab.home => HomeScreen(appState: appState),
              MainTab.transactions => TransactionsScreen(appState: appState),
              MainTab.inventory => InventoryScreen(appState: appState),
              MainTab.assistant => ColoredBox(
                color: const Color(0xFFF5F8F9),
                child: AssistantScreen(appState: appState),
              ),
              MainTab.profile => ProfileScreen(appState: appState),
            },
        ],
      ),
    );
  }
}
