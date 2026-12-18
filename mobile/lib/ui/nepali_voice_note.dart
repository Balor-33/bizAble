import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/phone_settings.dart';
import '../l10n/l10n.dart';
import 'biz_icon.dart';
import 'widgets.dart';

/// Shown where Nepali is chosen (first setup, Language and dates) when the phone
/// can't yet speak Nepali well. TalkBack and read-aloud use the phone's speech
/// engine; without a Nepali voice they spell Nepali out in an English voice.
///
/// It says what is missing and opens the screen that fixes it: the voice download,
/// Android's speech settings, or Google's speech engine in the Play Store. When the
/// person comes back to the app it checks again. It shows nothing while the voice is
/// fine or the phone can't tell (web, iOS, tests).
class NepaliVoiceNote extends StatefulWidget {
  const NepaliVoiceNote({super.key, this.padding = EdgeInsets.zero});

  final EdgeInsetsGeometry padding;

  @override
  State<NepaliVoiceNote> createState() => _NepaliVoiceNoteState();
}

class _NepaliVoiceNoteState extends State<NepaliVoiceNote> with WidgetsBindingObserver {
  NepaliVoice _voice = const NepaliVoice();

  /// The voice was missing at some point here, so "ready" is worth saying.
  bool _wasMissing = false;

  /// The fixing screen could not be opened.
  bool _couldNotOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the download or settings screen.
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final voice = await NepaliVoice.check();
    if (!mounted) return;
    setState(() {
      _voice = voice;
      _wasMissing |= voice.needsAction;
    });
  }

  Future<void> _fix() async {
    final opened = await NepaliVoice.get();
    if (!mounted) return;
    setState(() => _couldNotOpen = !opened);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ready = _voice.status == NepaliVoiceStatus.ready;
    if (!_voice.needsAction && !(ready && _wasMissing)) return const SizedBox.shrink();

    final engine = _voice.engine.isEmpty ? tr("Your phone's speech engine") : _voice.engine;
    final (String title, String body, String? action) = switch (_voice.status) {
      NepaliVoiceStatus.download => (
        tr('Add the Nepali voice'),
        tr("Your phone can speak Nepali, but its Nepali voice isn't downloaded yet. "
            'Until it is, TalkBack and read-aloud will mispronounce Nepali.'),
        tr('Download the Nepali voice'),
      ),
      NepaliVoiceStatus.unsupported when _voice.googleInstalled => (
        tr('Choose a speech engine with Nepali'),
        tr('{engine} has no Nepali voice. In speech settings, choose Speech Services by Google '
            'as the preferred engine, then come back here.', {'engine': engine}),
        tr('Open speech settings'),
      ),
      NepaliVoiceStatus.unsupported => (
        tr('Get a speech engine with Nepali'),
        tr("{engine} has no Nepali voice. Install Google's speech engine, which has one, "
            'then choose it in speech settings.', {'engine': engine}),
        tr("Get Google's speech engine"),
      ),
      _ => (
        tr('The Nepali voice is ready'),
        tr('TalkBack and read-aloud will now speak Nepali.'),
        null,
      ),
    };
    final background = ready ? p.successLight : p.yellowLight;
    final accent = ready ? p.success : p.yellowText;

    return Padding(
      padding: widget.padding,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(14),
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
                  BizIcon(ready ? BizIcons.check : BizIcons.speaker, color: accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: TextStyle(color: p.text, fontSize: BizType.body, fontWeight: BizType.semibold),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(body, style: TextStyle(color: p.text, fontSize: BizType.readable, height: 1.45)),
                        if (_couldNotOpen) ...[
                          const SizedBox(height: 6),
                          Text(
                            tr('That screen could not be opened. Open Android Settings, then Accessibility, '
                                'then Text-to-speech output.'),
                            style: TextStyle(color: p.error, fontSize: BizType.readable, height: 1.45),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (action != null) ...[
                const SizedBox(height: 12),
                BizButton(
                  label: action,
                  style: BizButtonStyle.secondary,
                  expand: true,
                  onPressed: _fix,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
