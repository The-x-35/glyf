import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/auth.dart';
import 'package:glyf/onboarding/demo_chat.dart';
import 'package:glyf/onboarding/onboarding_flow.dart';
import 'package:glyf/profile/profile_tab.dart';
import 'package:glyf/shell/app_shell.dart';
import 'package:glyf/shell/app_tour.dart';

/// The tour is never compulsory (Arpit, 16 Dec: people wanted to skip it and
/// couldn't find how). Setup lands on Home; Home offers a floating "Take a
/// tour" with a ✕ until it is taken or put away; Profile › Tour always has it.
void main() {
  const bridge = MethodChannel('so.glyf/bridge');
  late Map<String, dynamic> onboarding;
  late Map<String, dynamic> settings;

  setUp(() {
    onboarding = {};
    // Consent already answered, so the shell's first-open sheet stays away.
    settings = {'aiConsent': '2026-12-16T00:00:00Z', 'keyClicks': false, 'haptics': false};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (call) async {
      final args = call.arguments is Map ? call.arguments as Map : const {};
      switch (call.method) {
        case 'launchArgs':
          return ['--glyf-test-signed-in', '--glyf-test-account=google:asha@example.com'];
        case 'keyboardEnabled':
        case 'keyboardSelected':
          return true;
        case 'readSharedSettings':
          return jsonEncode(settings);
        case 'writeSharedSettings':
          settings = jsonDecode(args['json'] as String) as Map<String, dynamic>;
          return true;
        case 'readOnboardingState':
          return jsonEncode(onboarding);
        case 'writeOnboardingState':
          onboarding = jsonDecode(args['json'] as String) as Map<String, dynamic>;
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(bridge, null);
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  Finder byId(String id) =>
      find.byWidgetPredicate((w) => w is Semantics && w.properties.identifier == id);

  /// The floating button is always laid out; shown means faded in and tappable.
  bool tourButtonShown(WidgetTester tester) {
    final button = find.byType(TakeTourButton);
    if (button.evaluate().isEmpty) return false;
    final fade = tester.widget<AnimatedOpacity>(
        find.ancestor(of: button, matching: find.byType(AnimatedOpacity)).first);
    final gate = tester.widget<IgnorePointer>(
        find.ancestor(of: button, matching: find.byType(IgnorePointer)).first);
    return fade.opacity == 1 && !gate.ignoring;
  }

  testWidgets('finishing setup lands on Home with the tour offered, never started', (tester) async {
    phone(tester);
    await tester.runAsync(Auth.restore);
    final requestsBefore = appTourRequests.value;
    var onboarded = false;
    // main.dart's own switch: onboarding until done, then the shell.
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => onboarded
            ? AppShell(onRerunOnboarding: () {})
            : OnboardingFlow(
                resume: const {'step': 'tools'}, onDone: () => setState(() => onboarded = true)),
      ),
    ));
    await settle(tester);
    expect(find.text('Connect your tools'), findsOneWidget);

    // The last step's Continue.
    await tester.tap(find.text('Continue'));
    await settle(tester);

    expect(onboarding['done'], isTrue);
    expect(onboarding.containsKey('appTourDone'), isFalse);
    expect(find.byType(AppShell), findsOneWidget);
    // Nothing of the tour runs by itself: no dim, no chats, no request.
    expect(find.byType(AppTourOverlay), findsNothing);
    expect(find.byType(DemoChat), findsNothing);
    expect(appTourRequests.value, requestsBefore);
    // No sheet, dialog or extra screen between setup and Home.
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(Navigator.of(tester.element(find.byType(AppShell))).canPop(), isFalse);
    expect(find.text('Take the tour'), findsNothing);
    // Home offers it instead.
    expect(tourButtonShown(tester), isTrue);
    expect(find.text('Take a tour'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the floating Take a tour goes away for good with its ✕', (tester) async {
    phone(tester);
    onboarding = {'done': true};
    await tester.runAsync(Auth.restore);
    await tester.pumpWidget(MaterialApp(home: AppShell(onRerunOnboarding: () {})));
    await settle(tester);
    expect(tourButtonShown(tester), isTrue);

    await tester.tap(byId('tour:dismiss'));
    await settle(tester);
    expect(tourButtonShown(tester), isFalse);
    expect(find.byType(AppTourOverlay), findsNothing);
    expect(onboarding['appTourDone'], isTrue);

    // A later open keeps it away.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: AppShell(onRerunOnboarding: () {})));
    await settle(tester);
    expect(tourButtonShown(tester), isFalse);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Take a tour starts the tour; Skip ends it and the button stays away', (tester) async {
    phone(tester);
    onboarding = {'done': true};
    await tester.runAsync(Auth.restore);
    await tester.pumpWidget(MaterialApp(home: AppShell(onRerunOnboarding: () {})));
    await settle(tester);

    await tester.tap(find.text('Take a tour'));
    await settle(tester);
    expect(find.byType(AppTourOverlay), findsOneWidget);
    expect(find.text('Your keyboard'), findsOneWidget);
    expect(tourButtonShown(tester), isFalse);

    await tester.tap(find.text('Skip'));
    await settle(tester);
    expect(find.byType(AppTourOverlay), findsNothing);
    expect(find.byType(DemoChat), findsNothing);
    expect(tourButtonShown(tester), isFalse);
    expect(onboarding['appTourDone'], isTrue);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Profile › Tour › Take the tour runs it, even after the button was put away', (tester) async {
    phone(tester);
    onboarding = {'done': true, 'appTourDone': true};
    await tester.runAsync(Auth.restore);
    await tester.pumpWidget(MaterialApp(home: AppShell(onRerunOnboarding: () {})));
    await settle(tester);
    expect(tourButtonShown(tester), isFalse);

    await tester.tap(byId('tab:profile'));
    await settle(tester);
    final profile = find.descendant(of: find.byType(ProfileTab), matching: find.text('Tour'));
    await tester.scrollUntilVisible(profile, 200,
        scrollable: find.descendant(of: find.byType(ProfileTab), matching: find.byType(Scrollable)).first);
    await tester.tap(profile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take the tour'));
    await settle(tester);

    // Back on Home, with the tour running.
    expect(find.byType(AppTourOverlay), findsOneWidget);
    expect(find.text('Your keyboard'), findsOneWidget);

    await tester.tap(find.text('Skip'));
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
  });
}
