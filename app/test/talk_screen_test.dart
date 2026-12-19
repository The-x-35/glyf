import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/glyf_api.dart';
import 'package:glyf/profile/talk_screen.dart';

/// Talk to us (19 Dec 2026): Max's direct line to the team; locked with
/// Upgrade to Max below it.
void main() {
  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  testWidgets('on Max: write, Send, and Sent shows in place', (tester) async {
    final sent = <String>[];
    await open(tester, TalkScreen(planLoader: () async => 'max', send: (t) async => sent.add(t)));
    expect(find.text('Talk to us'), findsOneWidget);
    expect(find.text('Upgrade to Max'), findsNothing);
    // Nothing to send yet.
    final send = find.widgetWithText(FilledButton, 'Send');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('talk:field')), '  Translate is slow  ');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sent, ['Translate is slow']);
    expect(find.text('Sent'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.text('New message'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('talk:field')), findsOneWidget);
  });

  testWidgets('the server’s refusal shows under the box, and the words stay', (tester) async {
    await open(tester, TalkScreen(
      planLoader: () async => 'max',
      send: (_) async => throw GlyfApiException("That's a lot of messages. Try again later."),
    ));
    await tester.enterText(find.byKey(const Key('talk:field')), 'hello');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Send'));
    await tester.pumpAndSettle();
    expect(find.text("That's a lot of messages. Try again later."), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('Sent'), findsNothing);
  });

  testWidgets('below Max: locked, Upgrade to Max opens the paywall, nothing can be sent', (tester) async {
    for (final plan in ['free', 'plus']) {
      var opened = 0;
      var sent = 0;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(plan),
        home: TalkScreen(
          planLoader: () async => plan,
          send: (_) async => sent++,
          openPaywall: (_) async {
            opened++;
            return false;
          },
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('talk:field')), findsNothing, reason: plan);
      expect(find.text('Max'), findsOneWidget);
      await tester.tap(find.text('Upgrade to Max'));
      await tester.pumpAndSettle();
      expect(opened, 1, reason: plan);
      expect(sent, 0);
    }
  });

  testWidgets('buying Max from the lock opens the box', (tester) async {
    var plan = 'plus';
    await open(tester, TalkScreen(
      planLoader: () async => plan,
      send: (_) async {},
      openPaywall: (_) async {
        plan = 'max';
        return true;
      },
    ));
    await tester.tap(find.text('Upgrade to Max'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('talk:field')), findsOneWidget);
  });
}
