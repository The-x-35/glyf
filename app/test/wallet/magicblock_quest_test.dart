import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/wallet/wallet_flow.dart';

/// The MagicBlock quest's month of Plus after a private payment
/// (server routes/quests.ts): asked again while Solana confirms, and never
/// in the way of the payment.
void main() {
  const sig = 'sig';

  test('asks again while Solana confirms, then takes the answer', () async {
    final answers = <bool?>[null, null, true];
    var asked = 0;
    final got = await WalletFlow.claimQuest(sig, wait: Duration.zero, claim: (s) async {
      expect(s, sig);
      return answers[asked++];
    });
    expect(got, isTrue);
    expect(asked, 3);
  });

  test('a payment that does not count is no reward, asked once', () async {
    var asked = 0;
    expect(await WalletFlow.claimQuest(sig, wait: Duration.zero, claim: (_) async {
      asked++;
      return false;
    }), isFalse);
    expect(asked, 1);
  });

  test('gives up after a few tries', () async {
    var asked = 0;
    expect(await WalletFlow.claimQuest(sig, wait: Duration.zero, tries: 4, claim: (_) async {
      asked++;
      return null;
    }), isFalse);
    expect(asked, 4);
  });

  test('a network error is just no reward', () async {
    expect(await WalletFlow.claimQuest(sig, wait: Duration.zero, claim: (_) async => throw Exception('offline')),
        isFalse);
  });
}
