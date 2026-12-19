import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/speech_input.dart';
import '../../app/voice_session.dart';
import '../../l10n/l10n.dart';
import '../../ui/biz_icon.dart';
import '../../ui/voice_bar.dart';
import '../../ui/voice_conversation.dart';
import '../../ui/widgets.dart';
import 'voice_form.dart';

/// Filling a form by voice, for a form's State: the conversation ([voice]), whether it is
/// running, and starting and stopping it. The form describes itself as a [VoiceForm].
mixin VoiceFill<T extends StatefulWidget> on State<T> {
  /// The app, for speaking, listening and the inventory.
  AppState get voiceApp;

  VoiceSession? _voice;

  /// The conversation: its questions are said even without Voice Assisted, and shown.
  VoiceSession get voice => _voice ??= VoiceSession(voiceApp, conversation: true);

  bool voiceRunning = false;

  /// Speech can be used here at all (not the web demo).
  bool get canSpeak => voiceApp.speechInput.available || voiceApp.speechInput.onlineOn;

  /// Fills [form] by voice, one field at a time, then reads it back and saves on yes.
  /// [first]: something already said for it (in the Assistant).
  Future<void> fillByVoice(VoiceForm form, {Heard? first}) async {
    if (voiceRunning) return;
    setState(() => voiceRunning = true);
    voice.clearLog();
    final app = voiceApp;
    try {
      await WaterfallVoice(
        talk: voice,
        reader: FieldReader(products: app.products, metrics: app.metrics),
        form: form,
        running: () => mounted && voiceRunning,
      ).run(first: first);
    } catch (e, stack) {
      // Never lost: the form stays as filled, and the owner is told.
      debugPrint('Voice form stopped: $e\n$stack');
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(tr('Voice stopped because something went wrong. What is filled in stays on screen.')),
        ));
      }
    } finally {
      if (mounted) setState(() => voiceRunning = false);
    }
  }

  Future<void> stopVoice() async {
    setState(() => voiceRunning = false);
    await _voice?.stop();
  }

  @override
  void dispose() {
    _voice?.stop();
    _voice?.dispose();
    super.dispose();
  }
}

/// The conversation so far and where it is (speaking, listening, paused), with Done, Pause
/// and Stop. Put at the top of a form.
class VoiceFillPanel extends StatelessWidget {
  const VoiceFillPanel({super.key, required this.session, required this.app, this.maxHeight = 200});

  final VoiceSession session;
  final AppState app;
  final double maxHeight;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VoiceConversation(session: session, maxHeight: maxHeight),
          VoiceBar(session: session, language: app.language.label, showPrompt: false),
        ],
      );
}

/// "Fill by voice" (or "Stop voice" while it runs), with a line saying how it works.
class VoiceFillButton extends StatelessWidget {
  const VoiceFillButton({super.key, required this.running, required this.onStart, required this.onStop, this.help});

  final bool running;
  final VoidCallback onStart;
  final VoidCallback onStop;

  /// Shown under the button; a general line when null.
  final String? help;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BizButton(
          label: running ? tr('Stop voice') : tr('Fill by voice'),
          icon: running ? BizIcons.close : BizIcons.mic,
          style: BizButtonStyle.secondary,
          expand: true,
          onPressed: running ? onStop : onStart,
        ),
        const SizedBox(height: 6),
        Text(
          help ?? tr('BizAble asks for each field in turn. Answer each one; say skip to leave one empty, or cancel to stop. It reads the form back and saves when you say yes.'),
          style: TextStyle(color: p.muted, fontSize: BizType.readable),
        ),
      ],
    );
  }
}

/// The business's details (its name, the owner's name, where it is) as voice fields: the
/// same in setup and in Profile.
List<VoiceField> businessVoiceFields({
  required TextEditingController business,
  required TextEditingController owner,
  required TextEditingController location,
  required void Function(VoidCallback) update,
  bool locationOptional = true,
}) {
  VoiceField text(String id, TextEditingController c, String label, String question, {bool optional = false}) => VoiceField(
        id: id,
        kind: FieldKind.text,
        label: label,
        question: question,
        optional: optional,
        value: () => c.text.trim(),
        apply: (a) {
          update(() => c.text = a.text!);
          return null;
        },
      );
  return [
    text('business', business, tr('Business name'), tr('What is your business called?')),
    text('owner', owner, tr('Your name'), tr('What is your name?')),
    text('location', location, tr('Location'), tr('Where is your business? Say the town or area.'), optional: locationOptional),
  ];
}

/// A voice form made of [fields] and saved by [onSave]: for a short form that needs no more.
class SimpleVoiceForm extends VoiceForm {
  SimpleVoiceForm(this._fields, this._save, {this.confirm = true});

  final List<VoiceField> Function() _fields;
  final Future<bool> Function() _save;
  final bool confirm;

  @override
  List<VoiceField> fields() => _fields();

  @override
  bool get confirmFirst => confirm;

  @override
  Future<bool> save() => _save();
}

/// Asks for a line of words, typed or said ("Reason for the dealer"). Returns the words when
/// [confirm] is chosen (or once they are said), or null.
Future<String?> askTextWithVoice(
  BuildContext context, {
  required AppState appState,
  required String title,
  required String label,
  required String question,
  required String confirm,
  required String cancel,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _VoiceTextDialog(
        appState: appState,
        title: title,
        label: label,
        question: question,
        confirm: confirm,
        cancel: cancel,
      ),
    );

class _VoiceTextDialog extends StatefulWidget {
  const _VoiceTextDialog({
    required this.appState,
    required this.title,
    required this.label,
    required this.question,
    required this.confirm,
    required this.cancel,
  });

  final AppState appState;
  final String title, label, question, confirm, cancel;

  @override
  State<_VoiceTextDialog> createState() => _VoiceTextDialogState();
}

class _VoiceTextDialogState extends State<_VoiceTextDialog> with VoiceFill<_VoiceTextDialog> {
  final _text = TextEditingController();

  @override
  AppState get voiceApp => widget.appState;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<bool> _done() async {
    Navigator.of(context).pop(_text.text.trim());
    return true;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _text,
                autofocus: !canSpeak,
                decoration: InputDecoration(labelText: widget.label),
              ),
              if (canSpeak) ...[
                VoiceFillPanel(session: voice, app: widget.appState, maxHeight: 120),
                const SizedBox(height: 8),
                BizButton(
                  label: voiceRunning ? tr('Stop voice') : tr('Say it'),
                  icon: voiceRunning ? BizIcons.close : BizIcons.mic,
                  style: BizButtonStyle.secondary,
                  expand: true,
                  onPressed: voiceRunning
                      ? stopVoice
                      : () => fillByVoice(SimpleVoiceForm(
                            () => [
                              VoiceField(
                                id: 'text',
                                kind: FieldKind.text,
                                label: widget.label,
                                question: widget.question,
                                value: () => _text.text.trim(),
                                apply: (a) {
                                  setState(() => _text.text = a.text!);
                                  return null;
                                },
                              ),
                            ],
                            _done,
                          )),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(widget.cancel)),
          TextButton(onPressed: _done, child: Text(widget.confirm)),
        ],
      );
}
