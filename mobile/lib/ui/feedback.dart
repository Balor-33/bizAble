import 'package:material_ui/material_ui.dart';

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

/// Saves a sale or purchase and says so. Without signal it is kept on the
/// phone and sent later, and the message says that instead.
Future<BusinessTransaction?> saveRecord(BuildContext context, AppState app, TransactionDraft draft) async {
  final messenger = ScaffoldMessenger.of(context);
  final saved = await attempt(context, () => app.recordDraft(draft));
  if (saved != null) {
    final text = saved.isPending
        ? '${draft.description} saved on this phone. It will be sent when you are back online.'
        : '${draft.description} saved.';
    messenger.showSnackBar(SnackBar(content: Text(text)));
    if (app.voice) app.speak(text);
  }
  return saved;
}
