import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/billing.dart';
import 'package:glyf/core/glyf_api.dart';
import 'package:glyf/profile/paywall_sheet.dart';

/// Plans on sale in the App Store's own copy only (Arpit, 19 Dec 2026: "on
/// sale in the store build"); TestFlight's sandbox, where purchases are
/// free, keeps them greyed out (2026-10-06: "i dont want ayone buying for
/// free").
void main() {
  const bridge = MethodChannel('so.glyf/bridge');
  late List<String> calls;
  String? environment;

  const products = [
    {'id': Billing.plusMonthly, 'price': '\$5', 'name': 'Glyf Plus', 'period': 'month',
      'introPrice': '\$2', 'introPeriods': 6, 'introUnit': 'month'},
    {'id': Billing.plusYearly, 'price': '\$50', 'name': 'Glyf Plus', 'period': 'year',
      'introPrice': '\$20', 'introPeriods': 1, 'introUnit': 'year'},
    {'id': Billing.maxMonthly, 'price': '\$10', 'name': 'Glyf Max', 'period': 'month',
      'introPrice': '\$5', 'introPeriods': 6, 'introUnit': 'month'},
    {'id': Billing.maxYearly, 'price': '\$100', 'name': 'Glyf Max', 'period': 'year',
      'introPrice': '\$50', 'introPeriods': 1, 'introUnit': 'year'},
  ];

  setUp(() {
    calls = [];
    environment = null;
    Billing.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'billingEnvironment':
          return environment;
        case 'billingProducts':
          return products;
        case 'billingPurchase':
          return {'jws': 'header.payload.signature'};
      }
      return null;
    });
  });

  tearDown(() {
    Billing.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, null);
  });

  test('only the App Store sells; the sandbox only while App Review is on', () {
    expect(Billing.sells('production'), isTrue);
    expect(Billing.sells('production', review: true), isTrue);
    expect(Billing.sells('sandbox'), isFalse);
    expect(Billing.sells('sandbox', review: true), isTrue);
    // Debug builds with --glyf-store-preview, for App Review's screenshots.
    expect(Billing.sells('preview'), isTrue);
    for (final env in ['xcode', 'debug', 'unknown', '', null]) {
      expect(Billing.sells(env), isFalse, reason: '$env');
      expect(Billing.sells(env, review: true), isFalse, reason: '$env');
    }
  });

  test('the App Store copy is on sale and asks StoreKit once', () async {
    Billing.isIOS = () => true;
    environment = 'production';
    expect(await Billing.ready(), isTrue);
    expect(Billing.available, isTrue);
    expect(await Billing.ready(), isTrue);
    expect(calls.where((c) => c == 'billingEnvironment'), hasLength(1));
    expect(await Billing.products(), hasLength(4));
  });

  test('TestFlight (the sandbox) stays greyed and never asks the store for products', () async {
    Billing.isIOS = () => true;
    Billing.reviewOpen = () async => false;
    environment = 'sandbox';
    expect(await Billing.ready(), isFalse);
    expect(Billing.available, isFalse);
    expect(await Billing.products(), isEmpty);
    expect(calls, isNot(contains('billingProducts')));
  });

  test('App Review (the sandbox while the server says review) can buy', () async {
    Billing.isIOS = () => true;
    var review = true;
    Billing.reviewOpen = () async => review;
    environment = 'sandbox';
    expect(await Billing.ready(), isTrue);
    // The review ends: greyed again without a new launch.
    review = false;
    expect(await Billing.ready(), isFalse);
  });

  test('a server that can’t be reached in the sandbox means not on sale', () async {
    Billing.isIOS = () => true;
    Billing.reviewOpen = () async => throw Exception('offline');
    environment = 'sandbox';
    expect(await Billing.ready(), isFalse);
  });

  test('when StoreKit can’t tell, nothing is sold, and it asks again next time', () async {
    Billing.isIOS = () => true;
    environment = 'unknown';
    expect(await Billing.ready(), isFalse);
    environment = null; // No answer at all (an older build's bridge).
    expect(await Billing.ready(), isFalse);
    environment = 'production';
    expect(await Billing.ready(), isTrue);
    expect(calls.where((c) => c == 'billingEnvironment'), hasLength(3));
  });

  test('Android waits for Google Play billing and never asks', () async {
    environment = 'production';
    Billing.isIOS = () => false;
    expect(await Billing.ready(), isFalse);
    expect(calls, isEmpty);
  });

  Future<void> openPaywall(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(onPressed: () => showPaywall(context), child: const Text('open')),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('from the App Store: Get Plus, Restore and the terms', (tester) async {
    Billing.isIOS = () => true;
    environment = 'production';
    await openPaywall(tester);
    expect(find.text('Get Plus'), findsOneWidget);
    expect(find.text('Plans open soon'), findsNothing);
    expect(find.text('Restore purchases'), findsOneWidget);
    expect(find.text('Cancel anytime'), findsOneWidget);
    Text text(String key) => tester.widget<Text>(find.byKey(Key(key)));
    expect(text('paywall:plus:price:now').data, '\$2');
    expect(text('paywall:plus:price:was').data, '\$5');
    expect(text('paywall:plus:price:line').data, 'for 6 months, then \$5');
    // The terms line wraps instead of overflowing (it did in this test).
    expect(tester.takeException(), isNull);
  });

  testWidgets('from TestFlight: greyed, Plans open soon, no Restore', (tester) async {
    Billing.isIOS = () => true;
    Billing.reviewOpen = () async => false;
    environment = 'sandbox';
    await openPaywall(tester);
    expect(find.text('Plans open soon'), findsOneWidget);
    expect(find.text('Get Plus'), findsNothing);
    expect(find.text('Restore purchases'), findsNothing);
    expect(find.text('Close'), findsOneWidget);
    expect(calls, isNot(contains('billingProducts')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a TestFlight tester’s free test purchase during review: the server’s line, no plan',
      (tester) async {
    Billing.isIOS = () => true;
    Billing.reviewOpen = () async => true;
    Billing.toServer = (_) async => throw GlyfApiException(
        "Test purchases don't unlock plans. Plans open with the App Store release");
    environment = 'sandbox';
    await openPaywall(tester);
    await tester.ensureVisible(find.text('Get Plus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get Plus'));
    await tester.pumpAndSettle();
    expect(calls, contains('billingPurchase'));
    expect(find.text("Test purchases don't unlock plans. Plans open with the App Store release"), findsOneWidget);
    // The sheet stays open, nothing bought.
    expect(find.text('Upgrade Glyf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
