import Foundation
import Testing
@testable import AnalyticsSync

private let PAGE = "https://www.costcoinsider.com/wp-content/uploads/2026/12/Example-Page-1.jpg"
private let POST = "https://www.costcoinsider.com/example-coupon-book/"
private let TODAY = "2026-12-26"

private func deal(_ itemNumber: String, off: Int? = nil, cost: Int? = nil, limit: Int? = nil, from: String = "2026-12-21", to: String = "2027-01-18") -> AnalyticsCouponDeal {
    AnalyticsCouponDeal(
        pageUrl: PAGE, postUrl: POST, title: "Example Coupon Book", itemNumber: itemNumber, productText: "Synthetic product",
        amountOffCents: off, yourCostCents: cost, limit: limit, validFrom: from, validTo: to
    )
}

private func bought(_ date: String, _ cents: Int, qty: Double = 1, online: Bool = false) -> CouponPurchase {
    CouponPurchase(unitPriceCents: cents, quantity: qty, date: date, isOnlineOrder: online, description: "SYN ITEM")
}

@Suite("Coupon deal matching (same rules as the website)")
struct CouponDealMatchingTests {

    @Test("An exact price adjustment from the sale price, capped by the limit, newest purchase first")
    func exact() {
        let m = CouponDeals.match(deal("100001", off: 500, cost: 1499, limit: 2), purchases: [bought("2026-12-10", 1999, qty: 3), bought("2026-10-01", 1999)], today: TODAY)
        #expect(m?.kind == .adjustment)
        #expect(m?.priceNowCents == 1499)
        #expect(m?.priceIsEstimate == false)
        #expect(m?.savingsCents == 1000)
        #expect(m?.qualifying.map(\.purchase.date) == ["2026-12-10"])
        #expect(m?.deadline == "2027-01-09")
        #expect(m?.purchaseCount == 2)
    }

    @Test("Only an amount off: the price is estimated from purchases before the coupon started")
    func estimate() {
        let m = CouponDeals.match(deal("100002", off: 300), purchases: [bought("2026-12-15", 1200), bought("2026-12-22", 900)], today: TODAY)
        #expect(m?.kind == .adjustment)
        #expect(m?.priceNowCents == 900)
        #expect(m?.priceIsEstimate == true)
        #expect(m?.savingsCents == 300)
        #expect(m?.qualifying.map(\.purchase.date) == ["2026-12-15"])
    }

    @Test("Online orders, old purchases, upcoming deals and unknown amounts are buy-again only")
    func buyAgain() {
        #expect(CouponDeals.match(deal("1", cost: 300), purchases: [bought("2026-12-20", 500, online: true)], today: TODAY)?.kind == .buyAgain)
        #expect(CouponDeals.match(deal("1", cost: 300), purchases: [bought("2026-06-01", 500)], today: TODAY)?.kind == .buyAgain)
        #expect(CouponDeals.match(deal("1", cost: 300, from: "2027-01-19", to: "2027-02-15"), purchases: [bought("2026-12-20", 500)], today: TODAY)?.kind == .buyAgain)
        let unknown = CouponDeals.match(deal("1"), purchases: [bought("2026-12-20", 500)], today: TODAY)
        #expect(unknown?.kind == .buyAgain)
        #expect(unknown?.priceNowCents == nil)
        // Never bought, or ended: no match.
        #expect(CouponDeals.match(deal("1", cost: 300), purchases: [], today: TODAY) == nil)
        #expect(CouponDeals.match(deal("1", cost: 300, to: "2026-12-20"), purchases: [bought("2026-12-19", 500)], today: TODAY) == nil)
    }

    @Test("matchAll: one entry per item (leading zeros ignored), adjustments by savings, then most bought")
    func all() {
        let purchases: [String: [CouponPurchase]] = [
            "100003": [bought("2026-12-20", 1000)],
            "100004": [bought("2026-12-20", 2000)],
            "100005": [bought("2026-05-01", 700), bought("2026-07-01", 700)],
            "100006": [bought("2026-08-01", 700)],
        ]
        let result = CouponDeals.matchAll(
            [deal("0100003", cost: 900), deal("100004", cost: 1500), deal("100004", cost: 1, to: "2026-12-01"), deal("100005"), deal("100006"), deal("999999", cost: 1)],
            today: TODAY,
            purchases: { purchases[CouponDeals.normalized($0)] ?? [] }
        )
        #expect(result.adjustments.map(\.id) == ["100004", "100003"])
        #expect(result.buyAgain.map(\.id) == ["100005", "100006"])
    }

    @Test("Deals for a scanned item number, and their wording")
    func lookupAndWording() {
        let deals = [deal("723675", off: 400, cost: 1599, limit: 6), deal("723675", cost: 1, to: "2026-12-01"), deal("1")]
        let found = CouponDeals.deals(for: "0723675", in: deals, today: TODAY)
        #expect(found.count == 1)
        #expect(CouponDeals.terms(found[0], today: TODAY) == "$4.00 off, your cost $15.99, limit 6 · until Jan 18")
        #expect(CouponDeals.terms(deal("2", from: "2027-01-19"), today: TODAY) == "amount not read, see the page · starts Jan 19")
        #expect(CouponDeals.deals(for: "", in: deals, today: TODAY).isEmpty)
    }

    @Test("Dates")
    func dates() {
        #expect(CouponDeals.addDays("2026-12-10", 30) == "2027-01-09")
        #expect(CouponDeals.addDays("2024-02-28", 1) == "2024-02-29")
        let noonUTC = Date(timeIntervalSince1970: 1_798_286_400) // 2026-12-26 12:00 UTC
        #expect(CouponDeals.today(noonUTC, timeZone: TimeZone(identifier: "America/Los_Angeles")!) == "2026-12-26")
        #expect(CouponDeals.today(noonUTC.addingTimeInterval(13 * 3600), timeZone: TimeZone(identifier: "America/Los_Angeles")!) == "2026-12-26")
    }
}

@Suite("Coupon deals download")
struct CouponDealsDownloadTests {

    private static let serverDeal: [String: Any] = [
        "pageUrl": PAGE, "postUrl": POST, "title": "Example Coupon Book", "itemNumber": "723675", "productText": "Synthetic tissue",
        "amountOffCents": 400, "yourCostCents": 1599, "limit": 6, "validFrom": "2026-12-21", "validTo": "2027-01-18",
    ]
    private static let unreadDeal: [String: Any] = [
        "pageUrl": PAGE, "postUrl": POST, "title": "Example Coupon Book", "itemNumber": "1000001", "productText": "Synthetic",
        "amountOffCents": NSNull(), "yourCostCents": NSNull(), "limit": NSNull(), "validFrom": "2026-12-21", "validTo": "2027-01-18",
    ]

    @Test("Downloads with the device token only, keeps the deals on the phone, and survives a relaunch")
    func downloadAndCache() async throws {
        let h = try Harness.make()
        try await h.connect()
        h.server.couponDeals = [Self.serverDeal, Self.unreadDeal]
        await h.sync.refreshCouponDeals(force: true)
        #expect(h.sync.couponDeals.map(\.itemNumber) == ["723675", "1000001"])
        #expect(h.sync.couponDeals[0].yourCostCents == 1599)
        #expect(h.sync.couponDeals[1].amountOffCents == nil)
        #expect(h.sync.couponDealsFetchedAt == h.clock.now)
        #expect(h.sync.couponDealsError == nil)
        let request = try #require(h.server.requests(method: "GET", pathPrefix: "/api/deals").first)
        #expect(request.authorization?.hasPrefix("Bearer token_") == true)
        #expect(request.body == nil)
        #expect(request.url.query == nil)

        let relaunched = h.relaunched()
        #expect(relaunched.couponDeals.count == 2)
    }

    @Test("Refreshes at most every few hours on foreground, always when asked")
    func throttled() async throws {
        let h = try Harness.make()
        try await h.connect()
        await h.sync.appDidBecomeActive()
        await h.sync.appDidBecomeActive()
        #expect(h.server.requests(method: "GET", pathPrefix: "/api/deals").count == 1)
        await h.sync.refreshCouponDeals(force: true)
        #expect(h.server.requests(method: "GET", pathPrefix: "/api/deals").count == 2)
        h.clock.now = h.clock.now.addingTimeInterval(AnalyticsCloudSync.couponDealsRefreshInterval + 1)
        await h.sync.appDidBecomeActive()
        #expect(h.server.requests(method: "GET", pathPrefix: "/api/deals").count == 3)
    }

    @Test("Offline keeps the saved deals; a site without deals says so; a revoked phone disconnects")
    func failures() async throws {
        let h = try Harness.make()
        try await h.connect()
        h.server.couponDeals = [Self.serverDeal]
        await h.sync.refreshCouponDeals(force: true)

        h.server.fail(.network) { _, path in path == "/api/deals" }
        await h.sync.refreshCouponDeals(force: true)
        #expect(h.sync.couponDeals.count == 1)
        #expect(h.sync.couponDealsError == "No connection. Showing the deals saved on this iPhone.")

        h.server.fail(.status(503, code: "deals_not_configured")) { _, path in path == "/api/deals" }
        await h.sync.refreshCouponDeals(force: true)
        #expect(h.sync.couponDealsError == "Coupon deals aren't set up on your CostcoTracker Analytics site yet.")

        h.server.revokeAllDevices()
        await h.sync.refreshCouponDeals(force: true)
        #expect(h.sync.connection == .revoked)
        #expect(h.sync.couponDeals.isEmpty)
    }

    @Test("Disconnecting forgets the deals; nothing is downloaded while disconnected")
    func disconnect() async throws {
        let h = try Harness.make()
        try await h.connect()
        h.server.couponDeals = [Self.serverDeal]
        await h.sync.refreshCouponDeals(force: true)
        h.sync.disconnect()
        #expect(h.sync.couponDeals.isEmpty)
        #expect(h.relaunched().couponDeals.isEmpty)
        await h.sync.refreshCouponDeals(force: true)
        #expect(h.server.requests(method: "GET", pathPrefix: "/api/deals").count == 1)
    }
}
