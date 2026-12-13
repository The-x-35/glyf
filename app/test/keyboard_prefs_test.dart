import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/keyboard_prefs.dart';
import 'package:glyf/profile/keyboard_screen.dart';

/// Arpit, 2026-12-13: Brand colour (`brandColor`), "@ and .com keys"
/// (`contextKeys`, off on iOS, on on Android) and "Share Glyf in menu"
/// (`shareGlyf`, on). Every write merges into the shared settings.
void main() {
  const bridge = MethodChannel('so.glyf/bridge');
  late Map<String, dynamic> stored;
  late int writes;

  setUp(() {
    stored = {'keyTheme': 'site', 'themeBg': '', 'cryptoApp': false, 'upiApp': 'gpay', 'calcMode': 'on'};
    writes = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
      switch (call.method) {
        case 'readSharedSettings':
          return jsonEncode(stored);
        case 'writeSharedSettings':
          writes++;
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
    test('brandColor: Glyf purple unless a "#RRGGBB" is saved', () {
      expect(BrandColor.readFrom({}), '#7C5CFF');
      expect(BrandColor.readFrom({'brandColor': '#0a84ff'}), '#0A84FF');
      expect(BrandColor.readFrom({'brandColor': 'blue'}), '#7C5CFF');
      expect(BrandColor.readFrom({'brandColor': '#12345'}), '#7C5CFF');
      expect(BrandColor.readFrom({'brandColor': 42}), '#7C5CFF');
      expect(BrandColor.swatches.keys.first, '#7C5CFF');
      expect(BrandColor.swatches.length, 8);
      expect(BrandColor.colorOf('#7C5CFF'), const Color(0xFF7C5CFF));
    });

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
    expect(find.text('Brand colour'), findsOneWidget);
    expect(find.text('Glyf purple'), findsOneWidget);
    expect(find.text('@ and .com keys'), findsOneWidget);
    expect(find.text('Share Glyf in menu'), findsOneWidget);
    for (final title in ['Brand colour', '@ and .com keys', 'Share Glyf in menu']) {
      final row = find.ancestor(of: find.text(title), matching: find.byType(Row)).first;
      // The only text besides the label is the brand row's current colour.
      final texts = tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)));
      expect(texts.map((t) => t.data).where((d) => d != title && d != 'Glyf purple'), isEmpty,
          reason: title);
    }
    expect(stored.containsKey('brandColor'), isFalse);
    expect(stored.containsKey('contextKeys'), isFalse);
    expect(stored.containsKey('shareGlyf'), isFalse);
  });

  testWidgets('Brand colour: sheet of 8 swatches, current ticked, pick writes brandColor', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('choice:brandColor')));
    await tester.pumpAndSettle();
    for (final hex in BrandColor.swatches.keys) {
      expect(find.byKey(ValueKey('brand:$hex')), findsOneWidget, reason: hex);
    }
    // The tick is on Glyf purple, the default.
    expect(find.descendant(of: find.byKey(const ValueKey('brand:#7C5CFF')), matching: find.byIcon(Icons.check)),
        findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('brand:#30D158')));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(stored['brandColor'], '#30D158');
    keepsOthers();
    expect(find.text('Green'), findsOneWidget);

    // Reopened, the tick follows the saved colour.
    await tester.tap(find.byKey(const ValueKey('choice:brandColor')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('brand:#30D158')), matching: find.byIcon(Icons.check)),
        findsOneWidget);
  });

  testWidgets('Brand colour: picking the current one writes nothing', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('choice:brandColor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('brand:#7C5CFF')));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(writes, 0);
    expect(stored.containsKey('brandColor'), isFalse);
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
