import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../app/biz_able_theme.dart';
import '../../app/format.dart';
import '../../domain/invoice.dart';
import '../../l10n/l10n.dart';
import '../../ui/widgets.dart';

/// eSewa's own green, for the pretend eSewa screen.
const _esewaGreen = Color(0xFF41A124);

/// The demo build's stand-in for the eSewa app: pay [payee] [amountPaisa], or cancel.
/// [answer] gets true when paid. Returns once the person has chosen.
Future<bool> showDemoEsewa(
  BuildContext context, {
  required int amountPaisa,
  required String payee,
  required void Function(bool paid) answer,
}) async {
  final paid = await showModalBottomSheet<bool>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    builder: (context) {
      final p = context.palette;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(color: _esewaGreen, shape: BoxShape.circle),
                        child: const Text('e', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tr('eSewa (demo)'),
                        style: TextStyle(color: p.text, fontSize: 20, fontWeight: BizType.bold),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                tr('Pay {amount} to {name}?', {'amount': Fmt.paisa(amountPaisa), 'name': payee}),
                style: TextStyle(color: p.text, fontSize: BizType.body),
              ),
              const SizedBox(height: 4),
              Text(
                tr('No real money moves: this stands in for the eSewa app.'),
                style: TextStyle(color: p.muted, fontSize: BizType.readable),
              ),
              const SizedBox(height: 18),
              BizButton(
                label: tr('Pay {amount}', {'amount': Fmt.paisa(amountPaisa)}),
                expand: true,
                onPressed: () => Navigator.of(context).pop(true),
              ),
              const SizedBox(height: 10),
              BizButton(
                label: tr('Cancel'),
                style: BizButtonStyle.secondary,
                expand: true,
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ),
      );
    },
  );
  answer(paid ?? false);
  return true;
}

/// Demo build: plays the customer who opens the pay link and pays [invoice] with eSewa.
class DemoCustomerPays extends StatelessWidget {
  const DemoCustomerPays({super.key, required this.appState, required this.invoice, required this.onPaid});

  final AppState appState;
  final Invoice invoice;
  final VoidCallback onPaid;

  @override
  Widget build(BuildContext context) {
    final demo = appState.backend?.demo;
    if (demo == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: BizTextButton(
        label: tr('Demo: the customer pays now'),
        semanticLabel: tr('Demo: {name} pays {amount} with eSewa now', {
          'name': invoice.party.name,
          'amount': Fmt.paisa(invoice.amountDuePaisa),
        }),
        onPressed: () {
          demo.customerPaysEsewa(invoice.id);
          onPaid();
        },
      ),
    );
  }
}
