import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/wallet/wallet_flow.dart';
import 'package:glyf/wallet/wallet_link.dart';

// The wallet's switch lives on Profile › Wallet (15 Dec 2026): the
// keyboard's Buy with the wallet off opens that page, and the switch writes
// `walletEnabled`, which both keyboards read before opening the Buy panel.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel('so.glyf/bridge');
  late Map<String, dynamic> stored;

  setUp(() {
    stored = {'deviceId': 'd1', 'walletEnabled': false};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (call) async {
      switch (call.method) {
        case 'readSharedSettings':
          return jsonEncode(stored);
        case 'writeSharedSettings':
          stored = jsonDecode((call.arguments as Map)['json'] as String) as Map<String, dynamic>;
          return true;
      }
      return null;
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, null));

  test('turning it on writes walletEnabled and keeps the other settings', () async {
    await WalletFlow.setEnabled(true);
    expect(stored['walletEnabled'], isTrue);
    expect(stored['deviceId'], 'd1');
    expect(WalletFlow.enabled.value, isTrue);
    await WalletFlow.setEnabled(false);
    expect(stored['walletEnabled'], isFalse);
    expect(WalletFlow.enabled.value, isFalse);
  });

  test('Buy with the wallet off goes to the Wallet page to turn it on', () {
    expect(walletLinkTarget(enabled: false), WalletLinkTarget.turnOn);
    expect(walletLinkTarget(enabled: true), WalletLinkTarget.wallet);
  });
}
