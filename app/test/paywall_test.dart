import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/profile/paywall_sheet.dart';

void main() {
  testWidgets('plans the store hasn’t returned are shown read-only, never sold', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(onPressed: () => showPaywall(context), child: const Text('open')),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Upgrade Glyf'), findsOneWidget);
    expect(find.text('Plans open soon'), findsOneWidget);
    expect(find.text('400 runs a day'), findsOneWidget);
    expect(find.text('Get Plus'), findsNothing);
    expect(find.text('Get Max'), findsNothing);
    expect(find.textContaining('Pro'), findsNothing);

    // The sheet scrolls when free, the plans and the buttons outgrow it.
    await tester.ensureVisible(find.text('Close'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Plans open soon'), findsNothing);
  });

  test('glyf://open?path=paywall is the paywall link, and nothing else is', () {
    expect(isPaywallLink(Uri.parse('glyf://open?path=paywall')), isTrue);
    expect(isPaywallLink(Uri.parse('glyf://open?path=vault')), isFalse);
    expect(isPaywallLink(Uri.parse('glyf://open?path=paywall-x')), isFalse);
    expect(isPaywallLink(Uri.parse('glyf://open')), isFalse);
    expect(isPaywallLink(Uri.parse('glyf://demo?path=paywall')), isFalse);
  });

  test('the paywall link is never taken for a pay link (it went to Phantom)', () {
    expect(isPayLink(Uri.parse('glyf://open?path=paywall')), isFalse);
    expect(isPayLink(Uri.parse('glyf://open?path=pay')), isTrue);
    expect(isPayLink(Uri.parse('glyf://open?path=${Uri.encodeComponent('pay?to=abc&amount=2')}')), isTrue);
    expect(isPayLink(Uri.parse('glyf://open?path=payments')), isFalse);
  });

  testWidgets('the link opens one sheet, however often the keyboard sends it', (tester) async {
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        ctx = context;
        return const Scaffold();
      }),
    ));
    showPaywallOnce(ctx, reason: 'keyboard');
    await tester.pumpAndSettle();
    expect(await showPaywallOnce(ctx, reason: 'keyboard'), isNull);
    await tester.pumpAndSettle();
    expect(find.text('Upgrade Glyf'), findsOneWidget);

    // The sheet scrolls when free, the plans and the buttons outgrow it.
    await tester.ensureVisible(find.text('Close'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Upgrade Glyf'), findsNothing);
    // Closed, the next link opens it again.
    showPaywallOnce(ctx, reason: 'keyboard');
    await tester.pumpAndSettle();
    expect(find.text('Upgrade Glyf'), findsOneWidget);
  });

  testWidgets('says what free keeps and what a plan opens (13 Dec 2026)', (tester) async {
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(onPressed: () => showPaywall(context, reason: 'keyboard'), child: const Text('open')),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    for (final f in [
      'Typing: autocorrect, prediction, glide', 'Calculator', 'Encrypted Vault', '10 AI runs a week',
      'Voice typing', 'Clipboard', 'Search', 'Translate', 'Calendar', 'Maps', 'Temp mail', 'GIFs', 'Games',
      'Pay with UPI and crypto', 'Crypto app', 'Smart strip answers', 'AI suggestions',
    ]) {
      expect(find.text(f), findsOneWidget, reason: f);
    }
    expect(find.textContaining('50 runs a week'), findsNothing);
    expect(find.text('150 runs a day'), findsOneWidget);
    expect(find.text('400 runs a day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('each card leads with its launch price, the list price struck through (19 Dec 2026)',
      (tester) async {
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

    Text text(String key) => tester.widget<Text>(find.byKey(Key(key)));
    expect(text('paywall:plus:price:now').data, '\$2');
    expect(text('paywall:plus:price:was').data, '\$5');
    expect(text('paywall:plus:price:was').style?.decoration, TextDecoration.lineThrough);
    expect(text('paywall:plus:price:line').data, 'for 6 months, then \$5');
    expect(text('paywall:max:price:now').data, '\$5');
    expect(text('paywall:max:price:was').data, '\$10');
    expect(text('paywall:max:price:was').style?.decoration, TextDecoration.lineThrough);
    expect(text('paywall:max:price:line').data, 'for 6 months, then \$10');
    expect(find.text(' /mo'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Plus is every feature; Max lists its own (your own AI, Talk to us, early access, more AI)',
      (tester) async {
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(onPressed: () => showPaywall(context, plan: 'max'), child: const Text('open')),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (final f in [...plusFeatures, ...maxFeatures]) {
      expect(find.text(f), findsOneWidget, reason: f);
    }
    for (final f in ['Every feature', 'Everything in Plus', 'Use your own AI', 'Talk to us directly',
      'Early access to new features', 'More AI every day']) {
      expect(find.text(f), findsOneWidget, reason: f);
    }
    // Still off sale until the App Store release: nothing to buy.
    expect(find.text('Plans open soon'), findsOneWidget);
    expect(find.text('Get Max'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
