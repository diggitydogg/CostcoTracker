import SwiftUI

// MARK: - Coupon Deals
//
// Coupon-book deals read on the CostcoTracker Analytics website (from the
// public Costco Insider coupon-book pages), downloaded to this iPhone and kept
// here for checks in the store. Matching against your purchases happens on
// the phone (AnalyticsSync/AnalyticsCouponDeals.swift). Deals were read
// automatically, so each one links to its page to check.

/// Your purchases of an item, for coupon matching (local database only).
enum CouponDealPurchases {

    static func purchases(for itemNumber: String) -> [CouponPurchase] {

        DBManager.shared
            .purchaseHistory(for: itemNumber)
            .compactMap { record in

                let cents = Int((record.unitPrice * 100).rounded())
                let date = String(record.date.prefix(10))

                guard cents > 0, record.quantity > 0, date.count == 10 else {
                    return nil
                }

                return CouponPurchase(
                    unitPriceCents: cents,
                    quantity: record.quantity,
                    date: date,
                    isOnlineOrder: record.isOnlineOrder,
                    description: record.description
                )
            }
    }

    static func match(_ deal: AnalyticsCouponDeal, today: String) -> CouponDealMatch? {

        CouponDeals.match(
            deal,
            purchases: purchases(for: deal.itemNumber),
            today: today
        )
    }

    /// Only links to the coupon site are opened.
    static func link(_ string: String) -> URL? {

        guard let url = URL(string: string),
              url.scheme == "https",
              url.host == "www.costcoinsider.com"
        else {
            return nil
        }

        return url
    }
}


struct CouponDealsView: View {

    @ObservedObject private var cloud = AnalyticsCloudSync.shared

    @State private var search = ""
    @State private var adjustments: [CouponDealMatch] = []
    @State private var buyAgain: [CouponDealMatch] = []
    @State private var today = CouponDeals.today()

    private var isConnected: Bool {

        if case .connected = cloud.connection {
            return true
        }

        return false
    }

    private var currentDeals: [AnalyticsCouponDeal] {

        cloud.couponDeals
            .filter { $0.validTo >= today }
            .sorted {
                $0.productText.localizedCaseInsensitiveCompare($1.productText) == .orderedAscending
            }
    }

    private func matchesSearch(_ deal: AnalyticsCouponDeal, description: String = "") -> Bool {

        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !query.isEmpty else {
            return true
        }

        if query.allSatisfy(\.isNumber) {
            return CouponDeals.normalized(deal.itemNumber)
                .hasPrefix(CouponDeals.normalized(query))
        }

        return deal.productText.localizedCaseInsensitiveContains(query) ||
            description.localizedCaseInsensitiveContains(query)
    }

    private var bookTitles: [String] {

        var seen = Set<String>()

        return currentDeals
            .map(\.title)
            .filter { seen.insert($0).inserted }
    }


    var body: some View {

        NavigationStack {

            List {

                if !isConnected {

                    Section {

                        Text("Coupon deals come from your CostcoTracker Analytics website. Read the current coupon book there, then connect this iPhone to see the deals here, even without a signal in the store.")
                            .font(.subheadline)

                        NavigationLink {
                            AnalyticsCloudSettingsView()
                        } label: {
                            Label("Connect CostcoTracker Analytics", systemImage: "chart.bar.xaxis")
                        }
                    }
                }

                statusSection

                let claimable = adjustments.filter { matchesSearch($0.deal, description: $0.description) }

                if !claimable.isEmpty {

                    Section {

                        ForEach(claimable) { match in
                            NavigationLink {
                                CouponDealDetailView(deal: match.deal)
                            } label: {
                                CouponDealRow(deal: match.deal, match: match, today: today)
                            }
                        }

                    } header: {
                        Text("Price adjustments you may be able to claim")
                    } footer: {
                        Text("Bought in the last 30 days for more than the coupon price. Check the receipts before asking at the membership counter.")
                    }
                }

                let again = buyAgain.filter { matchesSearch($0.deal, description: $0.description) }

                if !again.isEmpty {

                    Section("On sale: things you've bought") {

                        ForEach(again) { match in
                            NavigationLink {
                                CouponDealDetailView(deal: match.deal)
                            } label: {
                                CouponDealRow(deal: match.deal, match: match, today: today)
                            }
                        }
                    }
                }

                let all = currentDeals.filter { matchesSearch($0) }

                if !all.isEmpty {

                    Section {

                        ForEach(all) { deal in
                            NavigationLink {
                                CouponDealDetailView(deal: deal)
                            } label: {
                                CouponDealRow(deal: deal, match: nil, today: today)
                            }
                        }

                    } header: {
                        Text("All coupon deals (\(all.count))")
                    } footer: {
                        Text("Read automatically from the coupon book pages on Costco Insider. Words and amounts can be misread: open the page to check.")
                    }

                } else if isConnected && !currentDeals.isEmpty {

                    Text("No deals match “\(search)”.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Coupon Deals")
            .searchable(text: $search, prompt: "Item number or product")
            .refreshable {
                await cloud.refreshCouponDeals(force: true)
                recompute()
            }
            .task {
                recompute()
                await cloud.refreshCouponDeals()
            }
            .onChange(of: cloud.couponDeals) {
                recompute()
            }
        }
    }


    @ViewBuilder
    private var statusSection: some View {

        if isConnected {

            Section {

                if cloud.isRefreshingCouponDeals {

                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Updating coupon deals…")
                            .foregroundStyle(.secondary)
                    }
                }

                if let error = cloud.couponDealsError {

                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                if currentDeals.isEmpty {

                    Text(
                        cloud.couponDealsFetchedAt == nil
                        ? "Pull down to get the coupon deals saved on your CostcoTracker Analytics website."
                        : "No current coupon deals yet. On your CostcoTracker Analytics website, open Scan and choose Check for coupon books, then pull down here."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                } else {

                    VStack(alignment: .leading, spacing: 2) {

                        Text(bookTitles.joined(separator: " · "))
                            .font(.subheadline)

                        if let at = cloud.couponDealsFetchedAt {
                            Text("\(currentDeals.count) item numbers · updated \(at.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }


    private func recompute() {

        today = CouponDeals.today()

        // Read the purchases here (the database lives on the main actor);
        // matching itself is pure.
        let items = Set(cloud.couponDeals.map { CouponDeals.normalized($0.itemNumber) })
        let purchases = Dictionary(
            uniqueKeysWithValues: items.map { ($0, CouponDealPurchases.purchases(for: $0)) }
        )

        let result = CouponDeals.matchAll(
            cloud.couponDeals,
            today: today,
            purchases: { purchases[CouponDeals.normalized($0)] ?? [] }
        )

        adjustments = result.adjustments
        buyAgain = result.buyAgain
    }
}


// MARK: - Row

struct CouponDealRow: View {

    let deal: AnalyticsCouponDeal
    let match: CouponDealMatch?
    let today: String

    var body: some View {

        VStack(alignment: .leading, spacing: 3) {

            Text(match?.description ?? deal.productText)
                .font(.subheadline)
                .lineLimit(2)

            Text("Item #\(deal.itemNumber)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(CouponDeals.terms(deal, today: today))
                .font(.caption)
                .foregroundStyle(.secondary)

            if let match {

                if match.kind == .adjustment {

                    Text("\(match.priceIsEstimate ? "About " : "")\(CouponDeals.money(match.savingsCents)) back · ask by \(CouponDeals.shortDate(match.deadline ?? ""))")
                        .font(.caption.bold())
                        .foregroundStyle(.green)

                } else if let last = match.lastPurchaseDate {

                    Text("Bought \(match.purchaseCount)× · last \(CouponDeals.shortDate(last))")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
            }
        }
        .padding(.vertical, 2)
    }
}


// MARK: - Detail

struct CouponDealDetailView: View {

    let deal: AnalyticsCouponDeal

    @StateObject private var priceQueue = PriceMatchQueue.shared

    @State private var today = CouponDeals.today()
    @State private var match: CouponDealMatch?
    @State private var receipts: [ReceiptMatch] = []
    @State private var priceAdjustments: [PriceAdjustmentRecord] = []
    @State private var added = false

    private var priceNow: Double? {

        guard let cents = match?.priceNowCents else {
            return nil
        }

        return Double(cents) / 100
    }

    var body: some View {

        ScrollView {

            VStack(alignment: .leading, spacing: 16) {

                // The deal as read

                VStack(alignment: .leading, spacing: 6) {

                    Text(match?.description ?? deal.productText)
                        .font(.headline)

                    Text("Item #\(deal.itemNumber)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Text(CouponDeals.terms(deal, today: today))
                        .font(.subheadline)

                    Text("\(CouponDeals.shortDate(deal.validFrom)) – \(CouponDeals.shortDate(deal.validTo)) · \(deal.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("Read automatically from the coupon page, so words and amounts may be misread. Check the page or the sign in the store before relying on it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 16) {

                        if let page = CouponDealPurchases.link(deal.pageUrl) {
                            Link(destination: page) {
                                Label("Coupon page", systemImage: "doc.richtext")
                            }
                        }

                        if let post = CouponDealPurchases.link(deal.postUrl) {
                            Link(destination: post) {
                                Label("Coupon book", systemImage: "book")
                            }
                        }
                    }
                    .font(.subheadline)
                    .padding(.top, 4)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(UIColor.secondarySystemGroupedBackground))
                .cornerRadius(14)


                // What it means for you

                if let match {

                    if match.kind == .adjustment {

                        adjustmentSummary(match)

                    } else {

                        Text(
                            match.lastPurchaseDate.map {
                                "You've bought this \(match.purchaseCount)×, last on \(CouponDeals.shortDate($0)). No purchase in the last 30 days was above the coupon price."
                            } ?? ""
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }

                    NavigationLink {
                        ItemPurchaseHistoryView(itemNumber: deal.itemNumber)
                    } label: {
                        Label("View Purchase History", systemImage: "chart.bar.doc.horizontal")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(10)
                    }
                    .buttonStyle(.bordered)

                } else {

                    Text("You haven't bought this item (no purchases in your synced receipts).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }


                // Receipts, as Check Price Adjustment shows them

                if let priceNow, match?.kind == .adjustment, !receipts.isEmpty {

                    Button {

                        priceQueue.add(matches: receipts, newPrice: priceNow)
                        added = true

                    } label: {

                        Label(
                            added ? "Added to Price Matches" : "Add Matches to Price Matches",
                            systemImage: added ? "checkmark.circle.fill" : "plus.circle.fill"
                        )
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    .disabled(added)

                    ForEach(receipts) { receipt in

                        ResultCardView(
                            match: receipt,
                            priceAdjustments: priceAdjustments,
                            newPrice: priceNow
                        )
                    }
                }
            }
            .padding()
        }
        .background(Color(UIColor.systemGroupedBackground))
        .navigationTitle("Coupon Deal")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            load()
        }
    }


    @ViewBuilder
    private func adjustmentSummary(_ match: CouponDealMatch) -> some View {

        VStack(alignment: .leading, spacing: 6) {

            Text("You may be owed \(match.priceIsEstimate ? "about " : "")\(CouponDeals.money(match.savingsCents))")
                .font(.title3.bold())
                .foregroundStyle(.green)

            if match.priceIsEstimate, let price = match.priceNowCents, let off = deal.amountOffCents {

                Text("Estimated: the coupon takes \(CouponDeals.money(off)) off, so about \(CouponDeals.money(price)) based on what you paid before it started. Check the shelf price.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            } else if let price = match.priceNowCents {

                Text("The coupon price is \(CouponDeals.money(price)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let limit = deal.limit {

                Text("Limit \(limit): counted from your newest purchase.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(match.qualifying.enumerated()), id: \.offset) { _, q in

                HStack {

                    Text("\(CouponDeals.shortDate(q.purchase.date)): \(q.units.formatted()) × \(CouponDeals.money(q.purchase.unitPriceCents))")

                    Spacer()

                    Text("\(CouponDeals.money(q.savingsCents)) · by \(CouponDeals.shortDate(q.deadline))")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.1))
        .cornerRadius(14)
    }


    private func load() {

        today = CouponDeals.today()
        match = CouponDealPurchases.match(deal, today: today)

        if match?.kind == .adjustment, let priceNow {

            receipts = DBManager.shared
                .queryMatch(itemNum: deal.itemNumber, shelfPrice: priceNow)
                .filter(\.qualifies)

            priceAdjustments = DBManager.shared
                .priceAdjustments(for: deal.itemNumber)
        }
    }
}
