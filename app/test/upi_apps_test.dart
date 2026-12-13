import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/upi_apps.dart';
import 'package:glyf/profile/keyboard_screen.dart';

/// UPI apps (Arpit, 2026-12-13: "user shud select upi app in on boarding or
/// we detect them, showing all is bad"): the app finds the installed ones
/// (`upiApps`) for the keyboard's Pay panel, and in India Settings › Money
/// picks the default (`upiApp`, no key for Ask each time).
void main() {
  const bridge = MethodChannel('so.glyf/bridge');
  late Map<String, dynamic> settings;
  late int writes;

  /// What the phone's canOpenURL says yes to; null = the check failed.
  List<String>? openable;
  List<String>? asked;

  setUp(() {
    settings = {'walletEnabled': true, 'cryptoApp': false};
    writes = 0;
    openable = null;
    asked = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (call) async {
      switch (call.method) {
        case 'openableSchemes':
          asked = List<String>.from((call.arguments as Map)['schemes'] as List);
          if (openable == null) throw PlatformException(code: 'failed');
          return [for (final s in asked!) if (openable!.contains(s)) s];
        case 'readSharedSettings':
          return jsonEncode(settings);
        case 'writeSharedSettings':
          writes++;
          settings = jsonDecode((call.arguments as Map)['json'] as String) as Map<String, dynamic>;
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, null);
  });

  group('detection → settings', () {
    test('schemes map to app ids in checking order; tez is Google Pay', () {
      expect(UpiApps.fromOpenable([]), isEmpty);
      expect(UpiApps.fromOpenable(['tez']), ['gpay']);
      expect(UpiApps.fromOpenable(['gpay', 'tez']), ['gpay']);
      expect(UpiApps.fromOpenable(['paytmmp', 'phonepe', 'gpay']), ['gpay', 'phonepe', 'paytm']);
      expect(UpiApps.fromOpenable(['upi', 'phonepe']), ['phonepe']);
    });

    test('a failed check writes nothing; a found list is merged in', () {
      final had = {'upiApps': ['gpay'], 'cryptoApp': false};
      expect(UpiApps.apply(had, null), isNull);
      expect(UpiApps.apply(had, ['gpay']), isNull, reason: 'unchanged');
      expect(UpiApps.apply(had, ['gpay', 'paytm']), {'upiApps': ['gpay', 'paytm'], 'cryptoApp': false});
      // A check that answered "none" is the truth (the apps were removed).
      expect(UpiApps.apply(had, []), {'upiApps': <String>[], 'cryptoApp': false});
      expect(UpiApps.apply({}, []), {'upiApps': <String>[]});
    });

    test('reads known ids only, and the pick only when it is an app', () {
      expect(UpiApps.readFrom({}), isNull);
      expect(UpiApps.readFrom({'upiApps': 'gpay'}), isNull);
      expect(UpiApps.readFrom({'upiApps': ['paytm', 'bhim', 'gpay']}), ['gpay', 'paytm']);
      expect(UpiApps.pickedIn({}), isNull);
      expect(UpiApps.pickedIn({'upiApp': 'phonepe'}), 'phonepe');
      expect(UpiApps.pickedIn({'upiApp': 'bhim'}), isNull);
    });

    test('India from the saved region, else the phone', () {
      expect(UpiApps.inIndia({'region': 'IN'}, phoneCountry: 'US'), isTrue);
      expect(UpiApps.inIndia({'region': 'in'}), isTrue);
      expect(UpiApps.inIndia({'region': 'US'}, phoneCountry: 'IN'), isFalse);
      expect(UpiApps.inIndia({}, phoneCountry: 'IN'), isTrue);
      expect(UpiApps.inIndia({}, phoneCountry: 'GB'), isFalse);
    });

    test('refresh on the iPhone asks every scheme and writes upiApps, keeping other keys', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      openable = ['tez', 'paytmmp'];
      await UpiApps.refresh();
      expect(asked, ['gpay', 'tez', 'phonepe', 'paytmmp']);
      expect(settings, {'walletEnabled': true, 'cryptoApp': false, 'upiApps': ['gpay', 'paytm']});
      expect(writes, 1);

      // Same answer again: no write.
      await UpiApps.refresh();
      expect(writes, 1);
    });

    test('refresh never empties the list when the check fails', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      settings['upiApps'] = ['phonepe'];
      openable = null;
      await UpiApps.refresh();
      expect(asked, isNotNull);
      expect(settings['upiApps'], ['phonepe']);
      expect(writes, 0);
    });

    test('Android does not check (its keyboard asks PackageManager)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      openable = ['gpay'];
      await UpiApps.refresh();
      expect(asked, isNull);
      expect(writes, 0);
    });
  });

  group('Settings › Money › UPI app', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1206, 26000);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: KeyboardScreen()));
      await settle(tester);
    }

    Future<void> pick(WidgetTester tester, String label) async {
      await tester.tap(find.byKey(const ValueKey('choice:upiApp')));
      await settle(tester);
      await tester.tap(find.widgetWithText(ListTile, label));
      await settle(tester);
    }

    testWidgets('in India: the installed apps and Ask each time, saved as upiApp', (tester) async {
      settings.addAll({'region': 'IN', 'upiApps': ['gpay', 'paytm']});
      await open(tester);
      expect(find.text('UPI app'), findsOneWidget);
      expect(find.text('Ask each time'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('choice:upiApp')));
      await settle(tester);
      for (final t in ['Ask each time', 'GPay', 'Paytm']) {
        expect(find.widgetWithText(ListTile, t), findsOneWidget, reason: t);
      }
      // Not on this phone: not offered.
      expect(find.text('PhonePe'), findsNothing);
      await tester.tap(find.widgetWithText(ListTile, 'Paytm'));
      await settle(tester);
      expect(settings['upiApp'], 'paytm');
      expect(find.text('Paytm'), findsOneWidget);

      await pick(tester, 'Ask each time');
      expect(settings.containsKey('upiApp'), isFalse);
      // Nothing else in the file was touched.
      expect(settings['upiApps'], ['gpay', 'paytm']);
      expect(settings['cryptoApp'], isFalse);
      expect(settings['walletEnabled'], isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a picked app shows; one no longer installed reads Ask each time', (tester) async {
      settings.addAll({'region': 'IN', 'upiApps': ['gpay'], 'upiApp': 'gpay'});
      await open(tester);
      expect(find.text('GPay'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      settings.addAll({'upiApps': ['phonepe'], 'upiApp': 'gpay'});
      await open(tester);
      expect(find.text('Ask each time'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('outside India, or with no UPI app found, there is no row', (tester) async {
      settings.addAll({'region': 'US', 'upiApps': ['gpay']});
      await open(tester);
      expect(find.text('UPI app'), findsNothing);
      await tester.pumpWidget(const SizedBox());

      settings.addAll({'region': 'IN', 'upiApps': <String>[]});
      await open(tester);
      expect(find.text('UPI app'), findsNothing);
      await tester.pumpWidget(const SizedBox());

      settings
        ..['region'] = 'IN'
        ..remove('upiApps');
      await open(tester);
      expect(find.text('UPI app'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
