import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/bridge.dart';
import '../core/glyf_api.dart';

/// Bring your own AI: the person's own OpenRouter account answers Glyf's AI
/// calls (server lib/byok.ts), connected by OpenRouter's OAuth PKCE or by a
/// pasted key. It is a provider choice, never a plan.
///
/// The key lives in the phone's secure store (the Keychain on the iPhone, a
/// Keystore-sealed file on Android) and, for the keyboards, in the shared
/// bridge folder as byok.json {provider: "openrouter", key}; both keyboards
/// and the app send it as X-Glyf-OpenRouter-Key.

/// An OpenRouter API key: "sk-or-" and the key's own characters (the
/// server's isOpenRouterKey).
bool isOpenRouterKey(String value) => RegExp(r'^sk-or-[A-Za-z0-9._-]{8,256}$').hasMatch(value);

/// Whose key a pasted key is (16 Dec 2026, Arpit: "allow anyone to enter
/// api key"): OpenRouter, OpenAI, Anthropic or Google's Gemini API, told
/// apart by how each provider's keys begin (the server's byokProviderOf).
/// Null for anything that is no key.
String? aiKeyProvider(String value) {
  if (RegExp(r'^sk-or-[A-Za-z0-9._-]{8,256}$').hasMatch(value)) return 'openrouter';
  if (RegExp(r'^sk-ant-[A-Za-z0-9._-]{8,256}$').hasMatch(value)) return 'anthropic';
  if (RegExp(r'^sk-(?!or-|ant-)[A-Za-z0-9._-]{16,256}$').hasMatch(value)) return 'openai';
  if (RegExp(r'^(AIza[A-Za-z0-9_-]{30,60}|AQ\.[A-Za-z0-9_.-]{20,160})$').hasMatch(value)) return 'gemini';
  return null;
}

/// The provider's name as people know it.
String aiProviderName(String provider) => switch (provider) {
      'openai' => 'OpenAI',
      'anthropic' => 'Anthropic',
      'gemini' => 'Google Gemini',
      _ => 'OpenRouter',
    };

/// "sk-or-v1-…a1b2": enough to tell which key, never the key.
String maskOpenRouterKey(String key) =>
    key.length <= 13 ? 'sk-or-…' : '${key.substring(0, 9)}…${key.substring(key.length - 4)}';

/// OAuth PKCE (RFC 7636) for https://openrouter.ai/docs/use-cases/oauth-pkce.
abstract final class OpenRouterPkce {
  static const callbackUrl = 'https://www.tryglyf.com/openrouter-callback';
  static const _unreserved = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

  /// 64 characters from RFC 7636's unreserved set (43 to 128 allowed).
  static String verifier([Random? random]) {
    final r = random ?? Random.secure();
    return List.generate(64, (_) => _unreserved[r.nextInt(_unreserved.length)]).join();
  }

  /// S256: BASE64URL(SHA-256(verifier)), without padding.
  static String challenge(String verifier) =>
      base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');

  static Uri authUrl(String challenge) => Uri.https('openrouter.ai', '/auth', {
        'callback_url': callbackUrl,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      });
}

/// Where the key is kept. Secrets and the bridge folder are parameters so a
/// test can stand in for the platform.
class ByokStore {
  ByokStore({
    Future<String?> Function(String name)? loadSecret,
    Future<void> Function(String name, String value)? saveSecret,
    Future<void> Function(String name)? clearSecret,
    Future<String?> Function()? bridgeDir,
  })  : _load = loadSecret ?? GlyfBridge.walletSecretLoad,
        _save = saveSecret ?? GlyfBridge.walletSecretSave,
        _clear = clearSecret ?? GlyfBridge.walletSecretClear,
        _dir = bridgeDir ?? defaultBridgeDir;

  final Future<String?> Function(String name) _load;
  final Future<void> Function(String name, String value) _save;
  final Future<void> Function(String name) _clear;
  final Future<String?> Function() _dir;

  static const fileName = 'byok.json';

  /// The folder both keyboards read: bridge/ in the App Group on the
  /// iPhone; on Android groupPath is that folder already.
  static Future<String?> defaultBridgeDir() async {
    final base = await GlyfBridge.groupPath();
    if (base == null) return null;
    return Platform.isIOS ? '$base/bridge' : base;
  }

  Future<String?> load() async {
    final key = await _load(GlyfApi.byokSecretName);
    return key != null && aiKeyProvider(key) != null ? key : null;
  }

  /// Saves a key the server will take; false (and nothing saved) otherwise.
  Future<bool> save(String key) async {
    final k = key.trim();
    final provider = aiKeyProvider(k);
    if (provider == null) return false;
    await _save(GlyfApi.byokSecretName, k);
    final dir = await _dir();
    if (dir != null) {
      await Directory(dir).create(recursive: true);
      final file = File('$dir/$fileName');
      final tmp = File('$dir/$fileName.tmp');
      await tmp.writeAsString(jsonEncode({'provider': provider, 'key': k}), flush: true);
      await tmp.rename(file.path);
    }
    GlyfApi.openRouterKey = k;
    return true;
  }

  Future<void> clear() async {
    await _clear(GlyfApi.byokSecretName);
    final dir = await _dir();
    if (dir != null) {
      final file = File('$dir/$fileName');
      if (await file.exists()) await file.delete();
    }
    GlyfApi.openRouterKey = null;
  }
}

/// Connecting with OpenRouter: the browser takes the person to OpenRouter,
/// which sends them to tryglyf.com/openrouter-callback, which hands the code
/// to the app as glyf://openrouter?code=… (main.dart). The code and the
/// verifier only this phone holds become a key.
abstract final class OpenRouterConnect {
  static const _pkceSecret = 'openrouter-pkce';
  static const keysUrl = 'https://openrouter.ai/api/v1/auth/keys';

  /// Bumped when the connection changes, and carrying the last error.
  static final ValueNotifier<String?> error = ValueNotifier(null);
  static final ValueNotifier<int> changed = ValueNotifier(0);
  static final ValueNotifier<bool> busy = ValueNotifier(false);

  /// Kept in the secure store, so a phone that drops Glyf while the browser
  /// is open can still finish when the link comes back.
  static Future<void> start() async {
    final verifier = OpenRouterPkce.verifier();
    await GlyfBridge.walletSecretSave(_pkceSecret, verifier);
    error.value = null;
    await GlyfBridge.openURL(OpenRouterPkce.authUrl(OpenRouterPkce.challenge(verifier)).toString());
  }

  /// POST /api/v1/auth/keys {code, code_verifier, code_challenge_method}
  /// → {key}. Throws with a line for the screen when it can't.
  static Future<String> exchange(String code, String verifier, {Uri? endpoint}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(endpoint ?? Uri.parse(keysUrl));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'code': code, 'code_verifier': verifier, 'code_challenge_method': 'S256'}));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await res.transform(utf8.decoder).join();
      final key = res.statusCode == 200 ? (jsonDecode(text) as Map<String, dynamic>)['key'] : null;
      if (key is! String || !isOpenRouterKey(key)) throw const OpenRouterConnectException('OpenRouter didn’t connect. Try again');
      return key;
    } on OpenRouterConnectException {
      rethrow;
    } catch (_) {
      throw const OpenRouterConnectException('Couldn’t reach OpenRouter. Try again');
    } finally {
      client.close();
    }
  }

  /// glyf://openrouter?code=… from the callback page.
  static Future<void> handleCallback(Uri uri, {ByokStore? store}) async {
    final code = uri.queryParameters['code'];
    final verifier = await GlyfBridge.walletSecretLoad(_pkceSecret);
    if (code == null || code.isEmpty || verifier == null || verifier.isEmpty) {
      error.value = 'OpenRouter didn’t connect. Try again';
      return;
    }
    busy.value = true;
    try {
      final key = await exchange(code, verifier);
      await (store ?? ByokStore()).save(key);
      await GlyfBridge.walletSecretClear(_pkceSecret);
      error.value = null;
      changed.value++;
    } on OpenRouterConnectException catch (e) {
      error.value = e.message;
    } finally {
      busy.value = false;
    }
  }
}

class OpenRouterConnectException implements Exception {
  const OpenRouterConnectException(this.message);
  final String message;
  @override
  String toString() => message;
}
