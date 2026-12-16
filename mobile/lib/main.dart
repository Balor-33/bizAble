import 'package:flutter/widgets.dart';

import 'app/app_state.dart';
import 'app/biz_able_app.dart';
import 'data/api/backend.dart';
import 'data/demo_business_repository.dart';

/// `--dart-define=DEMO=true` runs on built-in sample data with no server.
const _demo = bool.fromEnvironment('DEMO');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final appState = _demo
      ? AppState(repository: DemoBusinessRepository())
      : AppState(backend: Backend.connect());
  runApp(BizAbleApp(appState: appState));
  appState.start();
}
