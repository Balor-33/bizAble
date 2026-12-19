import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/voice_session.dart';
import '../l10n/l10n.dart';
import 'biz_icon.dart';
import 'widgets.dart';

/// Where a spoken conversation is: the app speaking, listening, paused, or working out what
/// was said. Large buttons: Done (finished speaking), Pause and Resume, and Stop, which ends
/// it; what was filled in stays on screen.
class VoiceBar extends StatelessWidget {
  const VoiceBar({super.key, required this.session, required this.language, this.showPrompt = true});

  final VoiceSession session;

  /// The app's language, as its own name ("नेपाली").
  final String language;

  /// Shows what the app asked. Off where the question is already on screen (a conversation).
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
        final paused = step == VoiceStep.paused;
        final (icon, color, text) = switch (step) {
          VoiceStep.speaking => (BizIcons.volume, p.teal, tr('Asking…')),
          VoiceStep.listening => (BizIcons.mic, p.error, tr('Listening in {language}…', {'language': language})),
          VoiceStep.paused => (BizIcons.pause, p.muted, tr('Paused. Nothing is heard until you resume.')),
          _ => (BizIcons.mic, p.teal, tr('Working out what you said…')),
        };
        Widget button(String label, BizIcons icon, VoidCallback onPressed, {bool main = false}) => Expanded(
          flex: main ? 3 : 2,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: BizButton(
                label: label,
                icon: icon,
                style: main ? BizButtonStyle.primary : BizButtonStyle.secondary,
                expand: true,
                onPressed: onPressed,
              ),
            ),
          ),
        );
        return Container(
          margin: const EdgeInsets.fromLTRB(BizSpacing.page, 8, BizSpacing.page, 0),
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
          decoration: BoxDecoration(
            color: listening ? p.errorLight : p.tealLight,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ExcludeSemantics(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      child: Center(
                        child: step == VoiceStep.working && !still
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                              )
                            : BizIcon(icon, color: Colors.white, size: 22),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      liveRegion: !listening,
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
                  ),
                ],
              ),
              if (step != VoiceStep.working) ...[
                const SizedBox(height: 12),
                // Their own row, wide and tall, so they are easy to hit while talking.
                Row(
                  children: [
                    if (listening) button(tr('Done'), BizIcons.check, session.done, main: true),
                    if (paused)
                      button(tr('Resume'), BizIcons.play, session.resume, main: true)
                    else
                      button(tr('Pause'), BizIcons.pause, session.pause),
                    button(tr('Stop'), BizIcons.close, session.stop),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
