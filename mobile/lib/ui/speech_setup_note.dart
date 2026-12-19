import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/speech_input.dart';
import '../l10n/l10n.dart';
import 'biz_icon.dart';
import 'widgets.dart';

/// Setting up voice input during onboarding: the speech models are copied out of the app
/// once, which takes a little while. The owner can keep going meanwhile. Only the end
/// (ready, or failed) is a live region, so a screen reader isn't read every percent.
class SpeechSetupNote extends StatelessWidget {
  const SpeechSetupNote({super.key, required this.input});

  final SpeechInput input;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: input,
    builder: (context, _) {
      final p = context.palette;
      final setup = input.setup;
      if (setup == SpeechSetup.unavailable || setup == SpeechSetup.unknown) return const SizedBox.shrink();
      final percent = (input.progress * 100).floor();
      final (String text, Color background, Color accent, BizIcons icon) = switch (setup) {
        SpeechSetup.done => (
          tr('Voice input is ready. Tap the mic in the Assistant, Sell or Buy stock, and speak in Nepali or English.'),
          p.successLight,
          p.success,
          BizIcons.check,
        ),
        SpeechSetup.failed => (
          tr('Voice input could not be set up on this phone. You can still type.'),
          p.errorLight,
          p.error,
          BizIcons.mic,
        ),
        _ => (
          tr('Setting up voice input on this phone: {percent}%. You can keep going.', {'percent': '$percent'}),
          p.tealLight,
          p.teal,
          BizIcons.mic,
        ),
      };
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Semantics(
          container: true,
          liveRegion: setup == SpeechSetup.done || setup == SpeechSetup.failed,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
              border: p.highContrast ? Border.all(color: p.text, width: 1.5) : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    BizIcon(icon, color: accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(text, style: TextStyle(color: p.text, fontSize: BizType.readable, height: 1.45)),
                    ),
                  ],
                ),
                if (setup == SpeechSetup.running) ...[
                  const SizedBox(height: 10),
                  ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: input.progress,
                        minHeight: 6,
                        color: p.teal,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ),
                ],
                if (setup == SpeechSetup.failed) ...[
                  const SizedBox(height: 8),
                  BizButton(
                    label: tr('Try again'),
                    style: BizButtonStyle.secondary,
                    onPressed: input.prepare,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
