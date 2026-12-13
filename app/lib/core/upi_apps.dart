import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import 'bridge.dart';

/// The UPI apps on this phone, for the keyboard's Pay › UPI panel.
///
/// Arpit, 2026-12-13: "user shud select upi app in on boarding or we detect
/// them, showing all is bad". The iPhone keyboard can't ask iOS what's
/// installed, but the app can (canOpenURL), so on launch and on every return
/// it checks and leaves the answer in the shared settings:
///
/// * `upiApps`: the installed ones as ids, in [schemes] order
///   (`["gpay", "phonepe"]`). Written only after a check that answered, so a
///   failed check never empties a list that had apps in it.
/// * `upiApp`: the default the person picked in Settings (an id), or no key
///   at all for "Ask each time".
///
/// Android's keyboard asks PackageManager itself, so only the iPhone checks.
abstract final class UpiApps {
  static const key = 'upiApps';
  static const pickKey = 'upiApp';

  /// Each app's id and the schemes that prove it's there, in checking order.
  /// Google Pay was Tez and still answers tez://.
  static const schemes = <String, List<String>>{
    'gpay': ['gpay', 'tez'],
    'phonepe': ['phonepe'],
    'paytm': ['paytmmp'],
  };

  /// The names the keyboard's panel uses (UpiLink.App.title).
  static const names = <String, String>{
    'gpay': 'GPay',
    'phonepe': 'PhonePe',
    'paytm': 'Paytm',
  };

  /// The installed apps, given which schemes opened.
  static List<String> fromOpenable(Iterable<String> openable) {
    final open = openable.toSet();
    return [
      for (final e in schemes.entries)
        if (e.value.any(open.contains)) e.key,
    ];
  }

  /// What was detected last, known ids only; null when never checked.
  static List<String>? readFrom(Map<String, dynamic> settings) {
    final raw = settings[key];
    if (raw is! List) return null;
    return [for (final id in schemes.keys) if (raw.contains(id)) id];
  }

  /// The picked default, or null for "Ask each time".
  static String? pickedIn(Map<String, dynamic> settings) {
    final id = settings[pickKey];
    return id is String && schemes.containsKey(id) ? id : null;
  }

  /// Settings with [detected] in them, or null when nothing should be
  /// written: the check failed ([detected] null), or it found what's there.
  static Map<String, dynamic>? apply(Map<String, dynamic> settings, List<String>? detected) {
    if (detected == null) return null;
    if (listEquals(settings[key] is List ? List<Object?>.from(settings[key] as List) : null, detected)) {
      return null;
    }
    return Map<String, dynamic>.from(settings)..[key] = detected;
  }

  /// India only: the app's saved `region` when there is one, else the
  /// phone's own country.
  static bool inIndia(Map<String, dynamic> settings, {String? phoneCountry}) {
    final saved = settings['region'];
    final region = saved is String && saved.isNotEmpty
        ? saved
        : (phoneCountry ?? WidgetsBinding.instance.platformDispatcher.locale.countryCode);
    return region?.toUpperCase() == 'IN';
  }

  /// One check at a time, so a resume during launch's check doesn't write
  /// the same file twice at once.
  static Future<void>? _running;

  /// Checks the phone and writes `upiApps` when it changed. iPhone only.
  static Future<void> refresh() {
    if (defaultTargetPlatform != TargetPlatform.iOS) return Future.value();
    return _running ??= _refresh().catchError((Object _) {}).whenComplete(() => _running = null);
  }

  static Future<void> _refresh() async {
    final all = [for (final s in schemes.values) ...s];
    final open = await GlyfBridge.openableSchemes(all);
    final detected = open == null ? null : fromOpenable(open);
    if (apply(await GlyfBridge.sharedSettings(), detected) == null) return;
    // Merged into the file as it is now, so no other key is lost.
    await GlyfBridge.updateSharedSettings((s) => s..[key] = detected);
  }
}
