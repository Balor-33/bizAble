import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../ui/biz_icon.dart';
import '../../ui/widgets.dart';
import '../../l10n/l10n.dart';

class AccessibilityScreen extends StatelessWidget {
  const AccessibilityScreen({super.key, required this.appState});

  final AppState appState;

  static const _rates = [(0.75, 'Slow'), (1.0, 'Normal'), (1.25, 'Fast')]; // shown through tr()

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final p = context.palette;
        return BizScaffold(
          appState: appState,
          summary:
              tr('Accessibility settings. Current setup: {presetSummary}. Text size {textSize} percent.', {'presetSummary': appState.presetSummary, 'textSize': appState.textSize}),
          body: Column(
            children: [
              PageHeader(
                title: tr('Accessibility'),
                subtitle: tr('Customize BizAble for you'),
                onBack: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    BizSpacing.page,
                    BizSpacing.page,
                    BizSpacing.page,
                    scrollBottomPadding(context),
                  ),
                  children: [
                    BizCard(
                      color: p.teal,
                      borderColor: Colors.transparent,
                      radius: 17,
                      padding: const EdgeInsets.all(15),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          IconTile(
                            icon: BizIcons.accessibility,
                            background: Colors.white.withValues(alpha: 0.12),
                            foreground: Colors.white,
                            size: 44,
                            iconSize: 28,
                            radius: 13,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr('Your needs can change'),
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                  ),
                                ),
                                SizedBox(height: 5),
                                Text(
                                  tr('Combine the optional presets below. Changes apply immediately.'),
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: BizType.readable,
                                    height: 1.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    GroupLabel(tr('Quick presets')),
                    PresetOptions(appState: appState),
                    GroupLabel(tr('Display & reading')),
                    BizCard(
                      padding: const EdgeInsets.all(15),
                      child: Semantics(
                        container: true,
                        label: tr('Text size preview'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Eyebrow(tr('Text size preview')),
                            const SizedBox(height: 10),
                            Text(
                              tr('The quick brown fox'),
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: BizType.bold,
                                color: p.text,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              tr('Clear text helps everyone run their business with confidence.'),
                              style: TextStyle(
                                color: p.muted,
                                fontSize: BizType.readable,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    GroupedList(
                      children: [
                        TextSizeRow(appState: appState),
                        ...settingToggles(appState),
                      ],
                    ),
                    GroupLabel(tr('Voice assistance')),
                    BizCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  tr('Speech rate'),
                                  style: TextStyle(
                                    fontWeight: BizType.semibold,
                                    fontSize: BizType.body,
                                    color: p.text,
                                  ),
                                ),
                              ),
                              DropdownButtonHideUnderline(
                                child: Container(
                                  constraints: const BoxConstraints(
                                    minHeight: 44,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    border: Border.all(color: p.border),
                                    borderRadius: BorderRadius.circular(
                                      BizRadius.sm,
                                    ),
                                  ),
                                  child: DropdownButton<double>(
                                    value: appState.speechRate,
                                    items: [
                                      for (final (rate, label) in _rates)
                                        DropdownMenuItem(
                                          value: rate,
                                          child: Text(tr(label)),
                                        ),
                                    ],
                                    onChanged: (rate) {
                                      if (rate != null) {
                                        appState.setSpeechRate(rate);
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          BizButton(
                            label: tr('Preview voice'),
                            icon: BizIcons.speaker,
                            style: BizButtonStyle.secondary,
                            expand: true,
                            onPressed: () => appState.speak(
                              tr('This is the BizAble voice preview. You can change the speaking speed anytime.'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 21, bottom: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: _InlineGroupLabel(tr('Accessibility review')),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: p.successLight,
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: Text(
                              tr('Target: WCAG 2.2 AA'),
                              style: TextStyle(
                                color: p.success,
                                fontWeight: BizType.heavy,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _AuditGrid(oneColumn: appState.largeText),
                    const SizedBox(height: 14),
                    const _Annotations(),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _InlineGroupLabel extends StatelessWidget {
  const _InlineGroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: context.palette.muted,
        fontSize: BizType.readable,
        fontWeight: BizType.heavy,
        letterSpacing: 1,
      ),
    ),
  );
}

class _AuditGrid extends StatelessWidget {
  const _AuditGrid({required this.oneColumn});

  final bool oneColumn;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget card(
      Widget icon,
      String title,
      String body, {
      bool focusRing = false,
    }) => BizCard(
      radius: 14,
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.tealLight,
              borderRadius: BorderRadius.circular(10),
              border: focusRing ? Border.all(color: p.yellow, width: 3) : null,
            ),
            child: icon,
          ),
          const SizedBox(height: 9),
          Text(
            title,
            style: TextStyle(
              fontWeight: BizType.bold,
              fontSize: BizType.readable,
              color: p.text,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            body,
            style: TextStyle(color: p.muted, fontSize: BizType.readable),
          ),
        ],
      ),
    );
    final cards = [
      card(
        BizIcon(BizIcons.eye, color: p.teal),
        tr('Contrast'),
        tr('Check text and controls in both color modes.'),
      ),
      card(
        BizIcon(BizIcons.check, color: p.teal),
        tr('Touch targets'),
        tr('Check tap areas, including icon buttons.'),
      ),
      card(
        Text(
          tr('Aa'),
          style: TextStyle(color: p.teal, fontWeight: BizType.heavy),
        ),
        tr('Typography'),
        tr('Check legibility at larger text sizes.'),
      ),
      card(
        BizIcon(BizIcons.arrow, color: p.teal),
        tr('Focus states'),
        tr('Check that keyboard focus stays visible.'),
        focusRing: true,
      ),
    ];
    if (oneColumn) {
      return Column(
        children: [
          for (final c in cards)
            Padding(padding: const EdgeInsets.only(bottom: 9), child: c),
        ],
      );
    }
    return Column(
      children: [
        for (var i = 0; i < cards.length; i += 2)
          Padding(
            padding: EdgeInsets.only(bottom: 9),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: cards[i]),
                  SizedBox(width: 9),
                  Expanded(child: cards[i + 1]),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Annotations extends StatelessWidget {
  const _Annotations();

  static final _notes = [
    (
      tr('Logical reading order'),
      tr('Header, primary content, actions, then navigation.'),
    ),
    (
      tr('Descriptive controls'),
      tr('Every icon button includes a spoken action label.'),
    ),
    (
      tr('Live status updates'),
      tr('Listening, processing, errors, and confirmations are announced.'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizCard(
      color: p.teal,
      borderColor: Colors.transparent,
      radius: 17,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const BizIcon(BizIcons.speaker, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    tr('Screen-reader annotations'),
                    style: TextStyle(color: Colors.white, fontSize: 15),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final (i, (title, body)) in _notes.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.13)),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 25,
                    height: 25,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '0${i + 1}',
                      style: TextStyle(
                        color: p.yellow,
                        fontWeight: BizType.heavy,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: BizType.bold,
                            fontSize: BizType.readable,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          body,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: BizType.readable,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
