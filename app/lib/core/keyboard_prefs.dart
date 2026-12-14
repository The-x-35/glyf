import 'package:flutter/foundation.dart';

/// Two keyboard settings (Arpit, 2026-12-13; the brand colour picker was
/// dropped on 12-14: "we wont change brand colours"), kept in the shared settings
/// both keyboards read. Each reads with its default when the key is absent,
/// so a phone that never touched the row keeps today's keyboard.

/// `contextKeys`: the @ and .com keys the keyboard adds for email and web
/// fields ("option in settings if user wanna see @ and .com type of buttons
/// or not, by default off on iOS"). Absent = off on iOS, on on Android.
class ContextKeys {
  ContextKeys._();

  static const key = 'contextKeys';

  static bool defaultFor(TargetPlatform platform) => platform != TargetPlatform.iOS;

  static bool readFrom(Map<String, dynamic> settings, TargetPlatform platform) {
    final v = settings[key];
    return v is bool ? v : defaultFor(platform);
  }
}

/// `shareGlyf`: the Share Glyf tile in the keyboard's g menu. Absent = on.
class ShareGlyf {
  ShareGlyf._();

  static const key = 'shareGlyf';

  static bool readFrom(Map<String, dynamic> settings) => settings[key] != false;
}
