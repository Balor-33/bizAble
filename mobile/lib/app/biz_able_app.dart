import 'package:material_ui/material_ui.dart';

import '../features/onboarding/onboarding_screen.dart';
import 'app_state.dart';
import 'biz_able_theme.dart';
import 'main_shell.dart';
import '../ui/widgets.dart';

class BizAbleApp extends StatelessWidget {
  const BizAbleApp({super.key, required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) => MaterialApp(
        title: 'BizAble',
        debugShowCheckedModeBanner: false,
        theme: BizAbleTheme.light(highContrast: appState.highContrast),
        builder: (context, child) {
          final media = MediaQuery.of(context);
          final systemScale = media.textScaler.scale(1);
          return MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(systemScale * appState.textScale),
              disableAnimations:
                  media.disableAnimations || appState.reduceMotion,
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: switch (appState.status) {
          AppStatus.starting => _Launch(waking: appState.serverWaking),
          AppStatus.failed => _Launch(error: appState.startError, onRetry: appState.start),
          AppStatus.ready when appState.onboarded => MainShell(appState: appState),
          AppStatus.ready => OnboardingScreen(appState: appState),
        },
      ),
    );
  }
}

/// While a saved sign-in is checked, or when the server could not be reached.
class _Launch extends StatelessWidget {
  const _Launch({this.error, this.onRetry, this.waking = false});

  final String? error;

  /// The server is slow to answer: it is probably starting up.
  final bool waking;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LogoMark(size: 64),
                const SizedBox(height: 20),
                if (error == null) ...[
                  Semantics(
                    label: 'Opening BizAble',
                    child: CircularProgressIndicator(color: p.teal),
                  ),
                  if (waking) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        'Waking up the server… The first time after a quiet spell this can take up to a minute.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.muted, fontSize: BizType.body),
                      ),
                    ),
                  ],
                ] else ...[
                  Text(
                    error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.text, fontSize: BizType.body),
                  ),
                  const SizedBox(height: 16),
                  BizButton(label: 'Try again', onPressed: onRetry),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
