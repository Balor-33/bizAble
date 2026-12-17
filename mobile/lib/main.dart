import 'package:flutter/widgets.dart';

import 'app/app_state.dart';
import 'app/biz_able_app.dart';
import 'data/api/backend.dart';

/// `--dart-define=DEMO=true` runs on a sample shop answered on the phone, with no server.
const _demo = bool.fromEnvironment('DEMO');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final appState = _demo
      ? AppState(backend: Backend.demo())
      : AppState(backend: Backend.connect());
  runApp(BizAbleApp(appState: appState));
  appState.start();
}
