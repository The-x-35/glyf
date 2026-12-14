import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/keyboard_prefs.dart';
import 'package:glyf/profile/keyboard_screen.dart';

/// Arpit, 2026-12-13: "@ and .com keys"
/// (`contextKeys`, off on iOS, on on Android) and "Share Glyf in menu"
/// (`shareGlyf`, on). Every write merges into the shared settings.
void main() {
  const bridge = MethodChannel('so.glyf/bridge');
  late Map<String, dynamic> stored;

  setUp(() {
    stored = {'keyTheme': 'site', 'themeBg': '', 'cryptoApp': false, 'upiApp': 'gpay', 'calcMode': 'on'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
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

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, null);
  });

  group('reading', () {
    test('contextKeys: off on iOS, on on Android, the saved value wins', () {
      expect(ContextKeys.readFrom({}, TargetPlatform.iOS), isFalse);
      expect(ContextKeys.readFrom({}, TargetPlatform.android), isTrue);
      expect(ContextKeys.readFrom({'contextKeys': true}, TargetPlatform.iOS), isTrue);
      expect(ContextKeys.readFrom({'contextKeys': false}, TargetPlatform.android), isFalse);
    });

    test('shareGlyf: on unless false', () {
      expect(ShareGlyf.readFrom({}), isTrue);
      expect(ShareGlyf.readFrom({'shareGlyf': true}), isTrue);
      expect(ShareGlyf.readFrom({'shareGlyf': false}), isFalse);
    });
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1206, 26000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: KeyboardScreen()));
    await settle(tester);
  }

  Finder switchOf(String title) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(Row)).first,
      matching: find.byType(CupertinoSwitch));

  void keepsOthers() {
    expect(stored['keyTheme'], 'site');
    expect(stored['cryptoApp'], false);
    expect(stored['upiApp'], 'gpay');
    expect(stored['calcMode'], 'on');
  }

  testWidgets('rows are label + control only, and nothing is written on open', (tester) async {
    await open(tester);
    expect(find.text('@ and .com keys'), findsOneWidget);
    expect(find.text('Share Glyf in menu'), findsOneWidget);
    for (final title in ['@ and .com keys', 'Share Glyf in menu']) {
      final row = find.ancestor(of: find.text(title), matching: find.byType(Row)).first;
      final texts = tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)));
      expect(texts.map((t) => t.data).where((d) => d != title), isEmpty,
          reason: title);
    }
    expect(stored.containsKey('contextKeys'), isFalse);
    expect(stored.containsKey('shareGlyf'), isFalse);
  });

  testWidgets('no brand colour picker: Glyf purple always', (tester) async {
    await open(tester);
    expect(find.text('Brand colour'), findsNothing);
    expect(find.byKey(const ValueKey('choice:brandColor')), findsNothing);
  });

  testWidgets('@ and .com keys: off on iOS, turning on writes contextKeys true', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await open(tester);
    expect(tester.widget<CupertinoSwitch>(switchOf('@ and .com keys')).value, isFalse);
    await tester.tap(switchOf('@ and .com keys'));
    await settle(tester);
    expect(stored['contextKeys'], isTrue);
    keepsOthers();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('@ and .com keys: on on Android, turning off writes contextKeys false', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await open(tester);
    expect(tester.widget<CupertinoSwitch>(switchOf('@ and .com keys')).value, isTrue);
    await tester.tap(switchOf('@ and .com keys'));
    await settle(tester);
    expect(stored['contextKeys'], isFalse);
    keepsOthers();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a saved contextKeys wins over the platform default', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    stored['contextKeys'] = true;
    await open(tester);
    expect(tester.widget<CupertinoSwitch>(switchOf('@ and .com keys')).value, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Share Glyf in menu: on by default, off writes shareGlyf false, on again true', (tester) async {
    await open(tester);
    expect(tester.widget<CupertinoSwitch>(switchOf('Share Glyf in menu')).value, isTrue);
    await tester.tap(switchOf('Share Glyf in menu'));
    await settle(tester);
    expect(stored['shareGlyf'], isFalse);
    keepsOthers();
    await tester.tap(switchOf('Share Glyf in menu'));
    await settle(tester);
    expect(stored['shareGlyf'], isTrue);
    keepsOthers();
  });
}
