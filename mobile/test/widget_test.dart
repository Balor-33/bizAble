import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:biz_able_mobile/app/app_state.dart';
import 'package:biz_able_mobile/app/biz_able_app.dart';
import 'package:biz_able_mobile/app/biz_scaffold.dart';
import 'package:biz_able_mobile/app/floating_nav_bar.dart';
import 'package:biz_able_mobile/data/demo_business_repository.dart';
import 'package:biz_able_mobile/domain/business_metrics.dart';
import 'package:biz_able_mobile/domain/business_transaction.dart';
import 'package:biz_able_mobile/domain/product.dart';
import 'package:biz_able_mobile/domain/transaction_draft.dart';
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

    expect(navLabel('Sales & Purchases'), findsNothing);
    expect(navTooltip('Sales & Purchases'), findsOneWidget);

    await tester.tap(navTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Your business and preferences'), findsOneWidget);
  });

  testWidgets('Wide screens show navbar labels', (tester) async {
    await pumpApp(tester, const Size(900, 1000));

    expect(navLabel('Sales & Purchases'), findsOneWidget);
    expect(navLabel('Assistant'), findsOneWidget);
  });

  testWidgets('Assistant asks which product, with the choices in view', (
    tester,
  ) async {
    final appState = await pumpApp(tester, const Size(375, 812));
    final before = appState.transactions.length;

    await tester.tap(navTooltip('Assistant'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'sold 2 caps');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    // The buttons must be on screen above the message box, not scrolled out of view.
    final choice = find.text('Woven coin purse');
    expect(choice, findsOneWidget);
    final box = tester.getRect(find.byType(TextField));
    expect(tester.getRect(choice).bottom, lessThanOrEqualTo(box.top));

    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(find.text('SALE PREVIEW'), findsOneWidget);
    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(appState.transactions.length, before + 1);
    expect(appState.transactions.first.productId, 'coin-purse');
  });

  testWidgets('Assistant records a typed sale within stock', (tester) async {
    final appState = await pumpApp(tester, const Size(390, 844));
    final before = appState.transactions.length;

    await tester.tap(navTooltip('Assistant'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'Sold 3 dhaka tote bags for 800 each',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('SALE PREVIEW'), findsOneWidget);
    expect(find.text('रु 2,400'), findsOneWidget);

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
      for (final open in [openInsights, openAccessibility]) {
        open(context, appState);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        Navigator.of(context).pop();
        await tester.pumpAndSettle();
      }
    });
  }

  group('Assistant', () {
    final repo = DemoBusinessRepository(now: now);
    final brain = AssistantBrain(
      products: repo.products,
      metrics: BusinessMetrics(repo.transactions, now: now),
    );

    String text(String message) => (brain.respond(message) as TextReply).text;
    TransactionDraft draft(String message) =>
        (brain.respond(message) as DraftReply).draft;

    test('understands romanized Nepali', () {
      final d = draft('Aaja 2 ota jhola 800 rupaiya ko dar le beche.');
      expect(d.productId, 'dhaka-tote');
      expect(d.quantity, 2);
      expect(d.amount, 1600);
    });

    test('uses the selling price when none is said', () {
      final d = draft('sold 2 coin purses by esewa');
      expect(d.productId, 'coin-purse');
      expect(d.amount, 1100);
      expect(d.paymentMethod, 'eSewa');
    });

    test('a total price is split per item', () {
      expect(draft('sold 2 laptop sleeves for 3400').unitPrice, 1700);
    });

    test('will not sell more than is in stock', () {
      expect(text('sold 5 dhaka tote bags'), contains('only have 3'));
      expect(draft('sold 3 dhaka tote bags').quantity, 3);
    });

    test('asks which product when the name is not in the inventory', () {
      final ask = brain.respond('sold 2 noodles') as ChoiceReply;
      expect(ask.text, contains('“noodles”'));
      expect(ask.choices, hasLength(4));
      final d = (brain.respond(
        ask.message,
        product: ask.choices.firstWhere((p) => p.id == 'coin-purse'),
      ) as DraftReply).draft;
      expect(d.productId, 'coin-purse');
      expect(d.quantity, 2);
    });

    test('finds a product by a typo or without its spaces', () {
      expect(draft('sold 1 lokta jornal').productId, 'lokta-journal');
      expect(draft('sold 1 dhakatote').productId, 'dhaka-tote');
    });

    test('asks which one when two products fit', () {
      final two = AssistantBrain(
        products: [
          for (final (id, name) in [
            ('basmati', 'Basmati Rice'),
            ('jeera', 'Jeera Masino Rice'),
          ])
            Product(
              id: id,
              name: name,
              price: 100,
              stock: 20,
              visual: ProductVisual.bag,
              unit: 'kg',
            ),
        ],
        metrics: BusinessMetrics(const [], now: now),
      );
      final ask = two.respond('sold 2 kg chamal') as ChoiceReply;
      expect(ask.choices.map((p) => p.id), ['basmati', 'jeera']);
      expect(
        (two.respond('sold 2 kg basmati') as DraftReply).draft.productId,
        'basmati',
      );
      expect(
        (two.respond('how much rice do i have') as TextReply).text,
        allOf(contains('Basmati'), contains('Jeera')),
      );
    });

    test('a purchase of a product adds it to stock', () {
      final d = draft('bought 10 lokta journals for 4000');
      expect(d.type, TransactionType.expense);
      expect(d.productId, 'lokta-journal');
      expect(d.unitPrice, 400);
      expect(d.category, 'Stock purchase');
    });

    test('an expense needs no product', () {
      final d = draft('spent 500 on transport');
      expect(d.productId, isNull);
      expect(d.amount, 500);
      expect(d.category, 'Transport');
    });

    test('answers stock questions', () {
      expect(
        text('how many lokta journals do I have'),
        startsWith('You have 2 of Lokta paper journal.'),
      );
      expect(text('check stock'), contains('Felt laptop sleeve: 18'));
      expect(text('what is running low'), contains('Dhaka tote bag'));
    });
  });
}
