/// Who gets what (shared/plans/features.json, which the keyboards'
/// Entitlements and the server go by too; plans_test.dart runs its cases).
///
/// Free keeps typing, the Calculator, the Vault and 10 AI runs a week. Plus
/// ($5) has every feature (Arpit, 19 Dec 2026: "5$ plan has all features").
/// Max ($10) adds what [maxOnly] names and more AI every day. The app only
/// shows these locks: the server holds the real ones (402 plan_required,
/// and your own AI dropped below Max).
abstract final class Plans {
  static const freeTools = {'calculator', 'vault', 'settings', 'ask', 'rewrite', 'share', 'clipboard'};
  static const freeFeatures = {'typing', 'autocorrect', 'prediction', 'glide', 'emoji', 'cashtags'};

  /// Max's alone: your own AI, Talk to us, early access to new features.
  static const maxOnly = {'byok', 'talkToUs', 'earlyAccess'};

  static bool allows(String? plan, String id) {
    if (maxOnly.contains(id)) return plan == 'max';
    if (plan == 'plus' || plan == 'max') return true;
    return freeTools.contains(id) || freeFeatures.contains(id);
  }

  /// Launch offers last this many months on a monthly plan; a yearly plan's
  /// is its first year.
  static const launchMonths = 6;
}

/// A plan's US prices in whole dollars: the list price, and the launch
/// price a new subscriber pays first (Arpit, 19 Dec 2026: "initially we
/// will give off, 5$ to 2$ and 10$ to 5$"; a year is ten months' price).
/// The App Store's own prices win whenever it has answered.
class PlanPrice {
  const PlanPrice({required this.month, required this.launchMonth});

  final int month;
  final int launchMonth;

  int get year => month * 10;
  int get launchYear => launchMonth * 10;

  static const plus = PlanPrice(month: 5, launchMonth: 2);
  static const max = PlanPrice(month: 10, launchMonth: 5);

  static PlanPrice of(String plan) => plan == 'max' ? max : plus;
}
