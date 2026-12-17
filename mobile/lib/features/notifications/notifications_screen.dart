import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../data/api/api_client.dart';
import '../../domain/invoice.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';
import '../bills/bills_screen.dart';
import '../invoices/invoices_screen.dart';
import '../../l10n/l10n.dart';

Future<void> openNotifications(BuildContext context, AppState appState) {
  appState.speech.stop();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => NotificationsScreen(appState: appState)),
  );
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification>? _items;
  String? _error;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = app.backend!.invoices;
    try {
      final result = await api.notifications();
      if (!mounted) return;
      setState(() {
        _items = result.items;
        _error = null;
      });
      if (result.unread > 0) {
        await api.markAllRead();
        app.markNotificationsSeen();
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _open(AppNotification n) {
    final id = n.invoiceId;
    if (n.type.startsWith('bill_')) {
      openBills(context, app, billId: id);
    } else if (n.type == 'invoice_paid' && app.canInvoice) {
      openInvoices(context, app);
    } else if (n.type == 'low_stock') {
      Navigator.of(context).pop();
      app.selectTab(MainTab.inventory);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = _items;
    return BizScaffold(
      appState: app,
      summary: '${tr('Notifications.')} ${items == null ? tr('Loading.') : tr('{n} shown.', {'n': items.length})}',
      body: Column(
        children: [
          PageHeader(title: tr('Notifications'), onBack: () => Navigator.of(context).pop()),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  BizSpacing.page,
                  BizSpacing.page,
                  BizSpacing.page,
                  scrollBottomPadding(context),
                ),
                children: [
                  if (_error != null)
                    Text(_error!, style: TextStyle(color: p.error, fontSize: BizType.body))
                  else if (items == null)
                    const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        tr('No notifications yet.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.muted, fontSize: BizType.body),
                      ),
                    )
                  else
                    for (final n in items) ...[
                      BizCard(
                        color: n.read ? null : p.selectedSurface,
                        onTap: () => _open(n),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            IconTile(
                              icon: switch (n.type) {
                                'low_stock' => BizIcons.box,
                                'invoice_paid' || 'bill_paid' => BizIcons.check,
                                _ => BizIcons.bell,
                              },
                              background: n.type == 'low_stock' ? p.yellowLight : p.tealLight,
                              foreground: n.type == 'low_stock' ? p.yellowText : p.teal,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    n.title,
                                    style: TextStyle(
                                      fontWeight: BizType.bold,
                                      fontSize: BizType.body,
                                      color: p.text,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(n.body, style: TextStyle(color: p.text, fontSize: BizType.readable)),
                                  const SizedBox(height: 4),
                                  Text(
                                    tr('{v1} · {v2}', {'v1': Fmt.dayLabel(n.createdAt.toLocal(), DateTime.now()), 'v2': Fmt.time(n.createdAt.toLocal())}),
                                    style: TextStyle(color: p.muted, fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
