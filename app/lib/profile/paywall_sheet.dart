import 'dart:io';

import 'package:flutter/material.dart';

import '../core/billing.dart';
import '../core/bridge.dart';
import '../core/glyf_api.dart';
import '../core/plans.dart';
import '../core/telemetry.dart';
import '../core/theme.dart';
import '../wallet/crypto_pay.dart';

/// Apple's standard licence, which Glyf's subscriptions are sold under on
/// the iPhone; Glyf's own Terms everywhere else.
const _appleEulaURL = 'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';

/// §6.16 — two plans over free, in whole dollars (Arpit, 19 Dec 2026). Plus
/// $5 a month or $50 a year: every feature, 150 runs a day · Max $10 a month
/// or $100 a year: Plus, more AI every day (400 runs), your own AI, Talk to
/// us and early access to new features. A year is ten months' price. New
/// subscribers start on a launch price, the App Store's introductory offer:
/// $2 / $5 a month for 6 months, or a first year at $20 / $50. Each card
/// shows the launch price with the list price struck through ([shownPrice]).
///
/// Free since 2026-12-13 ("move all features to paid features now ... we
/// need to be out with paid features asap on store"): typing (autocorrect,
/// prediction, glide), the Calculator, the encrypted Vault and 10 AI runs a
/// week. Everything else is Plus or Max, AI suggestions and translate
/// included, so the sheet says what free keeps and what a plan opens
/// ([freeFeatures], [paidFeatures]; shared/plans/features.json is the rule
/// the keyboards and the server go by). Suggestions and translations have
/// their own daily counts on a plan; the server enforces all of them
/// (server/src/lib/limits.ts) and answers free with 402 plan_required.
///
/// On the iPhone the plans are bought through the App Store
/// (core/billing.dart) and the server checks Apple's signature before a
/// plan changes. They are sold only in the App Store's own copy of Glyf
/// (and to App Review: [Billing.sells]), and only once the store has
/// answered with them; on TestFlight, where purchases are free, and on
/// Android until Google Play billing, they show read-only. The Solana dApp
/// Store build sells them in USDC at the same prices ([CryptoQuote]).
///
/// True when a plan was bought: the account has it now.
/// [plan] picks the card that starts selected ('max' from a Max lock).
Future<bool> showPaywall(BuildContext context, {String? reason, String? plan}) async {
  Billing.ready().then((on) => Telemetry.log('paywall_shown', {'reason': reason ?? 'profile', 'onSale': on}));
  final bought = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.white,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(Glass.radiusSheet))),
    builder: (ctx) => _PaywallSheet(reason: reason, plan: plan),
  );
  return bought == true;
}

/// A plan card's price: what is paid now, the list price struck through
/// while a launch offer is on, and the line under it.
typedef ShownPrice = ({String now, String? was, String line});

/// "for 6 months", "first year".
String introStretch(int periods, String unit) =>
    periods <= 1 ? 'first $unit' : 'for $periods ${unit}s';

/// The App Store's prices when it has answered ([product]; its launch offer
/// only when this Apple ID gets one), else the US launch prices
/// ([PlanPrice]): "$2", struck "$5", "for 6 months, then $5".
ShownPrice shownPrice(String plan, {required bool yearly, StoreProduct? product, StoreProduct? yearlyProduct}) {
  if (product != null) {
    final intro = product.introPrice;
    if (intro != null) {
      final stretch = introStretch(product.introPeriods, product.introUnit);
      return (now: intro, was: product.price, line: '$stretch, then ${product.price}');
    }
    return (
      now: product.price,
      was: null,
      line: yearly || yearlyProduct == null ? '2 months free' : 'or ${yearlyProduct.price} a year',
    );
  }
  final p = PlanPrice.of(plan);
  return yearly
      ? (now: '\$${p.launchYear}', was: '\$${p.year}', line: 'first year, then \$${p.year}')
      : (
          now: '\$${p.launchMonth}',
          was: '\$${p.month}',
          line: '${introStretch(Plans.launchMonths, 'month')}, then \$${p.month}',
        );
}

/// A card's price in USDC (the dApp Store build): what this account pays
/// now, the same way as the store's cards. The launch price with the list
/// price struck through while it lasts ("\$2", struck "\$5", "for 6 months,
/// then \$5"; "for 4 months" when two are used), else the list price.
ShownPrice cryptoShownPrice(CryptoQuote quote, {required bool yearly, CryptoQuote? yearlyQuote}) {
  if (quote.intro) {
    final stretch = introStretch(quote.introLeft, yearly ? 'year' : 'month');
    return (now: '\$${quote.amount}', was: '\$${quote.list}', line: '$stretch, then \$${quote.list}');
  }
  return (
    now: '\$${quote.amount}',
    was: null,
    line: yearly || yearlyQuote == null ? '2 months free' : 'or \$${yearlyQuote.list} a year',
  );
}

/// The USDC the pay button asks for: the server's quote for this account,
/// else the US launch price (an older server sends no quotes; the payment
/// request's own amount is what the wallet shows either way).
String usdcAmount(Map<String, CryptoQuote> quotes, String plan, {required bool yearly}) {
  final quote = quotes['$plan.${yearly ? 'year' : 'month'}'];
  if (quote != null) return '${quote.amount}';
  final p = PlanPrice.of(plan);
  return '${yearly ? p.launchYear : p.launchMonth}';
}

/// What each plan's card lists. Plus is every feature; Max is Plus and its
/// own (shared/plans/features.json "max", PAID_PER_DAY in limits.ts).
const plusFeatures = [
  'Every feature',
  '150 runs a day',
  '300 suggestions a day',
  '400 translations a day',
];

const maxFeatures = [
  'Everything in Plus',
  'More AI every day',
  '400 runs a day',
  'Use your own AI',
  'Talk to us directly',
  'Early access to new features',
];

/// What free keeps (2026-12-13).
const freeFeatures = [
  'Typing: autocorrect, prediction, glide',
  'Calculator',
  'Encrypted Vault',
  '10 AI runs a week',
];

/// What Plus and Max open: everything else in the keyboard.
const paidFeatures = [
  'Voice typing',
  'Clipboard',
  'Search',
  'Translate',
  'Calendar',
  'Maps',
  'Temp mail',
  'GIFs',
  'Games',
  'Pay with UPI and crypto',
  'Crypto app',
  'Smart strip answers',
  'AI suggestions',
];

/// glyf://open?path=paywall: the keyboard's locked tools and its
/// plan_required answers land here (2026-12-13).
bool isPaywallLink(Uri uri) => uri.host == 'open' && uri.queryParameters['path'] == 'paywall';

/// The keyboard's pay link: path "pay" or "pay?to=…". Never "paywall",
/// which a bare startsWith('pay') used to catch and send to Phantom.
bool isPayLink(Uri uri) {
  final path = uri.queryParameters['path'];
  return uri.host == 'open' && path != null && (path == 'pay' || path.startsWith('pay?'));
}

bool _linkSheetOpen = false;

/// The paywall from a link, once: two taps on a locked tool in the keyboard
/// send the link twice, and only one sheet comes up. Null when one is
/// already open.
Future<bool?> showPaywallOnce(BuildContext context, {String? reason}) async {
  if (_linkSheetOpen) return null;
  _linkSheetOpen = true;
  try {
    return await showPaywall(context, reason: reason);
  } finally {
    _linkSheetOpen = false;
  }
}

class _PaywallSheet extends StatefulWidget {
  const _PaywallSheet({this.reason, this.plan});
  final String? reason;
  final String? plan;

  @override
  State<_PaywallSheet> createState() => _PaywallSheetState();
}

class _PaywallSheetState extends State<_PaywallSheet> {
  late String _selected = widget.plan == 'max' ? 'max' : 'plus';
  bool _yearly = false;
  Map<String, StoreProduct> _store = const {};
  /// The App Store has answered, or this copy doesn't sell through it
  /// (TestFlight, Android: [Billing.ready]).
  bool _asked = false;

  /// This copy sells through the App Store ([Billing.ready]): Restore and
  /// the terms show.
  bool _storeOpen = false;
  bool _busy = false;
  String? _note;

  /// Only what the store returned is sold: before the plans exist in App
  /// Store Connect, every tap on a buy button failed.
  bool get _onSale => _store.isNotEmpty;

  /// Plans in USDC: only the Solana dApp Store build, and only while the
  /// server takes them (wallet/crypto_pay.dart).
  bool _crypto = false;

  /// What USDC costs this account, per "plan.period".
  Map<String, CryptoQuote> _quotes = const {};

  /// A plan can be picked: the App Store sells it, or USDC does.
  bool get _selectable => _onSale || _crypto;

  @override
  void initState() {
    super.initState();
    if (CryptoPay.allowed) {
      CryptoPay.quotes().then((quotes) {
        if (mounted && quotes != null) {
          setState(() {
            _crypto = true;
            _quotes = quotes;
          });
        }
      });
    }
    Billing.ready().then((open) async {
      if (!open) {
        if (mounted) setState(() => _asked = true);
        return;
      }
      if (mounted) setState(() => _storeOpen = true);
      final found = await Billing.products();
      if (mounted) {
        setState(() {
          _store = found;
          _asked = true;
        });
      }
    }).catchError((Object _) {
      if (mounted) setState(() => _asked = true);
    });
  }

  /// The App Store's own price, in the person's currency; in USDC, what
  /// this account pays now; else the US launch price.
  ShownPrice _price(String plan, {required bool yearly}) {
    final product = _store[Billing.productFor(plan, yearly: yearly)];
    final quote = _quotes['$plan.${yearly ? 'year' : 'month'}'];
    if (product == null && quote != null) {
      return cryptoShownPrice(quote, yearly: yearly, yearlyQuote: _quotes['$plan.year']);
    }
    return shownPrice(plan,
        yearly: yearly, product: product, yearlyProduct: _store[Billing.productFor(plan, yearly: true)]);
  }

  Future<void> _buy() async {
    final id = Billing.productFor(_selected, yearly: _yearly);
    setState(() {
      _busy = true;
      _note = null;
    });
    Telemetry.log('purchase_started', {'product': id, 'reason': widget.reason ?? 'profile'});
    final outcome = await Billing.buy(id);
    if (!mounted) return;
    if (outcome.plan != null && outcome.plan != 'free') {
      Telemetry.log('purchase_done', {'product': id, 'plan': outcome.plan});
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _note = (outcome.message ?? '').isEmpty ? null : outcome.message;
    });
  }

  /// The price in whole USDC this account pays now.
  String _usdc(String plan, {required bool yearly}) => usdcAmount(_quotes, plan, yearly: yearly);

  Future<void> _payCrypto() async {
    final plan = _selected, yearly = _yearly;
    setState(() {
      _busy = true;
      _note = null;
    });
    Telemetry.log('crypto_pay_started', {'plan': plan, 'yearly': yearly, 'reason': widget.reason ?? 'profile'});
    try {
      final request = await CryptoPay.request(plan, yearly: yearly);
      final problem = await CryptoPay.pay(request);
      if (!mounted) return;
      if (problem != null) {
        setState(() {
          _busy = false;
          _note = problem.isEmpty ? null : problem;
        });
        return;
      }
      setState(() => _note = 'Waiting for Solana');
      final got = await CryptoPay.waitForPlan(request.reference);
      if (!mounted) return;
      if (got != null && got != 'free') {
        Telemetry.log('crypto_pay_done', {'plan': got});
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _busy = false;
        _note = 'Not on Solana yet. Your plan starts when it lands';
      });
    } on GlyfApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _note = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _note = "Couldn't reach Glyf. Try again";
      });
    }
  }

  Future<void> _restore() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    final outcome = await Billing.restore();
    if (!mounted) return;
    if (outcome.plan != null && outcome.plan != 'free') {
      Telemetry.log('purchase_restored', {'plan': outcome.plan});
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _note = outcome.message ?? 'No Glyf plan on this Apple ID.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      // Free, the plans and the buttons can be taller than a small phone.
      child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            widget.reason == 'cap' ? 'You’re out of AI runs' : 'Upgrade Glyf',
            style: const TextStyle(
                color: Glass.ink, fontSize: 21, fontWeight: FontWeight.w800),
          ),
          if (widget.reason == 'cap') ...[
            const SizedBox(height: 4),
            // Free's 10 count over a week (server/src/lib/limits.ts).
            const Text('Free runs come back Monday.',
                style: TextStyle(color: Glass.inkSoft, fontSize: 14)),
          ],
          const SizedBox(height: 14),
          _compare(),
          const SizedBox(height: 14),
          if (_selectable) ...[
            _periodSwitch(),
            const SizedBox(height: 12),
          ],
          // One height for both cards, so the plans read as a pair.
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: _planCard(id: 'plus', name: 'Plus', features: plusFeatures),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _planCard(
                id: 'max',
                name: 'Max',
                badge: _selectable ? 'Best' : null,
                features: maxFeatures,
              ),
            ),
          ])),
          if (_note != null) ...[
            const SizedBox(height: 10),
            Text(_note!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Glass.inkSoft, fontSize: 13)),
          ],
          const SizedBox(height: 14),
          Semantics(
            identifier: 'paywall:unlock',
            button: _selectable,
            child: _busy || !_asked
                ? const SizedBox(
                    height: 48,
                    child: Center(
                        child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: Glass.ink))))
                : _onSale
                    ? PillButton(
                        label: _selected == 'max' ? 'Get Max' : 'Get Plus',
                        onPressed: _store.containsKey(Billing.productFor(_selected, yearly: _yearly)) ? _buy : null)
                    : _crypto
                        ? PillButton(
                            label: 'Pay ${_usdc(_selected, yearly: _yearly)} USDC',
                            onPressed: _payCrypto)
                        : const SizedBox(
                            height: 48,
                            child: Center(
                              child: Text('Plans open soon',
                                  style: TextStyle(color: Glass.inkSoft, fontSize: 15, fontWeight: FontWeight.w700)),
                            ),
                          ),
          ),
          // Both on sale: USDC as the second way to pay.
          if (_onSale && _crypto && !_busy)
            Semantics(
              identifier: 'paywall:usdc',
              button: true,
              child: TextButton(
                onPressed: _payCrypto,
                child: Text('Pay ${_usdc(_selected, yearly: _yearly)} USDC',
                    style: const TextStyle(color: Glass.ink, fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ),
          // The sheet closes with a swipe down or a tap above it, so it needs
          // no Not now. Restore stays on the iPhone, plans on sale or not: it
          // brings back a plan this Apple ID already paid for, and App Review
          // asks every subscription screen for one. Gift codes live in
          // Profile (Got a code?).
          if (_storeOpen)
            Semantics(
              identifier: 'paywall:restore',
              button: true,
              child: TextButton(
                onPressed: _busy ? null : _restore,
                child: const Text('Restore purchases',
                    style: TextStyle(color: Glass.inkSoft, fontSize: 14)),
              ),
            )
          else
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Close',
                  style: TextStyle(color: Glass.inkSoft, fontSize: 14)),
            ),
          if (_onSale) _terms(),
        ]),
      ),
      ),
    );
  }

  /// Free and the plans side by side: what free keeps, then everything a
  /// plan opens, as chips so thirteen fit in a few lines.
  Widget _compare() {
    const label = TextStyle(color: Glass.inkSoft, fontSize: 12.5, fontWeight: FontWeight.w700);
    Widget chip(String text, {bool free = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: free ? const Color(0xFFF1F2F5) : Glass.accent.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(text,
              style: TextStyle(
                  color: free ? Glass.ink : Glass.accent, fontSize: 12, fontWeight: FontWeight.w600)),
        );
    return Semantics(
      identifier: 'paywall:compare',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Free', style: label),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final f in freeFeatures) chip(f, free: true)]),
        const SizedBox(height: 12),
        const Text('Plus and Max: everything else', style: label),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final f in paidFeatures) chip(f)]),
      ]),
    );
  }

  /// Monthly or yearly; yearly is two months free.
  Widget _periodSwitch() {
    Widget option(String label, bool yearly) {
      final on = _yearly == yearly;
      return Expanded(
        child: Semantics(
          identifier: yearly ? 'paywall:yearly' : 'paywall:monthly',
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _busy ? null : () => setState(() => _yearly = yearly),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: on ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                boxShadow: on
                    ? const [BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, 1))]
                    : null,
              ),
              alignment: Alignment.center,
              child: Text(label,
                  style: TextStyle(
                      color: on ? Glass.ink : Glass.inkSoft,
                      fontSize: 13.5,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w600)),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F2F5),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(children: [
        option('Monthly', false),
        option('Yearly · 2 months free', true),
      ]),
    );
  }

  /// One line: that it can be cancelled, and the two links App Review asks
  /// every subscription screen for. Apple's own sheet spells out renewal.
  Widget _terms() {
    const style = TextStyle(color: Glass.inkSoft, fontSize: 12);
    Widget link(String label, String url) => GestureDetector(
          onTap: () => GlyfBridge.openURL(url),
          child: Text(label,
              style: style.copyWith(
                  decoration: TextDecoration.underline, decorationColor: Glass.inkSoft)),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      // Wraps on a narrow phone or with large text rather than overflowing.
      child: Wrap(alignment: WrapAlignment.center, children: [
        const Text('Cancel anytime', style: style),
        const Text('  ·  ', style: style),
        link('Terms', Platform.isIOS ? _appleEulaURL : termsURL),
        const Text('  ·  ', style: style),
        link('Privacy', privacyPolicyURL),
      ]),
    );
  }

  /// The launch price big, the list price struck through before it, and
  /// the line under: "~~$5~~ $2 /mo · for 6 months, then $5".
  Widget _priceRow(ShownPrice price, {required String key}) {
    return Semantics(
      identifier: key,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            if (price.was != null) ...[
              Text(price.was!,
                  key: Key('$key:was'),
                  style: const TextStyle(
                      color: Glass.inkSoft,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.lineThrough,
                      decorationColor: Glass.inkSoft)),
              const SizedBox(width: 5),
            ],
            Text(price.now,
                key: Key('$key:now'),
                maxLines: 1,
                style: const TextStyle(color: Glass.ink, fontSize: 22, fontWeight: FontWeight.w800)),
            Text(_yearly ? ' /yr' : ' /mo', style: const TextStyle(color: Glass.inkSoft, fontSize: 12)),
          ]),
        ),
        Text(price.line,
            key: Key('$key:line'),
            style: const TextStyle(color: Glass.accent, fontSize: 11.5, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  Widget _planCard({
    required String id,
    required String name,
    String? badge,
    required List<String> features,
  }) {
    final selected = _selectable && _selected == id;
    final card = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _selectable && !_busy ? () => setState(() => _selected = id) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: selected ? Glass.ink : Glass.hairline,
              width: selected ? 1.8 : 1),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(name,
                style: const TextStyle(
                    color: Glass.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w800)),
            const Spacer(),
            if (badge != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: Glass.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(badge,
                    style: const TextStyle(
                        color: Glass.accent,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800)),
              ),
          ]),
          const SizedBox(height: 2),
          _priceRow(_price(id, yearly: _yearly), key: 'paywall:$id:price'),
          const SizedBox(height: 10),
          for (final f in features)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(Icons.check, size: 13, color: Glass.ink),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(f,
                          style: const TextStyle(
                              color: Glass.ink, fontSize: 12.5, height: 1.3)),
                    ),
                  ]),
            ),
        ]),
      ),
    );
    // Plus and Max both pick by tap, and by name for VoiceOver.
    if (_selectable) return Semantics(identifier: 'paywall:$id', button: true, selected: selected, child: card);
    // Not for sale yet: shown so people see what is coming, greyed so
    // nobody mistakes it for something to buy.
    return Semantics(
      identifier: 'paywall:$id',
      label: '$name, opens soon',
      child: Opacity(opacity: 0.5, child: card),
    );
  }
}

/// "Max" in Glyf purple, on what only Max opens (your own AI, Talk to us).
class MaxChip extends StatelessWidget {
  const MaxChip({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: Glass.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Text('Max',
            style: TextStyle(color: Glass.accent, fontSize: 10.5, fontWeight: FontWeight.w800)),
      );
}
