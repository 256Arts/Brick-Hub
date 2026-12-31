import AppIntents
import BrickWorkspace
import SwiftUI

/// An order's lots shown as an inventory (lot table, editing, export), pushed from its page; in pick mode
/// from its Pick button.
struct OrderInventoryDestination: Hashable {
    let orderID: String
    var startsPicking = false
}

/// One page per order: who and what (buyer, total, shipping, address), its lots, feedback, then payment and
/// totals. The order's next step is the primary toolbar action — Mark as Shipped once picked. The page only
/// shows which lots are picked: Pick opens its lots in pick mode; an order with every lot picked counts as picked.
///
/// Statuses are set through the account (`.orderStatus`: BrickLink's API), from the toolbar's Status menu; invoices are
/// still sent on bricklink.com. Without `.orderStatus`, shipping opens the order list on bricklink.com.
struct OrderView: View {
    let orderID: String
    /// Pushes the order's lots as an inventory; `true` opens it in pick mode.
    let openInventory: (_ picking: Bool) -> Void
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window
    @Environment(\.openURL) private var openURL
    /// In the order's own order: a lot's position is its key in `PickProgress`.
    @State private var lots: [BrickLink.Lot] = []
    @State private var loadedOrderID: String?
    @State private var loadError: String?
    @State private var isFetchingAddress = false
    @State private var addressError: String?
    @State private var isChangingStatus = false
    @State private var actionError: String?
    @State private var isLeavingFeedback = false
    @State private var isDistributing = false

    private var progress: PickProgress { workspace.pickProgress }
    private var features: BrickLink.AccountFeatures { workspace.account.features }

    private var order: BrickLink.Order? {
        workspace.account.orders.value?.first { $0.id == orderID }
    }

    var body: some View {
        if let order {
            content(order)
        } else {
            ContentUnavailableView("Order Not Found", systemImage: "shippingbox",
                                   description: Text("Order #\(orderID) is no longer in the downloaded orders."))
        }
    }

    private func content(_ order: BrickLink.Order) -> some View {
        let picked = progress.picked(in: order.id)
        return Form {
            OrderSummarySection(order: order, step: workspace.step(for: order), isPicked: progress.isComplete(order.id),
                                isFetchingAddress: isFetchingAddress, addressError: addressError) {
                Task { await fetchAddress(order) }
            }
            lotSections(order, picked: picked)
            if features.contains(.feedback), order.status.isShippedOrLater {
                OrderFeedbackSection(order: order, feedback: workspace.account.orderFeedback[order.id]) { isLeavingFeedback = true }
            }
            OrderDetailsSections(order: order)
        }
        .formStyle(.grouped)
        // "This order" for Siri and Apple Intelligence.
        .appEntityIdentifier(EntityIdentifier(for: OrderEntity.self, identifier: order.id))
        .navigationTitle(Text("Order #\(order.id)"))
        #if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar(order, picked: picked) }
        .refreshable { await refresh() }
        .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        .task(id: order.id) {
            if loadedOrderID != order.id { lots = []; loadError = nil }
            await load(order)
            if order.address == nil { await fetchAddress(order) }
        }
        .task(id: "\(order.id) \(order.status)") { await loadFeedback(order) }
        .sheet(isPresented: $isLeavingFeedback) { LeaveFeedbackSheet(order: order) }
        .sheet(isPresented: $isDistributing) { OrderDistributionSheet(orderID: order.id, lots: lots) }
        .alert("Couldn’t Update the Order", isPresented: Binding { actionError != nil } set: { if !$0 { actionError = nil } }) {
        } message: {
            Text(actionError ?? "")
        }
    }

    // MARK: Lots

    @ViewBuilder
    private func lotSections(_ order: BrickLink.Order, picked: Set<Int>) -> some View {
        Section {
            if let loadError {
                Label("Can’t show the lots: \(loadError)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if lots.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(lots.indices, id: \.self) { position in
                        let isPicked = picked.contains(position)
                        OrderLotCell(lot: lots[position], isPicked: isPicked, currencyCode: order.currencyCodeOrUSD)
                            .accessibilityIdentifier("orderLot.\(position)")
                            .accessibilityValue(order.kind == .received ? (isPicked ? Text("Picked") : Text("Not Picked")) : Text(""))
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                Button { openInventory(false) } label: {
                    HStack {
                        Text("\(order.lotCount) Lots \(Text("(\(order.itemCount) Items)").foregroundStyle(.secondary))")
                        Spacer()
                        if order.kind == .received, !picked.isEmpty, !lots.isEmpty {
                            Text("\(picked.count) of \(lots.count) picked").monospacedDigit()
                        }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the lots as an inventory")
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ order: BrickLink.Order, picked: Set<Int>) -> some ToolbarContent {
        let step = workspace.step(for: order)
        ToolbarItem(placement: .primaryAction) {
            switch step {
            case .ship where canChangeStatus(order):
                Button("Mark as Shipped", systemImage: "shippingbox") { change(order, to: .shipped) }
                    .disabled(isChangingStatus)
                    .help("Sets the order’s status to Shipped on BrickLink, which tells the buyer")
            case .ship:
                Button("Ship on BrickLink", systemImage: "shippingbox") { openURL(BrickLink.WebPage.orderList(received: order.kind == .received)) }
                    .help("Opens your orders on bricklink.com, where an order is marked packed or shipped")
            case .pick:
                Button("Pick", systemImage: "checklist") { openInventory(true) }
                    .help("Opens the order’s lots in pick mode, by location")
            case .invoice, .awaitPayment, nil:
                openOnBrickLink(order)
            }
        }
        ToolbarItemGroup(placement: .secondaryAction) {
            if order.kind == .placed {
                Button("Put Away Parts…", systemImage: "square.stack.3d.up") { isDistributing = true }
                    .disabled(loadedOrderID != order.id || lots.isEmpty || loadError != nil)
            }
            Button("Open as Inventory", systemImage: "tablecells") { openInventory(false) }
                .disabled(lots.isEmpty)
            if canChangeStatus(order) { statusMenu(order) }
            if step == .ship || step == .pick { openOnBrickLink(order) }
        }
    }

    private func canChangeStatus(_ order: BrickLink.Order) -> Bool {
        order.kind == .received && features.contains(.orderStatus)
    }

    /// The statuses a seller can set, checked at the current one.
    private func statusMenu(_ order: BrickLink.Order) -> some View {
        let statuses = BrickLink.Order.Status.sellerSettable
        return Menu("Status", systemImage: "flag") {
            Picker("Status", selection: Binding { order.status } set: { change(order, to: $0) }) {
                ForEach(statuses.contains(order.status) ? statuses : [order.status] + statuses, id: \.self) { status in
                    Text(status.localizedName).tag(status)
                }
            }
            .pickerStyle(.inline)
        }
        .disabled(isChangingStatus)
    }

    private func change(_ order: BrickLink.Order, to status: BrickLink.Order.Status) {
        guard status != order.status, !isChangingStatus else { return }
        isChangingStatus = true
        Task {
            defer { isChangingStatus = false }
            do {
                try await workspace.account.setStatus(status, of: order)
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func openOnBrickLink(_ order: BrickLink.Order) -> some View {
        Button("Open on BrickLink", systemImage: "safari") { openURL(BrickLink.WebPage.order(order.id)) }
    }

    // MARK: Loading

    private func load(_ order: BrickLink.Order) async {
        do {
            let downloaded = try await workspace.account.inventory(for: order).inventory.lots
            guard !Task.isCancelled else { return }
            lots = downloaded
            loadedOrderID = order.id
            loadError = nil
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }

    private func refresh() async {
        _ = try? await workspace.account.updateOrders(.id(orderID))
        if let order {
            await load(order)
            await loadFeedback(order)
        }
    }

    private func loadFeedback(_ order: BrickLink.Order) async {
        guard features.contains(.feedback), order.status.isShippedOrLater else { return }
        _ = try? await workspace.account.feedback(for: order)
    }

    private func fetchAddress(_ order: BrickLink.Order) async {
        guard !isFetchingAddress else { return }
        isFetchingAddress = true
        defer { isFetchingAddress = false }
        do {
            try await workspace.account.fetchAddress(for: order)
            addressError = nil
        } catch {
            addressError = error.localizedDescription
        }
    }
}

/// The top of an order's page: the other party, status (with the local Picked state), total,
/// shipping and the address.
private struct OrderSummarySection: View {
    let order: BrickLink.Order
    let step: BrickLink.Order.Step?
    let isPicked: Bool
    let isFetchingAddress: Bool
    let addressError: String?
    let fetchAddress: () -> Void

    private var currency: FloatingPointFormatStyle<Double>.Currency { .currency(code: order.currencyCodeOrUSD) }

    var body: some View {
        Section {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "\(flagEmoji(order.countryCode)) \(order.otherParty)")
                            .font(.title2)
                            .fontWeight(.semibold)
                        Button { Pasteboard.copy("#\(order.id)") } label: {
                            Text(verbatim: "#\(order.id)")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                                .textSelection(.disabled)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("Copy Order Number")
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy("#\(order.id)") }
                        }
                    }
                    summary.foregroundStyle(.secondary)
                    if let updated = order.lastUpdated {
                        Text("Last updated \(updated.localDate.formatted(date: .long, time: .omitted))")
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(order.grandTotal, format: currency)
                        .font(.title2)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                    HStack(spacing: 4) {
                        Text(order.status.localizedName).foregroundStyle(order.status.tint)
                        if isPicked, order.kind == .received {
                            Text(verbatim: "·").foregroundStyle(.secondary)
                            Label("Picked", systemImage: "checkmark.circle.fill")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            if let step {
                LabeledContent("Next Step") { Text(step.title) }
            }
            if !order.trackingNumbers.isEmpty {
                LabeledContent("Tracking", value: order.trackingNumbers)
            }
            address
        } footer: {
            if let addressError { Text(addressError).foregroundStyle(.red) }
        }
        .textSelection(.enabled)
    }

    private var summary: Text {
        let date = order.date.localDate.formatted(date: .long, time: .omitted)
        return order.kind == .received ? Text("Received \(date)") : Text("Placed \(date)")
    }



    @ViewBuilder
    private var address: some View {
        if let address = order.address {
            LabeledContent(order.kind == .received ? "Ship To" : "Seller") {
                Text(address).multilineTextAlignment(.trailing)
            }
            if let phone = order.phone, !phone.isEmpty {
                LabeledContent("Phone", value: phone)
            }
        } else {
            Button(action: fetchAddress) {
                HStack {
                    Label("Show Address", systemImage: "mappin.and.ellipse")
                    if isFetchingAddress {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(isFetchingAddress)
        }
    }
}

/// An order's lot as a grid cell: picture, then quantity × price and the total; a check once it's picked.
private struct OrderLotCell: View {
    let lot: BrickLink.Lot
    let isPicked: Bool
    let currencyCode: String

    var body: some View {
        VStack(spacing: 4) {
            LotPicture(item: lot.item, color: lot.color)
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    if isPicked {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.white, .green)
                            .accessibilityHidden(true)
                    }
                }
            Text("\(lot.quantity, format: .number) × \(lot.price, format: .currency(code: currencyCode))")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(lot.total, format: .currency(code: currencyCode))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .help(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
        .accessibilityElement(children: .combine)
    }
}

/// What the other party said about the member, and what the member said back (or Leave Feedback).
private struct OrderFeedbackSection: View {
    let order: BrickLink.Order
    /// `nil` until it's loaded.
    let feedback: [BrickLink.Order.Feedback]?
    let leave: () -> Void

    var body: some View {
        Section("Feedback") {
            if let feedback {
                if let theirs = feedback.first(where: { !$0.isMine }) {
                    FeedbackRow(title: Text("From \(order.otherParty)"), feedback: theirs)
                } else {
                    LabeledContent("From \(order.otherParty)") { Text("None yet").foregroundStyle(.secondary) }
                }
                if let mine = feedback.first(where: \.isMine) {
                    FeedbackRow(title: Text("From You"), feedback: mine)
                } else {
                    Button("Leave Feedback…", systemImage: "hand.thumbsup", action: leave)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }
}

private struct FeedbackRow: View {
    let title: Text
    let feedback: BrickLink.Order.Feedback

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                Label(feedback.rating.localizedName, systemImage: feedback.rating.systemImage)
                    .foregroundStyle(feedback.rating.tint)
                if !feedback.comment.isEmpty {
                    Text(feedback.comment).multilineTextAlignment(.trailing).foregroundStyle(.secondary)
                }
            }
        } label: {
            title
        }
        .textSelection(.enabled)
    }
}

/// Rates the order's other party, starting from the default feedback (Settings > Orders).
private struct LeaveFeedbackSheet: View {
    let order: BrickLink.Order
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var rating = AppSettings.defaultFeedback.rating
    @State private var comment = AppSettings.defaultFeedback.comment
    @State private var isSending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Rating", selection: $rating) {
                        ForEach(BrickLink.Order.Feedback.Rating.allCases, id: \.self) { rating in
                            Label(rating.localizedName, systemImage: rating.systemImage).tag(rating)
                        }
                    }
                    .pickerStyle(.segmented)
                    TextField("Comment", text: $comment, axis: .vertical)
                        .lineLimit(2 ... 5)
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("BrickLink shows feedback on \(order.otherParty)’s profile. It can only be left once.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Feedback for \(order.otherParty)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Leave Feedback") { send() }
                        .disabled(isSending || comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(minWidth: 380, minHeight: 240)
    }

    private func send() {
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await workspace.account.leaveFeedback(rating, comment: comment.trimmingCharacters(in: .whitespacesAndNewlines), on: order)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

extension BrickLink.Order.Feedback.Rating {
    var systemImage: String {
        switch self {
        case .praise: "hand.thumbsup.fill"
        case .neutral: "minus.circle.fill"
        case .complaint: "hand.thumbsdown.fill"
        }
    }

    var tint: Color {
        switch self {
        case .praise: .green
        case .neutral: .secondary
        case .complaint: .red
        }
    }
}

/// The totals breakdown and the order's remarks (`OrderInformationDialog`).
private struct OrderDetailsSections: View {
    let order: BrickLink.Order

    private var currency: FloatingPointFormatStyle<Double>.Currency { .currency(code: order.currencyCodeOrUSD) }

    /// "PayPal (onsite) (Paid in CAD)".
    private var payment: String? {
        guard !order.paymentMethod.isEmpty else { return nil }
        guard !order.paymentCurrencyCode.isEmpty else { return order.paymentMethod }
        return String(localized: "\(order.paymentMethod) (Paid in \(order.paymentCurrencyCode))")
    }

    /// VAT charged by the seller (or else by BrickLink), and the rounded rate it implies.
    private var vat: (amount: Double, percent: Double) {
        let amount = order.vatChargedBySeller != 0 ? order.vatChargedBySeller : order.vatCollectedByBrickLink
        let net = order.grandTotal - amount
        let percent = net == 0 ? 0 : ((order.grandTotal / net - 1) * 100).rounded()
        return (amount, percent)
    }

    var body: some View {
        Section("Totals") {
            amount("Order Total", order.subtotal, always: true)
            amount("Shipping", order.shipping)
            amount("Insurance", order.insurance)
            amount("Additional Charges", order.additionalCharge1)
            amount("Additional Charges", order.additionalCharge2)
            amount("Credit", -order.credit)
            amount("Coupon", -order.coupon)
            amount("Sales Tax (by BrickLink)", order.salesTax)
            if order.vatChargedBySeller != 0 {
                amount("Net Grand Total", order.grandTotal - vat.amount)
                amount("VAT \(vat.percent.formatted())% (by Seller)", vat.amount)
            } else {
                amount("VAT \(vat.percent.formatted())% (by BrickLink)", order.vatCollectedByBrickLink)
            }
            amount("Grand Total", order.grandTotal, always: true)
                .fontWeight(.semibold)
            if let payment {
                LabeledContent("Payment", value: payment)
            }
        }
        .textSelection(.enabled)

        if !order.remarks.isEmpty {
            Section("Remarks") { Text(order.remarks).textSelection(.enabled) }
        }
    }

    @ViewBuilder
    private func amount(_ title: LocalizedStringResource, _ value: Double, always: Bool = false) -> some View {
        if always || value != 0 {
            LabeledContent { Text(value, format: currency).monospacedDigit() } label: { Text(title) }
        }
    }
}

extension BrickLink.Order.Step {
    var title: LocalizedStringResource {
        switch self {
        case .pick: "To Pick"
        case .ship: "To Ship"
        case .invoice: "To Invoice"
        case .awaitPayment: "Waiting for Payment"
        }
    }
}

extension BrickLink.Order {
    var currencyCodeOrUSD: String { currencyCode.isEmpty ? "USD" : currencyCode }
}
