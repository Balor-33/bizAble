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

class MainShell extends StatelessWidget {
  const MainShell({super.key, required this.appState});

  final AppState appState;

  static const _items = <MainTab, FloatingNavItem>{
    MainTab.home: FloatingNavItem('Home', BizIcons.home),
    MainTab.transactions: FloatingNavItem(
      'Transactions',
      BizIcons.transactions,
    ),
    MainTab.inventory: FloatingNavItem('Inventory', BizIcons.box),
    MainTab.assistant: FloatingNavItem('Assistant', BizIcons.spark),
    MainTab.profile: FloatingNavItem('Profile', BizIcons.profile),
  };

  String _summary() {
    final low = appState.lowStockProducts;
    return switch (appState.tab) {
      MainTab.home => 'Dashboard. Review your profit, see stock alerts, or choose a quick action.',
      MainTab.transactions => 'Transactions. Review your weekly net income and recent sales and expenses.',
      MainTab.inventory =>
        low.isEmpty
            ? 'Inventory. All products are in stock.'
            : 'Inventory. ${low.length} products are running low: '
                  '${low.map((p) => p.name).join(' and ')}.',
      MainTab.assistant => 'BizAble Assistant. Try a sample sale, or use the speaker button to hear the latest reply.',
      MainTab.profile => 'Profile. Open accessibility settings or find marketing and business insights.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final tabs = MainTab.values;
    return BizScaffold(
      appState: appState,
      summary: _summary(),
      background: appState.tab == MainTab.assistant
          ? const Color(0xFFF5F8F9)
          : null,
      bottomNavigationBar: FloatingNavBar(
        items: [for (final tab in tabs) _items[tab]!],
        selectedIndex: tabs.indexOf(appState.tab),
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
