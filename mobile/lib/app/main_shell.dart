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

class MainShell extends StatelessWidget {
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

  static const _items = <MainTab, FloatingNavItem>{
    MainTab.home: FloatingNavItem('Home', BizIcons.home),
    MainTab.transactions: FloatingNavItem('Sales & Purchases', BizIcons.transactions),
    MainTab.inventory: FloatingNavItem('Inventory', BizIcons.box),
    MainTab.assistant: FloatingNavItem('Assistant', BizIcons.spark),
    MainTab.profile: FloatingNavItem('Profile', BizIcons.profile),
  };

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
    const tabs = order;
    return BizScaffold(
      appState: appState,
      summary: _summary(),
      accessibilityButton: appState.tab == MainTab.home,
      background: appState.tab == MainTab.assistant
          ? const Color(0xFFF5F8F9)
          : null,
      bottomNavigationBar: FloatingNavBar(
        items: [for (final tab in tabs) _items[tab]!],
        selectedIndex: tabs.indexOf(appState.tab),
        featuredIndex: tabs.indexOf(MainTab.assistant),
        onSelected: (index) => appState.selectTab(tabs[index]),
      ),
      body: switch (appState.tab) {
        MainTab.home => HomeScreen(appState: appState),
        MainTab.transactions => TransactionsScreen(appState: appState),
        MainTab.inventory => InventoryScreen(appState: appState),
        MainTab.assistant => AssistantScreen(appState: appState),
        MainTab.profile => ProfileScreen(appState: appState),
      },
    );
  }
}
