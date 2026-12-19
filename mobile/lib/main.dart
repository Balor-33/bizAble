import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/app_state.dart';
import 'app/biz_able_app.dart';
import 'data/api/backend.dart';
import 'features/invoices/form_tagger.dart';

/// `--dart-define=DEMO=true` runs on a sample shop answered on the phone, with no server.
const _demo = bool.fromEnvironment('DEMO');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // An error nothing caught is written to the log; the app keeps running.
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Uncaught: $error\n$stack');
    return true;
  };
  final appState = _demo
      ? AppState(backend: Backend.demo())
      : AppState(backend: Backend.connect());
  runApp(BizAbleApp(appState: appState));
  appState.start();
  unawaited(_loadFormModel());
}

/// BizAble's model for spoken forms (about 1 MB, in the app). Until it is read, and if it
/// can't be, the phone's rules work out what was said.
Future<void> _loadFormModel() async {
  try {
    FormTagger.current = FormTagger.fromBytes(await rootBundle.load('assets/nlu/form_tagger.bin'));
  } catch (e) {
    debugPrint('Form model not loaded, using the rules: $e');
  }
}
