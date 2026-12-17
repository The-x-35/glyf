import 'dart:io';

import 'package:flutter/material.dart';

import 'bridge.dart';
import 'theme.dart';

/// iPhone asks "Allow Paste?" every time Glyf reads what was copied, until
/// "Paste from Other Apps" is set to Allow in Settings, and no app can read
/// that setting. So once the keyboard is set up, Glyf asks for it: "Show me"
/// opens Settings with the steps floating over it (SettingsGuide), and the
/// ask is done; "Not now" asks again a day later (Arpit, 18 Dec).
abstract final class PastePrompt {
  static const doneKey = 'pasteAllowDone';
  static const askedKey = 'pasteAskedAt';

  /// Whether to ask now, from onboarding.json.
  static bool due(Map<String, dynamic> state, DateTime now) {
    if (state[doneKey] == true) return false;
    final at = DateTime.tryParse(state[askedKey] as String? ?? '');
    return at == null || now.difference(at) >= const Duration(days: 1);
  }

  /// Asks when it's due, iOS only, keyboard on with Full Access.
  static Future<void> maybeAsk(BuildContext context) async {
    if (!Platform.isIOS) return;
    final state = await GlyfBridge.onboardingState();
    if (!due(state, DateTime.now())) return;
    if (!await GlyfBridge.keyboardEnabled()) return;
    final ping = await GlyfBridge.keyboardPing();
    if (ping?['hasFullAccess'] != true) return;
    if (!context.mounted) return;
    await showPasteSheet(context);
  }

  static Future<void> _save(Map<String, dynamic> change) async {
    final s = await GlyfBridge.onboardingState();
    await GlyfBridge.saveOnboardingState({...s, ...change});
  }

  static Future<void> answer({required bool showMe}) async {
    if (showMe) {
      await _save({doneKey: true});
      await GlyfBridge.openSettingsGuide('paste');
    } else {
      await _save({askedKey: DateTime.now().toUtc().toIso8601String()});
    }
  }
}

Future<void> showPasteSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Glass.bg,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Glass.radiusSheet))),
    builder: (ctx) {
      Future<void> pick(bool showMe) async {
        if (ctx.mounted) Navigator.of(ctx).pop();
        await PastePrompt.answer(showMe: showMe);
      }

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Paste without “Allow Paste?”',
                style: TextStyle(color: Glass.ink, fontSize: 26, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            const Text(
                'iPhone asks every time Glyf pastes what you copied. Set Paste from Other Apps to Allow once and it stops asking.',
                style: TextStyle(color: Glass.inkSoft, fontSize: 16, height: 1.35)),
            const SizedBox(height: 22),
            Semantics(
              identifier: 'paste:showme',
              button: true,
              child: PillButton(label: 'Show me', onPressed: () => pick(true)),
            ),
            Semantics(
              identifier: 'paste:notnow',
              button: true,
              child: TextButton(
                onPressed: () => pick(false),
                child: const Text('Not now', style: TextStyle(color: Glass.inkSoft, fontSize: 14)),
              ),
            ),
          ]),
        ),
      );
    },
  );
}
