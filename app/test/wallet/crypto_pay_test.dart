import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/billing.dart';
import 'package:glyf/profile/paywall_sheet.dart';
import 'package:glyf/wallet/base58.dart';
import 'package:glyf/wallet/crypto_pay.dart';
import 'package:glyf/wallet/solana.dart';

void main() {
  const from = 'GmSCZ3VJ5fn6oxPN1KAgEmiK4sPmdFXCDACeKMtxCpcB';
  const treasury = '7dHbWXmci3dT8UFYWYZweBLXgycu7Y3iL6trKn1Y7ARj';
  const reference = '4uQeVj5tqViQh7yWWGStvkEG1Zmhx6uasJtWCJziofM';
  const blockhash = 'EETubP5AKHgjPAhzPAFcb8BAY1hMH639CWCFTqi3hq1k';

  test('the USDC transfer carries the reference as a read-only account', () {
    const request = CryptoRequest(
        reference: reference, recipient: treasury, mint: Sol.usdc, amount: '5', url: 'solana:x');
    final tx = CryptoPay.transfer(from: from, request: request, blockhash: blockhash);
    // One empty signature slot: only the payer signs.
    expect(tx[0], 1);
    final msg = tx.sublist(65);
    final signers = msg[0], readonlySigned = msg[1], readonlyUnsigned = msg[2], count = msg[3];
    expect(signers, 1);
    expect(readonlySigned, 0);
    final keys = [for (var i = 0; i < count; i++) Base58.encode(msg.sublist(4 + 32 * i, 36 + 32 * i))];
    expect(keys.first, from);
    final refAt = keys.indexOf(reference);
    expect(refAt, greaterThan(count - readonlyUnsigned - 1), reason: 'among the read-only, unsigned accounts');
    // The same accounts as a plain USDC send, plus the reference.
    final plain = Sol.transferToken(
        from: from, to: treasury, mint: Sol.usdc, amount: BigInt.from(5000000), decimals: 6, blockhash: blockhash);
    expect(count, plain.sublist(65)[3] + 1);
    // TransferChecked (the last instruction) ends with the reference and
    // moves exactly 5 USDC.
    final tail = msg.sublist(msg.length - 18);
    expect(keys[tail[0]], Sol.tokenProgram);
    expect(tail[1], 5, reason: 'source, mint, destination, owner, reference');
    expect(keys[tail[4]], Sol.tokenAccount(treasury, Sol.usdc));
    expect(keys[tail[5]], from);
    expect(tail[6], refAt);
    expect(tail.sublist(7), [10, 12, 0x40, 0x4b, 0x4c, 0, 0, 0, 0, 0, 6]);
  });

  test('a request reads from the server’s answer', () {
    final r = CryptoRequest.fromJson({
      'reference': reference, 'recipient': treasury, 'mint': Sol.usdc, 'amount': '20', 'url': 'solana:$treasury?amount=20',
    });
    expect(r?.amount, '20');
    expect(CryptoRequest.fromJson({'reference': reference}), isNull);
  });

  testWidgets('store builds never offer USDC', (tester) async {
    expect(CryptoPay.allowed, isFalse);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(onPressed: () => showPaywall(context), child: const Text('open')),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('USDC'), findsNothing);
    expect(find.text('Plans open soon'), findsOneWidget);
  });

  group('USDC prices match the stores (19 Dec 2026)', () {
    Map<String, dynamic> quotes({required int plusMonth, int plusMonthLeft = 6}) => {
          'plus': {
            'month': {'amount': plusMonth, 'list': 5, 'intro': plusMonth < 5, 'introLeft': plusMonth < 5 ? plusMonthLeft : 0},
            'year': {'amount': 20, 'list': 50, 'intro': true, 'introLeft': 1},
          },
          'max': {
            'month': {'amount': 5, 'list': 10, 'intro': true, 'introLeft': 6},
            'year': {'amount': 100, 'list': 100, 'intro': false, 'introLeft': 0},
          },
        };

    test('the server’s quotes read per plan and period', () {
      final q = CryptoQuote.allFromJson(quotes(plusMonth: 2));
      expect(q.keys, unorderedEquals(['plus.month', 'plus.year', 'max.month', 'max.year']));
      expect(q['plus.month']!.intro, isTrue);
      expect(q['plus.month']!.introLeft, 6);
      expect(q['max.year']!.intro, isFalse);
      expect(q['max.year']!.amount, 100);
      expect(CryptoQuote.allFromJson(null), isEmpty);
      expect(CryptoQuote.allFromJson({'plus': {'month': {'amount': 'x'}}}), isEmpty);
    });

    test('cards read like the store’s: launch price, list struck through, then the list price', () {
      final intro = cryptoShownPrice(const CryptoQuote(amount: 2, list: 5, introLeft: 6), yearly: false);
      expect(intro, (now: '\$2', was: '\$5', line: 'for 6 months, then \$5'));
      final fewer = cryptoShownPrice(const CryptoQuote(amount: 2, list: 5, introLeft: 4), yearly: false);
      expect(fewer.line, 'for 4 months, then \$5');
      final year = cryptoShownPrice(const CryptoQuote(amount: 50, list: 100, introLeft: 1), yearly: true);
      expect(year, (now: '\$50', was: '\$100', line: 'first year, then \$100'));
      final full = cryptoShownPrice(const CryptoQuote(amount: 5, list: 5),
          yearly: false, yearlyQuote: const CryptoQuote(amount: 20, list: 50, introLeft: 1));
      expect(full, (now: '\$5', was: null, line: 'or \$50 a year'));
      expect(cryptoShownPrice(const CryptoQuote(amount: 100, list: 100), yearly: true).line, '2 months free');
    });

    test('the button asks for the quote, else the US launch price', () {
      final q = CryptoQuote.allFromJson(quotes(plusMonth: 5));
      expect(usdcAmount(q, 'plus', yearly: false), '5');
      expect(usdcAmount(q, 'plus', yearly: true), '20');
      expect(usdcAmount(q, 'max', yearly: true), '100');
      expect(usdcAmount(const {}, 'plus', yearly: false), '2');
      expect(usdcAmount(const {}, 'max', yearly: true), '50');
    });

    Future<void> open(WidgetTester tester, Map<String, dynamic> config) async {
      tester.view.physicalSize = const Size(1206, 2622);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final original = CryptoPay.config;
      CryptoPay.allowedForTest = true;
      CryptoPay.config = () async => config;
      addTearDown(() {
        CryptoPay.allowedForTest = null;
        CryptoPay.config = original;
        Billing.reset();
      });
      Billing.isIOS = () => false;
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

    Text text(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key)));

    testWidgets('a new account pays the launch price, and the button says so', (tester) async {
      await open(tester, {'enabled': true, 'quotes': quotes(plusMonth: 2)});
      expect(find.text('Pay 2 USDC'), findsOneWidget);
      expect(find.text('Plans open soon'), findsNothing);
      expect(text(tester, 'paywall:plus:price:now').data, '\$2');
      expect(text(tester, 'paywall:plus:price:was').data, '\$5');
      expect(text(tester, 'paywall:plus:price:line').data, 'for 6 months, then \$5');
      expect(text(tester, 'paywall:max:price:now').data, '\$5');
      expect(text(tester, 'paywall:max:price:was').data, '\$10');

      await tester.tap(find.text('Yearly · 2 months free'));
      await tester.pumpAndSettle();
      expect(find.text('Pay 20 USDC'), findsOneWidget);
      expect(text(tester, 'paywall:plus:price:line').data, 'first year, then \$50');
      // Max's first year is used up on this account: the list price.
      expect(text(tester, 'paywall:max:price:now').data, '\$100');
      expect(find.byKey(const Key('paywall:max:price:was')), findsNothing);

      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.identifier == 'paywall:max'));
      await tester.pumpAndSettle();
      expect(find.text('Pay 100 USDC'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('after six paid months, Plus costs \$5 and the card shows no launch price', (tester) async {
      await open(tester, {'enabled': true, 'quotes': quotes(plusMonth: 5)});
      expect(find.text('Pay 5 USDC'), findsOneWidget);
      expect(text(tester, 'paywall:plus:price:now').data, '\$5');
      expect(find.byKey(const Key('paywall:plus:price:was')), findsNothing);
      expect(text(tester, 'paywall:plus:price:line').data, 'or \$50 a year');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the server switched off: no USDC, plans open soon', (tester) async {
      await open(tester, {'enabled': false});
      expect(find.textContaining('USDC'), findsNothing);
      expect(find.text('Plans open soon'), findsOneWidget);
    });
  });
}
