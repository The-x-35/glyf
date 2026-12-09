import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/wallet/wallet_link.dart';

void main() {
  test('Buy or Sell with the wallet off lands on the switch that turns it on', () {
    expect(walletLinkTarget(enabled: false), WalletLinkTarget.turnOn);
    expect(walletLinkTarget(enabled: false, to: 'abc'), WalletLinkTarget.turnOn);
  });

  test('with the wallet on, nobody to pay opens the wallet, an address opens Send', () {
    expect(walletLinkTarget(enabled: true), WalletLinkTarget.wallet);
    expect(walletLinkTarget(enabled: true, to: 'abc'), WalletLinkTarget.send);
  });
}
