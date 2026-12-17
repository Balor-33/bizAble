import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/format.dart';
import '../../domain/business_transaction.dart';
import '../../ui/biz_icon.dart';
import '../../ui/feedback.dart';
import '../../ui/widgets.dart';
import '../../l10n/l10n.dart';

/// Under the page header: says when the app is offline and how many records
/// wait on the phone, and opens them.
class OfflineBar extends StatelessWidget {
  const OfflineBar({super.key, required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final waiting = appState.pendingRecords.length;
    final attention = appState.needsAttentionCount;
    if (!appState.offline && waiting == 0) return const SizedBox.shrink();
    final copy = appState.offlineCopyTime;
    final text = attention > 0
        ? plural(attention, '{n} record needs your attention', '{n} records need your attention')
        : [
            if (appState.offline) tr('Offline'),
            if (copy != null) tr('showing what was saved {when}', {'when': Fmt.when(copy)}),
            if (waiting > 0) tr('{n} waiting to send', {'n': waiting}) else tr('new sales are kept on this phone'),
          ].join(' · ');
    final (bg, fg) = attention > 0 ? (p.errorLight, p.error) : (p.yellowLight, p.yellowText);
    return Material(
      color: bg,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(text, style: TextStyle(color: fg, fontSize: BizType.readable, fontWeight: BizType.bold)),
                ),
              ),
              if (waiting > 0)
                BizTextButton(label: tr('View'), color: fg, onPressed: () => openPending(context, appState))
              else
                BizTextButton(label: tr('Try again'), color: fg, onPressed: appState.trySync),
            ],
          ),
        ),
      ),
    );
  }
}

/// The records waiting on the phone, with what can be done about each.
Future<void> openPending(BuildContext context, AppState appState) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
  constraints: const BoxConstraints(maxWidth: 480),
  builder: (_) => ListenableBuilder(listenable: appState, builder: (context, _) => _PendingSheet(appState: appState)),
);

class _PendingSheet extends StatelessWidget {
  const _PendingSheet({required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final records = appState.pendingRecords;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(tr('Waiting to send'), style: TextStyle(fontSize: 22, color: p.text)),
              ),
            ),
            BizIconButton(icon: BizIcons.close, label: tr('Close'), onPressed: () => Navigator.of(context).pop()),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          records.isEmpty
              ? tr('Everything is sent.')
              : tr('These were saved on this phone without a connection. They are sent by themselves '
                    'when the connection is back.'),
          style: TextStyle(color: p.muted, fontSize: BizType.readable),
        ),
        const SizedBox(height: 14),
        for (final t in records) ...[_PendingCard(appState: appState, record: t), const SizedBox(height: 10)],
        if (records.any((t) => !t.pending!.needsAttention))
          BizButton(
            label: tr('Send now'),
            icon: BizIcons.check,
            expand: true,
            onPressed: () => attempt(context, appState.trySync),
          ),
      ],
    );
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.appState, required this.record});

  final AppState appState;
  final BusinessTransaction record;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final info = record.pending!;
    final isSale = record.type == TransactionType.sale;
    final outOfStock = info.problemCode == 'insufficient_stock';
    return BizCard(
      borderColor: info.needsAttention ? p.error : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(record.description, style: TextStyle(color: p.text, fontWeight: BizType.bold)),
              ),
              Text(
                '${isSale ? '' : '− '}${Fmt.rs(record.amount)}',
                style: TextStyle(color: isSale ? p.success : p.text, fontWeight: BizType.bold),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${isSale ? tr('Sale') : tr('Purchase or expense')} · ${Fmt.when(record.occurredAt)}',
            style: TextStyle(color: p.muted, fontSize: BizType.readable),
          ),
          if (info.problem != null) ...[
            const SizedBox(height: 8),
            Text(info.problem!, style: TextStyle(color: p.error, fontSize: BizType.readable)),
            if (outOfStock) ...[
              const SizedBox(height: 4),
              Text(
                tr('If the goods really went, record it anyway: the stock count goes below zero, and you can correct it in Inventory.'),
                style: TextStyle(color: p.muted, fontSize: BizType.readable),
              ),
            ],
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (info.needsAttention && outOfStock && isSale)
                BizButton(
                  label: tr('Record anyway'),
                  style: BizButtonStyle.small,
                  onPressed: () => attempt(
                    context,
                    () => appState.retryPending(record, anyway: true),
                    done: tr('{description} saved.', {'description': record.description}),
                  ),
                ),
              if (info.needsAttention)
                BizButton(
                  label: tr('Try again'),
                  style: BizButtonStyle.small,
                  onPressed: () => attempt(
                    context,
                    () => appState.retryPending(record),
                    done: tr('{description} saved.', {'description': record.description}),
                  ),
                ),
              BizButton(
                label: tr('Remove'),
                style: BizButtonStyle.danger,
                onPressed: () async {
                  final sure = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(tr('Remove this record?')),
                      content: Text(tr('{description} was never sent. It will be removed from this phone.', {'description': record.description})),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Keep'))),
                        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Remove'))),
                      ],
                    ),
                  );
                  if (sure == true) await appState.discardPending(record);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
