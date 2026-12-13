import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Three keyboard settings (Arpit, 2026-12-13), kept in the shared settings
/// both keyboards read. Each reads with its default when the key is absent,
/// so a phone that never touched the row keeps today's keyboard.

/// `brandColor`: the keyboard's accent ("instead of blue etc use our purple
/// branding colour, we can change branding colour in settings"), a
/// "#RRGGBB" string. Absent = Glyf purple.
class BrandColor {
  BrandColor._();

  static const key = 'brandColor';
  static const glyfPurple = '#7C5CFF';

  /// The picker's swatches (hex → name), Glyf purple first.
  static const swatches = <String, String>{
    glyfPurple: 'Glyf purple',
    '#0A84FF': 'Blue',
    '#30D158': 'Green',
    '#FF9F0A': 'Orange',
    '#FF375F': 'Pink',
    '#5E5CE6': 'Indigo',
    '#64D2FF': 'Teal',
    '#1C1C1E': 'Graphite',
  };

  static final _hex = RegExp(r'^#[0-9A-Fa-f]{6}$');

  /// The saved colour as "#RRGGBB" (upper case), or Glyf purple when it is
  /// missing or not a colour.
  static String readFrom(Map<String, dynamic> settings) {
    final v = settings[key];
    return v is String && _hex.hasMatch(v) ? v.toUpperCase() : glyfPurple;
  }

  static Color colorOf(String hex) =>
      Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

  /// A swatch's name, or the hex itself for a colour not in the picker.
  static String nameOf(String hex) => swatches[hex] ?? hex;
}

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
