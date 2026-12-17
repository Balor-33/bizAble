import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/format.dart';

/// Asks how much was paid, up to [duePaisa]: everything (the default) or a
/// part. Returns paisa, or null when cancelled.
Future<int?> askPaymentAmount(
  BuildContext context, {
  required String title,
  required int duePaisa,
  String confirm = 'Record payment',
}) => showDialog<int>(
  context: context,
  builder: (_) => _PaymentAmountDialog(title: title, duePaisa: duePaisa, confirm: confirm),
);

class _PaymentAmountDialog extends StatefulWidget {
  const _PaymentAmountDialog({required this.title, required this.duePaisa, required this.confirm});

  final String title;
  final int duePaisa;
  final String confirm;

  @override
  State<_PaymentAmountDialog> createState() => _PaymentAmountDialogState();
}

class _PaymentAmountDialogState extends State<_PaymentAmountDialog> {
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

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Still owed: ${Fmt.paisa(widget.duePaisa)}. Change the amount if only part was paid.'),
          const SizedBox(height: 12),
          TextFormField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            decoration: const InputDecoration(labelText: 'Amount paid (रु)'),
            onFieldSubmitted: (_) => _submit(),
            validator: (text) {
              final paisa = _paisa(text ?? '');
              if (paisa == null || paisa <= 0) return 'Enter the amount paid';
              if (paisa > widget.duePaisa) return 'At most ${Fmt.paisa(widget.duePaisa)}';
              return null;
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      TextButton(onPressed: _submit, child: Text(widget.confirm)),
    ],
  );
}
