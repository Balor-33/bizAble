import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../app/app_state.dart';
import '../data/api/api_client.dart';
import '../domain/business_transaction.dart';
import '../domain/transaction_draft.dart';

/// Runs [work]; a server or network error is shown as a snack bar and
/// gives null. [done] is shown when it worked.
Future<T?> attempt<T>(BuildContext context, Future<T> Function() work, {String? done}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final result = await work();
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    return result;
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return null;
  }
}

/// A cash payment, said so: sent now, or without signal kept on the phone and
/// sent later. Returns the server's answer; `kept` when it waits on the phone;
/// null when it failed (the message is shown).
Future<({Map<String, dynamic>? data, bool kept})?> savePayment(
  BuildContext context,
  AppState app, {
  required String path,
  required Map<String, dynamic> body,
  required String description,
  required int amountPaisa,
  required bool moneyIn,
  required String done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final data = await app.payOrKeep(
      path,
      body,
      description: description,
      amountPaisa: amountPaisa,
      moneyIn: moneyIn,
    );
    final text = data == null
        ? tr('{what} saved on this phone. It will be sent when you are back online.', {'what': description})
        : done;
    messenger.showSnackBar(SnackBar(content: Text(text)));
    if (app.voice) app.speak(text);
    return (data: data, kept: data == null);
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return null;
  }
}

/// Saves a sale or purchase and says so. Without signal it is kept on the
/// phone and sent later, and the message says that instead.
Future<BusinessTransaction?> saveRecord(BuildContext context, AppState app, TransactionDraft draft) async {
  final messenger = ScaffoldMessenger.of(context);
  final saved = await attempt(context, () => app.recordDraft(draft));
  if (saved != null) {
    final text = saved.isPending
        ? tr('{what} saved on this phone. It will be sent when you are back online.', {'what': draft.description})
        : tr('{what} saved.', {'what': draft.description});
    messenger.showSnackBar(SnackBar(content: Text(text)));
    if (app.voice) app.speak(text);
  }
  return saved;
}
