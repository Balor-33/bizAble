import 'package:material_ui/material_ui.dart';

import '../../app/biz_able_theme.dart';
import '../../data/api/shop_api.dart';
import '../../l10n/l10n.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';

/// Where the advice came from, said plainly.
String adviceSource(InsightReport r) => switch ((r.source, r.note)) {
  ('ai', _) => tr('Written by AI ({model}) from your shop’s totals. No customer names are sent. Check before acting.',
      {'model': r.model ?? 'Qwen'}),
  (_, 'demo') => tr('Sample advice from the demo shop’s figures. The real app asks an AI model.'),
  (_, 'limit') => tr('From BizAble’s own checks: today’s AI advice is used up. Try again tomorrow.'),
  (_, 'unavailable') => tr('From BizAble’s own checks: AI advice is not available right now.'),
  (_, 'off') => tr('From BizAble’s own checks: AI advice is not switched on for this server.'),
  _ => tr('From BizAble’s own checks.'),
};

String _health(String h) => switch (h) {
  'good' => tr('Doing well'),
  'act' => tr('Needs action'),
  _ => tr('Keep an eye on it'),
};

BizIcons _icon(String kind) => switch (kind) {
  'stock' => BizIcons.box,
  'pricing' => BizIcons.chart,
  'cost' => BizIcons.minus,
  'cash' => BizIcons.arrowIn,
  'customers' => BizIcons.profile,
  _ => BizIcons.spark,
};

/// The advice: how the shop is doing, then each piece of advice with what to do and what it
/// could bring, then (unless [compact]) the exact figures behind it.
class AdviceView extends StatelessWidget {
  const AdviceView({super.key, required this.report, this.compact = false, this.onReadAloud});

  final InsightReport report;

  /// The summary and the first three only (the Assistant).
  final bool compact;
  final VoidCallback? onReadAloud;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final healthColor = switch (report.health) { 'good' => p.teal, 'act' => p.error, _ => const Color(0xFF8A5A00) };
    final items = compact ? report.insights.take(3).toList() : report.insights;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BizCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Wraps in a narrow chat bubble or with large text.
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: healthColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _health(report.health),
                      style: TextStyle(color: healthColor, fontWeight: BizType.bold, fontSize: BizType.readable),
                    ),
                  ),
                  if (onReadAloud != null)
                    BizTextButton(label: tr('Read aloud'), icon: BizIcons.speaker, onPressed: onReadAloud!),
                ],
              ),
              const SizedBox(height: 8),
              Text(report.summary, style: TextStyle(color: p.text, fontSize: BizType.body, height: 1.4)),
            ],
          ),
        ),
        for (final (i, item) in items.indexed) ...[
          const SizedBox(height: 8),
          _InsightCard(index: i + 1, insight: item),
        ],
        if (!compact && report.facts.isNotEmpty) ...[
          const SizedBox(height: 14),
          Semantics(
            header: true,
            child: Text(
              tr('The figures behind it'),
              style: TextStyle(color: p.text, fontWeight: BizType.heavy, fontSize: 16),
            ),
          ),
          const SizedBox(height: 6),
          BizCard(
            child: Column(
              children: [
                for (final (i, f) in report.facts.indexed) ...[
                  if (i > 0) Divider(height: 18, color: p.border),
                  _FactRow(fact: f),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(adviceSource(report), style: TextStyle(color: p.muted, fontSize: BizType.readable)),
      ],
    );
  }
}

class _InsightCard extends StatelessWidget {
  const _InsightCard({required this.index, required this.insight});

  final int index;
  final Insight insight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget part(String label, String text) => text.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$label ', style: TextStyle(color: p.teal, fontWeight: BizType.bold)),
                TextSpan(text: text),
              ]),
              style: TextStyle(color: p.text, fontSize: BizType.readable, height: 1.4),
            ),
          );
    return Semantics(
      container: true,
      label: [
        tr('Advice {n}: {title}.', {'n': '$index', 'title': insight.title}),
        insight.detail,
        if (insight.action.isNotEmpty) tr('What to do: {text}', {'text': insight.action}),
        if (insight.impact.isNotEmpty) tr('What it could bring: {text}', {'text': insight.impact}),
      ].join(' '),
      excludeSemantics: true,
      child: BizCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: p.tealLight, borderRadius: BorderRadius.circular(10)),
              child: Center(child: BizIcon(_icon(insight.kind), color: p.teal, size: 18)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(insight.title, style: TextStyle(color: p.text, fontWeight: BizType.heavy, fontSize: 16)),
                  if (insight.detail.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(insight.detail,
                          style: TextStyle(color: p.muted, fontSize: BizType.readable, height: 1.4)),
                    ),
                  part(tr('What to do:'), insight.action),
                  part(tr('What it could bring:'), insight.impact),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({required this.fact});

  final InsightFact fact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: '${fact.label}: ${fact.value}. ${fact.note}',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(fact.label, style: TextStyle(color: p.text, fontWeight: BizType.bold)),
                if (fact.note.isNotEmpty)
                  Text(fact.note, style: TextStyle(color: p.muted, fontSize: BizType.readable)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            flex: 3,
            child: Text(
              fact.value,
              textAlign: TextAlign.right,
              style: TextStyle(color: p.text, fontWeight: BizType.heavy),
            ),
          ),
        ],
      ),
    );
  }
}
