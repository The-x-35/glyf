import Foundation
import StoreKit

/// Plus and Max through the App Store, with StoreKit 2.
///
/// The phone never decides a plan. It shows the store's own prices, runs
/// Apple's purchase sheet, and hands over the signed transactions it holds;
/// the server checks Apple's signature on each one before the account's plan
/// changes (server/src/lib/appstore.ts).
@MainActor
final class Billing {
    static let shared = Billing()
    private init() {}

    private var products: [String: Product] = [:]
    private var listener: Task<Void, Never>?

    /// Renewals, refunds and purchases approved elsewhere (Ask to Buy) arrive
    /// while the app runs; each is handed on as Apple's signed transaction.
    func start(onUpdate: @escaping (String) -> Void) {
        guard listener == nil else { return }
        listener = Task {
            for await update in Transaction.updates {
                guard case .verified(let transaction) = update else { continue }
                await transaction.finish()
                onUpdate(update.jwsRepresentation)
            }
        }
    }

    #if DEBUG
    private static let preview: [[String: Any]] = [
        // List prices and the launch offer (19 Dec 2026): 6 months at $2/$5,
        // a first year at $20/$50.
        ["id": "com.arpit.glyf.plus.monthly", "price": "$5", "name": "Glyf Plus", "period": "month",
         "introPrice": "$2", "introPeriods": 6, "introUnit": "month"],
        ["id": "com.arpit.glyf.plus.yearly", "price": "$50", "name": "Glyf Plus", "period": "year",
         "introPrice": "$20", "introPeriods": 1, "introUnit": "year"],
        ["id": "com.arpit.glyf.max.monthly", "price": "$10", "name": "Glyf Max", "period": "month",
         "introPrice": "$5", "introPeriods": 6, "introUnit": "month"],
        ["id": "com.arpit.glyf.max.yearly", "price": "$100", "name": "Glyf Max", "period": "year",
         "introPrice": "$50", "introPeriods": 1, "introUnit": "year"],
    ]
    #endif

    /// The store's price in the person's own currency. Glyf's plans are
    /// whole amounts, so a price with no cents is shown without them ("$2",
    /// "2 €", not "$2.00"); any other keeps the store's own text.
    static func shownPrice(_ product: Product) -> String {
        shownPrice(product.price, display: product.displayPrice, style: product.priceFormatStyle)
    }

    /// The same rule for any amount in the product's currency (the launch
    /// offer's price too).
    static func shownPrice(_ amount: Decimal, display: String, style: Decimal.FormatStyle.Currency) -> String {
        var price = amount, whole = Decimal()
        NSDecimalRound(&whole, &price, 0, .plain)
        guard whole == amount else { return display }
        return amount.formatted(style.precision(.fractionLength(0)))
    }

    static func unitName(_ unit: Product.SubscriptionPeriod.Unit) -> String {
        switch unit {
        case .year: "year"
        case .month: "month"
        case .week: "week"
        default: "day"
        }
    }

    /// The launch price this Apple ID would get (Arpit, 19 Dec 2026: Plus
    /// $2 and Max $5 a month for 6 months, a first year at $20 / $50), as
    /// the store set it: its price, how many periods and of what. Nothing
    /// when the store has no offer or this person had it already.
    static func introFields(_ product: Product, eligible: Bool) -> [String: Any] {
        guard eligible, let offer = product.subscription?.introductoryOffer,
              offer.paymentMode == .payAsYouGo || offer.paymentMode == .payUpFront else { return [:] }
        // Pay up front is one payment for the whole stretch: count it as one.
        let upFront = offer.paymentMode == .payUpFront
        return [
            "introPrice": shownPrice(offer.price, display: offer.displayPrice, style: product.priceFormatStyle),
            "introPeriods": upFront ? 1 : offer.periodCount,
            "introUnit": unitName(offer.period.unit),
            "introUnitValue": offer.period.value,
        ]
    }

    /// Where this copy of Glyf came from, as StoreKit names it: the plans
    /// are sold only in the App Store's own copy ("production"). TestFlight
    /// and App Review run in Apple's sandbox, where every purchase is free,
    /// and a build from Xcode in StoreKit testing (Arpit, 2026-10-06: "i dont
    /// want ayone buying for free"; 19 Dec 2026: "on sale in the store
    /// build"). Anything StoreKit may add later reads as "unknown", which
    /// never sells.
    static func environmentName(_ environment: AppStore.Environment) -> String {
        switch environment {
        case .production: "production"
        case .sandbox: "sandbox"
        case .xcode: "xcode"
        default: "unknown"
        }
    }

    /// This copy's environment from its signed app transaction: "production",
    /// "sandbox", "xcode", or "unknown" when StoreKit can't say (offline on
    /// a first launch, a signature that doesn't check out). Development
    /// builds answer "debug" without asking, since StoreKit may ask for an
    /// Apple Account there; with `--glyf-store-preview` they answer
    /// "preview", so App Review's screenshots show the plans on sale.
    func environment() async -> String {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--glyf-store-preview") ? "preview" : "debug"
        #else
        do {
            switch try await AppTransaction.shared {
            case .verified(let transaction): return Self.environmentName(transaction.environment)
            case .unverified: return "unknown"
            }
        } catch {
            return "unknown"
        }
        #endif
    }

    /// The store's names and prices, in the person's own currency.
    func products(ids: [String]) async throws -> [[String: Any]] {
        #if DEBUG
        // Screenshots (App Review's shot of the paywall): the four plans as
        // the US store prices them, with no store to ask. Nothing can be
        // bought: a purchase finds no product.
        if ProcessInfo.processInfo.arguments.contains("--glyf-store-preview") {
            return Self.preview.filter { ids.contains($0["id"] as? String ?? "") }
        }
        #endif
        let found = try await Product.products(for: ids)
        for product in found { products[product.id] = product }
        var items: [[String: Any]] = []
        for product in found {
            var item: [String: Any] = [
                "id": product.id, "price": Self.shownPrice(product), "name": product.displayName,
            ]
            if let period = product.subscription?.subscriptionPeriod {
                item["period"] = Self.unitName(period.unit)
            }
            let eligible = await product.subscription?.isEligibleForIntroOffer ?? false
            item.merge(Self.introFields(product, eligible: eligible)) { _, new in new }
            items.append(item)
        }
        return items
    }

    /// Apple's purchase sheet. A purchase comes back as its signed
    /// transaction for the server; cancelling and Ask to Buy's "pending" are
    /// answers, not failures.
    func purchase(id: String, accountToken: UUID? = nil) async -> [String: Any] {
        do {
            var product = products[id]
            if product == nil { product = try await Product.products(for: [id]).first }
            guard let product else {
                return ["error": "That plan isn't available in the App Store right now."]
            }
            var options: Set<Product.PurchaseOption> = []
            if let accountToken { options.insert(.appAccountToken(accountToken)) }
            switch try await product.purchase(options: options) {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    return ["error": "The App Store couldn't confirm that purchase."]
                }
                await transaction.finish()
                return ["jws": verification.jwsRepresentation]
            case .userCancelled:
                return ["cancelled": true]
            case .pending:
                return ["pending": true]
            @unknown default:
                return ["error": "The App Store gave an answer Glyf doesn't know."]
            }
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    /// Every Glyf subscription this Apple ID holds right now, signed.
    func entitlements() async -> [String] {
        var held: [String] = []
        for await result in Transaction.currentEntitlements {
            if case .verified = result { held.append(result.jwsRepresentation) }
        }
        return held
    }

    /// Restore Purchases: asks the App Store to bring this Apple ID's
    /// purchases back to this phone, then hands over what it holds.
    func restore() async -> [String: Any] {
        do {
            try await AppStore.sync()
        } catch {
            return ["error": error.localizedDescription, "transactions": await entitlements()]
        }
        return ["transactions": await entitlements()]
    }
}
