import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glyf/core/billing.dart';
import 'package:glyf/core/plans.dart';
import 'package:glyf/profile/paywall_sheet.dart';

/// Plans (Arpit, 19 Dec 2026): Plus $5 has every feature, Max $10 adds your
/// own AI, Talk to us and early access; a launch price first (6 months at
/// $2 / $5, a first year at $20 / $50). shared/plans/features.json is the
/// rule the keyboards and the server go by too.
void main() {
  final file = jsonDecode(File('../shared/plans/features.json').readAsStringSync()) as Map<String, dynamic>;

  test('every case in features.json', () {
    for (final c in (file['cases'] as List).cast<Map<String, dynamic>>()) {
      expect(Plans.allows(c['plan'] as String?, c['id'] as String), c['allowed'],
          reason: '${c['plan']} / ${c['id']}');
    }
  });

  test('the lists are the file’s', () {
    final tools = file['tools'] as Map<String, dynamic>;
    final features = file['features'] as Map<String, dynamic>;
    expect(Plans.freeTools, (tools['free'] as List).toSet());
    expect(Plans.freeFeatures, (features['free'] as List).toSet());
    expect(Plans.maxOnly, (file['max'] as List).toSet());
    for (final id in [...tools['paid'] as List, ...features['paid'] as List]) {
      expect(Plans.allows('plus', id as String), isTrue, reason: id);
      expect(Plans.allows('max', id), isTrue, reason: id);
      expect(Plans.allows('free', id), isFalse, reason: id);
    }
  });

  test('your own AI, Talk to us and early access are Max’s alone', () {
    for (final id in ['byok', 'talkToUs', 'earlyAccess']) {
      expect(Plans.allows('max', id), isTrue, reason: id);
      for (final plan in ['plus', 'free', null, 'Max']) {
        expect(Plans.allows(plan, id), isFalse, reason: '$plan / $id');
      }
    }
  });

  group('prices', () {
    test('list prices: Plus \$5 / \$50, Max \$10 / \$100 (a year is ten months)', () {
      expect((PlanPrice.plus.month, PlanPrice.plus.year), (5, 50));
      expect((PlanPrice.max.month, PlanPrice.max.year), (10, 100));
      expect((PlanPrice.plus.launchMonth, PlanPrice.plus.launchYear), (2, 20));
      expect((PlanPrice.max.launchMonth, PlanPrice.max.launchYear), (5, 50));
      expect(Plans.launchMonths, 6);
    });

    test('before the store answers: the US launch price, the list price struck, then what follows', () {
      expect(shownPrice('plus', yearly: false), (now: '\$2', was: '\$5', line: 'for 6 months, then \$5'));
      expect(shownPrice('plus', yearly: true), (now: '\$20', was: '\$50', line: 'first year, then \$50'));
      expect(shownPrice('max', yearly: false), (now: '\$5', was: '\$10', line: 'for 6 months, then \$10'));
      expect(shownPrice('max', yearly: true), (now: '\$50', was: '\$100', line: 'first year, then \$100'));
    });

    test('the App Store’s own prices and offer win, in the person’s currency', () {
      final monthly = StoreProduct.fromMap({
        'id': Billing.maxMonthly, 'price': '10 €', 'name': 'Glyf Max', 'period': 'month',
        'introPrice': '5 €', 'introPeriods': 6, 'introUnit': 'month',
      });
      expect(shownPrice('max', yearly: false, product: monthly),
          (now: '5 €', was: '10 €', line: 'for 6 months, then 10 €'));
      final yearly = StoreProduct.fromMap({
        'id': Billing.maxYearly, 'price': '100 €', 'name': 'Glyf Max', 'period': 'year',
        'introPrice': '50 €', 'introPeriods': 1, 'introUnit': 'year',
      });
      expect(shownPrice('max', yearly: true, product: yearly),
          (now: '50 €', was: '100 €', line: 'first year, then 100 €'));
      // Three periods of two months each: six months.
      final odd = StoreProduct.fromMap({
        'id': Billing.plusMonthly, 'price': '\$5', 'name': 'Glyf Plus', 'period': 'month',
        'introPrice': '\$2', 'introPeriods': 3, 'introUnit': 'month', 'introUnitValue': 2,
      });
      expect(shownPrice('plus', yearly: false, product: odd).line, 'for 6 months, then \$5');
    });

    test('no offer for this Apple ID (had it already): the list price, plainly', () {
      final monthly = StoreProduct.fromMap(
          {'id': Billing.plusMonthly, 'price': '\$5', 'name': 'Glyf Plus', 'period': 'month'});
      final yearly = StoreProduct.fromMap(
          {'id': Billing.plusYearly, 'price': '\$50', 'name': 'Glyf Plus', 'period': 'year', 'introPrice': ''});
      expect(yearly.introPrice, isNull);
      expect(shownPrice('plus', yearly: false, product: monthly, yearlyProduct: yearly),
          (now: '\$5', was: null, line: 'or \$50 a year'));
      expect(shownPrice('plus', yearly: true, product: yearly), (now: '\$50', was: null, line: '2 months free'));
    });

    test('stretches read as words', () {
      expect(introStretch(6, 'month'), 'for 6 months');
      expect(introStretch(1, 'year'), 'first year');
      expect(introStretch(1, 'month'), 'first month');
      expect(introStretch(2, 'year'), 'for 2 years');
    });
  });
}
