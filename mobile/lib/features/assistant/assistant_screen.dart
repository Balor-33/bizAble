import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;

import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../../ui/feedback.dart';
import '../../ui/biz_icon.dart';
import '../../ui/transaction_form_sheet.dart';
import '../../ui/widgets.dart';
import '../invoices/invoices_screen.dart' show InvoiceDetailScreen;
import 'demo_entry_interpreter.dart';
import '../../l10n/l10n.dart';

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

/// "Which product was it?" with a button for each.
class _ChoiceTurn extends _Turn {
  _ChoiceTurn(this.reply);
  final ChoiceReply reply;
  Product? picked;

  String get speech =>
      '${reply.text} ${reply.choices.map((p) => p.name).join(', ')}.';
}

class _DraftTurn extends _Turn {
  _DraftTurn(this.draft);
  TransactionDraft draft;
  _DraftStatus status = _DraftStatus.pending;

  /// Confirmed without a connection: kept on the phone, sent later.
  bool waiting = false;
}

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key, required this.appState});

  final AppState appState;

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
      ? tr('How can I help?')
      : tr('Namaste {name}! What would you like help with today?', {
          'name': app.business.firstName,
        });

  String get _latestReply {
    for (final turn in _turns.reversed) {
      if (turn is _ReplyTurn) return turn.text;
      if (turn is _ChoiceTurn) return turn.speech;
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

  /// Until when the chat keeps itself scrolled to the newest reply as it grows.
  DateTime _followUntil = DateTime(0);

  void _scrollToEnd() {
    // A reply can grow after its first frame (on the web, text is measured again once a
    // font arrives): keep following it for a moment, so its buttons never stay hidden
    // below the message box.
    _followUntil = DateTime.now().add(const Duration(seconds: 2));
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

  bool _onScrollMetrics(ScrollMetricsNotification n) {
    if (DateTime.now().isBefore(_followUntil) &&
        n.metrics.pixels < n.metrics.maxScrollExtent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
    return false;
  }

  /// The owner scrolled the chat themselves: stop following.
  bool _onUserScroll(UserScrollNotification n) {
    if (n.direction != ScrollDirection.idle) _followUntil = DateTime(0);
    return false;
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
        app.speak(_speechOf(last));
      }
      _scrollToEnd();
    });
  }

  _Turn _respond(String message, {Product? product}) {
    final reply = AssistantBrain(
      products: app.products,
      metrics: app.metrics,
    ).respond(message, product: product);
    return switch (reply) {
      DraftReply(:final draft) => _DraftTurn(draft),
      TextReply(:final text) => _ReplyTurn(text),
      ChoiceReply() => _ChoiceTurn(reply),
    };
  }

  String _speechOf(_Turn turn) => switch (turn) {
    _ReplyTurn(:final text) => text,
    _ChoiceTurn() => turn.speech,
    _DraftTurn() => _draftSpeech(turn),
    _UserTurn(:final text) => text,
  };

  /// The owner picked a product: answer their message again with it.
  void _pick(_ChoiceTurn turn, Product product) {
    if (turn.picked != null || _processing) return;
    setState(() {
      turn.picked = product;
      _turns
        ..add(_UserTurn(product.name))
        ..add(_respond(turn.reply.message, product: product));
    });
    if (app.voice) app.speak(_speechOf(_turns.last));
    _scrollToEnd();
  }

  String _draftSpeech(_DraftTurn turn) {
    final d = turn.draft;
    if (turn.status == _DraftStatus.confirmed) {
      return tr('{what} was recorded.', {'what': d.description});
    }
    final kind = _kindOf(d);
    if (d.quantity != null) {
      return tr(
        'Please check this {kind}: {what} at {price} rupees each, for a total of {total} rupees.',
        {
          'kind': kind,
          'what': d.description,
          'price': d.unitPrice,
          'total': Fmt.grouped(d.amount),
        },
      );
    }
    return tr('Please check this {kind}: {what}, {total} rupees.', {
      'kind': kind,
      'what': d.description,
      'total': Fmt.grouped(d.amount),
    });
  }

  /// A cash sale of one product, priced as quantity × price: made into a paid receipt.
  bool _asReceipt(TransactionDraft d) {
    final method = d.paymentMethod?.toLowerCase();
    return app.canInvoice &&
        !app.offline &&
        d.type == TransactionType.sale &&
        d.productId != null &&
        d.quantity != null &&
        d.unitPrice != null &&
        (method == null || method == 'cash') &&
        d.amount == (d.quantity! * d.unitPrice!).round();
  }

  Future<void> _confirm(_DraftTurn turn) async {
    final d = turn.draft;
    if (_asReceipt(d)) {
      final q = d.quantity!;
      final receipt = await attempt(
        context,
        () => app.backend!.invoices.createInvoice(
          cashSale: true,
          lines: [
            InvoiceLineDraft(
              productId: d.productId,
              description: d.description,
              quantity: q == q.roundToDouble() ? '${q.round()}' : '$q',
              unit: d.unit ?? 'pcs',
              ratePaisa: d.unitPrice! * 100,
            ),
          ],
        ),
      );
      if (receipt == null || !mounted) return;
      app.refresh();
      setState(() => turn.status = _DraftStatus.confirmed);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Sale saved. Receipt {number} made.', {'number': receipt.title})),
          persist: false,
          action: SnackBarAction(
            label: tr('Open'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => InvoiceDetailScreen(appState: app, invoice: receipt),
              ),
            ),
          ),
        ),
      );
      _scrollToEnd();
      return;
    }
    final saved = await saveRecord(context, app, d);
    if (saved == null || !mounted) return;
    setState(() {
      turn.status = _DraftStatus.confirmed;
      turn.waiting = saved.isPending;
    });
    _scrollToEnd();
  }

  Future<void> _edit(_DraftTurn turn) async {
    final edited = await showTransactionForm(
      context,
      appState: app,
      initial: turn.draft,
      title: tr('Edit this record'),
      submitLabel: tr('Update preview'),
    );
    if (edited != null && mounted) setState(() => turn.draft = edited);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final chips = [
      (BizIcons.box, tr('Check stock'), () => _send('Check stock')),
      (
        BizIcons.plus,
        tr('What should I order?'),
        () => _send('What should I order?'),
      ),
      if (!app.simple) ...[
        (BizIcons.chart, tr('Today’s summary'), () => _send('Today’s summary')),
        (
          BizIcons.insights,
          tr('Best seller'),
          () => _send('Best seller this month'),
        ),
      ],
    ];
    return Column(
      children: [
        PageHeader(
          title: tr('BizAble Assistant'),
          actions: [
            BizIconButton(
              icon: BizIcons.speaker,
              label: tr('Read latest reply aloud'),
              onPressed: () => app.speak(_latestReply),
            ),
          ],
        ),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: NotificationListener<UserScrollNotification>(
              onNotification: _onUserScroll,
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: _onScrollMetrics,
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  children: [
                    Center(
                      child: Text(
                        tr('Today'),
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
                      padding: const EdgeInsets.only(
                        left: 44,
                        top: 5,
                        bottom: 18,
                      ),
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
                        _ChoiceTurn() => _ChoiceCard(
                          turn: turn,
                          onReadAloud: () => app.speak(turn.speech),
                          onPick: (product) => _pick(turn, product),
                        ),
                        _DraftTurn() => _DraftCard(
                          turn: turn,
                          simple: app.simple,
                          voice: app.voice,
                          onReadAloud: () => app.speak(_draftSpeech(turn)),
                          onConfirm: () => _confirm(turn),
                          onEdit: () => _edit(turn),
                          onCancel: () => setState(
                            () => turn.status = _DraftStatus.cancelled,
                          ),
                          onInsights: () => openInsights(context, app),
                        ),
                      },
                    if (_processing) const _Processing(),
                  ],
                ),
              ),
            ),
          ),
        ),
        _Composer(
          listening: _listening,
          controller: _input,
          onMic: () => setState(() => _listening = true),
          onCancelVoice: () => setState(() => _listening = false),
          sample: AssistantBrain.sampleFor(app.products),
          onUseSample: () => _send(AssistantBrain.sampleFor(app.products)),
          onSend: () => _send(_input.text),
        ),
      ],
    );
  }
}

String _kindOf(TransactionDraft d) => tr(
  d.type == TransactionType.sale
      ? 'sale'
      : (d.productId != null ? 'purchase' : 'expense'),
);

class _AssistantAvatar extends StatelessWidget {
  const _AssistantAvatar();

  @override
  Widget build(BuildContext context) => IconTile(
    icon: BizIcons.spark,
    background: context.palette.teal,
    foreground: Colors.white,
    size: 36,
    radius: 18,
    boxed: true,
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
                    label: tr('Read aloud'),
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

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.turn,
    required this.onReadAloud,
    required this.onPick,
  });

  final _ChoiceTurn turn;
  final VoidCallback onReadAloud;
  final ValueChanged<Product> onPick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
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
                _BubbleBox(text: turn.reply.text),
                BizTextButton(
                  label: tr('Read aloud'),
                  icon: BizIcons.speaker,
                  onPressed: onReadAloud,
                ),
                const SizedBox(height: 6),
                if (turn.picked == null)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final product in turn.reply.choices)
                        BizButton(
                          label: product.name,
                          style: BizButtonStyle.secondary,
                          semanticLabel: tr('It was {name}', {
                            'name': product.name,
                          }),
                          onPressed: () => onPick(product),
                        ),
                    ],
                  )
                else
                  Text(
                    tr('You picked {name}.', {'name': turn.picked!.name}),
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
      label: tr('Understanding your request'),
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
                tr('Understanding your request'),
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
    final kind = _kindOf(d);
    final done = turn.status == _DraftStatus.confirmed;
    if (turn.status == _DraftStatus.cancelled) {
      return _AssistantBubble(
        text: tr(
          'Okay, I didn’t save that. Tell me again whenever you’re ready.',
        ),
      );
    }
    final rows = <(String, String)>[
      if (d.quantity != null) ...[
        (tr('Product'), d.description.replaceFirst(RegExp(r'^.* × '), '')),
        (tr('Quantity'), d.description.replaceFirst(RegExp(r' × .*$'), '')),
        (
          '${d.type == TransactionType.sale ? tr('Price') : tr('Cost')} ${d.unit == null || d.unit == 'pcs' ? tr('each') : tr('per {unit}', {'unit': tr(d.unit!)})}',
          Fmt.rs(d.unitPrice ?? 0),
        ),
        (tr('Paid by'), tr(d.paymentMethod ?? 'Cash')),
      ] else ...[
        (tr('Description'), d.description),
        (tr('Category'), tr(d.category)),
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
                      ? tr('Check this {kind}.', {'kind': kind})
                      : tr('Please check the details of this {kind}.', {
                          'kind': kind,
                        }),
                ),
                if (voice)
                  BizTextButton(
                    label: tr('Read {kind} details aloud', {'kind': kind}),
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
                                        ? tr('{kind} recorded', {
                                            'kind': kind,
                                          }).toUpperCase()
                                        : tr('{kind} preview', {
                                            'kind': kind,
                                          }).toUpperCase(),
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
                                        ? (turn.waiting
                                              ? tr(
                                                  'Saved on this phone · sent when online',
                                                )
                                              : tr('Added successfully'))
                                        : tr('Confirm this {kind}', {
                                            'kind': kind,
                                          }),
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
                                tr('Total'),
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
                            label: tr('View updated insights'),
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
                                  label: tr('Edit'),
                                  icon: BizIcons.edit,
                                  style: BizButtonStyle.secondary,
                                  expand: true,
                                  onPressed: onEdit,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: BizButton(
                                  label: tr('Confirm'),
                                  icon: BizIcons.check,
                                  expand: true,
                                  onPressed: onConfirm,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          BizButton(
                            label: tr('Cancel'),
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
    required this.sample,
    required this.onSend,
  });

  final bool listening;
  final TextEditingController controller;
  final VoidCallback onMic;
  final VoidCallback onCancelVoice;
  final VoidCallback onUseSample;
  final String sample;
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
              _VoicePanel(
                onCancel: onCancelVoice,
                onUseSample: onUseSample,
                sample: sample,
              )
            else
              Padding(
                padding: const EdgeInsets.only(right: 62),
                child: Row(
                  children: [
                    Semantics(
                      button: true,
                      label: tr('Open voice input demo'),
                      onTap: onMic,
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
                        decoration: InputDecoration(
                          hintText: tr('Type a message…'),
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
                      label: tr('Send message'),
                      onTap: onSend,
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
                tr(
                  'AI can make mistakes. Review business details before confirming.',
                ),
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
  const _VoicePanel({
    required this.onCancel,
    required this.onUseSample,
    required this.sample,
  });

  final String sample;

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
                      tr('Voice input is coming'),
                      style: TextStyle(fontWeight: BizType.bold, color: p.text),
                    ),
                    Text(
                      tr('No microphone yet. Try saying: “{sample}”', {
                        'sample': sample,
                      }),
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
                    label: tr('Cancel'),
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
                    label: tr('Try it'),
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
