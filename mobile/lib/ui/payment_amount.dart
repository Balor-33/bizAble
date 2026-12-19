import 'package:flutter/services.dart';
import 'latin_digits.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../app/format.dart';
import '../features/voice/voice_fill_ui.dart';
import '../features/voice/voice_form.dart';
import '../l10n/l10n.dart';
import 'biz_icon.dart';
import 'widgets.dart';

/// Asks how much was paid, up to [duePaisa]: everything (the default) or a
/// part. Returns paisa, or null when cancelled. With [appState], the amount can be said.
Future<int?> askPaymentAmount(
  BuildContext context, {
  required String title,
  required int duePaisa,
  String? confirm,
  AppState? appState,
}) => showDialog<int>(
  context: context,
  builder: (_) => _PaymentAmountDialog(
    title: title,
    duePaisa: duePaisa,
    confirm: confirm ?? tr('Record payment'),
    appState: appState,
  ),
);

class _PaymentAmountDialog extends StatefulWidget {
  const _PaymentAmountDialog({required this.title, required this.duePaisa, required this.confirm, this.appState});

  final String title;
  final int duePaisa;
  final String confirm;
  final AppState? appState;

  @override
  State<_PaymentAmountDialog> createState() => _PaymentAmountDialogState();
}

class _PaymentAmountDialogState extends State<_PaymentAmountDialog> with VoiceFill<_PaymentAmountDialog> {
  @override
  AppState get voiceApp => widget.appState!;

  bool get _voice => widget.appState != null && canSpeak;

  /// One field: the amount (everything still owed unless another is said), then saved.
  late final _form1 = _AmountVoice(this);

  VoiceField get _amountField => VoiceField(
        id: 'amount',
        kind: FieldKind.money,
        max: widget.duePaisa / 100,
        label: tr('Amount paid'),
        question: tr('How much was paid? Up to {amount}. Say a number, or all.', {'amount': Fmt.paisa(widget.duePaisa)}),
        value: () => _amount.text.trim().isEmpty ? null : tr('{rate} rupees', {'rate': _amount.text.trim()}),
        apply: (a) {
          final paisa = (a.number! * 100).round();
          if (paisa <= 0) return tr('Enter the amount paid');
          if (paisa > widget.duePaisa) return tr('At most {amount}', {'amount': Fmt.paisa(widget.duePaisa)});
          setState(() => _amount.text = _text(paisa));
          return null;
        },
      );

  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: _text(widget.duePaisa));

  static String _text(int paisa) =>
      paisa % 100 == 0 ? '${paisa ~/ 100}' : (paisa / 100).toStringAsFixed(2);

  /// "1,250.5" → 125050; null when it is not an amount.
  static int? _paisa(String text) {
    final value = double.tryParse(text.replaceAll(',', '').trim());
    return value == null ? null : (value * 100).round();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.of(context).pop(_paisa(_amount.text));
  }

  Future<bool> _saveByVoice() async {
    if (!_form.currentState!.validate()) return false;
    _submit();
    return true;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Still owed: {v1}. Change the amount if only part was paid.', {'v1': Fmt.paisa(widget.duePaisa)})),
          if (_voice) ...[
            VoiceFillPanel(session: voice, app: widget.appState!, maxHeight: 120),
            const SizedBox(height: 8),
            BizButton(
              label: voiceRunning ? tr('Stop voice') : tr('Say the amount'),
              icon: voiceRunning ? BizIcons.close : BizIcons.mic,
              style: BizButtonStyle.secondary,
              expand: true,
              onPressed: voiceRunning ? stopVoice : () => fillByVoice(_form1),
            ),
          ],
          const SizedBox(height: 12),
          TextFormField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [const LatinDigits(), FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            decoration: InputDecoration(labelText: tr('Amount paid (रु)')),
            onFieldSubmitted: (_) => _submit(),
            validator: (text) {
              final paisa = _paisa(text ?? '');
              if (paisa == null || paisa <= 0) return tr('Enter the amount paid');
              if (paisa > widget.duePaisa) return tr('At most {amount}', {'amount': Fmt.paisa(widget.duePaisa)});
              return null;
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
      TextButton(onPressed: _submit, child: Text(widget.confirm)),
    ],
  );
}

/// The amount dialog as a voice form: one field, saved once it is said.
class _AmountVoice extends VoiceForm {
  _AmountVoice(this.dialog);
  final _PaymentAmountDialogState dialog;

  @override
  List<VoiceField> fields() => [dialog._amountField];

  @override
  bool get confirmFirst => false;

  @override
  Future<bool> save() => dialog._saveByVoice();
}
