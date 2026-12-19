import 'dart:io';

import 'package:flutter/foundation.dart';

import 'auth.dart';
import 'bridge.dart';
import 'glyf_api.dart';

/// A plan as the App Store sells it: its own name and price, in the
/// person's currency, and the launch price this Apple ID would get first.
class StoreProduct {
  const StoreProduct({
    required this.id,
    required this.price,
    required this.name,
    required this.period,
    this.introPrice,
    this.introPeriods = 0,
    this.introUnit = 'month',
  });
  final String id;

  /// The list price, whole amounts without cents ("$5").
  final String price;
  final String name;

  /// "month" or "year".
  final String period;

  /// The introductory offer's price ("$2"), or null when the store has
  /// none or this Apple ID already had it (19 Dec 2026: Plus $2 and Max $5 a
  /// month for 6 months, a first year at $20 / $50).
  final String? introPrice;

  /// How many [introUnit]s the offer lasts.
  final int introPeriods;
  final String introUnit;

  static StoreProduct fromMap(Map<dynamic, dynamic> p) {
    final unitValue = (p['introUnitValue'] as num?)?.toInt() ?? 1;
    final intro = p['introPrice'] as String?;
    return StoreProduct(
        id: p['id'] as String,
        price: p['price'] as String? ?? '',
        name: p['name'] as String? ?? '',
        period: p['period'] as String? ?? 'month',
        introPrice: intro == null || intro.isEmpty ? null : intro,
        introPeriods: ((p['introPeriods'] as num?)?.toInt() ?? 0) * unitValue,
        introUnit: p['introUnit'] as String? ?? 'month');
  }
}

/// What a purchase or a restore came to: the plan now on the account, or
/// what to tell the person ('' when they simply closed Apple's sheet).
typedef BillingOutcome = ({String? plan, String? message});

/// Plus and Max through the App Store.
///
/// The phone never decides a plan: each purchase goes to the server as the
/// transaction Apple signed, the server checks Apple's signature, and the
/// plan it answers with is the one the app and the keyboard use.
abstract final class Billing {
  static const plusMonthly = 'com.arpit.glyf.plus.monthly';
  static const plusYearly = 'com.arpit.glyf.plus.yearly';
  static const maxMonthly = 'com.arpit.glyf.max.monthly';
  static const maxYearly = 'com.arpit.glyf.max.yearly';
  static const ids = [plusMonthly, plusYearly, maxMonthly, maxYearly];

  /// Plans are sold only in the App Store's own copy of Glyf. TestFlight
  /// buys through Apple's sandbox, where every purchase is free, so there
  /// they stay greyed out (Arpit, 2026-10-06: "i dont want ayone buying for
  /// free, have it greyed out"; 19 Dec 2026: "on sale in the store build").
  /// StoreKit's app transaction says which copy this is
  /// ([GlyfBridge.billingEnvironment], Billing.swift):
  /// - "production": the App Store. On sale.
  /// - "sandbox": TestFlight, and App Review too, which must be able to buy
  ///   the plans or it rejects the version. On sale only while the server's
  ///   App Review switch is on (REVIEW_MODE with REVIEW_PASSWORD, the same
  ///   switch as the review sign-in door).
  /// - "preview": a debug build with `--glyf-store-preview`, for App
  ///   Review's screenshots (nothing can be bought there).
  /// - "xcode", "debug", "unknown", none (Android): never.
  /// Gift codes work everywhere.
  static bool sells(String? environment, {bool review = false}) =>
      environment == 'production' ||
      environment == 'preview' ||
      (environment == 'sandbox' && review);

  /// The iPhone sells plans; Android waits for Google Play billing.
  @visibleForTesting
  static bool Function() isIOS = () => Platform.isIOS;

  /// Whether App Review is on now (the server's `review`).
  @visibleForTesting
  static Future<bool> Function() reviewOpen = Auth.reviewSignInAvailable;

  /// POST /billing/apple. The server refuses a free test purchase on any
  /// account but App Review's, with a line the paywall shows.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(List<String>) toServer = GlyfApi.appleBilling;

  static String? _environment;
  static bool _sells = false;

  /// What the last [ready] found: plans on sale here.
  static bool get available => _sells;

  /// Whether plans are on sale in this copy. Asks StoreKit once a launch
  /// (again after "unknown", which may have been a moment offline), and the
  /// server each time in the sandbox, where App Review may have started.
  static Future<bool> ready() async {
    if (!isIOS()) return _sells = false;
    var env = _environment;
    if (env == null) {
      env = await GlyfBridge.billingEnvironment()
          .timeout(const Duration(seconds: 8), onTimeout: () => null);
      if (env != null && env != 'unknown') _environment = env;
    }
    var review = false;
    if (env == 'sandbox') {
      try {
        review = await reviewOpen().timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    return _sells = sells(env, review: review);
  }

  @visibleForTesting
  static void reset() {
    _environment = null;
    _sells = false;
    isIOS = () => Platform.isIOS;
    reviewOpen = Auth.reviewSignInAvailable;
    toServer = GlyfApi.appleBilling;
  }

  static String productFor(String plan, {required bool yearly}) => plan == 'max'
      ? (yearly ? maxYearly : maxMonthly)
      : (yearly ? plusYearly : plusMonthly);

  static Future<Map<String, StoreProduct>> products() async {
    if (!await ready()) return const {};
    final list = await GlyfBridge.billingProducts(ids);
    return {for (final p in list) p['id'] as String: StoreProduct.fromMap(p)};
  }

  static Future<BillingOutcome> buy(String productId) async {
    final res = await GlyfBridge.billingPurchase(productId);
    if (res['cancelled'] == true) return (plan: null, message: '');
    if (res['pending'] == true) {
      return (plan: null, message: 'Waiting for approval. The plan starts once it is approved.');
    }
    final jws = res['jws'];
    if (jws is! String) {
      return (plan: null, message: res['error'] as String? ?? "The App Store didn't finish that purchase.");
    }
    return _send([jws]);
  }

  static Future<BillingOutcome> restore() async {
    final res = await GlyfBridge.billingRestore();
    final held = [for (final t in res['transactions'] as List? ?? const []) t as String];
    if (held.isEmpty) {
      return (plan: null, message: res['error'] as String? ?? 'No Glyf plan on this Apple ID.');
    }
    return _send(held);
  }

  /// At launch and on coming back: whatever the phone holds goes to the
  /// server, so a renewal the server hasn't heard of still counts.
  static Future<void> sync() async {
    if (!await ready()) return;
    final held = await GlyfBridge.billingEntitlements();
    if (held.isNotEmpty) await _send(held);
  }

  /// Renewals and purchases finished outside the app go to the server too.
  static Future<void> listen() async {
    if (await ready()) GlyfBridge.onBillingUpdate((jws) => _send([jws]));
  }

  static Future<BillingOutcome> _send(List<String> transactions) async {
    try {
      final res = await toServer(transactions);
      final plan = res['plan'] as String? ?? 'free';
      await GlyfBridge.updateSharedSettings((s) {
        s['plan'] = plan;
        s['proUnlocked'] = plan != 'free';
        return s;
      });
      return (plan: plan, message: null);
    } on GlyfApiException catch (e) {
      return (plan: null, message: e.message);
    } catch (_) {
      return (plan: null, message: "Couldn't reach Glyf. The purchase is safe: tap Restore in a moment.");
    }
  }
}
