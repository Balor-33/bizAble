import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:biz_able_mobile/app/app_state.dart';
import 'package:biz_able_mobile/app/biz_able_app.dart';
import 'package:biz_able_mobile/app/biz_scaffold.dart';
import 'package:biz_able_mobile/app/floating_nav_bar.dart';
import 'package:biz_able_mobile/data/demo_business_repository.dart';
import 'package:biz_able_mobile/features/assistant/demo_entry_interpreter.dart';

void main() {
  // A fixed afternoon, so the seeded "today" records are all in the past.
  final now = DateTime(2026, 12, 14, 15);

  Future<AppState> pumpApp(
    WidgetTester tester,
    Size size, {
    bool onboarded = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final appState = AppState(
      repository: DemoBusinessRepository(now: now),
      onboarded: onboarded,
      clock: () => now,
    );
    await tester.pumpWidget(BizAbleApp(appState: appState));
    await tester.pumpAndSettle();
    return appState;
  }

  Finder navLabel(String label) => find.descendant(
    of: find.byType(FloatingNavBar),
    matching: find.text(label),
  );

  // flutter_test's byTooltip looks for the framework Tooltip type, not the
  // material_ui one this app uses, so match the message directly.
  Finder navTooltip(String label) => find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == label,
  );

  testWidgets('Onboarding leads to the dashboard as a guest', (tester) async {
    await pumpApp(tester, const Size(390, 844), onboarded: false);

    Future<void> tapText(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    expect(find.text('English'), findsWidgets);
    await tapText('Continue');
    expect(find.text('Simplified'), findsWidgets);
    await tapText('Continue');
    await tapText('Continue as guest');

    expect(find.text('Quick actions'), findsOneWidget);
  });

  testWidgets('Home shows today from the sample business', (tester) async {
    await pumpApp(tester, const Size(390, 844));

    expect(find.text('Guest mode · Sample business'), findsOneWidget);
    // 5 × 800 + 2 × 1,800 + 4 × 550
    expect(find.text('रु 9,800'), findsOneWidget);
    expect(find.text('3 sales'), findsOneWidget);
  });

  testWidgets('Phone width shows an icon-only navbar', (tester) async {
    await pumpApp(tester, const Size(390, 844));

    expect(navLabel('Transactions'), findsNothing);
    expect(navTooltip('Transactions'), findsOneWidget);

    await tester.tap(navTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Your business and preferences'), findsOneWidget);
  });

  testWidgets('Wide screens show navbar labels', (tester) async {
    await pumpApp(tester, const Size(900, 1000));

    expect(navLabel('Transactions'), findsOneWidget);
    expect(navLabel('Assistant'), findsOneWidget);
  });

  testWidgets('Assistant records the sample voice sale', (tester) async {
    final appState = await pumpApp(tester, const Size(390, 844));
    final before = appState.transactions.length;

    await tester.tap(navTooltip('Assistant'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try a sample sale'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use sample'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('SALE PREVIEW'), findsOneWidget);
    expect(find.text('रु 4,000'), findsOneWidget);

    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(find.text('SALE RECORDED'), findsOneWidget);
    expect(appState.transactions.length, before + 1);
    expect(appState.productById('dhaka-tote')!.stock, 0);
  });

  for (final textSize in [100, 150]) {
    testWidgets('Every screen lays out at phone width, $textSize% text', (
      tester,
    ) async {
      final appState = await pumpApp(tester, const Size(390, 844));
      appState.changeTextSize(textSize - 100);
      appState.setHighContrast(textSize > 100);
      await tester.pumpAndSettle();

      for (final tab in MainTab.values) {
        appState.selectTab(tab);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$tab');
      }

      final context = tester.element(find.byType(FloatingNavBar));
      for (final open in [openMarketing, openInsights, openAccessibility]) {
        open(context, appState);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        Navigator.of(context).pop();
        await tester.pumpAndSettle();
      }
    });
  }

  test('Interpreter understands the romanized Nepali sample', () {
    final repo = DemoBusinessRepository(now: now);
    final draft = ProductAwareInterpreter.interpret(
      'Aaja 5 ota jhola 800 rupaiya ko dar le beche.',
      repo.products,
    )!;
    expect(draft.productId, 'dhaka-tote');
    expect(draft.quantity, 5);
    expect(draft.amount, 4000);
  });
}
