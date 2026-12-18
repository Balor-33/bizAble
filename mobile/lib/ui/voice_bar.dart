import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/voice_session.dart';
import '../l10n/l10n.dart';
import 'biz_icon.dart';
import 'widgets.dart';

/// Where a spoken conversation is: the app speaking, listening (with Done), or working out
/// what was said. Stop ends it; what was filled in stays on screen.
class VoiceBar extends StatelessWidget {
  const VoiceBar({super.key, required this.session, required this.language, this.showPrompt = true});

  final VoiceSession session;

  /// The app's language, as its own name ("नेपाली").
  final String language;

  /// Shows what the app asked. Off where the question is already on screen (the chat).
  final bool showPrompt;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final step = session.step;
        if (step == VoiceStep.idle) return const SizedBox.shrink();
        final p = context.palette;
        final still = MediaQuery.disableAnimationsOf(context);
        final listening = step == VoiceStep.listening;
        final (icon, color, text) = switch (step) {
          VoiceStep.speaking => (BizIcons.volume, p.teal, tr('Asking…')),
          VoiceStep.listening => (BizIcons.mic, p.error, tr('Listening in {language}…', {'language': language})),
          _ => (BizIcons.mic, p.teal, tr('Working out what you said…')),
        };
        return Container(
          margin: const EdgeInsets.fromLTRB(BizSpacing.page, 8, BizSpacing.page, 0),
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          decoration: BoxDecoration(
            color: listening ? p.errorLight : p.tealLight,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
          Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  child: Center(
                    child: step == VoiceStep.working && !still
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                          )
                        : BizIcon(icon, color: Colors.white, size: 20),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The question, for those who read it rather than hear it.
                    if (showPrompt && session.prompt != null && step != VoiceStep.working)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(session.prompt!, style: TextStyle(color: p.text, fontSize: BizType.readable)),
                      ),
                    Text(text, style: TextStyle(fontWeight: BizType.bold, color: p.text)),
                    if (listening)
                      ExcludeSemantics(
                        child: Text(
                          tr('Stops when you stop talking. {seconds} s', {'seconds': '${session.seconds}'}),
                          style: TextStyle(color: p.muted, fontSize: BizType.readable),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          // Their own row, so large text and long Nepali labels never squeeze them.
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              BizTextButton(label: tr('Stop'), icon: BizIcons.close, onPressed: session.stop),
              if (listening)
                BizTextButton(label: tr('Done'), icon: BizIcons.check, onPressed: session.done),
            ],
          ),
            ],
          ),
        );
      },
    );
  }
}
