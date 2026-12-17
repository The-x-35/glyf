import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/paste_prompt.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);

  test('asks when never asked', () {
    expect(PastePrompt.due({}, now), isTrue);
  });

  test('never again once Show me was tapped', () {
    expect(PastePrompt.due({PastePrompt.doneKey: true}, now), isFalse);
  });

  test('Not now waits a day', () {
    final hourAgo = now.subtract(const Duration(hours: 1)).toIso8601String();
    final twoDaysAgo = now.subtract(const Duration(days: 2)).toIso8601String();
    expect(PastePrompt.due({PastePrompt.askedKey: hourAgo}, now), isFalse);
    expect(PastePrompt.due({PastePrompt.askedKey: twoDaysAgo}, now), isTrue);
  });
}
