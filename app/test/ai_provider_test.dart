import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/glyf_api.dart';
import 'package:glyf/profile/ai_provider_screen.dart';
import 'package:glyf/profile/openrouter_connect.dart';

/// The real network, for calls to a server the test runs itself.
class _Network extends HttpOverrides {}

// A made-up key, built at run time so secret scanners don't take it for a real one.
final _key = 'sk-or-v1-${'0123456789abcdef' * 4}';

/// Bring your own AI (Profile › AI provider): PKCE for OpenRouter's sign-in,
/// the key's format, where it is kept, and the header every call carries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Map<String, String> secrets;
  late ByokStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('byok');
    secrets = {};
    store = ByokStore(
      loadSecret: (n) async => secrets[n],
      saveSecret: (n, v) async => secrets[n] = v,
      clearSecret: (n) async => secrets.remove(n),
      bridgeDir: () async => dir.path,
    );
    GlyfApi.openRouterKey = null;
  });

  tearDown(() {
    GlyfApi.openRouterKey = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('PKCE', () {
    test('a verifier is 64 unreserved characters, and never the same twice', () {
      final a = OpenRouterPkce.verifier();
      final b = OpenRouterPkce.verifier();
      expect(a, hasLength(64));
      expect(RegExp(r'^[A-Za-z0-9\-._~]{43,128}$').hasMatch(a), isTrue);
      expect(a, isNot(b));
      // Seeded, it still only draws from the set.
      expect(RegExp(r'^[A-Za-z0-9\-._~]+$').hasMatch(OpenRouterPkce.verifier(Random(1))), isTrue);
    });

    test('the S256 challenge is RFC 7636’s (Appendix B)', () {
      expect(OpenRouterPkce.challenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
          'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
      expect(OpenRouterPkce.challenge(OpenRouterPkce.verifier()), isNot(contains('=')));
    });

    test('the sign-in link goes to OpenRouter and back to tryglyf.com', () {
      final url = OpenRouterPkce.authUrl('abc');
      expect(url.origin, 'https://openrouter.ai');
      expect(url.path, '/auth');
      expect(url.queryParameters, {
        'callback_url': 'https://www.tryglyf.com/openrouter-callback',
        'code_challenge': 'abc',
        'code_challenge_method': 'S256',
      });
    });
  });

  test('only OpenRouter keys pass, and the screen shows a masked one', () {
    expect(isOpenRouterKey(_key), isTrue);
    expect(isOpenRouterKey('sk-ant-api03-abcdefghijkl'), isFalse);
    expect(isOpenRouterKey('sk-or-'), isFalse);
    expect(isOpenRouterKey(' $_key'), isFalse);
    expect(isOpenRouterKey('sk-proj-abcdefghijklmnop'), isFalse);
    expect(maskOpenRouterKey(_key), 'sk-or-v1-…cdef');
  });

  group('ByokStore', () {
    test('save writes the secure store and byok.json for the keyboards; clear removes both', () async {
      expect(await store.save('  $_key '), isTrue);
      expect(secrets[GlyfApi.byokSecretName], _key);
      final file = File('${dir.path}/byok.json');
      expect(jsonDecode(file.readAsStringSync()), {'provider': 'openrouter', 'key': _key});
      expect(GlyfApi.openRouterKey, _key);
      expect(await store.load(), _key);

      await store.clear();
      expect(secrets, isEmpty);
      expect(file.existsSync(), isFalse);
      expect(GlyfApi.openRouterKey, isNull);
      expect(await store.load(), isNull);
    });

    test('something that is no key is never saved', () async {
      expect(await store.save('not-a-key-at-all'), isFalse);
      expect(secrets, isEmpty);
      expect(File('${dir.path}/byok.json').existsSync(), isFalse);
      expect(GlyfApi.openRouterKey, isNull);
    });
  });

  test('the code and verifier are swapped for a key; a refusal says so', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final bodies = <Map<String, dynamic>>[];
      server.listen((req) async {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        bodies.add(body);
        req.response
          ..statusCode = body['code'] == 'good' ? 200 : 400
          ..headers.contentType = ContentType.json
          ..write(body['code'] == 'good' ? jsonEncode({'key': _key, 'user_id': 'u'}) : '{"error":"bad"}')
          ..close();
      });
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}/api/v1/auth/keys');
      expect(await OpenRouterConnect.exchange('good', 'v' * 64, endpoint: endpoint), _key);
      expect(bodies.single, {'code': 'good', 'code_verifier': 'v' * 64, 'code_challenge_method': 'S256'});
      await expectLater(OpenRouterConnect.exchange('bad', 'v' * 64, endpoint: endpoint),
          throwsA(isA<OpenRouterConnectException>()));
    }, _Network());
  });

  test('every app call on Max carries X-Glyf-OpenRouter-Key while connected; none after, none below Max', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seen = <String?>[];
      server.listen((req) {
        seen.add(req.headers.value('X-Glyf-OpenRouter-Key'));
        req.response
          ..headers.contentType = ContentType.json
          ..write('{"ok":true}')
          ..close();
      });
      // The base URL comes from shared settings, stood in for here.
      const bridge = MethodChannel('so.glyf/bridge');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(bridge, (call) async =>
          call.method == 'readSharedSettings' ? jsonEncode({'backendURL': 'http://127.0.0.1:${server.port}'}) : null);
      addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
      addTearDown(() => GlyfApi.plan = 'free');
      GlyfApi.plan = 'max';
      GlyfApi.openRouterKey = _key;
      await GlyfApi.evmGet('/health');
      // Your own AI is Max's (19 Dec 2026): Plus and free send nothing.
      GlyfApi.plan = 'plus';
      await GlyfApi.evmGet('/health');
      GlyfApi.plan = 'free';
      await GlyfApi.evmGet('/health');
      GlyfApi.plan = 'max';
      GlyfApi.openRouterKey = null;
      await GlyfApi.evmGet('/health');
      expect(seen, [_key, null, null, null]);
    }, _Network());
  });

  /// Real file writes finish outside the test's fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('Glyf AI at first; a pasted key switches to that account; Disconnect goes back',
      (tester) async {
    await tester.pumpWidget(MaterialApp(home: AiProviderScreen(store: store, planLoader: () async => 'max')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Glyf AI'), findsOneWidget);
    expect(find.text('Your own AI key'), findsOneWidget);
    expect(find.text('Gemini 3.5 Flash-Lite'), findsOneWidget);
    expect(find.text('Glyf'), findsOneWidget);

    await tester.tap(find.text('Paste a key'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ai-provider:key-field')), 'not-a-key');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('That isn’t an OpenRouter, OpenAI, Anthropic or Gemini key'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('ai-provider:key-field')), _key);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(secrets[GlyfApi.byokSecretName], _key);
    expect(find.text('sk-or-v1-…cdef'), findsOneWidget);
    expect(find.text('Your OpenRouter account'), findsNWidgets(2));

    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect').last);
    await settle(tester);
    expect(secrets, isEmpty);
    expect(find.text('Paste a key'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
  });

  test('OpenRouter, OpenAI, Anthropic and Gemini keys are told apart; nothing else is a key', () {
    expect(aiKeyProvider(_key), 'openrouter');
    expect(aiKeyProvider('sk-ant-api03-${'b' * 40}'), 'anthropic');
    expect(aiKeyProvider('sk-proj-${'c' * 48}'), 'openai');
    expect(aiKeyProvider('AIza${'d' * 35}'), 'gemini');
    expect(aiKeyProvider('AQ.Ab8RN6${'e' * 44}'), 'gemini');
    for (final bad in ['', 'not-a-key', 'sk-short', 'AIzashort', ' $_key']) {
      expect(aiKeyProvider(bad), isNull, reason: bad);
    }
    expect(aiProviderName('anthropic'), 'Anthropic');
    expect(AiProviderScreen.ownModel('openai'), 'GPT-4.1 nano');
  });

  testWidgets('a pasted Anthropic key is saved, named and answered by Claude Haiku', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AiProviderScreen(store: store, planLoader: () async => 'max')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste a key'));
    await tester.pumpAndSettle();
    final anthropic = 'sk-ant-api03-${'b' * 40}';
    await tester.enterText(find.byKey(const Key('ai-provider:key-field')), anthropic);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(secrets[GlyfApi.byokSecretName], anthropic);
    expect(find.text('Your Anthropic account'), findsNWidgets(2));
    expect(find.text('Claude Haiku 5.5'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
  });

  test('an Anthropic key is saved with its provider for the keyboards', () async {
    final dir = Directory.systemTemp.createTempSync('byok-ant');
    final saved = <String, String>{};
    final s = ByokStore(
      loadSecret: (n) async => saved[n],
      saveSecret: (n, v) async => saved[n] = v,
      clearSecret: (n) async => saved.remove(n),
      bridgeDir: () async => dir.path,
    );
    final key = 'sk-ant-api03-${'b' * 40}';
    expect(await s.save(key), isTrue);
    final json = jsonDecode(File('${dir.path}/byok.json').readAsStringSync()) as Map;
    expect(json, {'provider': 'anthropic', 'key': key});
    expect(await s.load(), key);
  });

  test('only Max sends its own key', () {
    expect(GlyfApi.ownAIKeyFor('max', _key), _key);
    for (final plan in ['plus', 'free', null, 'Max']) {
      expect(GlyfApi.ownAIKeyFor(plan, _key), isNull, reason: plan);
    }
    expect(GlyfApi.ownAIKeyFor('max', null), isNull);
  });

  testWidgets('below Max your own AI is locked: Upgrade to Max opens the paywall, no Connect or Paste',
      (tester) async {
    for (final plan in ['free', 'plus']) {
      var opened = 0;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(plan),
        home: AiProviderScreen(
          store: store,
          planLoader: () async => plan,
          openPaywall: (_) async {
            opened++;
            return false;
          },
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text('Glyf AI'), findsOneWidget, reason: plan);
      expect(find.text('Your own AI key'), findsOneWidget);
      expect(find.text('Max'), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.text('Connect with OpenRouter'), findsNothing);
      expect(find.text('Paste a key'), findsNothing);
      await tester.tap(find.text('Upgrade to Max'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Your own AI key'));
      await tester.pumpAndSettle();
      expect(opened, 2, reason: plan);
    }
  });

  testWidgets('a key kept from Max can still be disconnected after the plan drops', (tester) async {
    await tester.runAsync(() => store.save(_key));
    await tester.pumpWidget(MaterialApp(home: AiProviderScreen(store: store, planLoader: () async => 'plus')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Upgrade to Max'), findsOneWidget);
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect').last);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
    }
    expect(secrets, isEmpty);
    expect(find.text('Disconnect'), findsNothing);
  });
}
