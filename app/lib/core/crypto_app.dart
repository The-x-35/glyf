import 'package:flutter/foundation.dart';

import 'bridge.dart';
import 'telemetry.dart';

/// The keyboard's Crypto app: one app in the g menu that holds every crypto
/// tool (Uniswap, Definitive, NEAR Intents, the wallet, later swaps and pay).
///
/// Arpit, 2026-12-13: a crypto switch on Home and in onboarding that hides
/// ONLY the Crypto app. $ticker chips stay, and the wallet keeps its own
/// switch (`walletEnabled`, Profile › Keyboard › Money), which this never
/// touches.
///
/// Kept in the shared settings the keyboards read, as `cryptoApp`. A phone
/// that never answered has no key at all, and that means on: the Crypto app
/// is shown unless someone turned it off.
class CryptoApp {
  CryptoApp._();

  /// The settings.json key both keyboards read.
  static const key = 'cryptoApp';

  /// On unless the settings say false: missing (or anything else) is on.
  static bool readFrom(Map<String, dynamic> settings) => settings[key] != false;

  /// What Home and onboarding show; one value, so a choice made in one is
  /// the other's the moment it is made.
  static final enabled = ValueNotifier<bool>(true);

  /// One write at a time: two read-modify-writes of settings.json at once
  /// lose one of them (the app tour lost settings that way). Null once the
  /// last one has landed, so nothing waits on a finished write.
  static Future<void>? _writes;

  static Future<void> load() async {
    enabled.value = readFrom(await GlyfBridge.sharedSettings());
  }

  /// Shown at once; written behind it.
  static Future<void> set(bool on, {String from = 'home'}) {
    enabled.value = on;
    Telemetry.log('kb_setting_changed', {'setting': key, 'on': on, 'from': from});
    Future<void> write() => GlyfBridge.updateSharedSettings((s) => s..[key] = on);
    final before = _writes;
    final done = before == null ? write() : before.then((_) => write());
    final tail = done.catchError((Object _) {});
    _writes = tail;
    tail.whenComplete(() {
      if (identical(_writes, tail)) _writes = null;
    });
    return done;
  }
}
