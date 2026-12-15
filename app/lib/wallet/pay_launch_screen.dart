import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../profile/brand_marks.dart' show PhantomMark;
import 'solana.dart';
import 'wallet_api.dart';
import 'pay_status_screen.dart';
import 'wallet_flow.dart';
import 'wallet_screen.dart';

/// The screen's headline, naming the wallet that will sign: the phone's own
/// (Mobile Wallet Adapter, the Seeker's wallet) wherever there is one,
/// Phantom only where there isn't. It said Phantom with Fake Wallet
/// connected (2026-12-15).
@visibleForTesting
String payLaunchTitle({required bool failed, required bool opened, required bool mwaHere}) {
  final name = WalletFlow.walletNameFor(mwaHere: mwaHere);
  if (failed) return 'Didn’t reach $name';
  return opened ? 'Sign in $name' : 'Opening $name…';
}

/// The flash between the keyboard and Phantom: the keyboard already took
/// the amount, so this builds the payment and opens Phantom at once.
/// Only trouble keeps it on screen — no wallet connected, or something the
/// payment itself refused.
class PayLaunchScreen extends StatefulWidget {
  const PayLaunchScreen({super.key, required this.query});

  /// The keyboard's words: kind=send&to=…&amount=…&token=USDC(&private=1),
  /// or kind=buy&mint=…&symbol=…&usd=10&payWith=SOL.
  final Map<String, String> query;

  @override
  State<PayLaunchScreen> createState() => _PayLaunchScreenState();
}

class _PayLaunchScreenState extends State<PayLaunchScreen> {
  String? _error;
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _error = null;
      _opened = false;
    });
    final q = widget.query;
    String? error;
    Stream<PayOutcome>? progress;
    try {
      await WalletFlow.load();
      final PayStart start;
      if (q['kind'] == 'buy') {
        start = await _buy(q);
      } else {
        final token =
            _asset(q, fallback: (q['token'] ?? 'USDC').toUpperCase() == 'SOL' ? TokenInfo.sol : TokenInfo.usdc);
        start = await WalletFlow.send(
          to: q['to'] ?? '',
          amount: q['amount'] ?? '',
          token: token,
          // Private sends are USDC only (MagicBlock's lane for money owed).
          private: q['private'] == '1' && token.mint == Sol.usdc,
        );
      }
      error = start.error;
      progress = start.progress;
    } catch (_) {
      // Never a spinner for good: whatever broke, it says so.
      error = 'Something went wrong. Try again';
    }
    if (!mounted) return;
    if (progress != null) {
      // Signing happens on this phone; the status screen takes over.
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => PayStatusScreen(progress: progress)),
      );
      return;
    }
    setState(() {
      _error = error;
      _opened = error == null;
    });
  }

  /// The keyboard says what to sell and how much of it; Jupiter takes it
  /// from there.
  Future<PayStart> _buy(Map<String, String> q) async {
    final amount = q['amount'] ?? '';
    if ((double.tryParse(Sol.plainAmount(amount) ?? '') ?? 0) <= 0) return const PayStart.error('Pick an amount');
    try {
      final token = await Jupiter.token(q['mint'] ?? '');
      if (token == null) return const PayStart.error('Jupiter doesn’t list that token');
      return await WalletFlow.buy(token: token, payWith: _asset(q, prefix: 'sell'), amount: amount);
    } on WalletError catch (e) {
      return PayStart.error(e.message);
    }
  }

  /// The asset named in the keyboard's link (mint, symbol, decimals).
  TokenInfo _asset(Map<String, String> q, {String prefix = '', TokenInfo? fallback}) {
    final key = prefix.isEmpty ? '' : prefix;
    final mint = q[key.isEmpty ? 'mint' : '${key}Mint'];
    final symbol = q[key.isEmpty ? 'symbol' : '${key}Symbol'];
    final decimals = int.tryParse(q[key.isEmpty ? 'decimals' : '${key}Decimals'] ?? '');
    if (mint == null || symbol == null || decimals == null) return fallback ?? TokenInfo.sol;
    return TokenInfo(mint: mint, symbol: symbol, name: symbol, decimals: decimals, verified: true);
  }

  bool get _needsConnect => _error == 'Connect your wallet first';

  @override
  Widget build(BuildContext context) {
    final q = widget.query;
    final what = q['kind'] == 'buy'
        ? 'Buying ${q['symbol'] ?? 'a token'} with ${q['sellSymbol'] ?? 'SOL'}'
        : 'Sending ${q['amount'] ?? ''} ${q['symbol'] ?? q['token'] ?? 'USDC'}';
    return Scaffold(
      backgroundColor: Glass.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 2),
              Center(
                child: WalletFlow.mwaHere.value
                    ? const Icon(Icons.account_balance_wallet_rounded, size: 64, color: Glass.ink)
                    : const PhantomMark(size: 64),
              ),
              const SizedBox(height: 20),
              Text(
                payLaunchTitle(failed: _error != null, opened: _opened, mwaHere: WalletFlow.mwaHere.value),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Glass.ink, fontSize: 24, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                _error ?? '$what · back here the moment it’s signed',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _error != null ? Glass.danger : Glass.inkSoft,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),
              if (!_opened && _error == null) ...[
                const SizedBox(height: 20),
                const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4, color: Glass.ink),
                  ),
                ),
              ],
              const Spacer(flex: 3),
              if (_needsConnect)
                PillButton(
                  label: 'Connect ${WalletFlow.walletName}',
                  onPressed: () => Navigator.of(context)
                      .pushReplacement(MaterialPageRoute(builder: (_) => const WalletScreen())),
                )
              else if (_error != null)
                PillButton(label: 'Try again', onPressed: _run),
              // Always a way out, the wallet opened or not.
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text(
                  'Close',
                  style: TextStyle(color: Glass.inkSoft, fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
