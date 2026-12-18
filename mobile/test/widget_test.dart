import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:biz_able_mobile/app/app_state.dart';
import 'package:biz_able_mobile/app/speech_input.dart';
import 'package:biz_able_mobile/features/assistant/speech_bridge.dart';
import 'package:biz_able_mobile/l10n/l10n.dart';
import 'package:biz_able_mobile/app/biz_able_app.dart';
import 'package:biz_able_mobile/app/biz_scaffold.dart';
import 'package:biz_able_mobile/app/floating_nav_bar.dart';
import 'package:biz_able_mobile/data/demo_business_repository.dart';
import 'package:biz_able_mobile/domain/business_metrics.dart';
import 'package:biz_able_mobile/domain/business_transaction.dart';
import 'package:biz_able_mobile/domain/product.dart';
import 'package:biz_able_mobile/domain/transaction_draft.dart';
import 'package:biz_able_mobile/app/biz_able_theme.dart';
import 'package:biz_able_mobile/app/main_shell.dart';
import 'package:biz_able_mobile/domain/invoice.dart';
import 'package:biz_able_mobile/features/assistant/demo_entry_interpreter.dart';
import 'package:biz_able_mobile/features/invoices/invoice_paper.dart';

void main() {
  // A fixed afternoon, so the seeded "today" records are all in the past.
  final now = DateTime(2026, 12, 14, 15);

  Future<AppState> pumpApp(
    WidgetTester tester,
    Size size, {
    bool onboarded = true,
    SpeechInput? speechInput,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final appState = AppState(
      repository: DemoBusinessRepository(now: now),
      onboarded: onboarded,
      clock: () => now,
      speechInput: speechInput,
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

  testWidgets('First setup matches the phone and says so; Simplified stays the person\'s choice', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('bizable/accessibility'),
      (call) async => {'screenReader': false, 'highContrast': true, 'reduceMotion': true},
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('bizable/accessibility'),
          null,
        ));
    final appState = await pumpApp(tester, const Size(390, 844), onboarded: false);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(appState.highContrast, isTrue);
    expect(appState.reduceMotion, isTrue);
    expect(appState.voice, isFalse);
    expect(appState.simple, isFalse);

    await tester.ensureVisible(find.text('Continue'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.text("Turned on to match your phone's settings: High Contrast and Reduced motion."),
      findsOneWidget,
    );
  });

  testWidgets('Nepali text is marked Nepali for TalkBack, and setup offers the Nepali voice', (tester) async {
    var voiceStatus = 'download';
    var opened = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('bizable/accessibility'),
      (call) async => switch (call.method) {
        'nepaliVoice' => {'status': voiceStatus, 'engine': 'Speech Services by Google', 'googleInstalled': true},
        'getNepaliVoice' => () {
            opened++;
            return 'install';
          }(),
        _ => null,
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('bizable/accessibility'),
          null,
        ));
    final handle = tester.ensureSemantics();
    final appState = await pumpApp(tester, const Size(390, 844), onboarded: false);

    Locale? localeOf(String label) =>
        tester.getSemantics(find.bySemanticsLabel(RegExp(label)).first).getSemanticsData().locale;
    expect(localeOf('Choose language'), const Locale('en'));
    expect(find.text('Add the Nepali voice'), findsNothing);

    await tester.tap(find.text('नेपाली'));
    await tester.pumpAndSettle();
    expect(appState.language, AppLanguage.nepali);
    expect(localeOf(tr('Choose language')), const Locale('ne', 'NP'));

    final add = find.text(tr('Download the Nepali voice'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(opened, 1);

    // Back from the download: it checks again and says the voice is ready.
    voiceStatus = 'ready';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(tr('The Nepali voice is ready')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('Speaking several items: heard words shown, each item checked, all recorded', (tester) async {
    final speech = SpeechInput(backend: _FakeSpeech('दुई वटा बटुवा र एउटा झोला बेचें'));
    final appState = await pumpApp(tester, const Size(390, 844), speechInput: speech);
    await speech.prepare();
    expect(speech.ready, isTrue);
    appState.setLanguage(AppLanguage.nepali);
    appState.selectTab(MainTab.assistant);
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel(tr('Speak to the assistant')));
    await tester.pumpAndSettle();
    expect(find.text(tr('Listening in {language}…', {'language': 'नेपाली'})), findsOneWidget);
    await tester.tap(find.text(tr('Done')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    // The owner sees what they said; the assistant read the converted sentence.
    expect(find.text('दुई वटा बटुवा र एउटा झोला बेचें'), findsOneWidget);
    final record = find.text(tr('Record {count} items', {'count': '2'}));
    await tester.ensureVisible(record);
    await tester.tap(record);
    await tester.pumpAndSettle();
    expect(find.text(tr('{count} records saved', {'count': '2'}).toUpperCase()), findsOneWidget);
    appState.setLanguage(AppLanguage.english);
  });

  testWidgets('Swiping changes the page and the bar follows', (tester) async {
    final appState = await pumpApp(tester, const Size(390, 844));
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(appState.tab, MainTab.transactions);

    // Choosing in the bar moves the pages too.
    await tester.tap(navTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Accessibility & display'), findsOneWidget);
  });

  testWidgets('Simplified is black and white with fewer words', (tester) async {
    final appState = await pumpApp(tester, const Size(390, 844));
    expect(find.byType(ColorFiltered), findsNothing);
    appState.setSimple(true);
    await tester.pumpAndSettle();
    expect(find.byType(ColorFiltered), findsOneWidget);
    expect(find.textContaining('than this time last month'), findsNothing);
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
    expect(find.text('Accessibility & display'), findsOneWidget);
  });

  testWidgets('The assistant sits in the middle of the navbar, larger', (
    tester,
  ) async {
    final appState = await pumpApp(tester, const Size(390, 844));
    final order = [
      'Home',
      'Sales & Purchases',
      'Assistant',
      'Inventory',
      'Profile',
    ];
    final xs = [
      for (final label in order) tester.getCenter(navTooltip(label)).dx,
    ];
    expect(xs, [...xs]..sort());
    final bar = tester.getRect(find.byType(FloatingNavBar));
    expect(xs[2], closeTo(bar.center.dx, 1));

    await tester.tap(navTooltip('Assistant'));
    await tester.pumpAndSettle();
    expect(appState.tab, MainTab.assistant);
    // Screen readers still hear each item as a selectable button.
    final handle = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Assistant').last),
      matchesSemantics(
        label: 'Assistant',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('Home is calm: one way to sell, no extra boxes', (tester) async {
    await pumpApp(tester, const Size(390, 844));

    expect(find.text('BIZABLE AI ASSISTANT'), findsNothing);
    expect(find.text('First month of records'), findsNothing);
    expect(find.text('Add cost prices for a true figure'), findsNothing);
    expect(find.text('Cash sale bill'), findsNothing);
    expect(find.text('New invoice'), findsNothing);

    // A guest has no invoices: Sell records a plain sale, with no switch to a purchase.
    await tester.ensureVisible(find.text('Sell'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sell'));
    await tester.pumpAndSettle();
    expect(find.text('Add a sale'), findsOneWidget);
    expect(find.text('Record type'), findsNothing);
  });

  testWidgets('The shop and the bell stay put while Home scrolls', (
    tester,
  ) async {
    await pumpApp(tester, const Size(390, 844));
    final bell = find.byWidgetPredicate(
      (w) => w is Tooltip && (w.message ?? '').startsWith('Notifications'),
    );
    final before = tester.getRect(bell.first);
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getRect(bell.first), before);
  });

  testWidgets('Every button a screen reader finds can be pressed', (
    tester,
  ) async {
    final appState = await pumpApp(tester, const Size(390, 844));
    final handle = tester.ensureSemantics();
    for (final tab in MainShell.order) {
      appState.selectTab(tab);
      await tester.pumpAndSettle();
      final silent = <String>[];
      void visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        final flags = data.flagsCollection;
        final disabled = flags.isEnabled == Tristate.isFalse;
        if (flags.isButton &&
            !disabled &&
            !data.hasAction(SemanticsAction.tap)) {
          silent.add(data.label);
        }
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(
        tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
      );
      expect(silent, isEmpty, reason: '$tab');
    }
    handle.dispose();
  });

  test('Amounts are written out as a bill writes them', () {
    expect(numberInWords(0), 'zero');
    expect(numberInWords(15), 'fifteen');
    expect(numberInWords(4500), 'four thousand five hundred');
    expect(numberInWords(125000), 'one lakh twenty-five thousand');
    expect(numberInWords(30000000), 'three crore');
    expect(numberInWords(1203047), 'twelve lakh three thousand forty-seven');
    expect(amountInWords(450050), 'Rupees four thousand five hundred and fifty paisa only');
  });

  testWidgets('An invoice reads like a printed bill', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final invoice = Invoice.fromJson({
      'id': 'i1',
      'number': 'INV-0002',
      'status': 'unpaid',
      'customer': {'id': 'c1', 'name': 'Hari Gurung', 'phone': '+9779841234567'},
      'lines': [
        {
          'id': 'l1',
          'description': 'Pashmina shawl',
          'quantity': '2',
          'unit': 'pcs',
          'ratePaisa': 225000,
          'lineTotalPaisa': 450000,
        },
      ],
      'subtotalPaisa': 450000,
      'discountPaisa': 50000,
      'totalPaisa': 400000,
      'discount': {'type': 'amount', 'valuePaisa': 50000},
      'createdAt': '2026-12-14T09:00:00Z',
      'issuedAt': '2026-12-14T09:00:00Z',
    });
    for (final scale in [1.0, 2.0]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: BizAbleTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(390, 844),
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: InvoicePaper(
                  invoice: invoice,
                  shopName: 'Sarita Fancy Store',
                  shopLocation: 'Bhaktapur',
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: 'text at $scale×');
    }
    expect(find.text('INVOICE'), findsOneWidget);
    expect(find.text('INV-0002'), findsOneWidget);
    expect(find.text('रु 4,000'), findsOneWidget);
    expect(find.text('UNPAID'), findsOneWidget);
    expect(find.text('For: Sarita Fancy Store'), findsOneWidget);
    expect(
      find.textContaining('Rupees four thousand only', findRichText: true),
      findsOneWidget,
    );
    final handle = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        'Invoice INV-0002 for Hari Gurung, total रु 4,000, unpaid.',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('1. Pashmina shawl, 2 pcs at रु 2,250, रु 4,500.'),
      findsOneWidget,
    );
    handle.dispose();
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

      for (final tab in MainShell.order) {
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

    ItemsReply items(String message) => brain.respond(message) as ItemsReply;

    test('several items in one sentence are each checked', () {
      final r = items('sold 2 coin purses and 1 dhaka tote by esewa');
      expect(r.drafts.map((d) => d.productId), ['coin-purse', 'dhaka-tote']);
      expect(r.drafts.map((d) => d.amount), [1100, 800]);
      expect(r.drafts.every((d) => d.paymentMethod == 'eSewa'), isTrue);
      expect(r.problems, isEmpty);
    });

    test('items that can\'t be sold are listed with the reason, the rest kept', () {
      final r = items('sold 2 coin purses, 5 dhaka totes and 1 soap');
      expect(r.drafts.single.productId, 'coin-purse');
      expect(r.problems.map((p) => p.problem), [
        'Only 3 of Dhaka tote bag in stock.',
        '“soap” is not in your inventory.',
      ]);
      // Two mentions of one product together can't go over its stock.
      expect(items('sold 2 dhaka totes and 2 dhaka totes').problems.single.problem, contains('Only 1'));
      expect(items('sold 2 coin purses and bought 3 journals').problems.single.problem, contains('separately'));
    });

    test('a total said for several items is checked against their prices', () {
      final r = items('sold 1 coin purse and 1 dhaka tote for 500');
      expect(r.drafts.map((d) => d.amount), [550, 800]);
      expect(r.note, contains('add up to'));
      expect(items('sold 1 coin purse for 500 and 1 dhaka tote for 800').drafts.map((d) => d.amount), [500, 800]);
    });

    test('several expenses and purchases in one sentence', () {
      expect(items('spent 500 on transport and 200 on tea').drafts.map((d) => (d.category, d.amount)),
          [('Transport', 500), ('Other expenses', 200)]);
      final bought = items('bought 10 lokta journals for 4000 and 5 coin purses for 1500').drafts;
      expect(bought.map((d) => (d.productId, d.unitPrice)), [('lokta-journal', 400), ('coin-purse', 300)]);
    });

    test('spoken Nepali with several items, through the speech bridge', () {
      final r = items(toBizAbleCommand('दुई वटा बटुवा र एउटा झोला इसेवाबाट बेचें'));
      expect(r.drafts.map((d) => (d.productId, d.quantity, d.paymentMethod)),
          [('coin-purse', 2, 'eSewa'), ('dhaka-tote', 1, 'eSewa')]);
      final paid = items(toBizAbleCommand('भाडा पन्ध्र हजार र बिजुली पाँच सय तिरें')).drafts;
      expect(paid.map((d) => (d.category, d.amount)), [('Rent', 15000), ('Bills', 500)]);
    });

    test('says what it can\'t do instead of guessing', () {
      expect(text("delete yesterday's sale"), contains('can’t delete'));
      expect(text('change the price of coin purse to 600'), contains('can’t change'));
      expect(text('send a reminder to Hari'), contains('can’t send'));
      expect(text('sold 2 coin purses on credit'), contains('on credit'));
      expect(text('what is the weather'), startsWith('I can’t help with that.'));
      // A question about sales is answered, not recorded as a sale.
      expect(text('how much did I sell today'), startsWith('Today you sold'));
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

/// Speech to text without a phone: set up at once, and "hears" [words].
class _FakeSpeech implements SpeechBackend {
  _FakeSpeech(this.words);
  final String words;
  bool _installed = false;

  @override
  bool get supported => true;

  @override
  Future<bool> installed() async => _installed;

  @override
  Future<void> install(void Function(double progress) progress) async {
    progress(1);
    _installed = true;
  }

  @override
  Future<bool> startRecording() async => true;

  @override
  Future<String?> stopRecording() async => 'fake.wav';

  @override
  Future<void> cancelRecording() async {}

  @override
  Future<String> recognize(String path, String language) async => words;
}
