import 'package:flutter/widgets.dart';

import 'app/app_state.dart';
import 'app/biz_able_app.dart';
import 'data/demo_business_repository.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(BizAbleApp(appState: AppState(repository: DemoBusinessRepository())));
}
