import Foundation

// MARK: - Coupon-book deals (from CostcoTracker Analytics)
//
// The website reads the current Costco coupon books (from the public Costco
// Insider feed) and saves the deal facts in the owner's cloud. This iPhone
// downloads those facts (GET /api/deals with its device token) and keeps them
// on the phone, so checks work in the store without a signal. The phone never
// contacts Costco Insider. Deals were read automatically (OCR), so every one
// links to its page for checking.
//
// Matching mirrors the website's rules (src/analytics/deals/dealMatch.ts and
// checkPriceAdjustment): 30-day window, warehouse purchases only, the
// coupon's purchase limit counted newest purchase first.

nonisolated struct AnalyticsCouponDeal: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// The coupon-book page image it was read from.
    var pageUrl: String
    /// The Costco Insider post for the book.
    var postUrl: String
    var title: String
    var itemNumber: String
    /// Words read on the coupon (OCR, may be imperfect).
    var productText: String
    /// Only when the coupon showed one clear amount.
    var amountOffCents: Int?
    /// The coupon's "YOUR COST" price, when read.
    var yourCostCents: Int?
    var limit: Int?
    /// yyyy-MM-dd
    var validFrom: String
    var validTo: String

    var id: String { "\(pageUrl)#\(itemNumber)" }
}

/// The deals as last downloaded, kept on the phone.
nonisolated struct AnalyticsCouponDealCache: Codable, Equatable, Sendable {
    var deals: [AnalyticsCouponDeal]
    var fetchedAt: Date
}

/// One purchase of an item, from the local receipt database.
nonisolated struct CouponPurchase: Equatable, Sendable {
    var unitPriceCents: Int
    var quantity: Double
    /// yyyy-MM-dd
    var date: String
    var isOnlineOrder: Bool
    var description: String = ""
}

nonisolated struct CouponDealMatch: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        /// Bought in the last 30 days for more: a price adjustment may be owed.
        case adjustment
        /// Bought before; on sale now or soon.
        case buyAgain
    }

    struct Qualifying: Equatable, Sendable {
        var purchase: CouponPurchase
        var units: Double
        var savingsCents: Int
        /// Last day to ask (purchase date + 30 days).
        var deadline: String
    }

    var deal: AnalyticsCouponDeal
    var kind: Kind
    /// The coupon's sale price, or an estimate (see `priceIsEstimate`).
    var priceNowCents: Int?
    var priceIsEstimate: Bool
    var qualifying: [Qualifying]
    var savingsCents: Int
    var purchaseCount: Int
    var lastPurchaseDate: String?
    var description: String

    var id: String { CouponDeals.normalized(deal.itemNumber) }
    /// The soonest deadline among qualifying purchases.
    var deadline: String? { qualifying.map(\.deadline).min() }
}

nonisolated enum CouponDeals {

    static let windowDays = 30

    /// Item numbers match ignoring leading zeros.
    static func normalized(_ itemNumber: String) -> String {
        let trimmed = itemNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = String(trimmed.drop { $0 == "0" })
        return stripped.isEmpty ? trimmed : stripped
    }

    /// Deals for this item that have not ended, soonest first.
    static func deals(for itemNumber: String, in deals: [AnalyticsCouponDeal], today: String) -> [AnalyticsCouponDeal] {
        let wanted = normalized(itemNumber)
        guard !wanted.isEmpty else { return [] }
        return deals
            .filter { normalized($0.itemNumber) == wanted && $0.validTo >= today }
            .sorted { $0.validFrom != $1.validFrom ? $0.validFrom < $1.validFrom : $0.pageUrl < $1.pageUrl }
    }

    /// Matches one deal to the purchases of its item; nil if the item was never bought.
    static func match(_ deal: AnalyticsCouponDeal, purchases: [CouponPurchase], today: String) -> CouponDealMatch? {
        guard !purchases.isEmpty, deal.validTo >= today else { return nil }
        let newest = purchases.sorted { $0.date > $1.date }
        let base = CouponDealMatch(
            deal: deal,
            kind: .buyAgain,
            priceNowCents: deal.yourCostCents,
            priceIsEstimate: false,
            qualifying: [],
            savingsCents: 0,
            purchaseCount: Set(newest.map(\.date)).count,
            lastPurchaseDate: newest.first?.date,
            description: newest.first(where: { !$0.description.isEmpty })?.description ?? deal.productText
        )

        var priceNow = deal.yourCostCents
        var isEstimate = false
        var candidates = newest
        if priceNow == nil, let off = deal.amountOffCents {
            // Purchases after the coupon started may already have had the discount.
            candidates = newest.filter { $0.date < deal.validFrom }
            if let before = candidates.first(where: { $0.unitPriceCents > 0 }), before.unitPriceCents - off > 0 {
                priceNow = before.unitPriceCents - off
                isEstimate = true
            }
        }

        guard deal.validFrom <= today, let priceNow else { return base }
        let qualifying = check(priceNowCents: priceNow, limit: deal.limit, purchases: candidates, today: today)
        let savings = qualifying.reduce(0) { $0 + $1.savingsCents }
        guard savings > 0 else { return base }

        var result = base
        result.kind = .adjustment
        result.priceNowCents = priceNow
        result.priceIsEstimate = isEstimate
        result.qualifying = qualifying
        result.savingsCents = savings
        return result
    }

    /// Qualifying purchases at this price now, newest first, with the limit counted newest first.
    static func check(priceNowCents: Int, limit: Int?, purchases: [CouponPurchase], today: String) -> [CouponDealMatch.Qualifying] {
        let earliest = addDays(today, -windowDays)
        var left = Double(limit ?? Int.max)
        var out: [CouponDealMatch.Qualifying] = []
        for p in purchases.sorted(by: { $0.date > $1.date }) {
            let perUnit = p.unitPriceCents - priceNowCents
            guard p.unitPriceCents > 0, p.date >= earliest, p.date <= today, perUnit > 0, !p.isOnlineOrder, left > 0 else { continue }
            let units = min(p.quantity, left)
            left -= units
            out.append(.init(purchase: p, units: units, savingsCents: Int((Double(perUnit) * units).rounded()), deadline: addDays(p.date, windowDays)))
        }
        return out
    }

    /// Price adjustments first (largest first), then items bought before (most bought first). One entry per item.
    static func matchAll(_ deals: [AnalyticsCouponDeal], today: String, purchases: (String) -> [CouponPurchase]) -> (adjustments: [CouponDealMatch], buyAgain: [CouponDealMatch]) {
        var seen = Set<String>()
        var adjustments: [CouponDealMatch] = []
        var buyAgain: [CouponDealMatch] = []
        for deal in deals.sorted(by: { $0.validFrom != $1.validFrom ? $0.validFrom < $1.validFrom : $0.pageUrl < $1.pageUrl }) {
            let key = normalized(deal.itemNumber)
            guard deal.validTo >= today, !seen.contains(key) else { continue }
            guard let m = match(deal, purchases: purchases(deal.itemNumber), today: today) else { continue }
            seen.insert(key)
            if m.kind == .adjustment { adjustments.append(m) } else { buyAgain.append(m) }
        }
        adjustments.sort { $0.savingsCents != $1.savingsCents ? $0.savingsCents > $1.savingsCents : $0.id < $1.id }
        buyAgain.sort {
            $0.purchaseCount != $1.purchaseCount ? $0.purchaseCount > $1.purchaseCount
                : ($0.lastPurchaseDate ?? "") != ($1.lastPurchaseDate ?? "") ? ($0.lastPurchaseDate ?? "") > ($1.lastPurchaseDate ?? "")
                : $0.id < $1.id
        }
        return (adjustments, buyAgain)
    }

    // MARK: Wording

    static func money(_ cents: Int) -> String {
        String(format: "$%.2f", Double(cents) / 100)
    }

    /// "$4.00 off, your cost $15.99, limit 6 · until Jan 18"
    static func terms(_ deal: AnalyticsCouponDeal, today: String) -> String {
        var parts: [String] = []
        if let off = deal.amountOffCents { parts.append("\(money(off)) off") }
        if let cost = deal.yourCostCents { parts.append("your cost \(money(cost))") }
        if parts.isEmpty { parts.append("amount not read, see the page") }
        if let limit = deal.limit { parts.append("limit \(limit)") }
        let when = deal.validFrom > today ? "starts \(shortDate(deal.validFrom))" : "until \(shortDate(deal.validTo))"
        return parts.joined(separator: ", ") + " · " + when
    }

    /// "Jan 18" from yyyy-MM-dd.
    static func shortDate(_ iso: String) -> String {
        guard let date = isoFormatter.date(from: iso) else { return iso }
        return shortFormatter.string(from: date)
    }

    // MARK: Dates (yyyy-MM-dd, the phone's calendar day)

    /// Today on the phone's own calendar (the owner's local date).
    static func today(_ now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    static func addDays(_ iso: String, _ days: Int) -> String {
        guard let date = isoFormatter.date(from: iso),
              let moved = utcCalendar.date(byAdding: .day, value: days, to: date)
        else { return iso }
        return isoFormatter.string(from: moved)
    }

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static var isoFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = utcCalendar
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    private static var shortFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d"
        return f
    }
}
