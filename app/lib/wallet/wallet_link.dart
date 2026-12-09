/// Where a glyf://open?path=wallet… link from the keyboard lands.
///
/// With the wallet off, the keyboard's Buy and Sell (the chart card) still
/// send people here; they land on the screen that turns the wallet on
/// (Profile → Keyboard → Money → Wallet) instead of an app that seems to
/// ignore the tap.
enum WalletLinkTarget { turnOn, wallet, send }

WalletLinkTarget walletLinkTarget({required bool enabled, String? to}) {
  if (!enabled) return WalletLinkTarget.turnOn;
  return to == null ? WalletLinkTarget.wallet : WalletLinkTarget.send;
}
