import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/auth.dart';
import 'package:glyf/core/crypto_app.dart';
import 'package:glyf/home/home_tab.dart';
import 'package:glyf/onboarding/onboarding_flow.dart';
import 'package:glyf/profile/keyboard_screen.dart';

/// The Crypto tools switch (Arpit, 2026-12-13): `cryptoApp` in the shared
/// settings the keyboards read, on when missing, written by Settings ›
/// Money (moved off Home the same day) and by onboarding's Connect your
/// tools step, and never the wallet's switch.
void main() {
  const bridge = MethodChannel('so.glyf/bridge');
  late Map<String, dynamic> settings;

  setUp(() {
    settings = {'walletEnabled': true};
    CryptoApp.enabled.value = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (call) async {
      switch (call.method) {
        case 'launchArgs':
          return ['--glyf-test-signed-in', '--glyf-test-account=google:asha@example.com'];
        case 'keyboardEnabled':
        case 'keyboardSelected':
          return true;
        case 'readKeyboardPing':
          return jsonEncode({'hasFullAccess': true});
        case 'readSharedSettings':
          return jsonEncode(settings);
        case 'writeSharedSettings':
          settings = jsonDecode((call.arguments as Map)['json'] as String) as Map<String, dynamic>;
          return true;
        case 'writeOnboardingState':
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, null);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  test('missing means on; only false turns it off', () {
    expect(CryptoApp.key, 'cryptoApp');
    expect(CryptoApp.readFrom({}), isTrue);
    expect(CryptoApp.readFrom({'cryptoApp': true}), isTrue);
    expect(CryptoApp.readFrom({'cryptoApp': null}), isTrue);
    expect(CryptoApp.readFrom({'cryptoApp': false}), isFalse);
  });

  test('loads from the settings, and writes only its own key', () async {
    await CryptoApp.load();
    expect(CryptoApp.enabled.value, isTrue);
    await CryptoApp.set(false);
    expect(settings, {'walletEnabled': true, 'cryptoApp': false});
    settings = {'cryptoApp': false};
    CryptoApp.enabled.value = true;
    await CryptoApp.load();
    expect(CryptoApp.enabled.value, isFalse);
  });

  testWidgets('Settings › Money holds Crypto tools, on, and its switch writes cryptoApp', (tester) async {
    // Tall enough that the whole page is built: nothing scrolls out of it.
    tester.view.physicalSize = const Size(1206, 26000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: KeyboardScreen()));
    await settle(tester);
    expect(find.text('Crypto tools'), findsOneWidget);
    final row = find.byKey(const ValueKey('settings:crypto'));
    // In the Money card; the wallet's own switch moved to Profile › Wallet
    // (15 Dec 2026), so it is not on this page.
    expect(find.text('Wallet'), findsNothing);
    final toggle = find.descendant(of: row, matching: find.byType(CupertinoSwitch));
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);

    await tester.tap(toggle);
    await settle(tester);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    expect(settings['cryptoApp'], isFalse);
    // The wallet keeps its own switch.
    expect(settings['walletEnabled'], isTrue);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home no longer shows the Crypto tools switch', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HomeTab())));
    await settle(tester);
    expect(find.text('Crypto tools'), findsNothing);
    expect(find.byType(CupertinoSwitch), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('onboarding asks on Connect your tools, beside Maps, Calendar and Meet', (tester) async {
    // A phone, not the 800×600 test window the steps were never laid out for.
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    settings = {'cryptoApp': false};
    await tester.runAsync(Auth.restore);
    await tester.pumpWidget(MaterialApp(
      home: OnboardingFlow(resume: const {'step': 'tools'}, onDone: () {}),
    ));
    await settle(tester);

    expect(find.text('Connect your tools'), findsOneWidget);
    for (final tool in ['Maps', 'Calendar', 'Google Meet', 'Crypto tools']) {
      expect(find.text(tool), findsOneWidget, reason: tool);
    }
    final toggle = find.byType(CupertinoSwitch);
    expect(toggle, findsOneWidget);
    // Off on this phone already: the step starts from it.
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);

    await tester.tap(toggle);
    await settle(tester);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
    expect(settings['cryptoApp'], isTrue);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });
}
