import 'package:material_ui/material_ui.dart';

import '../data/api/api_client.dart';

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
