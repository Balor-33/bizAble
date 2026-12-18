import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;

import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/biz_scaffold.dart';
import '../../app/format.dart';
import '../../app/phone_settings.dart';
import '../../app/speech_input.dart';
import '../../app/voice_session.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../../ui/feedback.dart';
import '../../ui/biz_icon.dart';
import '../../ui/transaction_form_sheet.dart';
import '../../ui/voice_bar.dart';
import '../../ui/widgets.dart';
import '../invoices/invoices_screen.dart' show InvoiceDetailScreen, openSell;
import '../invoices/voice_fill.dart' show PaidBy, SaleFromSpeech, SpokenIntent;
import 'demo_entry_interpreter.dart';
import '../../l10n/l10n.dart';

enum _DraftStatus { pending, confirmed, cancelled }

sealed class _Turn {}

class _UserTurn extends _Turn {
  _UserTurn(this.text);
  final String text;
}

class _ReplyTurn extends _Turn {
  _ReplyTurn(this.text, {this.asks = false});
  final String text;

  /// It asks for something the record still needs.
  final bool asks;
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

/// Several items said in one sentence, each checked. Only the ones that are fine are saved.
class _ItemsTurn extends _Turn {
  _ItemsTurn(this.reply) : drafts = reply.drafts;
  final ItemsReply reply;

  /// The items that can be recorded, as the owner may have edited them.
  final List<TransactionDraft> drafts;
  _DraftStatus status = _DraftStatus.pending;

  /// Some were kept on the phone without a connection, to be sent later.
  bool waiting = false;

  int get total => drafts.fold(0, (sum, d) => sum + d.amount);
}

/// The mic: idle, listening to the owner, or working out what they said.
enum _Voice { idle, listening, working }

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
  /// The "voice input is coming" panel, where the phone can't do speech to text (web).
  bool _listening = false;
  bool _processing = false;
  Timer? _timer;

  _Voice _voice = _Voice.idle;
  int _seconds = 0;
  Timer? _tick;

  /// After the owner speaks, the assistant answers aloud and asks by voice for what is
  /// missing, and for yes or no before saving.
  late final _session = VoiceSession(app);
  int _followUps = 0;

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
      if (turn is _ItemsTurn) return _itemsSpeech(turn);
    }
    return _greeting;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tick?.cancel();
    if (_voice == _Voice.listening) app.speechInput.cancel();
    _session.stop();
    _session.dispose();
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

  /// Answers [text]. [shown] is what goes in the owner's bubble when it differs: for
  /// speech, the words as they were said, while the assistant reads [text].
  ///
  /// [heard]: it was spoken. The answer is then said aloud, and the assistant goes on by
  /// voice (asks what is missing, or yes or no to save).
  void _send(String text, {String? shown, Heard? heard}) {
    final message = text.trim();
    if (message.isEmpty || _processing) return;
    if (heard == null) _session.stop();
    _input.clear();

    setState(() {
      _listening = false;
      _processing = true;
      _turns.add(_UserTurn(shown?.trim() ?? message));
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
      if (heard != null) {
        _continueByVoice(last, message);
      } else if (app.voice) {
        app.speak(_speechOf(last));
      }
      _scrollToEnd();
    });
  }

  /// "Bill Hari for 2 coin purses", "make an invoice", "हरिलाई बिल बनाउनुहोस्": a bill
  /// for a customer.
  static bool _billFor(String message) =>
      // "paid the phone bill for 500" is an expense.
      !RegExp(r'\b(paid|spent|pay|tiryo|tireko)\b|तिर|खर्च', caseSensitive: false).hasMatch(message) &&
      (RegExp(r'\b(invoice|bill to|bill for|make (?:a |the )?bill|send (?:a |the )?bill)\b', caseSensitive: false)
          .hasMatch(message) ||
          RegExp(r'बिल बनाउ|बिल पठाउ|बिल काट|इनभ्वाइस|बिजक').hasMatch(message));

  /// A spoken bill goes to the Sell screen, which fills itself from what was said and
  /// asks for the rest (the customer, their number) by voice.
  void _toSell(Heard heard) {
    if (!app.canInvoice || app.offline) {
      // No invoice without sign-in and a connection: the sale is recorded here instead.
      _say(tr('Invoices need Google sign-in and a connection. You can record the sale here instead.'));
      _send(heard.command, shown: heard.said, heard: heard);
      return;
    }
    setState(() => _turns.add(_UserTurn(heard.said)));
    _say(tr('Opening Sell to make the bill. I’ll ask for anything missing.'), aloud: true);
    openSell(context, app, heard: heard);
  }

  /// After a spoken message: says the answer, and asks for what is missing or for yes or
  /// no, listening for the reply. A few rounds at most, then the owner taps or types.
  Future<void> _continueByVoice(_Turn turn, String message) async {
    if (!mounted) return;
    if (++_followUps > 4) {
      await app.talk(_speechOf(turn));
      return;
    }
    switch (turn) {
      case _ReplyTurn(asks: true):
        final heard = await _session.ask(turn.text);
        if (!mounted) return;
        if (heard == null) return _voiceProblem();
        // The answer completes the message: "bought rice" + "10 kg for 1200".
        _send('$message ${heard.command}', shown: heard.said, heard: heard);
      case _ChoiceTurn():
        final heard = await _session.ask(turn.speech);
        if (!mounted) return;
        if (heard == null) return _voiceProblem();
        final product = SaleFromSpeech(products: app.products, metrics: app.metrics).pick(turn.reply.choices, heard);
        if (product == null) {
          _say(tr('I didn’t get which one. Tap it above.'), aloud: true);
          return;
        }
        _pick(turn, product, byVoice: true);
      case _DraftTurn(status: _DraftStatus.pending):
        final yes = await _askYes(_draftSpeech(turn));
        if (yes == true) {
          await _confirm(turn);
          if (mounted && turn.status == _DraftStatus.confirmed) await app.talk(_draftSpeech(turn));
        }
      case _ItemsTurn(status: _DraftStatus.pending) when turn.drafts.isNotEmpty:
        final yes = await _askYes(_itemsSpeech(turn));
        if (yes == true) {
          await _confirmItems(turn);
          if (mounted && turn.status == _DraftStatus.confirmed) await app.talk(_itemsSpeech(turn));
        }
      default:
        await app.talk(_speechOf(turn));
    }
  }

  /// Says [text] and asks for yes or no. Null when no clear answer came.
  Future<bool?> _askYes(String text) async {
    final heard = await _session.ask('$text ${tr('Say yes to save, or no.')}');
    if (!mounted) return null;
    if (heard == null) {
      _voiceProblem();
      return null;
    }
    setState(() => _turns.add(_UserTurn(heard.said)));
    final yes = SaleFromSpeech.yesNo(heard);
    if (yes == false) _say(tr('Okay, not saved. You can edit it or cancel it above.'), aloud: true);
    if (yes == null) _say(tr('I didn’t hear yes or no. Tap Confirm above to save it.'), aloud: true);
    _scrollToEnd();
    return yes;
  }

  void _voiceProblem() {
    final problem = _session.problem;
    if (problem != null) _say(VoiceSession.explain(problem, app.speechInput), aloud: true);
  }

  _Turn _respond(String message, {Product? product}) {
    final reply = AssistantBrain(
      products: app.products,
      metrics: app.metrics,
    ).respond(message, product: product);
    return switch (reply) {
      DraftReply(:final draft) => _DraftTurn(draft),
      ItemsReply() => _ItemsTurn(reply),
      TextReply(:final text, :final asks) => _ReplyTurn(text, asks: asks),
      ChoiceReply() => _ChoiceTurn(reply),
    };
  }

  String _speechOf(_Turn turn) => switch (turn) {
    _ReplyTurn(:final text) => text,
    _ChoiceTurn() => turn.speech,
    _DraftTurn() => _draftSpeech(turn),
    _ItemsTurn() => _itemsSpeech(turn),
    _UserTurn(:final text) => text,
  };

  /// An answer from the assistant that isn't about the message (the mic, mostly).
  /// [aloud]: in a spoken conversation (said only with Voice Assisted; the app waits for
  /// it before listening again).
  void _say(String text, {bool aloud = false}) {
    setState(() => _turns.add(_ReplyTurn(text)));
    if (aloud) {
      app.talk(text);
    } else if (app.voice) {
      app.speak(text);
    }
    _scrollToEnd();
  }

  // ---- Speaking to the assistant ----

  Future<void> _onMic() async {
    final input = app.speechInput;
    if (!input.available) {
      // No speech models here (the web demo): show what voice input does.
      setState(() => _listening = true);
      return;
    }
    _followUps = 0;
    await _session.stop();
    if (!mounted) return;
    if (!input.canListen) {
      if (input.setup == SpeechSetup.failed) {
        _say(tr('Voice input could not be set up on this phone. Trying again now; you can type meanwhile.'));
      } else {
        _say(tr('Voice input is still being set up on this phone ({percent}%). Try again in a moment, or type.',
            {'percent': '${(input.progress * 100).floor()}'}));
      }
      input.prepare();
      return;
    }
    app.speech.stop();
    // A screen reader speaks first, then the phone listens, so its voice isn't recorded.
    if (app.voice && MediaQuery.accessibleNavigationOf(context)) {
      await announceToScreenReader(
        tr('Listening in {language}. Speak, then double-tap Done.', {'language': app.language.label}),
        language: app.language.code,
      );
      await Future<void>.delayed(const Duration(milliseconds: 2800));
      if (!mounted) return;
    }
    final started = await input.start();
    if (!mounted) return;
    if (!started) {
      _say(tr('BizAble needs the microphone to hear you. Allow it in your phone’s settings, or type instead.'));
      return;
    }
    setState(() {
      _voice = _Voice.listening;
      _seconds = 0;
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _seconds++);
      if (_seconds >= 30) _finishVoice();
    });
    // Stops by itself when the owner stops talking.
    input.quiet().then((_) {
      if (mounted && _voice == _Voice.listening) _finishVoice();
    });
  }

  Future<void> _finishVoice() async {
    if (_voice != _Voice.listening) return;
    _tick?.cancel();
    setState(() => _voice = _Voice.working);
    Heard? heard;
    String? failed;
    try {
      heard = await app.speechInput.finish(app.language.code);
    } catch (e) {
      failed = '$e';
    }
    if (!mounted) return;
    setState(() => _voice = _Voice.idle);
    if (failed != null) {
      _say(tr('Voice input stopped working on this phone. Please type instead.'));
    } else if (heard == null || heard.isEmpty) {
      _say(tr('I didn’t catch that. Try again a little closer to the phone, or type it.'));
    } else {
      await _route(heard);
    }
  }

  /// A spoken message, worked out first on the phone to see what the owner is here for:
  /// - a sale paid by eSewa, or a bill: Sell, which asks for the customer's name and number;
  /// - stock or another question: the answer, and nothing more is asked;
  /// - a sale, purchase or expense: recorded here, asking for what is missing, then yes or no;
  /// - not clear: it asks what they would like to do, once.
  Future<void> _route(Heard heard, {bool askedWhat = false}) async {
    final reader = SaleFromSpeech(products: app.products, metrics: app.metrics);
    final said = reader.read(heard);
    final intent = said.intent == SpokenIntent.other && said.items.isNotEmpty ? SpokenIntent.sell : said.intent;
    final esewaSale = said.paidBy == PaidBy.esewa && intent == SpokenIntent.sell;
    if (esewaSale || _billFor('${heard.command} ${heard.said}')) return _toSell(heard);
    if (intent == SpokenIntent.other && !askedWhat) {
      final question = tr('What would you like to do: sell, buy or pay, or check stock?');
      setState(() => _turns
        ..add(_UserTurn(heard.said))
        ..add(_ReplyTurn(question, asks: true)));
      _scrollToEnd();
      final again = await _session.ask(question);
      if (!mounted) return;
      if (again == null) return _voiceProblem();
      // The answer may be the whole thing ("sold 2 purses") or only what for ("sell").
      return _route(Heard('${heard.said} ${again.said}', '${heard.command} ${again.command}'), askedWhat: true);
    }
    final command = intent == SpokenIntent.sell && !RegExp(r'\b(?:sold|sell|bech\w*|bikri)\b').hasMatch(heard.command)
        ? 'sold ${heard.command}'
        : heard.command;
    _send(command, shown: heard.said, heard: heard);
  }

  Future<void> _cancelVoice() async {
    _tick?.cancel();
    setState(() => _voice = _Voice.idle);
    await app.speechInput.cancel();
  }

  // ---- Several items ----

  String _itemsSpeech(_ItemsTurn turn) {
    if (turn.status == _DraftStatus.confirmed) {
      return tr('{count} records saved.', {'count': '${turn.drafts.length}'});
    }
    final parts = <String>[
      if (turn.drafts.isNotEmpty)
        tr('Please check these {count} items: {list}. Total {total} rupees.', {
          'count': '${turn.drafts.length}',
          'list': turn.drafts.map((d) => '${d.description}, ${Fmt.grouped(d.amount)}').join('; '),
          'total': Fmt.grouped(turn.total),
        }),
      for (final problem in turn.reply.problems) tr('Not added: {what}', {'what': problem.problem!}),
      if (turn.reply.note != null) turn.reply.note!,
    ];
    return parts.join(' ');
  }

  /// Saves every item that is fine. A cash sale of products becomes one receipt with a
  /// line for each, like the Sell screen; anything else is saved record by record.
  Future<void> _confirmItems(_ItemsTurn turn) async {
    final drafts = turn.drafts;
    final receipt = turn.reply.type == TransactionType.sale && drafts.every(_asReceipt);
    if (receipt) {
      final made = await attempt(
        context,
        () => app.backend!.invoices.createInvoice(
          cashSale: true,
          lines: [
            for (final d in drafts)
              InvoiceLineDraft(
                productId: d.productId,
                description: d.description,
                quantity: d.quantity! == d.quantity!.roundToDouble() ? '${d.quantity!.round()}' : '${d.quantity}',
                unit: d.unit ?? 'pcs',
                ratePaisa: d.unitPrice! * 100,
              ),
          ],
        ),
      );
      if (made == null || !mounted) return;
      app.refresh();
      setState(() => turn.status = _DraftStatus.confirmed);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Sale saved. Receipt {number} made.', {'number': made.title})), persist: false),
      );
    } else {
      var waiting = false;
      for (var i = 0; i < drafts.length; i++) {
        final saved = await attempt(context, () => app.recordDraft(drafts[i]));
        if (saved == null || !mounted) {
          // Stop at the first that failed; what was saved stays saved, and the rest can be said again.
          if (mounted && i > 0) {
            setState(() => drafts.removeRange(0, i));
            _say(tr('{count} of the items were saved. The rest were not; try them again.', {'count': '$i'}));
          }
          return;
        }
        waiting |= saved.isPending;
      }
      setState(() {
        turn.status = _DraftStatus.confirmed;
        turn.waiting = waiting;
      });
      final text = waiting
          ? tr('{count} records saved on this phone. They will be sent when you are back online.', {'count': '${drafts.length}'})
          : tr('{count} records saved.', {'count': '${drafts.length}'});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
      if (app.voice) app.speak(text);
    }
    _scrollToEnd();
  }

  Future<void> _editItem(_ItemsTurn turn, int index) async {
    final edited = await showTransactionForm(
      context,
      appState: app,
      initial: turn.drafts[index],
      title: tr('Edit this record'),
      submitLabel: tr('Update preview'),
    );
    if (edited != null && mounted) setState(() => turn.drafts[index] = edited);
  }

  /// The owner picked a product: answer their message again with it.
  void _pick(_ChoiceTurn turn, Product product, {bool byVoice = false}) {
    if (turn.picked != null || _processing) return;
    setState(() {
      turn.picked = product;
      _turns
        ..add(_UserTurn(product.name))
        ..add(_respond(turn.reply.message, product: product));
    });
    if (byVoice) {
      _continueByVoice(_turns.last, turn.reply.message);
    } else if (app.voice) {
      app.speak(_speechOf(_turns.last));
    }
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
                        _ItemsTurn() => _ItemsCard(
                          turn: turn,
                          voice: app.voice,
                          onReadAloud: () => app.speak(_itemsSpeech(turn)),
                          onConfirm: () => _confirmItems(turn),
                          onEdit: (i) => _editItem(turn, i),
                          onCancel: () => setState(() => turn.status = _DraftStatus.cancelled),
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
        // While the assistant is asking or listening, its bar takes the composer's place.
        ListenableBuilder(
          listenable: _session,
          builder: (context, composer) => _session.active
              ? Padding(
                  // Clear of the floating nav bar, as the composer is.
                  padding: EdgeInsets.only(bottom: 12 + MediaQuery.paddingOf(context).bottom),
                  child: VoiceBar(session: _session, language: app.language.label, showPrompt: false),
                )
              : composer!,
          child: _Composer(
          listening: _listening,
          voice: _voice,
          seconds: _seconds,
          realVoice: app.speechInput.available || app.speechInput.onlineOn,
          language: app.language.label,
          onDone: _finishVoice,
          onStop: _cancelVoice,
          controller: _input,
          onMic: _onMic,
          onCancelVoice: () => setState(() => _listening = false),
          sample: AssistantBrain.sampleFor(app.products),
          onUseSample: () => _send(AssistantBrain.sampleFor(app.products)),
          onSend: () => _send(_input.text),
          ),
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
    required this.voice,
    required this.seconds,
    required this.realVoice,
    required this.language,
    required this.onDone,
    required this.onStop,
    required this.controller,
    required this.onMic,
    required this.onCancelVoice,
    required this.onUseSample,
    required this.sample,
    required this.onSend,
  });

  final bool listening;
  final _Voice voice;
  final int seconds;

  /// The phone turns speech into text itself; otherwise the mic shows a demo.
  final bool realVoice;
  final String language;
  final VoidCallback onDone;
  final VoidCallback onStop;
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
            if (voice != _Voice.idle)
              _ListeningPanel(
                working: voice == _Voice.working,
                seconds: seconds,
                language: language,
                onDone: onDone,
                onCancel: onStop,
              )
            else if (listening)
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
                      label: realVoice ? tr('Speak to the assistant') : tr('Open voice input demo'),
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

/// Listening to the owner (the phone records), then working out what they said.
class _ListeningPanel extends StatelessWidget {
  const _ListeningPanel({
    required this.working,
    required this.seconds,
    required this.language,
    required this.onDone,
    required this.onCancel,
  });

  final bool working;
  final int seconds;
  final String language;
  final VoidCallback onDone;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final still = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 62),
      child: Column(
        children: [
          Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: working ? p.teal : p.error,
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: working ? p.tealLight : p.errorLight, spreadRadius: 7)],
                  ),
                  child: Center(
                    child: working && !still
                        ? const SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                          )
                        : const BizIcon(BizIcons.mic, color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Semantics(
                  // Only the change to "working" is read out; the seconds are not.
                  liveRegion: working,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        working ? tr('Working out what you said…') : tr('Listening in {language}…', {'language': language}),
                        style: TextStyle(fontWeight: BizType.bold, color: p.text),
                      ),
                      if (!working)
                        ExcludeSemantics(
                          child: Text(
                            tr('Say what you sold or bought, then tap Done. {seconds} s', {'seconds': '$seconds'}),
                            style: TextStyle(color: p.muted, fontSize: BizType.readable),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!working)
            Row(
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
                    label: tr('Done'),
                    icon: BizIcons.check,
                    expand: true,
                    onPressed: onDone,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Several items from one sentence: each one checked, the ones that can't be recorded
/// saying why, and one button that records the rest.
class _ItemsCard extends StatelessWidget {
  const _ItemsCard({
    required this.turn,
    required this.voice,
    required this.onReadAloud,
    required this.onConfirm,
    required this.onEdit,
    required this.onCancel,
  });

  final _ItemsTurn turn;
  final bool voice;
  final VoidCallback onReadAloud;
  final VoidCallback onConfirm;
  final void Function(int index) onEdit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reply = turn.reply;
    if (turn.status == _DraftStatus.cancelled) {
      return _AssistantBubble(text: tr('Okay, I didn’t save that. Tell me again whenever you’re ready.'));
    }
    final done = turn.status == _DraftStatus.confirmed;
    final sale = reply.type == TransactionType.sale;
    final count = turn.drafts.length;
    final problems = reply.problems;
    final intro = count == 0
        ? tr('I couldn’t record any of these. Fix them and say it again:')
        : problems.isEmpty
        ? tr('Please check these {count} items.', {'count': '$count'})
        : tr('I can record {count} of these. The others need fixing first.', {'count': '$count'});
    TextStyle label = TextStyle(color: p.text, fontSize: BizType.readable, fontWeight: BizType.bold);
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
                _BubbleBox(text: intro),
                if (voice)
                  BizTextButton(label: tr('Read these items aloud'), icon: BizIcons.speaker, onPressed: onReadAloud),
                const SizedBox(height: 8),
                BizCard(
                  borderColor: done ? const Color(0xFF9CC9AD) : p.border,
                  padding: const EdgeInsets.all(14),
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          (done
                                  ? tr('{count} records saved', {'count': '$count'})
                                  : sale
                                  ? tr('Sale of {count} items', {'count': '$count'})
                                  : tr('{count} purchases and expenses', {'count': '$count'}))
                              .toUpperCase(),
                          style: TextStyle(color: p.teal, fontWeight: BizType.heavy, fontSize: BizType.readable, letterSpacing: 0.7),
                        ),
                        if (done && turn.waiting)
                          Text(tr('Saved on this phone · sent when online'), style: TextStyle(color: p.muted, fontSize: BizType.readable)),
                        const SizedBox(height: 8),
                        for (var i = 0; i < turn.drafts.length; i++) ...[
                          Divider(height: 1, color: p.border),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                BizIcon(BizIcons.check, color: p.success, size: 20),
                                const SizedBox(width: 8),
                                Expanded(child: Text(turn.drafts[i].description, style: label)),
                                Text(Fmt.rs(turn.drafts[i].amount), style: label),
                                if (!done)
                                  BizIconButton(
                                    icon: BizIcons.edit,
                                    label: tr('Edit {what}', {'what': turn.drafts[i].description}),
                                    onPressed: () => onEdit(i),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        for (final problem in problems) ...[
                          Divider(height: 1, color: p.border),
                          Semantics(
                            container: true,
                            label: tr('Not added: {what}', {'what': problem.problem!}),
                            excludeSemantics: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  BizIcon(BizIcons.close, color: p.error, size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(problem.problem!, style: TextStyle(color: p.error, fontSize: BizType.readable, height: 1.4)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (count > 0) ...[
                          Divider(height: 1, color: p.border),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
                            child: Row(
                              children: [
                                Text(tr('Total'), style: TextStyle(color: p.muted, fontSize: 15)),
                                const Spacer(),
                                Text(
                                  Fmt.rs(turn.total),
                                  style: TextStyle(color: p.teal, fontWeight: BizType.bold, fontSize: 18),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            tr('Paid by {method}', {'method': tr(turn.drafts.first.paymentMethod ?? 'Cash')}),
                            style: TextStyle(color: p.muted, fontSize: BizType.readable),
                          ),
                        ],
                        if (reply.note != null) ...[
                          const SizedBox(height: 8),
                          Text(reply.note!, style: TextStyle(color: p.yellowText, fontSize: BizType.readable, height: 1.4)),
                        ],
                        if (!done && count > 0) ...[
                          const SizedBox(height: 12),
                          BizButton(
                            label: count == 1 ? tr('Record 1 item') : tr('Record {count} items', {'count': '$count'}),
                            icon: BizIcons.check,
                            expand: true,
                            onPressed: onConfirm,
                          ),
                          const SizedBox(height: 8),
                          BizButton(label: tr('Cancel'), style: BizButtonStyle.danger, expand: true, onPressed: onCancel),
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
