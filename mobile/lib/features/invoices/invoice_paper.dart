import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/biz_able_theme.dart';
import '../../app/format.dart';
import '../../domain/invoice.dart';
import '../../l10n/l10n.dart';

/// An invoice laid out like the printed bill a shop hands over: the shop at the top, the
/// number and date, who it is for, a table of items, the totals, the amount in words, a
/// PAID or UNPAID stamp and a line to sign "For" the shop.
///
/// A screen reader hears one summary of the whole bill first, then each item as a sentence.
class InvoicePaper extends StatelessWidget {
  const InvoicePaper({super.key, required this.invoice, required this.shopName, required this.shopLocation});

  final Invoice invoice;
  final String shopName;
  final String shopLocation;

  static const _ink = Color(0xFF1F2A33);
  static const _rule = Color(0xFFD5DDE2);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final i = invoice;
    final paid = i.status == 'paid';
    final owed = i.totalPaisa - i.returnedPaisa;
    final method = switch (i.paymentMethod) {
      'esewa' => 'eSewa',
      'cash' => tr('Cash'),
      _ => null,
    };
    final (stamp, stampColor) = switch (i.status) {
      'paid' => (tr('PAID'), p.success),
      'unpaid' when i.isOverdue => (tr('OVERDUE'), p.error),
      'unpaid' => (tr('UNPAID'), p.yellowText),
      'cancelled' => (tr('CANCELLED'), p.muted),
      'returned' => (tr('RETURNED'), p.muted),
      _ => (tr('DRAFT'), p.muted),
    };
    final statusWord = switch (i.status) {
      'paid' => tr('paid'),
      'unpaid' when i.isOverdue => tr('overdue'),
      'unpaid' when i.isPartPaid => tr('part paid'),
      'unpaid' => tr('unpaid'),
      'cancelled' => tr('cancelled'),
      'returned' => tr('returned'),
      _ => tr('draft'),
    };

    const label = TextStyle(color: Color(0xFF5B6B77), fontSize: 13);
    const value = TextStyle(color: _ink, fontSize: BizType.readable, fontWeight: BizType.semibold);

    // Each label is read with its value ("No. INV-0002"), in the order they appear.
    Widget field(String name, String text, {TextAlign align = TextAlign.start}) => MergeSemantics(
      child: Column(
        crossAxisAlignment: align == TextAlign.end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(name, style: label),
          const SizedBox(height: 1),
          Text(text, style: value, textAlign: align),
        ],
      ),
    );

    Widget total(String name, String amount, {bool strong = false}) => MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                name,
                textAlign: TextAlign.right,
                style: strong
                    ? value.copyWith(fontWeight: BizType.heavy)
                    : label.copyWith(fontSize: BizType.readable),
              ),
            ),
            const SizedBox(width: 14),
            Text(amount, style: strong ? value.copyWith(fontWeight: BizType.heavy, fontSize: 17) : value),
          ],
        ),
      ),
    );

    final totals = <Widget>[
      if (i.discountPaisa > 0) ...[
        total(tr('Subtotal'), Fmt.paisa(i.subtotalPaisa)),
        total(
          i.discount?.type == 'percent'
              ? tr('Discount ({pct}%)', {'pct': Fmt.qty(i.discount!.value ?? '0')})
              : tr('Discount'),
          '− ${Fmt.paisa(i.discountPaisa)}',
        ),
      ],
      _DoubleRule(child: total(tr('Total'), Fmt.paisa(i.totalPaisa), strong: true)),
      if (i.returnedPaisa > 0) ...[
        total(tr('Returned'), '− ${Fmt.paisa(i.returnedPaisa)}'),
        if (!i.isPartPaid)
          total(
            i.status == 'unpaid' ? tr('Still to pay') : tr('After returns'),
            Fmt.paisa(owed),
            strong: true,
          ),
      ],
      if (i.isPartPaid) ...[
        total(tr('Paid so far'), '− ${Fmt.paisa(i.paidPaisa)}'),
        total(tr('Still to pay'), Fmt.paisa(i.amountDuePaisa), strong: true),
      ],
    ];

    final summary = tr('{kind} {number} for {name}, total {amount}, {status}.', {
      'kind': paid ? tr('Receipt') : tr('Invoice'),
      'number': i.title,
      'name': i.party.name,
      'amount': Fmt.paisa(owed),
      'status': statusWord,
    });

    // Its own lines for a screen reader, top to bottom, rather than one long run of text.
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: p.highContrast ? p.text : _rule, width: p.highContrast ? 1.5 : 1),
          boxShadow: const [BoxShadow(color: Color(0x14172B3A), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    container: true,
                    header: true,
                    label: summary,
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        Text(
                          shopName,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 19,
                            fontWeight: BizType.heavy,
                            letterSpacing: 0.2,
                          ),
                        ),
                        if (shopLocation.trim().isNotEmpty)
                          Text(shopLocation, textAlign: TextAlign.center, style: label),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                          decoration: BoxDecoration(
                            border: Border.all(color: _ink, width: 1.2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            paid ? tr('RECEIPT') : tr('INVOICE'),
                            style: const TextStyle(
                              color: _ink,
                              fontSize: 13,
                              fontWeight: BizType.heavy,
                              letterSpacing: 2.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 8,
                    spacing: 16,
                    children: [
                      field(tr('No.'), i.title),
                      field(tr('Date'), Fmt.date(i.date.toLocal()), align: TextAlign.end),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Divider(height: 1, color: _rule),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: field(
                          tr('Bill to'),
                          [i.party.name, if (i.party.phone != null) Fmt.phone(i.party.phone!)].join(' · '),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 2,
                        child: Align(
                          alignment: AlignmentDirectional.topEnd,
                          child: field(
                            tr('Payment'),
                            paid
                                ? (method ?? tr('Paid'))
                                : i.status == 'unpaid'
                                ? tr('eSewa or cash, to pay')
                                : '—',
                            align: TextAlign.end,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _ItemTable(invoice: i),
                  const SizedBox(height: 8),
                  ...totals,
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF6F8F9),
                      border: Border.all(color: _rule),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: '${tr('In words')}: ', style: label),
                          TextSpan(text: amountInWords(owed), style: value),
                        ],
                      ),
                    ),
                  ),
                  if (paid && i.paidAt != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      method == null
                          ? tr('Paid on {date}.', {'date': Fmt.date(i.paidAt!.toLocal())})
                          : tr('Paid by {method} on {date}.', {
                              'method': method,
                              'date': Fmt.date(i.paidAt!.toLocal()),
                            }),
                      style: label,
                    ),
                  ],
                  if (i.note != null) ...[
                    const SizedBox(height: 8),
                    Text('${tr('Note')}: ${i.note!}', style: label),
                  ],
                  const SizedBox(height: 28),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 150),
                      child: IntrinsicWidth(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Divider(height: 1, thickness: 1, color: _ink),
                            const SizedBox(height: 4),
                            Text(
                              tr('For: {shop}', {'shop': shopName}),
                              textAlign: TextAlign.center,
                              style: label,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // The stamp, by the signature like an ink stamp, is decoration: the summary above
            // already says paid or unpaid.
            Positioned(
              left: 18,
              bottom: 22,
              child: ExcludeSemantics(
                child: Transform.rotate(
                  angle: -math.pi / 14,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      border: Border.all(color: stampColor.withValues(alpha: 0.75), width: 2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      stamp,
                      style: TextStyle(
                        color: stampColor.withValues(alpha: 0.85),
                        fontSize: 13,
                        fontWeight: BizType.heavy,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A rule above and a double rule below, like the total box on a printed bill.
class _DoubleRule extends StatelessWidget {
  const _DoubleRule({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    const ink = InvoicePaper._ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        const Divider(height: 1, thickness: 1, color: ink),
        child,
        const Divider(height: 1, thickness: 1, color: ink),
        const SizedBox(height: 2),
        const Divider(height: 1, thickness: 1, color: ink),
        const SizedBox(height: 4),
      ],
    );
  }
}

/// S.N., item, quantity, rate and amount. On a phone the quantity and rate go under the
/// item's name, so nothing is squeezed, even with large text.
class _ItemTable extends StatelessWidget {
  const _ItemTable({required this.invoice});

  final Invoice invoice;

  @override
  Widget build(BuildContext context) {
    const ink = InvoicePaper._ink;
    const rule = InvoicePaper._rule;
    const head = TextStyle(color: ink, fontSize: 13, fontWeight: BizType.heavy);
    const cell = TextStyle(color: ink, fontSize: BizType.readable);
    const small = TextStyle(color: Color(0xFF5B6B77), fontSize: 13);

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final wide = constraints.maxWidth >= 420 && scale <= 1.3;
        Widget serial(String text, TextStyle style) => SizedBox(
          width: 30 * math.max(1, scale),
          child: Text(text, style: style),
        );
        Widget right(int flex, String text, TextStyle style) => Expanded(
          flex: flex,
          child: Text(text, textAlign: TextAlign.right, style: style),
        );

        final header = Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: const BoxDecoration(
            color: Color(0xFFEFF4F5),
            border: Border(
              top: BorderSide(color: ink),
              bottom: BorderSide(color: ink),
            ),
          ),
          child: Row(
            children: [
              serial(tr('S.N.'), head),
              Expanded(flex: 5, child: Text(tr('Item'), style: head)),
              if (wide) ...[
                right(2, tr('Qty'), head),
                right(3, tr('Rate'), head),
                right(3, tr('Amount'), head),
              ] else
                Text(tr('Amount'), style: head),
            ],
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(child: header),
            for (final (n, l) in invoice.lines.indexed)
              Semantics(
                container: true,
                label:
                    tr('{n}. {item}, {qty} {unit} at {rate}, {amount}.', {
                      'n': L.digits('${n + 1}'),
                      'item': l.description,
                      'qty': Fmt.qty(l.quantity),
                      'unit': tr(l.unit),
                      'rate': Fmt.paisa(l.ratePaisa),
                      'amount': Fmt.paisa(l.lineTotalPaisa),
                    }) +
                    (l.returnedQuantity == '0'
                        ? ''
                        : ' ${tr('{qty} {unit} returned', {'qty': Fmt.qty(l.returnedQuantity), 'unit': tr(l.unit)})}.'),
                excludeSemantics: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: rule)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      serial(L.digits('${n + 1}'), cell),
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l.description, style: cell.copyWith(fontWeight: BizType.semibold)),
                            if (!wide)
                              Text(
                                '${Fmt.qty(l.quantity)} ${tr(l.unit)} × ${Fmt.paisa(l.ratePaisa)}',
                                style: small,
                              ),
                            if (l.returnedQuantity != '0')
                              Text(
                                tr('{qty} {unit} returned', {
                                  'qty': Fmt.qty(l.returnedQuantity),
                                  'unit': tr(l.unit),
                                }),
                                style: small,
                              ),
                          ],
                        ),
                      ),
                      if (wide) ...[
                        right(2, '${Fmt.qty(l.quantity)} ${tr(l.unit)}', cell),
                        right(3, Fmt.paisa(l.ratePaisa), cell),
                        right(3, Fmt.paisa(l.lineTotalPaisa), cell.copyWith(fontWeight: BizType.semibold)),
                      ] else ...[
                        const SizedBox(width: 10),
                        Text(Fmt.paisa(l.lineTotalPaisa), style: cell.copyWith(fontWeight: BizType.semibold)),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The amount as a bill writes it out: "Rupees one lakh twenty-five thousand only" in English
/// (lakh and crore, as in Nepal), "रुपैयाँ १,२५,०००/- मात्र" in Nepali.
String amountInWords(int paisa) {
  final rupees = paisa.abs() ~/ 100;
  final rest = paisa.abs() % 100;
  if (L.nepali) {
    final paisaPart = rest == 0 ? '' : ' ${L.digits('$rest')} पैसा';
    return 'रुपैयाँ ${Fmt.grouped(rupees)}/-$paisaPart मात्र';
  }
  final words = StringBuffer('Rupees ${numberInWords(rupees)}');
  if (rest > 0) words.write(' and ${numberInWords(rest)} paisa');
  words.write(' only');
  return words.toString();
}

/// 125000 → "one lakh twenty-five thousand".
String numberInWords(int n) {
  if (n == 0) return 'zero';
  const ones = [
    '', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', //
    'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen',
  ];
  const tens = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];
  String upTo99(int v) {
    if (v < 20) return ones[v];
    final t = tens[v ~/ 10];
    return v % 10 == 0 ? t : '$t-${ones[v % 10]}';
  }

  String upTo999(int v) {
    final h = v ~/ 100;
    final r = v % 100;
    return [if (h > 0) '${ones[h]} hundred', if (r > 0) upTo99(r)].join(' ');
  }

  final parts = <String>[];
  final crore = n ~/ 10000000;
  if (crore > 0) parts.add('${numberInWords(crore)} crore');
  final lakh = n % 10000000 ~/ 100000;
  if (lakh > 0) parts.add('${upTo99(lakh)} lakh');
  final thousand = n % 100000 ~/ 1000;
  if (thousand > 0) parts.add('${upTo99(thousand)} thousand');
  final below = n % 1000;
  if (below > 0) parts.add(upTo999(below));
  return parts.join(' ');
}
