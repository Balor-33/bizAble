import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/format.dart';
import '../domain/business_transaction.dart';
import '../domain/product.dart';
import 'biz_icon.dart';
import 'widgets.dart';
import '../l10n/l10n.dart';

/// One sale or expense: arrow badge, description, "Sale · 10:42 AM" and
/// the signed amount (`.transaction-list article`).
class TransactionRow extends StatelessWidget {
  const TransactionRow({super.key, required this.transaction, this.onTap});

  final BusinessTransaction transaction;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = transaction;
    final isSale = t.type == TransactionType.sale;
    // A refund is a minus sale (money out) or a minus expense (money back in).
    final refund = t.amount < 0;
    final moneyIn = isSale != refund;
    final waiting = t.pending == null
        ? ''
        : (t.pending!.needsAttention ? tr(' · Needs attention') : tr(' · Waiting to send'));
    final subtitle = '${recordKind(t)} · ${Fmt.time(t.occurredAt)}'
        '${t.paymentMethod == null ? '' : ' · ${tr(t.paymentMethod!)}'}$waiting';
    final row = Semantics(
      container: true,
      button: onTap != null,
      onTap: onTap,
      label:
          '${t.description}. $subtitle. ${moneyIn ? tr('Received') : tr('Spent')} '
          '${Fmt.spokenRs(t.amount.abs())}.',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              IconTile(
                icon: BizIcons.arrow,
                // The design rotates one arrow: up-right for money in,
                // down-left for money out.
                turns: moneyIn ? -0.125 : 0.375,
                background: moneyIn ? p.successLight : p.errorLight,
                foreground: moneyIn ? p.success : p.error,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.description,
                      style: TextStyle(
                        fontWeight: BizType.bold,
                        fontSize: BizType.readable,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: BizType.readable,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                Fmt.signedRs(t.amount, positive: moneyIn),
                style: TextStyle(
                  color: moneyIn ? p.success : p.error,
                  fontWeight: BizType.bold,
                  fontSize: BizType.readable,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(13), child: row);
  }
}

/// "Sale", "Purchase", "Return" or the expense's category.
String recordKind(BusinessTransaction t) {
  if (t.amount < 0) return tr(t.category);
  if (t.type == TransactionType.sale) return tr('Sale');
  if (t.isPurchase) return tr('Purchase');
  return tr(t.category);
}

/// Shows a record's details. Returns true when the person asks to delete it.
Future<bool?> showRecordDetails(BuildContext context, BusinessTransaction t) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (sheet) {
      final p = sheet.palette;
      final rows = <(String, String)>[
        (tr('Type'), recordKind(t)),
        (tr('When'), '${Fmt.dayLabel(t.occurredAt, DateTime.now())}, ${Fmt.time(t.occurredAt)}'),
        if (t.quantity != null)
          (tr('Quantity'), '${L.digits(qtyText(t.quantity!))}${t.unit == null || t.unit == 'pcs' ? '' : ' ${tr(t.unit!)}'}'),
        if (t.unitPrice != null)
          (t.unit == null || t.unit == 'pcs' ? tr('Price each') : tr('Price per {unit}', {'unit': tr(t.unit!)}), Fmt.rs(t.unitPrice!)),
        (tr('Amount'), Fmt.rs(t.amount.abs())),
        if (t.paymentMethod != null) (tr('Paid by'), tr(t.paymentMethod!)),
      ];
      String? why;
      if (t.invoiceId != null) why = tr('This came from an invoice or bill. Change it there (cancel or return).');
      if (t.source == 'return') why = tr('This is a refund from a return.');
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(t.description, style: TextStyle(fontSize: 20, color: p.text, fontWeight: BizType.bold)),
                  ),
                ),
                BizIconButton(icon: BizIcons.close, label: tr('Close'), onPressed: () => Navigator.of(sheet).pop()),
              ],
            ),
            const SizedBox(height: 8),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(child: Text(label, style: TextStyle(color: p.muted, fontSize: BizType.readable))),
                    Text(value, style: TextStyle(color: p.text, fontSize: BizType.readable, fontWeight: BizType.semibold)),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            if (t.canDelete)
              BizButton(
                label: tr('Delete this record'),
                icon: BizIcons.close,
                style: BizButtonStyle.secondary,
                expand: true,
                onPressed: () => Navigator.of(sheet).pop(true),
              )
            else if (why != null)
              Text(why, style: TextStyle(color: p.muted, fontSize: BizType.readable)),
          ],
        ),
      );
    },
  );
}

/// Asks before deleting, saying what happens to the stock.
Future<bool?> confirmDelete(BuildContext context, BusinessTransaction t) {
  final stock = t.productId == null
      ? ''
      : t.type == TransactionType.sale
          ? tr(' The items go back into stock.')
          : tr(' The items come back out of stock.');
  return showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(tr('Delete this record?')),
      content: Text(tr('{description}, {v2}.{stock}', {'description': t.description, 'v2': Fmt.rs(t.amount.abs()), 'stock': stock})),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: Text(tr('Keep it'))),
        TextButton(onPressed: () => Navigator.of(dialog).pop(true), child: Text(tr('Delete'))),
      ],
    ),
  );
}
