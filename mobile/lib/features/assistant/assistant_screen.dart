import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../domain/business_transaction.dart';
import '../../domain/transaction_draft.dart';
import '../../ui/feedback.dart';
import '../../ui/biz_icon.dart';
import '../../ui/transaction_form_sheet.dart';
import '../../ui/widgets.dart';
import 'demo_entry_interpreter.dart';

enum _DraftStatus { pending, confirmed, cancelled }

sealed class _Turn {}

class _UserTurn extends _Turn {
  _UserTurn(this.text);
  final String text;
}

class _ReplyTurn extends _Turn {
  _ReplyTurn(this.text);
  final String text;
}

class _DraftTurn extends _Turn {
  _DraftTurn(this.draft);
  TransactionDraft draft;
  _DraftStatus status = _DraftStatus.pending;
}

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key, required this.appState});

  final AppState appState;

  /// The design's voice demo transcript (no microphone is used).
  static const sampleTranscript =
      'Aaja 5 ota jhola 800 rupaiya ko dar le beche.';

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _turns = <_Turn>[];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _listening = false;
  bool _processing = false;
  Timer? _timer;

  AppState get app => widget.appState;

  String get _greeting => app.simple
      ? 'How can I help?'
      : 'Namaste ${app.business.firstName}! What would you like help with today?';

  String get _latestReply {
    for (final turn in _turns.reversed) {
      if (turn is _ReplyTurn) return turn.text;
      if (turn is _DraftTurn) return _draftSpeech(turn);
    }
    return _greeting;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final reduce = MediaQuery.disableAnimationsOf(context);
      final target = _scroll.position.maxScrollExtent;
      reduce
          ? _scroll.jumpTo(target)
          : _scroll.animateTo(
              target,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
            );
    });
  }

  void _send(String text) {
    final message = text.trim();
    if (message.isEmpty || _processing) return;
    _input.clear();
    setState(() {
      _listening = false;
      _processing = true;
      _turns.add(_UserTurn(message));
    });
    _scrollToEnd();
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _turns.add(_respond(message));
      });
      final last = _turns.last;
      if (app.voice) {
        app.speak(
          last is _ReplyTurn ? last.text : _draftSpeech(last as _DraftTurn),
        );
      }
      _scrollToEnd();
    });
  }

  _Turn _respond(String message) {
    final draft = ProductAwareInterpreter.interpret(message, app.products);
    if (draft != null) return _DraftTurn(draft);
    final lower = message.toLowerCase();
    final m = app.metrics;
    if (lower.contains('summary') || lower.contains('today')) {
      final t = m.todayTotals;
      return _ReplyTurn(
        'Today you made ${Fmt.rs(t.sales)} from ${t.saleCount} sales and spent '
        '${Fmt.rs(t.expenses)}, so you are ${Fmt.rs(t.profit)} up.',
      );
    }
    if (lower.contains('stock') || lower.contains('inventory')) {
      final low = app.lowStockProducts;
      return _ReplyTurn(
        low.isEmpty
            ? 'All your products are in stock.'
            : 'Running low: ${low.map((p) => '${p.name} (${p.stockLabel} left)').join(', ')}.',
      );
    }
    return _ReplyTurn(
      'I can record sales and expenses for you. Try “Sold 5 Dhaka tote bags '
      'for 800 each” or “Spent 1200 on packaging”.',
    );
  }

  String _draftSpeech(_DraftTurn turn) {
    final d = turn.draft;
    if (turn.status == _DraftStatus.confirmed) {
      return '${d.description} was recorded.';
    }
    if (d.type == TransactionType.sale && d.quantity != null) {
      return 'Please check this sale: ${d.description} at ${d.unitPrice} rupees each, '
          'for a total of ${Fmt.grouped(d.amount)} rupees.';
    }
    return 'Please check this ${d.type == TransactionType.sale ? 'sale' : 'expense'}: '
        '${d.description}, ${Fmt.grouped(d.amount)} rupees.';
  }

  Future<void> _confirm(_DraftTurn turn) async {
    final saved = await attempt(context, () => app.recordDraft(turn.draft));
    if (saved == null || !mounted) return;
    setState(() => turn.status = _DraftStatus.confirmed);
    _scrollToEnd();
  }

  Future<void> _edit(_DraftTurn turn) async {
    final edited = await showTransactionForm(
      context,
      appState: app,
      initial: turn.draft,
      title: 'Edit this record',
      submitLabel: 'Update preview',
    );
    if (edited != null && mounted) setState(() => turn.draft = edited);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final chips = [
      (
        BizIcons.mic,
        'Try a sample sale',
        () => setState(() => _listening = true),
      ),
      if (!app.simple) ...[
        (BizIcons.chart, 'Today’s summary', () => _send('Today’s summary')),
        (BizIcons.box, 'Check stock', () => _send('Check stock')),
      ],
    ];
    return Column(
      children: [
        PageHeader(
          title: 'BizAble Assistant',
          subtitle: 'Prototype · Sample data',
          actions: [
            BizIconButton(
              icon: BizIcons.speaker,
              label: 'Read latest reply aloud',
              onPressed: () => app.speak(_latestReply),
            ),
          ],
        ),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              children: [
                Center(
                  child: Text(
                    'Today',
                    style: TextStyle(
                      color: p.muted,
                      fontSize: BizType.readable,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _AssistantBubble(
                  text: _greeting,
                  onReadAloud: () => app.speak(_greeting),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 44, top: 5, bottom: 18),
                  child: Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final (icon, label, onTap) in chips)
                        _Chip(icon: icon, label: label, onTap: onTap),
                    ],
                  ),
                ),
                for (final turn in _turns)
                  switch (turn) {
                    _UserTurn() => _UserBubble(text: turn.text),
                    _ReplyTurn() => _AssistantBubble(
                      text: turn.text,
                      onReadAloud: () => app.speak(turn.text),
                    ),
                    _DraftTurn() => _DraftCard(
                      turn: turn,
                      simple: app.simple,
                      voice: app.voice,
                      onReadAloud: () => app.speak(_draftSpeech(turn)),
                      onConfirm: () => _confirm(turn),
                      onEdit: () => _edit(turn),
                      onCancel: () =>
                          setState(() => turn.status = _DraftStatus.cancelled),
                      onInsights: () => openInsights(context, app),
                    ),
                  },
                if (_processing) const _Processing(),
              ],
            ),
          ),
        ),
        _Composer(
          listening: _listening,
          controller: _input,
          onMic: () => setState(() => _listening = true),
          onCancelVoice: () => setState(() => _listening = false),
          onUseSample: () => _send(AssistantScreen.sampleTranscript),
          onSend: () => _send(_input.text),
        ),
      ],
    );
  }
}

class _AssistantAvatar extends StatelessWidget {
  const _AssistantAvatar();

  @override
  Widget build(BuildContext context) => IconTile(
    icon: BizIcons.spark,
    background: context.palette.teal,
    foreground: Colors.white,
    size: 36,
    radius: 12,
  );
}

class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({required this.text, this.onReadAloud});

  final String text;
  final VoidCallback? onReadAloud;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _AssistantAvatar(),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _BubbleBox(text: text),
                if (onReadAloud != null)
                  BizTextButton(
                    label: 'Read aloud',
                    icon: BizIcons.speaker,
                    onPressed: onReadAloud,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14, left: 40),
    child: Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 310),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: context.palette.teal,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(5),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(16),
          ),
        ),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: BizType.readable,
            height: 1.5,
          ),
        ),
      ),
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label, required this.onTap});

  final BizIcons icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      child: Material(
        color: Colors.white,
        shape: StadiumBorder(
          side: BorderSide(
            color: p.highContrast ? p.border : const Color(0xFFA9CFCE),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BizIcon(icon, size: 17, color: p.teal),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: p.teal,
                        fontWeight: BizType.semibold,
                        fontSize: BizType.readable,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Processing extends StatelessWidget {
  const _Processing();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final still = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      liveRegion: true,
      label: 'Understanding your request',
      child: Padding(
        padding: const EdgeInsets.only(left: 44, bottom: 14),
        child: Row(
          children: [
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: still
                    ? _dot(p.teal)
                    : TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: Duration(milliseconds: 500 + i * 200),
                        builder: (_, v, child) => Transform.translate(
                          offset: Offset(0, -5 * v),
                          child: Opacity(opacity: 1 - 0.6 * v, child: child),
                        ),
                        child: _dot(p.teal),
                      ),
              ),
            const SizedBox(width: 4),
            ExcludeSemantics(
              child: Text(
                'Understanding your request',
                style: TextStyle(color: p.muted, fontSize: BizType.readable),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dot(Color color) => Container(
    width: 6,
    height: 6,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.turn,
    required this.simple,
    required this.voice,
    required this.onReadAloud,
    required this.onConfirm,
    required this.onEdit,
    required this.onCancel,
    required this.onInsights,
  });

  final _DraftTurn turn;
  final bool simple;
  final bool voice;
  final VoidCallback onReadAloud;
  final VoidCallback onConfirm;
  final VoidCallback onEdit;
  final VoidCallback onCancel;
  final VoidCallback onInsights;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final d = turn.draft;
    final isSale = d.type == TransactionType.sale;
    final kind = isSale ? 'sale' : 'expense';
    final done = turn.status == _DraftStatus.confirmed;
    if (turn.status == _DraftStatus.cancelled) {
      return const _AssistantBubble(
        text: 'Okay, I didn’t save that. Tell me again whenever you’re ready.',
      );
    }
    final rows = <(String, String)>[
      if (isSale && d.quantity != null) ...[
        ('Product', d.description.replaceFirst(RegExp(r'^\d+ × '), '')),
        ('Quantity', '${d.quantity} items'),
        ('Price each', Fmt.rs(d.unitPrice ?? 0)),
      ] else ...[
        ('Description', d.description),
        ('Category', d.category),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _AssistantAvatar(),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _BubbleBox(
                  text: simple
                      ? 'Check this $kind.'
                      : 'Please check the details of this $kind.',
                ),
                if (voice)
                  BizTextButton(
                    label: 'Read $kind details aloud',
                    icon: BizIcons.speaker,
                    onPressed: onReadAloud,
                  ),
                const SizedBox(height: 8),
                BizCard(
                  borderColor: done ? const Color(0xFF9CC9AD) : p.border,
                  padding: const EdgeInsets.all(14),
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            IconTile(
                              icon: done
                                  ? BizIcons.check
                                  : BizIcons.transactions,
                              background: done ? p.successLight : p.tealLight,
                              foreground: done ? p.success : p.teal,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    done
                                        ? '${kind.toUpperCase()} RECORDED'
                                        : '${kind.toUpperCase()} PREVIEW',
                                    style: TextStyle(
                                      color: p.teal,
                                      fontWeight: BizType.heavy,
                                      fontSize: BizType.readable,
                                      letterSpacing: 0.7,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    done
                                        ? 'Added successfully'
                                        : 'Confirm this $kind',
                                    style: TextStyle(
                                      fontWeight: BizType.bold,
                                      fontSize: BizType.readable,
                                      color: p.text,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Divider(height: 1, color: p.border),
                        const SizedBox(height: 8),
                        for (final (label, value) in rows)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 7,
                              horizontal: 2,
                            ),
                            child: Row(
                              children: [
                                Text(
                                  label,
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: BizType.readable,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    value,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontWeight: BizType.bold,
                                      fontSize: BizType.readable,
                                      color: p.text,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 4),
                        Divider(height: 1, color: p.border),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(2, 12, 2, 12),
                          child: Row(
                            children: [
                              Text(
                                'Total',
                                style: TextStyle(color: p.muted, fontSize: 15),
                              ),
                              const Spacer(),
                              Text(
                                Fmt.rs(d.amount),
                                style: TextStyle(
                                  color: p.teal,
                                  fontWeight: BizType.bold,
                                  fontSize: 18,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (done)
                          BizButton(
                            label: 'View updated insights',
                            trailingIcon: BizIcons.arrow,
                            style: BizButtonStyle.secondary,
                            expand: true,
                            onPressed: onInsights,
                          )
                        else ...[
                          Row(
                            children: [
                              Expanded(
                                child: BizButton(
                                  label: 'Edit',
                                  icon: BizIcons.edit,
                                  style: BizButtonStyle.secondary,
                                  expand: true,
                                  onPressed: onEdit,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: BizButton(
                                  label: 'Confirm',
                                  icon: BizIcons.check,
                                  expand: true,
                                  onPressed: onConfirm,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          BizButton(
                            label: 'Cancel',
                            style: BizButtonStyle.danger,
                            expand: true,
                            onPressed: onCancel,
                          ),
                        ],
                      ],
                    ),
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

/// White assistant speech bubble.
class _BubbleBox extends StatelessWidget {
  const _BubbleBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      constraints: const BoxConstraints(maxWidth: 310),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: p.border),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(5),
          topRight: Radius.circular(16),
          bottomLeft: Radius.circular(16),
          bottomRight: Radius.circular(16),
        ),
        boxShadow: p.shadowSoft,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: BizType.readable,
          height: 1.5,
          color: p.text,
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.listening,
    required this.controller,
    required this.onMic,
    required this.onCancelVoice,
    required this.onUseSample,
    required this.onSend,
  });

  final bool listening;
  final TextEditingController controller;
  final VoidCallback onMic;
  final VoidCallback onCancelVoice;
  final VoidCallback onUseSample;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // The floating nav bar sits under this (extendBody), and the round
    // accessibility button floats to the right of it, so leave room for
    // both.
    final navInset = MediaQuery.paddingOf(context).bottom;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 11, 14, 9 + navInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (listening)
              _VoicePanel(onCancel: onCancelVoice, onUseSample: onUseSample)
            else
              Padding(
                padding: const EdgeInsets.only(right: 62),
                child: Row(
                  children: [
                    Semantics(
                      button: true,
                      label: 'Open voice input demo',
                      excludeSemantics: true,
                      child: Material(
                        color: p.teal,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          onTap: onMic,
                          borderRadius: BorderRadius.circular(14),
                          child: const SizedBox.square(
                            dimension: 48,
                            child: Center(
                              child: BizIcon(BizIcons.mic, color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => onSend(),
                        decoration: const InputDecoration(
                          hintText: 'Type a message…',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 14,
                          ),
                        ),
                        style: TextStyle(color: p.text, fontSize: BizType.body),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Semantics(
                      button: true,
                      label: 'Send message',
                      excludeSemantics: true,
                      child: Material(
                        color: p.tealLight,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          onTap: onSend,
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox.square(
                            dimension: 48,
                            child: Center(
                              child: BizIcon(BizIcons.send, color: p.teal),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.only(right: 62),
              child: Text(
                'AI can make mistakes. Review business details before confirming.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VoicePanel extends StatelessWidget {
  const _VoicePanel({required this.onCancel, required this.onUseSample});

  final VoidCallback onCancel;
  final VoidCallback onUseSample;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    const heights = <double>[
      8.0,
      8,
      21,
      14,
      26,
      21,
      8,
      14,
      21,
      26,
      8,
      21,
      14,
      8,
      26,
      14,
    ];
    return Semantics(
      liveRegion: true,
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: p.error,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: p.errorLight, spreadRadius: 7)],
                ),
                child: const Center(
                  child: BizIcon(BizIcons.mic, color: Colors.white),
                ),
              ),
              const SizedBox(width: 16),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Voice input demo',
                      style: TextStyle(fontWeight: BizType.bold, color: p.text),
                    ),
                    Text(
                      'Uses a sample transcript. No microphone is active.',
                      style: TextStyle(
                        color: p.muted,
                        fontSize: BizType.readable,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ExcludeSemantics(
            child: SizedBox(
              height: 46,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final h in heights)
                    Container(
                      width: 3,
                      height: h,
                      margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      decoration: BoxDecoration(
                        color: p.teal,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 62),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: BizButton(
                    label: 'Cancel',
                    icon: BizIcons.close,
                    style: BizButtonStyle.secondary,
                    expand: true,
                    onPressed: onCancel,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: BizButton(
                    label: 'Use sample',
                    icon: BizIcons.check,
                    expand: true,
                    onPressed: onUseSample,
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
