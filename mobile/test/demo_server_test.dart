import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:biz_able_mobile/app/app_state.dart';
import 'package:biz_able_mobile/app/biz_able_app.dart';
import 'package:biz_able_mobile/data/api/api_client.dart';
import 'package:biz_able_mobile/data/api/backend.dart';
import 'package:biz_able_mobile/data/demo/demo_server.dart';
import 'package:biz_able_mobile/domain/business_transaction.dart';
import 'package:biz_able_mobile/domain/invoice.dart';
import 'package:biz_able_mobile/domain/transaction_draft.dart';
import 'package:biz_able_mobile/features/invoices/form_tagger.dart';
import 'package:biz_able_mobile/features/insights/insights_screen.dart';
import 'package:biz_able_mobile/features/invoices/invoices_screen.dart' show InvoiceDetailScreen;

/// The demo build answers the app on the phone. These walk it through a shop's day.
void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  setUpAll(() => FormTagger.current = FormTagger.fromBytes(ByteData.sublistView(File('assets/nlu/form_tagger.bin').readAsBytesSync())));
  final at = DateTime(2026, 12, 17, 13);

  Future<(AppState, DemoServer)> signedIn() async {
    final server = DemoServer(clock: () => at, dealerDelay: const Duration(milliseconds: 5));
    final app = AppState(backend: Backend.demo(server));
    await app.start();
    await app.signInWithGoogle();
    addTearDown(server.close);
    return (app, server);
  }

  Future<ApiException> refused(Future<Object?> Function() call) async {
    try {
      await call();
    } on ApiException catch (e) {
      return e;
    }
    fail('Expected the demo server to refuse it');
  }

  test('The demo opens on the sample shop, with credit, bills and history', () async {
    final (app, _) = await signedIn();
    expect(app.onboarded, isTrue);
    expect(app.canInvoice, isTrue);
    expect(app.offline, isFalse);
    expect(app.business.name, 'Sarita Handicrafts');
    expect(app.lowStockProducts.map((p) => p.name), containsAll(['Dhaka tote bag', 'Lokta paper journal']));
    expect(app.products.where((p) => p.tracksStock).every((p) => p.costPrice != null), isTrue);
    // Hari's overdue invoice and what Maya still owes after paying part.
    expect(app.outstanding.toCollectPaisa, 560000 + 120500);
    expect(app.outstanding.overdueCustomers, 1);
    expect(app.outstanding.toPayPaisa, 600000);
    expect(app.transactions.length, greaterThan(150));
    expect(app.transactions.any((t) => t.paymentMethod == 'eSewa'), isTrue);
    expect(app.metrics.monthToDate.profit, greaterThan(0));
    await app.refreshNotifications();
    expect(app.unreadNotifications, 2);
  });

  test('Selling: cash makes a receipt; eSewa sends an invoice the customer pays', () async {
    final (app, server) = await signedIn();
    final api = app.backend!.invoices;
    final bowl = app.products.firstWhere((p) => p.name.startsWith('Singing bowl'));

    final receipt = await api.createInvoice(cashSale: true, lines: [InvoiceLineDraft(productId: bowl.id)]);
    expect(receipt.status, 'paid');
    expect(receipt.number, 'INV-0005');
    expect(receipt.party.name, 'Cash customer');
    await app.refresh();
    expect(app.productById(bowl.id)!.stock, 4);
    expect(app.transactions.first.description, 'Invoice INV-0005 · Cash customer');
    expect(app.transactions.first.cost, 130000 ~/ 100);

    final invoice = await api.createInvoice(
      customerName: 'Ram Shrestha',
      customerPhone: '9841111111',
      lines: [InvoiceLineDraft(productId: bowl.id)],
    );
    expect(invoice.status, 'unpaid');
    expect(invoice.dueOn, DateTime(2026, 12, 24));
    final sent = await api.share(invoice.id, demoMessenger: true);
    expect(sent.text, contains('Pay with eSewa'));
    expect(sent.text, isNot(contains('Please pay by')));

    server.customerPaysEsewa(invoice.id);
    await pumpEventQueue();
    final paid = await api.invoice(invoice.id);
    expect(paid.status, 'paid');
    expect(paid.paymentMethod, 'esewa');
    expect(app.unreadNotifications, 3);
    expect((await api.notifications()).items.first.title, 'Payment received');
  });

  test('Nothing is sold beyond stock, by invoice or by a typed-in sale', () async {
    final (app, _) = await signedIn();
    final journal = app.products.firstWhere((p) => p.name == 'Lokta paper journal');
    final byInvoice = await refused(() => app.backend!.invoices.createInvoice(
      cashSale: true,
      lines: [InvoiceLineDraft(productId: journal.id, quantity: '3')],
    ));
    expect(byInvoice.code, 'insufficient_stock');
    final typed = await refused(() => app.recordDraft(TransactionDraft(
      type: TransactionType.sale,
      description: '3 × Lokta paper journal',
      category: 'Sale',
      amount: 1950,
      quantity: 3,
      productId: journal.id,
    )));
    expect(typed.message, 'Only 2 pcs of Lokta paper journal in stock.');
    await app.refresh();
    expect(app.productById(journal.id)!.stock, 2);
  });

  test("A dealer's bill: accepted with a new product, then paid with the pretend eSewa", () async {
    final (app, server) = await signedIn();
    final api = app.backend!.invoices;
    final pending = await api.bills(status: 'pending');
    expect(pending.single.number, 'LPU-0007');
    final bill = await api.bill(pending.single.id);
    expect(bill.lines[0].match?.productName, 'Lokta paper journal');
    expect(bill.lines[0].match?.reason, 'previous_bill');
    expect(bill.lines[1].match, isNull);

    final accepted = await api.accept(bill.id, [
      AcceptLine(lineId: bill.lines[0].id, action: AcceptAction.addToProduct, productId: bill.lines[0].match!.productId),
      AcceptLine(lineId: bill.lines[1].id, action: AcceptAction.createProduct),
    ]);
    expect(accepted.bill.status, 'accepted');
    await app.refresh();
    expect(app.products.firstWhere((p) => p.name == 'Lokta paper journal').stock, 22);
    expect(app.products.firstWhere((p) => p.name == 'Lokta greeting cards').stock, 50);
    expect(app.outstanding.toPayPaisa, 600000 + 1060000);

    final checkout = await api.payBill(bill.id);
    expect(await api.paymentStatus(checkout.paymentId), 'initiated');
    server.completeEsewa(checkout.paymentId);
    expect(await api.paymentStatus(checkout.paymentId), 'complete');
    expect((await api.bill(bill.id)).status, 'paid');
    await app.refresh();
    expect(app.outstanding.toPayPaisa, 600000);
  });

  test('An order to a dealer comes back as a bill a moment later', () async {
    final (app, _) = await signedIn();
    final shop = app.backend!.shop;
    final dealers = await shop.dealers();
    expect(dealers.map((d) => d.name), containsAll(['Himal Craft Supplies', 'Lokta Paper Udyog']));
    final tote = app.products.firstWhere((p) => p.name == 'Dhaka tote bag');
    final order = await shop.order(dealerId: dealers.first.id, productId: tote.id, quantity: '10');
    expect(order.status, 'sent');
    await app.refresh();
    expect(app.productById(tote.id)!.onOrder, 10);

    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect((await shop.orders()).first.status, 'billed');
    final bills = await app.backend!.invoices.bills(status: 'pending');
    expect(bills, hasLength(2));
    expect(bills.first.totalPaisa, 10 * 48000);
    await pumpEventQueue();
    expect(app.unreadNotifications, 3);
  });

  test('Who owes: a reminder, cash toward the account, a return', () async {
    final (app, _) = await signedIn();
    final shop = app.backend!.shop;
    final owing = await shop.owing();
    expect(owing.map((c) => c.name), ['Hari Gurung', 'Maya Thapa']);
    expect(owing.first.overduePaisa, 560000);

    final reminder = await shop.reminder(owing.first.id);
    expect(reminder, contains('Namaste Hari Gurung,'));
    expect(reminder, contains('was due'));

    final statement = await shop.payToward(owing[1].id, 120500);
    expect(statement.balancePaisa, 0);
    expect((await shop.owing()).map((c) => c.name), ['Hari Gurung']);

    final hari = await shop.statement(owing.first.id);
    final invoice = await app.backend!.invoices.invoice(hari.bills.single.id);
    final purses = invoice.lines.firstWhere((l) => l.description == 'Woven coin purse');
    final result = await app.backend!.invoices.createReturn(invoice.id, bill: false, lines: {purses.id: '2'});
    expect(result.invoice.amountDuePaisa, 450000);
    expect(result.messageText, contains('Amount to pay is now'));
    await app.refresh();
    expect(app.products.firstWhere((p) => p.name == 'Woven coin purse').stock, 9 + 2);
  });

  testWidgets('Credit in the Assistant: written, the owner chooses who paid, who owes lists invoices', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final server = DemoServer(clock: () => at);
    addTearDown(server.close);
    final appState = AppState(backend: Backend.demo(server));
    await tester.pumpWidget(BizAbleApp(appState: appState));
    await appState.start();
    await appState.signInWithGoogle();
    appState.selectTab(MainTab.assistant);
    await tester.pumpAndSettle();

    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField).last, text);
      await tester.tap(find.bySemanticsLabel(RegExp('Send message')).last);
      await tester.pumpAndSettle();
    }

    Future<void> tapText(String text) async {
      await tester.ensureVisible(find.text(text).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    final shop = appState.backend!.shop;
    // "हरि" is Hari Gurung, the one Hari who owes: रु 500 more on his credit, after a yes.
    await type('हरिलाई ५०० उधारो');
    expect(find.text('Write रु 500 as credit to Hari Gurung?'), findsOneWidget);
    await tapText('Save on credit');
    expect(find.text('रु 500 written as credit to Hari Gurung. They owe रु 6,100 in all.'), findsOneWidget);
    expect((await shop.owing()).first.owedPaisa, 610000);

    // A customer paid their credit: said with the name and amount, straight to the payment.
    await type('मायाले २०५ तिरिन्');
    expect(find.text('Maya Thapa paid रु 205 of the रु 1,205 they owe, in cash?'), findsOneWidget);
    await tapText('Record payment');
    expect(find.text('रु 205 received from Maya Thapa in cash. They still owe रु 1,000.'), findsOneWidget);
    expect((await shop.owing()).firstWhere((c) => c.name == 'Maya Thapa').owedPaisa, 100000);

    // Without a name: the owner chooses who, then changes the amount and the way by voice.
    await type('someone paid their udharo');
    expect(find.text('Who paid? Choose the customer: Hari Gurung, रु 6,100; Maya Thapa, रु 1,000.'), findsOneWidget);
    await type('Hari');
    expect(find.text('Hari Gurung paid all रु 6,100 they owed, in cash?'), findsOneWidget);
    await type('2000 esewa');
    expect(find.text('Hari Gurung paid रु 2,000 of the रु 6,100 they owe, in eSewa?'), findsOneWidget);
    await type('yes');
    expect(find.text('रु 2,000 received from Hari Gurung in eSewa. They still owe रु 4,100.'), findsOneWidget);

    // Chosen by a tap: all Maya owes.
    await type('customer paid');
    await tapText('Maya Thapa');
    expect(find.text('Maya Thapa paid all रु 1,000 they owed, in cash?'), findsOneWidget);
    await tapText('Record payment');
    expect(find.text('रु 1,000 received from Maya Thapa in cash. They have paid everything they owed.'), findsOneWidget);
    expect((await shop.owing()).where((c) => c.owedPaisa > 0).map((c) => c.name), ['Hari Gurung']);

    // More than they owe is refused.
    await type('Hari paid 9000');
    expect(find.textContaining('Hari Gurung owes only रु 4,100.'), findsOneWidget);
    await type('no');
    expect((await shop.owing()).first.owedPaisa, 410000);

    // Who owes: the unpaid invoices, each opening its invoice.
    await type('कसले कति तिर्न बाँकी छ');
    expect(find.textContaining('रु 4,100 in all.'), findsOneWidget);
    await tapText('Hari Gurung');
    expect(find.byType(InvoiceDetailScreen), findsOneWidget);
  });

  testWidgets('Advice: on Insights with the figures behind it, and in the Assistant when asked', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final server = DemoServer(clock: () => at);
    addTearDown(server.close);
    final appState = AppState(backend: Backend.demo(server));
    await tester.pumpWidget(BizAbleApp(appState: appState));
    await appState.start();
    await appState.signInWithGoogle();
    await tester.pumpAndSettle();

    final report = await appState.backend!.shop.insights();
    expect(report.summary, startsWith('In 90 days you sold'));
    expect(report.insights, isNotEmpty);
    expect(report.facts.map((f) => f.key), containsAll(['keep', 'top', 'collect']));

    tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(builder: (_) => InsightsScreen(appState: appState)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Advice for your shop'), findsOneWidget);
    expect(find.text(report.summary), findsOneWidget);
    expect(find.text(report.insights.first.title), findsOneWidget);
    await tester.scrollUntilVisible(find.text('The figures behind it'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Waiting to be paid'), findsOneWidget);
    expect(find.textContaining('Sample advice from the demo shop'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();

    // A tall screen, so both answers stay in view.
    tester.view.physicalSize = const Size(390, 3000);
    appState.selectTab(MainTab.assistant);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'How can I improve my business?');
    await tester.tap(find.bySemanticsLabel(RegExp('Send message')).last);
    await tester.pumpAndSettle();
    expect(find.text(report.summary), findsOneWidget);
    expect(find.text('All advice and figures in Insights'), findsOneWidget);
    // Nepali works too.
    await tester.enterText(find.byType(TextField).last, 'व्यापार सुधार गर्ने सुझाव दिनुहोस्');
    await tester.tap(find.bySemanticsLabel(RegExp('Send message')).last);
    await tester.pumpAndSettle();
    expect(find.text('व्यापार सुधार गर्ने सुझाव दिनुहोस्'), findsOneWidget);
    expect(find.text('All advice and figures in Insights'), findsNWidgets(2));
  });

  testWidgets('The demo app signs in without Google and opens on Home', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final server = DemoServer(clock: () => at);
    addTearDown(server.close);
    final appState = AppState(backend: Backend.demo(server));
    await tester.pumpWidget(BizAbleApp(appState: appState));
    await appState.start();
    await tester.pumpAndSettle();

    Future<void> tapText(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tapText('Continue');
    await tapText('Continue');
    await tapText('Sign in with Google');
    expect(appState.onboarded, isTrue);
    expect(find.text('Sarita Handicrafts'), findsWidgets);
    expect(find.text('Profit this month'), findsOneWidget);
    // The choices made in onboarding are saved a moment later.
    await tester.pump(const Duration(seconds: 1));
  });
}
