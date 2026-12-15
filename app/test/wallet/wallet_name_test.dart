import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/wallet/pay_launch_screen.dart';
import 'package:glyf/wallet/wallet_flow.dart';

// On a Seeker (any phone with a Mobile Wallet Adapter wallet) the connect and
// pay screens name the phone's own wallet, not Phantom.
void main() {
  test('a phone with an MWA wallet names it, not Phantom', () {
    expect(WalletFlow.walletNameFor(mwaHere: true), 'your wallet');
  });

  test('without one, Phantom signs', () {
    expect(WalletFlow.walletNameFor(mwaHere: false), 'Phantom');
  });

  test('the pay screen between the keyboard and the wallet names the same wallet', () {
    expect(payLaunchTitle(failed: false, opened: false, mwaHere: true), 'Opening your wallet…');
    expect(payLaunchTitle(failed: false, opened: true, mwaHere: true), 'Sign in your wallet');
    expect(payLaunchTitle(failed: true, opened: false, mwaHere: true), 'Didn’t reach your wallet');
    expect(payLaunchTitle(failed: true, opened: false, mwaHere: false), 'Didn’t reach Phantom');
  });
}
