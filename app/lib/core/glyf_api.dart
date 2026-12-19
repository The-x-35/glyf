import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;

import 'auth.dart';
import 'bridge.dart';
import 'plans.dart';

/// The privacy policy, on the website (App Store 5.1.1 wants it in the app too).
const privacyPolicyURL = 'https://www.tryglyf.com/privacy';

/// Glyf's Terms of Service, on the website.
const termsURL = 'https://www.tryglyf.com/terms';

/// The app's own client for POST /glyf/run (SSE). The APP may talk to the
/// backend freely; the keyboard has its own Swift client behind Full Access.
abstract final class GlyfApi {
  /// Matches the native stores: dev talks to the Mac, shipped talks to
  /// tryglyf.com. Only used when shared settings carry no value yet.
  static const productionBackend = 'https://api.tryglyf.com';
  static String get _fallbackBase =>
      kReleaseMode ? productionBackend : 'http://127.0.0.1:8787';

  /// Where calls go. A shipped app talks to production only: the session
  /// token rides on every call, so no saved setting may point it elsewhere.
  static String baseFrom(Map<String, dynamic> s) => kReleaseMode
      ? productionBackend
      : (s['backendURL'] as String?) ?? _fallbackBase;

  static Future<String> _baseUrl() async =>
      baseFrom(await GlyfBridge.sharedSettings());

  static Future<String> _deviceId() async {
    final s = await GlyfBridge.sharedSettings();
    return (s['deviceId'] as String?) ?? 'app-anon-device';
  }

  /// Runs a glyf, streaming tokens via [onToken]; resolves with final text.
  static Future<String> run({
    required String glyfId,
    required String input,
    Map<String, String> vars = const {},
    void Function(String token)? onToken,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final settings = await GlyfBridge.sharedSettings();
    final base = baseFrom(settings);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.postUrl(Uri.parse('$base/glyf/run'));
      req.headers.contentType = ContentType.json;
      _signIn(req);
      req.headers.set('Accept', 'text/event-stream');
      req.write(jsonEncode({
        'glyfId': glyfId,
        'input': input,
        'vars': vars,
        'deviceId': (settings['deviceId'] as String?) ?? 'app-anon-device',
        'pro': settings['proUnlocked'] == true,
        'plan': (settings['plan'] as String?) ?? 'free', // §6.16
      }));
      final res = await req.close().timeout(timeout);

      final completer = Completer<String>();
      var full = '';
      var event = 'message';
      final sub = res
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          final data = jsonDecode(line.substring(5).trim());
          switch (event) {
            case 'token':
              final t = (data['t'] as String?) ?? '';
              full += t;
              onToken?.call(t);
            case 'done':
              if (!completer.isCompleted) {
                completer.complete((data['text'] as String?) ?? full);
              }
            case 'error':
              if (!completer.isCompleted) {
                completer.completeError(
                    GlyfApiException((data['message'] as String?) ?? 'failed'));
              }
          }
        }
      }, onDone: () {
        if (!completer.isCompleted) {
          full.isEmpty
              ? completer.completeError(GlyfApiException('empty stream'))
              : completer.complete(full);
        }
      }, onError: (Object e) {
        if (!completer.isCompleted) completer.completeError(e);
      });

      return await completer.future.timeout(timeout, onTimeout: () {
        sub.cancel();
        throw GlyfApiException('timed out');
      });
    } finally {
      client.close(force: false);
    }
  }

  /// The server turns away anyone without a session, so every call carries
  /// the one from signing in.
  static void _signIn(HttpClientRequest req) {
    final token = Auth.bearer;
    if (token != null) req.headers.set('Authorization', 'Bearer $token');
    if (privateAI != null) req.headers.set('X-Glyf-AI', privateAI!);
    final own = ownAIKeyFor(plan, openRouterKey);
    if (own != null) req.headers.set('X-Glyf-OpenRouter-Key', own);
  }

  /// The plan the server last named (meterStatus), 'free' until it has.
  /// Only decides what the app sends; the server checks the plan itself.
  static String plan = 'free';

  /// Your own AI goes out on Max only (19 Dec 2026); the server drops it
  /// below Max too.
  static String? ownAIKeyFor(String? plan, String? key) => Plans.allows(plan, 'byok') ? key : null;

  /// The person's own OpenRouter key (Profile › AI provider,
  /// lib/profile/openrouter_connect.dart): while set, the server answers
  /// this phone's AI on their account. Kept in the secure store under
  /// [byokSecretName]; the keyboards read the same key from byok.json.
  static String? openRouterKey;
  static const byokSecretName = 'openrouter-key';

  /// Private AI (Profile › Keyboard › Private AI on NEAR, off unless turned
  /// on): "near" has the server answer this phone's AI calls with NEAR AI
  /// Cloud's private models, which run in TEEs. Shared settings `privateAI`
  /// holds the same string, so the keyboard sends the same header.
  static String? privateAI;

  static Future<void> loadPrivateAI() async {
    // The AI provider is read with the private-AI choice, at start.
    final own = await GlyfBridge.walletSecretLoad(byokSecretName);
    openRouterKey = own != null && RegExp(r'^sk-or-[A-Za-z0-9._-]{8,256}$').hasMatch(own) ? own : null;
    final s = await GlyfBridge.sharedSettings();
    // The last plan the server named, until the meter answers again.
    if (s['plan'] is String) plan = s['plan'] as String;
    privateAI = s['privateAI'] == 'near' ? 'near' : null;
    // The ETHGlobal build's 0G switch kept a bool here: gone, so neither
    // side asks for 0G.
    if (s.containsKey('privateAI') && privateAI == null) {
      await GlyfBridge.updateSharedSettings((s) => s..remove('privateAI'));
    }
  }

  /// The last answers NEAR AI Cloud gave this account, newest first, with
  /// their attestation: {requestId, model, verified, at}.
  static Future<List<Map<String, dynamic>>> aiReceipts() async {
    final res = await _getJson('/ai/receipts');
    return [for (final r in (res['receipts'] as List? ?? const [])) (r as Map).cast<String, dynamic>()];
  }

  // ---- JSON helpers ------------------------------------------------------

  static Future<Map<String, dynamic>> _postJson(
      String path, Map<String, Object?> body,
      {Duration timeout = const Duration(seconds: 30)}) async {
    final base = await _baseUrl();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.postUrl(Uri.parse('$base$path'));
      req.headers.contentType = ContentType.json;
      _signIn(req);
      req.write(jsonEncode(body));
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join();
      final obj = jsonDecode(text) as Map<String, dynamic>;
      if (res.statusCode >= 400) {
        throw GlyfApiException(
            (obj['error'] as String?) ?? 'HTTP ${res.statusCode}');
      }
      return obj;
    } finally {
      client.close();
    }
  }

  static Future<Map<String, dynamic>> _getJson(String path,
      {Duration timeout = const Duration(seconds: 8)}) async {
    final base = await _baseUrl();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(Uri.parse('$base$path'));
      _signIn(req);
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join();
      final obj = jsonDecode(text) as Map<String, dynamic>;
      if (res.statusCode >= 400) {
        throw GlyfApiException(
            (obj['error'] as String?) ?? 'HTTP ${res.statusCode}');
      }
      return obj;
    } finally {
      client.close();
    }
  }

  /// Throws when the server refused; a 404 is taken as gone already.
  static Future<String> _delete(String path) async {
    final base = await _baseUrl();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.deleteUrl(Uri.parse('$base$path'));
      _signIn(req);
      final res = await req.close().timeout(const Duration(seconds: 8));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400 && res.statusCode != 404) {
        throw GlyfApiException('HTTP ${res.statusCode}');
      }
      return text;
    } finally {
      client.close();
    }
  }

  // ---- §6.8 Builder ------------------------------------------------------

  /// Plain English → validated Builder-format def (strict, fail-closed).
  /// Generation can take a while on the smart tier.
  static Future<Map<String, dynamic>> builderGenerate(String description) async {
    final obj = await _postJson('/builder/generate', {
      'description': description,
      'deviceId': await _deviceId(),
    }, timeout: const Duration(seconds: 90));
    return (obj['def'] as Map).cast<String, dynamic>();
  }

  /// Test-drive a (possibly edited) def against sample input.
  static Future<String> builderTest(
      Map<String, dynamic> def, String input) async {
    final obj = await _postJson('/builder/test', {
      'def': def,
      'input': input,
      'deviceId': await _deviceId(),
    }, timeout: const Duration(seconds: 90));
    return (obj['text'] as String?) ?? '';
  }

  /// Save to my library; server assigns the `user.<hex>` id + moderates.
  static Future<Map<String, dynamic>> saveGlyf(Map<String, dynamic> def) async {
    final obj = await _postJson('/glyfs', {
      'def': def,
      'deviceId': await _deviceId(),
    });
    return (obj['def'] as Map?)?.cast<String, dynamic>() ?? obj;
  }

  static Future<List<Map<String, dynamic>>> myGlyfs() async {
    final obj = await _getJson('/glyfs?deviceId=${await _deviceId()}');
    return (obj['glyfs'] as List? ?? []).cast<Map<String, dynamic>>();
  }

  static Future<void> deleteGlyf(String id) async =>
      _delete('/glyfs/$id?deviceId=${await _deviceId()}');

  // ---- §6.9 Hub ----------------------------------------------------------

  static Future<void> hubPublish(String glyfId) async =>
      _postJson('/hub/publish',
          {'glyfId': glyfId, 'deviceId': await _deviceId()});

  // ---- Vocabulary: words for the keyboard from a description -------------

  /// {name, words, phrases} for the user to review before saving. Only the
  /// description is sent — never anything typed.
  static Future<Map<String, dynamic>> vocabGenerate(String description) async {
    final settings = await GlyfBridge.sharedSettings();
    return _postJson('/vocab/generate', {
      'description': description,
      'deviceId': await _deviceId(),
      'plan': (settings['plan'] as String?) ?? 'free',
    }, timeout: const Duration(seconds: 120)); // free models can take a minute
  }

  // ---- Skills browser (shipped + community) ----------------------------

  /// {categories: [...], skills: [{id,name,icon,category,author,official,
  /// installs,discloses,version}]} — install counts are real, per device.
  static Future<Map<String, dynamic>> skills() async => _getJson('/skills');

  static Future<List<Map<String, dynamic>>> skillCreators() async {
    final obj = await _getJson('/skills/creators');
    return (obj['creators'] as List? ?? []).cast<Map<String, dynamic>>();
  }

  /// Adds a skill: shipped ones are counted, community ones version-pinned.
  static Future<Map<String, dynamic>> skillGet(String glyfId) async =>
      _postJson('/skills/get',
          {'glyfId': glyfId, 'deviceId': await _deviceId()});

  static Future<void> setDisplayName(String name) async => _postJson(
      '/account/name', {'deviceId': await _deviceId(), 'displayName': name});

  static Future<Map<String, dynamic>> creatorStats() async =>
      _getJson('/account/${await _deviceId()}/creator');

  // ---- §6.11/§6.12 connectors -------------------------------------------

  /// {providers: [{id,label,configured,connected,scopes,email}], mock: {…}}.
  static Future<Map<String, dynamic>> connectorsStatus() async =>
      _getJson('/connectors/status?deviceId=${await _deviceId()}');

  /// Consent URL for the Google code flow with the USER-chosen scopes
  /// (comma list of: calendar, gmail, meet). Throws GlyfApiException with
  /// the unconfigured message until credentials land server-side.
  static Future<String> googleStartUrl(List<String> scopes) async {
    final obj = await _getJson(
        '/oauth/google/start?deviceId=${await _deviceId()}'
        '&scopes=${scopes.join(",")}');
    return obj['url'] as String;
  }

  static Future<void> disconnect(String provider) async =>
      _postJson('/connectors/disconnect',
          {'deviceId': await _deviceId(), 'provider': provider});

  // ---- Plus and Max ------------------------------------------------------

  /// Apple's signed transactions: the server checks Apple's signature and
  /// answers with the plan now on the account.
  static Future<Map<String, dynamic>> appleBilling(List<String> transactions) =>
      _postJson('/billing/apple', {'transactions': transactions});

  /// Plans in USDC (wallet/crypto_pay.dart): whether the server takes them.
  static Future<Map<String, dynamic>> cryptoConfig() => _getJson('/billing/crypto');

  /// A Solana Pay request for [plan] ('plus' or 'max') and [period]
  /// ('month' or 'year').
  static Future<Map<String, dynamic>> cryptoRequest(String plan, String period) =>
      _postJson('/billing/crypto/request', {'plan': plan, 'period': period},
          timeout: const Duration(seconds: 15));

  /// `pending: true` until the transfer lands; then the plan on the account.
  static Future<Map<String, dynamic>> cryptoVerify(String reference) =>
      _postJson('/billing/crypto/verify', {'reference': reference},
          timeout: const Duration(seconds: 20));

  /// A gift code (six letters and numbers from Arpit): the server checks it,
  /// uses it up, and answers with the plan now on the account.
  static Future<CodeRedeemed> redeemCode(String code) async {
    final res = await _postJson('/codes/redeem', {'code': code},
        timeout: const Duration(seconds: 15));
    return (
      plan: res['plan'] as String? ?? 'free',
      codePlan: res['codePlan'] as String? ?? 'max',
      days: (res['days'] as num?)?.toInt() ?? 0,
      expiresAt: DateTime.tryParse(res['expiresAt'] as String? ?? ''),
    );
  }

  /// The MagicBlock quest (server routes/quests.ts): [signature] is a private
  /// payment that just landed. True once the server added the month of Plus;
  /// false when it doesn't count (done before, under $1, quest off, signed
  /// out); null while Solana hasn't confirmed it.
  static Future<bool?> claimMagicBlockQuest(String signature) async {
    try {
      final res = await _postJson('/quests/magicblock/claim', {'signature': signature},
          timeout: const Duration(seconds: 20));
      if (res['pending'] == true) return null;
      return res['ok'] == true;
    } on GlyfApiException {
      return false;
    }
  }

  // ---- §6.16 meter -------------------------------------------------------

  static Future<int?> meterRemaining() async => (await meterStatus())?.remaining;

  /// Talk to us: a Max member's message straight to the team (POST
  /// /feedback, stored with their account). Throws GlyfApiException with
  /// the server's words otherwise ("Max feature" below Max).
  static Future<void> talkToUs(String text, {String? appVersion}) async {
    await _postJson('/feedback', {
      'text': text,
      'deviceId': await _deviceId(),
      'platform': Platform.isIOS ? 'ios' : 'android',
      'appVersion': ?appVersion,
    });
  }

  /// What the server is enforcing: runs left today, on which plan, out of
  /// how many. The plan card shows this, never the phone's own claim.
  ///
  /// Its `ticket` (the plan signed for this phone, server/src/lib/
  /// planTicket.ts) goes to the keyboards, which check the signature and
  /// never take a plan from the settings file alone.
  static Future<({int remaining, String plan, int perDay, String period})?> meterStatus() async {
    try {
      final obj = await _getJson('/meter/${await _deviceId()}');
      final remaining = obj['remaining'] as int?;
      if (remaining == null) return null;
      final ticket = obj['ticket'];
      plan = (obj['plan'] as String?) ?? 'free';
      if (ticket is String) {
        await GlyfBridge.updateSharedSettings((s) => s
          ..['planTicket'] = ticket
          ..['plan'] = plan
          ..['proUnlocked'] = plan != 'free');
      }
      return (
        remaining: remaining,
        plan: (obj['plan'] as String?) ?? 'free',
        perDay: (obj['perDay'] as int?) ?? 40,
        // Free counts over a week since 14 Oct 2026; paid plans over a day.
        period: (obj['period'] as String?) ?? 'day',
      );
    } catch (_) {
      return null;
    }
  }

  // ---- §12 telemetry sink ------------------------------------------------

  static Future<bool> telemetryPost(List<Map<String, dynamic>> events) async {
    try {
      await _postJson('/telemetry', {
        'deviceId': await _deviceId(),
        'events': events,
      }, timeout: const Duration(seconds: 8));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// GET /wallet/fees — Glyf's fee on private payments: the wallet that
  /// receives it and the rate in basis points (0 when there is none).
  static Future<Map<String, dynamic>> walletFees() => _getJson('/wallet/fees');

  /// The trading side (lib/evm): the EVM read relay, Uniswap and Flash,
  /// all JSON in and out. Nothing here signs: the wallet app does.
  static Future<Map<String, dynamic>> evmPost(String path, Map<String, Object?> body,
          {Duration timeout = const Duration(seconds: 25)}) =>
      _postJson(path, body, timeout: timeout);

  static Future<Map<String, dynamic>> evmGet(String path, {Duration timeout = const Duration(seconds: 12)}) =>
      _getJson(path, timeout: timeout);

  /// POST /wallet/rpc — one Solana RPC call through Glyf's server, which
  /// adds the node's key (it never ships in the app). The `result`, or a
  /// GlyfApiException with the node's own words.
  static Future<Object?> walletRpc(String method, List<Object?> params) async {
    final res = await _postJson('/wallet/rpc', {'method': method, 'params': params},
        timeout: const Duration(seconds: 20));
    return res['result'];
  }

  /// GET /health — powers the backend status dot.
  static Future<bool> healthy() async {
    try {
      final base = await _baseUrl();
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
      final req = await client.getUrl(Uri.parse('$base/health'));
      final res = await req.close().timeout(const Duration(seconds: 3));
      await res.drain<void>();
      client.close();
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}

/// A code that worked: the plan now on the account (the best one running),
/// the code's own plan and days, and when the account's plan runs out.
typedef CodeRedeemed = ({String plan, String codePlan, int days, DateTime? expiresAt});

class GlyfApiException implements Exception {
  GlyfApiException(this.message);
  final String message;

  /// §6.16: the daily free cap — the paywall moment.
  bool get capHit => message.contains('free runs used up');

  @override
  String toString() => message;
}
