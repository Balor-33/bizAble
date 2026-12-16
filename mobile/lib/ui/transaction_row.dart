import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/format.dart';
import '../domain/business_transaction.dart';
import 'biz_icon.dart';
import 'widgets.dart';

/// One sale or expense: arrow badge, description, "Sale · 10:42 AM" and
/// the signed amount (`.transaction-list article`).
class TransactionRow extends StatelessWidget {
  const TransactionRow({super.key, required this.transaction});

  final BusinessTransaction transaction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = transaction;
    final isSale = t.type == TransactionType.sale;
    // A refund is a minus sale (money out) or a minus expense (money back in).
    final refund = t.amount < 0;
    final moneyIn = isSale != refund;
    final kind = isSale && !refund ? 'Sale' : t.category;
    final subtitle = '$kind · ${Fmt.time(t.occurredAt)}';
    return Semantics(
      container: true,
      label:
          '${t.description}. $subtitle. ${moneyIn ? 'Received' : 'Spent'} '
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
  }
}
