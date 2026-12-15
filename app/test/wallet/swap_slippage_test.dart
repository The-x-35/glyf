import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/wallet/solana.dart';
import 'package:glyf/wallet/wallet_api.dart';

// Every /order carries a slippage tolerance (16 Dec 2026): without one
// Jupiter builds the swap with none, and the Seeker wallet's simulation
// says the price moved past it before the person can approve.
void main() {
  const bonk = 'DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263';
  const usdt = 'Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB';

  test('tight between stablecoins, a little wider with SOL, widest for the long tail', () {
    expect(SwapSlippage.bps(Sol.usdc, usdt), 30);
    expect(SwapSlippage.bps(Sol.wsol, Sol.usdc), 50);
    expect(SwapSlippage.bps(Sol.usdc, Sol.wsol), 50);
    expect(SwapSlippage.bps(Sol.wsol, bonk), 150);
    expect(SwapSlippage.bps(bonk, Sol.usdc), 150);
  });

  test('the order link always asks for it', () {
    final uri = Jupiter.orderUri(inputMint: Sol.wsol, outputMint: bonk, amount: BigInt.from(1000000),
        taker: '7dHbWXmci3dT8UFYWYZweBLXgycu7Y3iL6trKn1Y7ARj');
    expect(uri.queryParameters['slippageBps'], '150');
  });
}
