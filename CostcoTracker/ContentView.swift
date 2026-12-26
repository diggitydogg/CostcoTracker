import SwiftUI
import PhotosUI
import UIKit

struct ContentView: View {

    @State private var selectedItem: PhotosPickerItem? = nil

    @State private var itemNumber: String = ""
    @State private var shelfPrice: String = ""

    @State private var isProcessing = false
    @State private var showSyncBrowser = false
    @State private var showBackupRestore = false
    @State private var matches: [ReceiptMatch] = []
    @State private var priceAdjustments: [PriceAdjustmentRecord] = []

    @State private var showCamera = false
    @State private var cameraUnavailable = false

    @State private var dbCount = 0
    @State private var searchPerformed = false
    @State private var isCheckingPrice = false

    // Direct "View Purchase History" access from the manual entry
    // form, independent of Check Price / shelf price.
    @State private var directHistoryItemNumber = ""
    @State private var showDirectPurchaseHistory = false

    // Scan first, then choose what to do. The photo stays in memory only
    // (it can go with a return the user saves). Suggestions come from words
    // on a package when no item number was on it.
    @State private var capturedPhoto: UIImage? = nil
    @State private var photoSuggestions: [ReturnProduct] = []
    @State private var captureMessage: String? = nil
    // The item number's product in your purchases (nil if never bought).
    @State private var scannedProduct: ReturnProduct? = nil
    @State private var returnProduct: ReturnProduct? = nil

    @StateObject private var priceQueue =
        PriceMatchQueue.shared

    @AppStorage("costco_last_successful_sync")
    private var lastSuccessfulSyncTimestamp: Double = 0

    @ObservedObject private var analyticsCloud =
        AnalyticsCloudSync.shared
    
    private enum PriceEntryField: Hashable {
        case itemNumber
        case shelfPrice
    }

    @FocusState private var focusedField: PriceEntryField?


    // MARK: - Last Successful Sync

    private var lastSyncDate: Date? {

        guard lastSuccessfulSyncTimestamp > 0 else {
            return nil
        }

        return Date(
            timeIntervalSince1970:
                lastSuccessfulSyncTimestamp
        )
    }


    private var lastSyncRelativeText: String {

        guard let lastSyncDate else {
            return "Last sync not recorded yet"
        }

        let formatter =
            RelativeDateTimeFormatter()

        formatter.unitsStyle = .full

        return "Last synced " +
            formatter.localizedString(
                for: lastSyncDate,
                relativeTo: Date()
            )
    }


    private var lastSyncExactText: String? {

        guard let lastSyncDate else {
            return nil
        }

        return lastSyncDate.formatted(
            date: .abbreviated,
            time: .shortened
        )
    }


    // MARK: - Main View

    var body: some View {

        NavigationStack {

            ScrollView {

                VStack(spacing: 20) {

                    // MARK: Data (Backup & Restore)

                    HStack {
                        Spacer()

                        Button {
                            showBackupRestore = true
                        } label: {
                            Label("Data", systemImage: "gearshape")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    // MARK: Receipt Sync

                    VStack(spacing: 6) {

                        Button {

                            showSyncBrowser = true

                        } label: {

                            HStack {

                                Image(
                                    systemName:
                                        "arrow.triangle.2.circlepath"
                                )

                                Text(
                                    "Sync Latest Costco Purchases"
                                )
                            }
                            .font(.subheadline)
                            .bold()
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .background(
                                Color.blue.opacity(0.12)
                            )
                            .foregroundColor(.blue)
                            .cornerRadius(10)
                        }


                        Text(
                            "\(dbCount) receipts synced"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)


                        HStack(spacing: 4) {

                            Image(
                                systemName: "clock"
                            )
                            .font(.caption2)

                            Text(lastSyncRelativeText)
                                .font(.caption)

                            if let exact =
                                lastSyncExactText {

                                Text("•")
                                    .font(.caption)

                                Text(exact)
                                    .font(.caption)
                            }
                        }
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)


                        // CostcoTracker Analytics asked for fresh data.
                        if analyticsCloud.requestNeedsCostcoRefresh {

                            Text(
                                "CostcoTracker Analytics asked for fresh data. Sync your Costco purchases and it will be uploaded."
                            )
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                        }
                    }


                    // MARK: Scanner Card

                    VStack(spacing: 18) {

                        // Camera

                        Button {

                            if UIImagePickerController
                                .isSourceTypeAvailable(
                                    .camera
                                ) {

                                showCamera = true

                            } else {

                                cameraUnavailable = true
                            }

                        } label: {

                            Label(
                                "Scan Tag or Product",
                                systemImage: "camera.fill"
                            )
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        .sheet(
                            isPresented: $showCamera
                        ) {

                            CameraPicker(
                                isPresented: $showCamera
                            ) { image in

                                processCameraPhoto(
                                    image
                                )
                            }
                        }
                        .alert(
                            "Camera Unavailable",
                            isPresented:
                                $cameraUnavailable
                        ) {

                            Button(
                                "OK",
                                role: .cancel
                            ) { }

                        } message: {

                            Text(
                                "Please use an iPhone with an available camera."
                            )
                        }


                        // Photo Library

                        PhotosPicker(
                            selection: $selectedItem,
                            matching: .images,
                            photoLibrary: .shared()
                        ) {

                            HStack {

                                Image(
                                    systemName:
                                        "camera.viewfinder"
                                )

                                Text(
                                    isProcessing
                                    ? "Reading Photo…"
                                    : "Choose Photo"
                                )
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        .onChange(
                            of: selectedItem
                        ) {

                            processPhoto()
                        }


                        // MARK: Item Details

                        VStack(
                            alignment: .leading,
                            spacing: 10
                        ) {

                            Text("Item Details")
                                .font(
                                    .subheadline.bold()
                                )
                                .foregroundStyle(
                                    .secondary
                                )


                            HStack(spacing: 12) {

                                // Costco Item Number

                                VStack(
                                    alignment: .leading,
                                    spacing: 5
                                ) {

                                    Label(
                                        "Item Number",
                                        systemImage:
                                            "number"
                                    )
                                    .font(.caption.bold())
                                    .foregroundStyle(
                                        .secondary
                                    )


                                    HStack(spacing: 8) {

                                        TextField(
                                            "1234567",
                                            text: $itemNumber
                                        )
                                        .keyboardType(
                                            .numberPad
                                        )
                                        .focused(
                                            $focusedField,
                                            equals: .itemNumber
                                        )

                                        if !itemNumber.isEmpty {

                                            Button {

                                                itemNumber = ""
                                                matches = []
                                                priceAdjustments = []
                                                searchPerformed = false
                                                focusedField = .itemNumber

                                            } label: {

                                                Image(
                                                    systemName:
                                                        "xmark.circle.fill"
                                                )
                                                .foregroundStyle(
                                                    .secondary
                                                )
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(
                                                "Clear item number"
                                            )
                                        }
                                    }
                                    .padding(
                                        .horizontal,
                                        12
                                    )
                                    .frame(height: 48)
                                    .background(
                                        Color(
                                            .secondarySystemGroupedBackground
                                        )
                                    )
                                    .overlay {

                                        RoundedRectangle(
                                            cornerRadius: 10
                                        )
                                        .stroke(
                                            Color.secondary
                                                .opacity(
                                                    0.35
                                                ),
                                            lineWidth: 1
                                        )
                                    }
                                    .clipShape(
                                        RoundedRectangle(
                                            cornerRadius: 10
                                        )
                                    )
                                }


                                // Current Costco Shelf Price

                                VStack(
                                    alignment: .leading,
                                    spacing: 5
                                ) {

                                    Label(
                                        "Shelf Price",
                                        systemImage:
                                            "dollarsign"
                                    )
                                    .font(.caption.bold())
                                    .foregroundStyle(
                                        .secondary
                                    )


                                    HStack(spacing: 8) {

                                        Text("$")
                                            .foregroundStyle(
                                                .secondary
                                            )

                                        TextField(
                                            "0.00",
                                            text:
                                                $shelfPrice
                                        )
                                        .keyboardType(
                                            .decimalPad
                                        )
                                        .focused(
                                            $focusedField,
                                            equals: .shelfPrice
                                        )

                                        if !shelfPrice.isEmpty {

                                            Button {

                                                shelfPrice = ""
                                                matches = []
                                                priceAdjustments = []
                                                searchPerformed = false
                                                focusedField = .shelfPrice

                                            } label: {

                                                Image(
                                                    systemName:
                                                        "xmark.circle.fill"
                                                )
                                                .foregroundStyle(
                                                    .secondary
                                                )
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(
                                                "Clear shelf price"
                                            )
                                        }
                                    }
                                    .padding(
                                        .horizontal,
                                        12
                                    )
                                    .frame(height: 48)
                                    .background(
                                        Color(
                                            .secondarySystemGroupedBackground
                                        )
                                    )
                                    .overlay {

                                        RoundedRectangle(
                                            cornerRadius: 10
                                        )
                                        .stroke(
                                            Color.secondary
                                                .opacity(
                                                    0.35
                                                ),
                                            lineWidth: 1
                                        )
                                    }
                                    .clipShape(
                                        RoundedRectangle(
                                            cornerRadius: 10
                                        )
                                    )
                                }
                            }
                        }
                        .padding(.top, 2)


                        // MARK: Photo Result and Actions

                        scanResultSection
                    }
                    .padding()
                    .background(Color.white)
                    .cornerRadius(16)
                    .shadow(radius: 2)


                    // MARK: No Result

                    if searchPerformed &&
                        matches.isEmpty {

                        Text(
                            "No matching receipt found for item \(itemNumber)."
                        )
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .padding()
                    }


                    // MARK: Add Results to Queue

                    if !matches.isEmpty {

                        Button {

                            guard let price =
                                    Double(
                                        shelfPrice
                                    )
                            else {
                                return
                            }

                            priceQueue.add(
                                matches: matches,
                                newPrice: price
                            )

                        } label: {

                            Label(
                                "Add Matches to Price Matches",
                                systemImage:
                                    "plus.circle.fill"
                            )
                            .fontWeight(.bold)
                            .frame(
                                maxWidth: .infinity
                            )
                            .padding(16)
                            .background(
                                Color.blue
                            )
                            .foregroundColor(
                                .white
                            )
                            .cornerRadius(12)
                        }
                    }


                    // MARK: Current Search Results

                    ForEach(matches) { match in

                        ResultCardView(
                            match: match,
                            priceAdjustments: priceAdjustments,
                            newPrice:
                                Double(
                                    shelfPrice
                                ) ?? 0
                        )
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(
                Color(
                    UIColor
                        .systemGroupedBackground
                )
            )
            .background {

                KeyboardDismissTapCatcher {

                    focusedField = nil
                }
            }
            .navigationBarHidden(true)

            .navigationDestination(
                isPresented: $showDirectPurchaseHistory
            ) {

                ItemPurchaseHistoryView(
                    itemNumber: directHistoryItemNumber
                )
            }

            .navigationDestination(
                item: $returnProduct
            ) { product in

                ReturnPurchaseHistoryView(
                    product: product,
                    productImage: capturedPhoto
                )
            }

            .onAppear {

                dbCount =
                    DBManager.shared
                        .getReceiptCount()
            }

            // A new item number or price makes earlier results stale.
            .onChange(of: itemNumber) {

                matches = []
                priceAdjustments = []
                searchPerformed = false
                scannedProduct = purchasedProduct(
                    for: trimmedItemNumber
                )
            }

            .onChange(of: shelfPrice) {

                matches = []
                searchPerformed = false
            }

            // CostcoTracker Analytics: upload after a successful Costco sync.
            // Detection uses the sync's own success timestamps; the Costco
            // sync code itself is unchanged.
            .onChange(of: showSyncBrowser) { _, isShown in

                if isShown {

                    AnalyticsCloudSync.shared
                        .costcoRefreshWillBegin()

                } else {

                    Task {
                        await AnalyticsCloudSync.shared
                            .costcoRefreshDidEnd()
                    }
                }
            }

            .sheet(
                isPresented:
                    $showSyncBrowser
            ) {

                CostcoSyncWrapperView(
                    isPresented:
                        $showSyncBrowser
                ) {

                    dbCount =
                        DBManager.shared
                            .getReceiptCount()

                    // Refresh a price check that is already on screen.
                    if searchPerformed,
                       !itemNumber.isEmpty,
                       Double(shelfPrice) != nil {

                        runSearch()
                    }
                }
            }

            .sheet(
                isPresented:
                    $showBackupRestore
            ) {

                BackupRestoreView()
            }
        }
    }


    // MARK: - Camera Placard Scan

    private func processCameraPhoto(
        _ image: UIImage
    ) {

        beginCapture(image)

        extractDataFromImage(
            image: image
        ) {
            foundItem,
            foundPrice in

            DispatchQueue.main.async {

                if let item = foundItem {

                    self.itemNumber =
                        item
                }

                if let price =
                    foundPrice {

                    self.shelfPrice =
                        String(
                            format:
                                "%.2f",
                            price
                        )
                }

                self.finishCapture(
                    image: image,
                    foundItem: foundItem,
                    foundPrice: foundPrice
                )
            }
        }
    }


    // MARK: - Photo Library Placard Scan

    private func processPhoto() {

        guard let selectedItem else {
            return
        }

        isProcessing = true

        Task {

            if let data =
                try? await selectedItem
                    .loadTransferable(
                        type: Data.self
                    ),

               let uiImage =
                UIImage(data: data) {

                // This Task runs on the main actor, like the view.
                beginCapture(uiImage)

                extractDataFromImage(
                    image: uiImage
                ) {
                    foundItem,
                    foundPrice in

                    DispatchQueue.main.async {

                        if let item =
                            foundItem {

                            self.itemNumber =
                                item
                        }

                        if let price =
                            foundPrice {

                            self.shelfPrice =
                                String(
                                    format:
                                        "%.2f",
                                    price
                                )
                        }

                        self.finishCapture(
                            image: uiImage,
                            foundItem: foundItem,
                            foundPrice: foundPrice
                        )
                    }
                }
            }
        }
    }


    // MARK: - Scan Result: What Do You Want to Do?

    @ViewBuilder
    private var scanResultSection: some View {

        // MARK: Photo Result

        if let captureMessage {

            Text(captureMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(
                    maxWidth: .infinity,
                    alignment: .leading
                )
        }


        // MARK: Which Item? (package photo, no item number)

        if !photoSuggestions.isEmpty {

            VStack(
                alignment: .leading,
                spacing: 8
            ) {

                Text("Which item is this?")
                    .font(.subheadline.bold())

                Text(
                    "Words on the package match these purchases. It's a suggestion: pick the right one."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                ForEach(
                    Array(photoSuggestions.prefix(5))
                ) { product in

                    Button {

                        itemNumber = product.itemNumber
                        photoSuggestions = []
                        captureMessage = nil

                    } label: {

                        HStack {

                            VStack(
                                alignment: .leading,
                                spacing: 2
                            ) {

                                Text(product.description)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)

                                Text(
                                    "Item #\(product.itemNumber) · bought \(product.purchaseCount)×"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .foregroundStyle(.tertiary)
                        }
                        .padding(10)
                        .background(
                            Color(UIColor.systemGray6)
                        )
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
            }
        }


        // MARK: What Do You Want to Do?

        if trimmedItemNumber.isEmpty {

            if photoSuggestions.isEmpty {

                Text(
                    "Scan a shelf tag, sign or product, or type an item number. Then choose what to do with it."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }

        } else {

            VStack(
                alignment: .leading,
                spacing: 10
            ) {

                Text("What do you want to do?")
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)

                if let scannedProduct {

                    Text(scannedProduct.description)
                        .font(.subheadline)

                } else {

                    Text(
                        "Item #\(trimmedItemNumber) isn't in your synced purchases."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }


                // In the coupon book (deals saved on this iPhone)

                ForEach(scannedCouponDeals) { deal in

                    couponDealCard(deal)
                }


                // Check Price (price adjustment)

                Button {

                    startPriceCheck()

                } label: {

                    HStack(spacing: 10) {

                        if isCheckingPrice {

                            ProgressView()
                                .tint(.white)

                            Text("Checking Price…")

                        } else {

                            Label(
                                "Check Price Adjustment",
                                systemImage: "tag"
                            )
                        }
                    }
                    .font(.headline)
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(12)
                }
                .disabled(
                    isCheckingPrice ||
                    Double(shelfPrice) == nil
                )
                .opacity(
                    Double(shelfPrice) == nil
                    ? 0.55
                    : (isCheckingPrice ? 0.85 : 1)
                )

                if Double(shelfPrice) == nil {

                    Text("Enter the shelf price to check for a price adjustment.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }


                // View Purchase History

                Button {

                    dismissKeyboard()

                    directHistoryItemNumber = trimmedItemNumber
                    showDirectPurchaseHistory = true

                } label: {

                    Label(
                        "View Purchase History",
                        systemImage: "chart.bar.doc.horizontal"
                    )
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(10)
                }
                .buttonStyle(.bordered)
                .tint(.blue)


                // Start a Return

                Button {

                    dismissKeyboard()

                    returnProduct = scannedProduct

                } label: {

                    Label(
                        "Start a Return",
                        systemImage: "arrow.uturn.backward.circle"
                    )
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(10)
                }
                .buttonStyle(.bordered)
                .tint(.blue)
                .disabled(scannedProduct == nil)
                .opacity(scannedProduct == nil ? 0.55 : 1)
            }
            .padding(.top, 2)
        }
    }


    // MARK: - Coupon Book

    private var scannedCouponDeals: [AnalyticsCouponDeal] {

        CouponDeals.deals(
            for: trimmedItemNumber,
            in: analyticsCloud.couponDeals,
            today: CouponDeals.today()
        )
    }

    @ViewBuilder
    private func couponDealCard(
        _ deal: AnalyticsCouponDeal
    ) -> some View {

        let today = CouponDeals.today()
        let match = scannedProduct == nil
            ? nil
            : CouponDealPurchases.match(deal, today: today)
        let started = deal.validFrom <= today
        // The coupon's price, or an estimate only when it found an adjustment.
        let priceCents = started
            ? (deal.yourCostCents ?? (match?.kind == .adjustment ? match?.priceNowCents : nil))
            : nil
        let isEstimate = deal.yourCostCents == nil

        VStack(
            alignment: .leading,
            spacing: 6
        ) {

            Label(
                "In the coupon book",
                systemImage: "ticket.fill"
            )
            .font(.subheadline.bold())
            .foregroundStyle(.blue)

            Text(CouponDeals.terms(deal, today: today))
                .font(.subheadline)

            if let match,
               match.kind == .adjustment {

                Text(
                    "You may be owed \(match.priceIsEstimate ? "about " : "")\(CouponDeals.money(match.savingsCents)) on purchases in the last 30 days."
                )
                .font(.caption.bold())
                .foregroundStyle(.green)
            }

            if let priceCents,
               Double(shelfPrice).map({ Int(($0 * 100).rounded()) }) != priceCents {

                Button {

                    shelfPrice = String(
                        format: "%.2f",
                        Double(priceCents) / 100
                    )

                } label: {

                    Text(
                        "Use \(isEstimate ? "estimated " : "")coupon price \(CouponDeals.money(priceCents))"
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 4) {

                Text("Read automatically from \(deal.title). Check the sign.")

                if let page = CouponDealPurchases.link(deal.pageUrl) {

                    Link("Coupon page", destination: page)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .background(
            Color.blue.opacity(0.08)
        )
        .cornerRadius(10)
    }


    // MARK: - Scan First, Then Choose

    private var trimmedItemNumber: String {

        itemNumber.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
    }

    private func dismissKeyboard() {

        focusedField = nil

        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }

    // A new photo replaces everything from the previous one.
    private func beginCapture(_ image: UIImage) {

        isProcessing = true

        matches = []
        priceAdjustments = []
        searchPerformed = false

        itemNumber = ""
        shelfPrice = ""

        capturedPhoto = image
        photoSuggestions = []
        captureMessage = nil
    }

    // Fill in what the photo showed. Nothing runs automatically: the user
    // chooses what to do with it. Without an item number on the photo, words
    // on the package suggest purchases (the Return Finder's matching).
    private func finishCapture(
        image: UIImage,
        foundItem: String?,
        foundPrice: Double?
    ) {

        if let foundItem {
            itemNumber = foundItem
        }

        if let foundPrice {
            shelfPrice = String(format: "%.2f", foundPrice)
        }

        guard foundItem == nil else {

            isProcessing = false
            captureMessage = foundPrice == nil
                ? "Found the item number. Add the shelf price to check for a price adjustment."
                : nil
            return
        }

        ReturnPhotoScanner.scan(image: image) { result in

            isProcessing = false

            switch result {

            case .failure:

                captureMessage = "Couldn't read an item number. Type it below, or try a closer photo of the tag or label."

            case .success(let scan):

                photoSuggestions = suggestedProducts(
                    for: scan.searchTerms
                )

                if photoSuggestions.isEmpty {

                    captureMessage = "Couldn't read an item number, and no purchases match the words on it. Type the item number below."
                }
            }
        }
    }

    // Your purchased product with exactly this item number (leading zeros ignored).
    private func purchasedProduct(
        for item: String
    ) -> ReturnProduct? {

        guard !item.isEmpty else {
            return nil
        }

        let wanted = String(item.drop { $0 == "0" })

        return DBManager.shared
            .findReturnProducts(matching: wanted.isEmpty ? item : wanted)
            .first {
                $0.itemNumber == item ||
                String($0.itemNumber.drop { $0 == "0" }) == wanted
            }
    }

    // Purchases whose receipt descriptions share the most words with the
    // package. A suggestion only, never assumed to be the item.
    private func suggestedProducts(
        for terms: [String]
    ) -> [ReturnProduct] {

        var byItem: [String: (product: ReturnProduct, hits: Int)] = [:]

        for term in terms.prefix(12) {

            for product in DBManager.shared.findReturnProducts(matching: term) {

                byItem[product.itemNumber] = (
                    product: product,
                    hits: (byItem[product.itemNumber]?.hits ?? 0) + 1
                )
            }
        }

        return byItem.values
            .sorted {
                $0.hits != $1.hits
                    ? $0.hits > $1.hits
                    : $0.product.purchaseCount > $1.product.purchaseCount
            }
            .prefix(5)
            .map(\.product)
    }

    private func startPriceCheck() {

        guard !isCheckingPrice else {
            return
        }

        dismissKeyboard()

        // Immediate tactile confirmation that the tap registered.
        UIImpactFeedbackGenerator(style: .light)
            .impactOccurred()

        // Show progress, and remove any result from the previous check.
        isCheckingPrice = true
        matches = []
        searchPerformed = false

        // Give SwiftUI a moment to display the progress state
        // before the database lookup begins.
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 0.08
        ) {

            runSearch()

            isCheckingPrice = false
        }
    }


    // MARK: - Search Receipt Database

    private func runSearch() {

        searchPerformed = false

        let cleanItem =
            itemNumber.trimmingCharacters(
                in:
                    .whitespacesAndNewlines
            )

        guard
            !cleanItem.isEmpty,
            let price =
                Double(shelfPrice)
        else {
            return
        }

        matches =
            DBManager.shared.queryMatch(
                itemNum: cleanItem,
                shelfPrice: price
            )

        priceAdjustments =
            DBManager.shared.priceAdjustments(
                for: cleanItem
            )

        searchPerformed = true
    }
}


// MARK: - Individual Price Match Result

struct ResultCardView: View {

    let match: ReceiptMatch
    let priceAdjustments: [PriceAdjustmentRecord]
    let newPrice: Double

    @State private var isSaving = false
    @State private var saveMessage: String? = nil
    @State private var showExpandedBarcode = false


    private var isOnline: Bool {
        match.warehouse.hasPrefix("Online Order")
    }


    private var statusColor: Color {

        if isOnline {
            return .blue
        }

        if match.qualifies {
            return .green
        }

        if match.savings > 0 {
            return .orange
        }

        return .secondary
    }


    private var statusIcon: String {

        if isOnline {
            return "globe"
        }

        if match.qualifies {
            return "checkmark.circle.fill"
        }

        if match.savings > 0 {
            return "clock.fill"
        }

        return "minus.circle.fill"
    }


    private var statusTitle: String {

        if isOnline {
            return "Online Purchase"
        }

        if match.qualifies {
            return "Price Adjustment Candidate"
        }

        if match.savings > 0 {
            return "Price Drop Found"
        }

        return "No Price Drop"
    }


    private var statusMessage: String {

        if isOnline {
            return "Compare this purchase with Costco.com pricing."
        }

        if match.qualifies {
            return "This purchase is within the 30-day adjustment window."
        }

        if match.savings > 0 {
            return "The price dropped, but this purchase is outside the 30-day adjustment window."
        }

        return "The current price is not lower than what you paid."
    }


    private var currentPriceLabel: String {
        isOnline
            ? "Current Price"
            : "Shelf Price"
    }


    private var sourceName: String {

        if isOnline {
            return "Costco.com"
        }

        return match.warehouse
    }


    private var formattedDate: String {

        let input = DateFormatter()

        input.locale =
            Locale(
                identifier: "en_US_POSIX"
            )

        input.dateFormat =
            "yyyy-MM-dd"


        guard
            let date =
                input.date(
                    from:
                        String(
                            match.date.prefix(10)
                        )
                )
        else {
            return match.date
        }


        let output = DateFormatter()

        output.locale =
            Locale.current

        output.dateFormat =
            "MMM d, yyyy"


        return output.string(
            from: date
        )
    }


    var body: some View {

        VStack(
            alignment: .leading,
            spacing: 16
        ) {

            // MARK: Status

            HStack(
                spacing: 8
            ) {

                Image(
                    systemName:
                        statusIcon
                )


                Text(
                    statusTitle
                )
                .fontWeight(
                    .semibold
                )


                Spacer()
            }
            .font(
                .subheadline
            )
            .foregroundStyle(
                statusColor
            )


            // MARK: Product

            VStack(
                alignment: .leading,
                spacing: 5
            ) {

                Text(
                    match.description
                )
                .font(
                    .title3
                )
                .fontWeight(
                    .bold
                )
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )


                Text(
                    "Item #\(match.itemNumber)"
                )
                .font(
                    .caption
                )
                .foregroundStyle(
                    .secondary
                )
                .textSelection(.enabled)

                NavigationLink {
                    ItemPurchaseHistoryView(
                        itemNumber: match.itemNumber
                    )
                } label: {
                    Label(
                        "View Purchase History",
                        systemImage: "chart.bar.doc.horizontal"
                    )
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
            }


            // MARK: Savings

            if match.savings > 0 {

                HStack {

                    VStack(
                        alignment: .leading,
                        spacing: 3
                    ) {

                        Text(
                            "YOU SAVE"
                        )
                        .font(
                            .caption
                        )
                        .fontWeight(
                            .semibold
                        )
                        .foregroundStyle(
                            .secondary
                        )


                        Text(
                            match.savings,
                            format:
                                .currency(
                                    code: "USD"
                                )
                        )
                        .font(
                            .title
                        )
                        .fontWeight(
                            .bold
                        )
                        .foregroundStyle(
                            .green
                        )
                    }


                    Spacer()
                }
                .padding(14)
                .background(
                    Color.green
                        .opacity(0.08)
                )
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: 12
                    )
                )
            }


            // MARK: Price Comparison

            HStack(
                spacing: 10
            ) {

                priceBox(
                    title:
                        "You Paid",

                    amount:
                        match.unitPrice,

                    color:
                        .primary
                )


                Image(
                    systemName:
                        "arrow.right"
                )
                .font(
                    .subheadline
                )
                .foregroundStyle(
                    .secondary
                )


                priceBox(
                    title:
                        currentPriceLabel,

                    amount:
                        newPrice,

                    color:
                        match.savings > 0
                        ? .green
                        : .primary
                )
            }


            Divider()


            // MARK: Purchase Information

            HStack(
                alignment: .top
            ) {

                VStack(
                    alignment: .leading,
                    spacing: 4
                ) {

                    Label(
                        sourceName,
                        systemImage:
                            isOnline
                            ? "globe"
                            : "building.2"
                    )


                    Label(
                        formattedDate,
                        systemImage:
                            "calendar"
                    )
                }
                .font(
                    .caption
                )
                .foregroundStyle(
                    .secondary
                )


                Spacer()


                if match.quantity > 1 {

                    VStack(
                        alignment: .trailing,
                        spacing: 2
                    ) {

                        Text(
                            "QUANTITY"
                        )
                        .font(
                            .caption2
                        )
                        .foregroundStyle(
                            .secondary
                        )


                        Text(
                            String(
                                format:
                                    "%.0f",
                                match.quantity
                            )
                        )
                        .fontWeight(
                            .semibold
                        )
                    }
                }
            }


            if !priceAdjustments.isEmpty {

                HistoricalPriceAdjustmentSection(
                    adjustments: priceAdjustments,
                    purchaseDate: match.date
                )
            }


            // MARK: Guidance

            HStack(
                alignment: .top,
                spacing: 8
            ) {

                Image(
                    systemName:
                        "info.circle"
                )


                Text(
                    statusMessage
                )
            }
            .font(
                .caption
            )
            .foregroundStyle(
                .secondary
            )


            // MARK: Receipt / Order Identifier

            if match.hasWarehouseReceiptBarcode {

                Button {

                    showExpandedBarcode = true

                } label: {

                    VStack(
                        spacing: 7
                    ) {

                        Image(
                            uiImage:
                                generateBarcode(
                                    from:
                                        match.barcode
                                )
                        )
                        .resizable()
                        .interpolation(
                            .none
                        )
                        .scaledToFit()
                        .frame(
                            height: 64
                        )


                        Text(
                            "Warehouse Receipt Barcode"
                        )
                        .font(
                            .caption2
                        )
                        .foregroundStyle(
                            .secondary
                        )


                        Label(
                            "Tap to Enlarge",
                            systemImage:
                                "arrow.up.left.and.arrow.down.right"
                        )
                        .font(
                            .caption2
                        )
                        .foregroundStyle(
                            .blue
                        )
                    }
                    .frame(
                        maxWidth:
                            .infinity
                    )
                    .contentShape(
                        Rectangle()
                    )
                }
                .buttonStyle(
                    .plain
                )


            } else if isOnline {

                VStack(
                    alignment: .leading,
                    spacing: 2
                ) {

                    Text(
                        "ORDER"
                    )
                    .font(
                        .caption2
                    )
                    .foregroundStyle(
                        .secondary
                    )


                    Text(
                        match.barcode
                    )
                    .font(
                        .caption
                    )
                    .fontWeight(
                        .medium
                    )
                }

            } else {

                Text(
                    "Original receipt barcode not available"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }


            // MARK: Save

            Button {

                saveCardToPhotos()

            } label: {

                HStack(
                    spacing: 8
                ) {

                    if isSaving {

                        ProgressView()
                            .tint(
                                .white
                            )


                    } else {

                        Image(
                            systemName:
                                "square.and.arrow.down"
                        )
                    }


                    Text(
                        isSaving
                        ? "Saving…"
                        : "Save to Photos"
                    )
                    .fontWeight(
                        .semibold
                    )
                }
                .frame(
                    maxWidth:
                        .infinity
                )
                .padding(
                    14
                )
            }
            .buttonStyle(
                .borderedProminent
            )
            .disabled(
                isSaving
            )


            if let saveMessage {

                Text(
                    saveMessage
                )
                .font(
                    .caption
                )
                .foregroundStyle(
                    saveMessage ==
                    "Saved to Photos!"
                    ? .green
                    : .red
                )
                .frame(
                    maxWidth:
                        .infinity,
                    alignment:
                        .center
                )
            }
        }
        .padding(18)
        .background(
            Color(
                UIColor
                    .secondarySystemBackground
            )
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: 18
            )
        )
        .overlay {

            RoundedRectangle(
                cornerRadius: 18
            )
            .stroke(
                statusColor
                    .opacity(0.45),
                lineWidth: 1
            )
        }
        .shadow(
            color:
                Color.black
                    .opacity(0.06),
            radius: 6,
            x: 0,
            y: 2
        )
        .fullScreenCover(
            isPresented:
                $showExpandedBarcode
        ) {

            ExpandedReceiptBarcodeView(
                receiptIdentifier:
                    match.barcode
            )
        }
    }


    // MARK: - Price Box

    private func priceBox(
        title: String,
        amount: Double,
        color: Color
    ) -> some View {

        VStack(
            alignment: .leading,
            spacing: 4
        ) {

            Text(
                title.uppercased()
            )
            .font(
                .caption2
            )
            .fontWeight(
                .semibold
            )
            .foregroundStyle(
                .secondary
            )


            Text(
                amount,
                format:
                    .currency(
                        code: "USD"
                    )
            )
            .font(
                .title3
            )
            .fontWeight(
                .bold
            )
            .foregroundStyle(
                color
            )
        }
        .frame(
            maxWidth:
                .infinity,
            alignment:
                .leading
        )
        .padding(12)
        .background(
            Color(
                UIColor
                    .tertiarySystemBackground
            )
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: 12
            )
        )
    }


    // MARK: - Save Card

    private func saveCardToPhotos() {

        isSaving = true
        saveMessage = nil


        PhotoCardSaver.save(
            match:
                match,
            newPrice:
                newPrice
        ) {
            success in


            isSaving =
                false


            if success {

                saveMessage =
                    "Saved to Photos!"


            } else {

                saveMessage =
                    "Unable to save photo."
            }
        }
    }
}


// MARK: - Historical Price Adjustments

struct HistoricalPriceAdjustmentSection: View {

    let adjustments: [PriceAdjustmentRecord]
    let purchaseDate: String


    var body: some View {

        VStack(
            alignment: .leading,
            spacing: 10
        ) {

            Label(
                "Previous Adjustment for This Item",
                systemImage: "clock.arrow.circlepath"
            )
            .font(.subheadline.bold())
            .foregroundStyle(.orange)


            ForEach(adjustments) { adjustment in

                VStack(
                    alignment: .leading,
                    spacing: 3
                ) {

                    Text(
                        "\(formattedDate(adjustment.adjustmentDate)) • \(formattedWarehouse(adjustment.warehouse))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)


                    HStack(spacing: 0) {

                        Text(
                            adjustment.adjustmentAmount,
                            format: .currency(code: "USD")
                        )

                        Text(" adjustment")

                        if let quantity = adjustment.adjustedQuantity {

                            Text(
                                " • Qty \(formattedQuantity(quantity))"
                            )
                        }
                    }
                    .font(.caption.weight(.semibold))

                    if let subtitle = relativeSubtitle(for: adjustment) {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }


                if adjustment.id != adjustments.last?.id {
                    Divider()
                }
            }
        }
        .padding(12)
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .background(
            Color.orange.opacity(0.08)
        )
        .clipShape(
            RoundedRectangle(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    Color.orange.opacity(0.22),
                    lineWidth: 1
                )
        }
    }


    private func formattedDate(_ value: String) -> String {

        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"

        guard let date = input.date(
            from: String(value.prefix(10))
        ) else {
            return value
        }

        return date.formatted(
            .dateTime
                .month(.abbreviated)
                .day()
                .year()
        )
    }


    private func parsedDate(_ value: String) -> Date? {

        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"

        return input.date(
            from: String(value.prefix(10))
        )
    }


    private func relativeSubtitle(
        for adjustment: PriceAdjustmentRecord
    ) -> String? {

        guard
            let adjustmentDate = parsedDate(adjustment.adjustmentDate),
            let displayedPurchaseDate = parsedDate(purchaseDate)
        else {
            return nil
        }

        if adjustmentDate < displayedPurchaseDate {
            return "From an earlier purchase"
        }

        if adjustmentDate > displayedPurchaseDate {
            return "Recorded after this purchase"
        }

        return nil
    }


    private func formattedWarehouse(_ value: String) -> String {

        let cleanValue = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        return cleanValue.isEmpty
            ? "Unknown Warehouse"
            : cleanValue.localizedCapitalized
    }


    private func formattedQuantity(_ value: Double) -> String {

        if value.rounded() == value {
            return String(format: "%.0f", value)
        }

        return String(format: "%g", value)
    }
}


// MARK: - Expanded Warehouse Barcode

struct ExpandedReceiptBarcodeView: View {

    @Environment(\.dismiss)
    private var dismiss

    let receiptIdentifier: String

    @State
    private var previousBrightness: CGFloat? = nil


    private var encodedPayload: String {

        costcoBarcodePayload(
            from: receiptIdentifier
        ) ?? receiptIdentifier
    }


    private var activeScreen: UIScreen? {

        UIApplication.shared
            .connectedScenes
            .compactMap {
                $0 as? UIWindowScene
            }
            .first {
                $0.activationState ==
                    .foregroundActive
            }?
            .screen
    }


    var body: some View {

        NavigationStack {

            GeometryReader {
                geometry in

                let isLandscape =
                    geometry.size.width >
                    geometry.size.height

                ScrollView(
                    .vertical,
                    showsIndicators: true
                ) {

                    VStack(
                        spacing:
                            isLandscape
                            ? 16
                            : 24
                    ) {

                        Text(
                            "Present this barcode at Costco"
                        )
                        .font(
                            isLandscape
                            ? .subheadline
                            : .headline
                        )
                        .foregroundStyle(
                            .secondary
                        )
                        .padding(
                            .top,
                            isLandscape
                            ? 8
                            : 20
                        )


                        VStack(
                            spacing:
                                isLandscape
                                ? 14
                                : 22
                        ) {

                            Image(
                                uiImage:
                                    generateBarcode(
                                        from:
                                            receiptIdentifier
                                    )
                            )
                            .resizable()
                            .interpolation(
                                .none
                            )
                            .scaledToFit()
                            .frame(
                                maxWidth:
                                    .infinity
                            )
                            .frame(
                                height:
                                    isLandscape
                                    ? 155
                                    : 220
                            )
                            .padding(
                                .horizontal,
                                isLandscape
                                ? 20
                                : 10
                            )


                            Text(
                                receiptIdentifier
                            )
                            .font(
                                isLandscape
                                ? .body.monospaced()
                                : .title3.monospaced()
                            )
                            .foregroundStyle(
                                .black
                            )
                            .textSelection(
                                .enabled
                            )
                            .minimumScaleFactor(
                                0.7
                            )
                            .lineLimit(
                                1
                            )


                            if (
                                encodedPayload !=
                                receiptIdentifier
                            ) {

                                Text(
                                    "Barcode data: \(encodedPayload)"
                                )
                                .font(
                                    .caption
                                        .monospaced()
                                )
                                .foregroundStyle(
                                    .secondary
                                )
                                .textSelection(
                                    .enabled
                                )
                                .minimumScaleFactor(
                                    0.65
                                )
                                .lineLimit(
                                    1
                                )
                            }
                        }
                        .padding(
                            isLandscape
                            ? 20
                            : 28
                        )
                        .frame(
                            maxWidth:
                                .infinity
                        )
                        .background(
                            Color.white
                        )
                        .clipShape(
                            RoundedRectangle(
                                cornerRadius:
                                    20
                            )
                        )
                        .shadow(
                            color:
                                Color.black
                                    .opacity(0.08),
                            radius:
                                5,
                            x: 0,
                            y: 2
                        )


                        Label(
                            "Screen brightness is temporarily increased for scanning.",
                            systemImage:
                                "sun.max.fill"
                        )
                        .font(
                            .caption
                        )
                        .foregroundStyle(
                            .secondary
                        )
                        .multilineTextAlignment(
                            .center
                        )


                        Spacer(
                            minLength: 20
                        )
                    }
                    .padding(
                        .horizontal,
                        isLandscape
                        ? 30
                        : 16
                    )
                    .padding(
                        .bottom,
                        30
                    )
                    .frame(
                        minHeight:
                            geometry.size.height,
                        alignment:
                            .top
                    )
                }
                .background(
                    Color(
                        UIColor
                            .systemGroupedBackground
                    )
                    .ignoresSafeArea()
                )
            }
            .navigationTitle(
                "Warehouse Receipt"
            )
            .navigationBarTitleDisplayMode(
                .inline
            )
            .toolbar {

                ToolbarItem(
                    placement:
                        .topBarTrailing
                ) {

                    Button(
                        "Done"
                    ) {

                        dismiss()
                    }
                    .fontWeight(
                        .semibold
                    )
                }
            }
            .onAppear {

                OrientationManager.shared
                    .allowBarcodeRotation()

                increaseBrightness()
            }
            .onDisappear {

                restoreBrightness()

                OrientationManager.shared
                    .lockToPortrait()
            }
        }
    }


    // MARK: - Brightness

    private func increaseBrightness() {

        guard
            previousBrightness == nil,
            let screen =
                activeScreen
        else {
            return
        }


        previousBrightness =
            screen.brightness


        screen.brightness =
            1.0
    }


    private func restoreBrightness() {

        guard
            let previousBrightness,
            let screen =
                activeScreen
        else {
            return
        }


        screen.brightness =
            previousBrightness
    }
}

// MARK: - Tap Outside Keyboard Dismissal

private struct KeyboardDismissTapCatcher: UIViewRepresentable {

    let onTapOutside: () -> Void


    func makeCoordinator() -> Coordinator {

        Coordinator(
            onTapOutside: onTapOutside
        )
    }


    func makeUIView(
        context: Context
    ) -> UIView {

        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false

        DispatchQueue.main.async {

            context.coordinator.install(
                in: view.window
            )
        }

        return view
    }


    func updateUIView(
        _ uiView: UIView,
        context: Context
    ) {

        context.coordinator.onTapOutside =
            onTapOutside

        DispatchQueue.main.async {

            context.coordinator.install(
                in: uiView.window
            )
        }
    }


    static func dismantleUIView(
        _ uiView: UIView,
        coordinator: Coordinator
    ) {

        coordinator.uninstall()
    }


    final class Coordinator:
        NSObject,
        UIGestureRecognizerDelegate {

        var onTapOutside: () -> Void

        private weak var installedWindow: UIWindow?
        private var tapRecognizer: UITapGestureRecognizer?


        init(
            onTapOutside:
                @escaping () -> Void
        ) {

            self.onTapOutside =
                onTapOutside
        }


        func install(
            in window: UIWindow?
        ) {

            guard let window else {
                return
            }

            if installedWindow === window,
               tapRecognizer != nil {

                return
            }

            uninstall()

            let recognizer =
                UITapGestureRecognizer(
                    target: self,
                    action: #selector(
                        handleTap
                    )
                )

            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self

            window.addGestureRecognizer(
                recognizer
            )

            installedWindow = window
            tapRecognizer = recognizer
        }


        func uninstall() {

            if let tapRecognizer {

                installedWindow?
                    .removeGestureRecognizer(
                        tapRecognizer
                    )
            }

            tapRecognizer = nil
            installedWindow = nil
        }


        @objc
        private func handleTap() {

            installedWindow?
                .endEditing(true)

            onTapOutside()
        }


        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {

            var view: UIView? = touch.view

            while let currentView = view {

                // Preserve normal cursor placement, long-press,
                // and double-tap selection inside text fields.
                if currentView is UITextField ||
                   currentView is UITextView {

                    return false
                }

                // Do not hijack buttons and other controls.
                if currentView is UIControl {

                    return false
                }

                view = currentView.superview
            }

            return true
        }
    }
}
