import 'package:material_ui/material_ui.dart';

import '../features/insights/insights_screen.dart';
import '../features/settings/accessibility_screen.dart';
import '../features/sync/pending_sheet.dart';
import '../ui/biz_icon.dart';
import '../ui/widgets.dart';
import 'app_state.dart';
import 'biz_able_theme.dart';
import '../l10n/l10n.dart';

/// Page frame shared by every screen: the Voice Assisted "Read screen summary" bar and the speech status bar.
class BizScaffold extends StatelessWidget {
  const BizScaffold({
    super.key,
    required this.appState,
    required this.body,
    this.summary,
    this.bottomNavigationBar,
    this.background,
  });

  final AppState appState;
  final Widget body;

  /// Read aloud by "Read screen summary" when Voice Assisted is on.
  final String? summary;
  final Widget? bottomNavigationBar;
  final Color? background;


  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: background ?? p.background,
      extendBody: bottomNavigationBar != null,
      bottomNavigationBar: bottomNavigationBar,
      body: Column(
        children: [
          if (appState.voice && summary != null)
            _Bar(
              child: BizTextButton(
                label: tr('Read screen summary'),
                icon: BizIcons.speaker,
                onPressed: () => appState.speak(summary!),
              ),
            ),
          SpeechStatusBar(appState: appState),
          OfflineBar(appState: appState),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border(bottom: BorderSide(color: context.palette.border)),
    ),
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Align(alignment: Alignment.centerLeft, child: child),
      ),
    ),
  );
}

/// Shows read-aloud problems and a "Stop reading" button while speaking.
class SpeechStatusBar extends StatelessWidget {
  const SpeechStatusBar({super.key, required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final speech = appState.speech;
    return ListenableBuilder(
      listenable: speech,
      builder: (context, _) {
        if (!speech.speaking && speech.status.isEmpty) {
          return const SizedBox.shrink();
        }
        return Semantics(
          liveRegion: true,
          child: _Bar(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (speech.status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      speech.status,
                      style: TextStyle(
                        color: context.palette.text,
                        fontSize: BizType.readable,
                      ),
                    ),
                  ),
                if (speech.speaking)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: BizButton(
                      label: tr('Stop reading'),
                      icon: BizIcons.pause,
                      style: BizButtonStyle.secondary,
                      onPressed: speech.stop,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

Future<void> showAccessibilitySheet(BuildContext context, AppState appState) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    barrierColor: const Color(0x8C071A23),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    constraints: BoxConstraints(
      maxWidth: 480,
      maxHeight: MediaQuery.sizeOf(context).height * 0.88,
    ),
    builder: (sheetContext) => ListenableBuilder(
      listenable: appState,
      builder: (sheetContext, _) {
        final p = sheetContext.palette;
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 26),
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                margin: const EdgeInsets.only(bottom: 18),
                decoration: BoxDecoration(
                  color: const Color(0xFFC5CFD4),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      tr('Accessibility'),
                      style: TextStyle(fontSize: 22, fontWeight: BizType.bold, color: p.text),
                    ),
                  ),
                ),
                BizIconButton(
                  icon: BizIcons.close,
                  label: tr('Close accessibility settings'),
                  bordered: false,
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // One list: each switch is the whole setting. (Preset cards above it used to
            // switch the very same things, which read as two sets of settings.)
            GroupedList(
              children: [
                TextSizeRow(appState: appState),
                ...settingToggles(appState),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                BizTextButton(
                  label: tr('Back to standard'),
                  semanticLabel: tr('Back to standard: turn these off and reset text size'),
                  onPressed: appState.isPresetSelected(Preset.standard)
                      ? null
                      : () => appState.selectPreset(Preset.standard),
                ),
                BizTextButton(
                  label: tr('More settings'),
                  semanticLabel: tr('Open full accessibility settings'),
                  icon: BizIcons.settings,
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    openAccessibility(context, appState);
                  },
                ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

// ------------------------------------------------------------------ Routes --

Future<void> _push(BuildContext context, AppState appState, Widget page) {
  appState.speech.stop();
  return Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => page));
}

Future<void> openInsights(BuildContext context, AppState appState) =>
    _push(context, appState, InsightsScreen(appState: appState));

Future<void> openAccessibility(BuildContext context, AppState appState) =>
    _push(context, appState, AccessibilityScreen(appState: appState));

/// Bottom padding for scrolling pages so the last item clears the floating
/// nav bar.
double scrollBottomPadding(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom + 84;
