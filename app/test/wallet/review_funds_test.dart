import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/wallet/solana.dart';
import 'package:glyf/wallet/wallet_flow.dart';

// The review account (App Review, hackathon judges) holds demo funds: its
// Buy is a memo of the order that the wallet signs and nobody sends.
void main() {
  const signer = 'JAAhk9nLUbku15VjT8HZf6ba2CeoHa5FuPQegkR1cKT5';
  const blockhash = 'EETubP5AKHgjPAhzPAFcb8BAY1hMH639CWCFTqi3hq1k';

  test('the review order names what would be bought', () {
    expect(WalletFlow.reviewOrder(amount: '0.001', payWith: 'SOL', token: 'BONK'),
        'Glyf review: buy BONK with 0.001 SOL');
  });

  test('the memo transaction is signed by the wallet alone and carries the text', () {
    final tx = Sol.memo(signer: signer, text: 'Glyf review: buy BONK with 0.001 SOL', blockhash: blockhash);
    final decoded = Sol.decodeLegacy(tx)!;
    expect(decoded.feePayer, signer);
    expect(decoded.blockhash, blockhash);
    expect(decoded.instructions, hasLength(1));
    final ix = decoded.instructions.single;
    expect(ix.program, Sol.memoProgram);
    expect(utf8.decode(ix.data), 'Glyf review: buy BONK with 0.001 SOL');
    // One signature slot (the wallet's), empty until it signs.
    expect(tx[0], 1);
  });
}
