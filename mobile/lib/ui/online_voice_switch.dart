import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../app/biz_able_theme.dart';
import '../l10n/l10n.dart';

/// Online voice, on or off. Said plainly during setup and in Settings: when it is on, what
/// the owner says to BizAble is sent to ElevenLabs (through BizAble's server) to be turned
/// into text, and the app's questions are spoken in its voice. Off, all of it stays on the
/// phone. Hidden in the offline demo, which has no server.
class OnlineVoiceSwitch extends StatelessWidget {
  const OnlineVoiceSwitch({super.key, required this.appState, this.padding = EdgeInsets.zero});

  final AppState appState;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appState,
    builder: (context, _) {
      if (!appState.onlineVoiceOffered) return const SizedBox.shrink();
      final p = context.palette;
      return Padding(
        padding: padding,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: appState.onlineVoice,
          onChanged: appState.setOnlineVoice,
          title: Text(tr('Online voice (ElevenLabs)'), style: TextStyle(fontWeight: BizType.bold, color: p.text)),
          subtitle: Text(
            appState.onlineVoice
                ? tr('Clearer listening and a natural voice. What you say to BizAble goes to ElevenLabs through BizAble’s server; BizAble doesn’t keep it. Without internet, the phone does it.')
                : tr('Off: everything you say stays on this phone, and the phone’s own voice asks the questions.'),
            style: TextStyle(color: p.muted, fontSize: BizType.readable, height: 1.4),
          ),
        ),
      );
    },
  );
}
