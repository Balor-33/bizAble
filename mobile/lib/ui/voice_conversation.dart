import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/voice_session.dart';
import '../l10n/l10n.dart';
import 'widgets.dart';

/// Filling a form by voice, shown as the conversation it is: the app's questions on the
/// left, the owner's answers on the right, newest at the bottom. It stays after the
/// conversation ends, until the owner hides it.
class VoiceConversation extends StatefulWidget {
  const VoiceConversation({super.key, required this.session, this.maxHeight = 260});

  final VoiceSession session;
  final double maxHeight;

  @override
  State<VoiceConversation> createState() => _VoiceConversationState();
}

class _VoiceConversationState extends State<VoiceConversation> {
  final _scroll = ScrollController();
  int _shown = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      MediaQuery.disableAnimationsOf(context)
          ? _scroll.jumpTo(end)
          : _scroll.animateTo(end, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final log = widget.session.log;
        if (log.isEmpty) return const SizedBox.shrink();
        if (log.length != _shown) {
          _shown = log.length;
          _toEnd();
        }
        final p = context.palette;
        return Container(
          margin: const EdgeInsets.fromLTRB(BizSpacing.page, 8, BizSpacing.page, 0),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: p.border),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 4, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          tr('Conversation'),
                          style: TextStyle(color: p.teal, fontWeight: BizType.heavy, fontSize: BizType.readable),
                        ),
                      ),
                    ),
                    if (!widget.session.active)
                      BizTextButton(label: tr('Hide'), onPressed: widget.session.clearLog),
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: widget.maxHeight),
                child: ListView.builder(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  itemCount: log.length,
                  itemBuilder: (context, i) => _Line(line: log[i]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.line});

  final VoiceLine line;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = line.fromApp;
    return Semantics(
      label: app ? tr('BizAble: {text}', {'text': line.text}) : tr('You: {text}', {'text': line.text}),
      excludeSemantics: true,
      child: Align(
        alignment: app ? Alignment.centerLeft : Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.75),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: app ? p.tealLight : p.teal,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(14),
              topRight: const Radius.circular(14),
              bottomLeft: Radius.circular(app ? 4 : 14),
              bottomRight: Radius.circular(app ? 14 : 4),
            ),
          ),
          child: Text(
            line.text,
            style: TextStyle(color: app ? p.text : Colors.white, fontSize: BizType.body, height: 1.35),
          ),
        ),
      ),
    );
  }
}
