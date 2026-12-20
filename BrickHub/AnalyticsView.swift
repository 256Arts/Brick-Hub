import BrickWorkspace
import Charts
import SwiftUI

/// Store performance from the same received orders as the fulfillment queue, without downloading lots.
struct AnalyticsView: View {
    let account: BrickLinkAccount
    @State private var period = BrickLink.StoreAnalytics.Period.month

    var body: some View {
        let updated = account.ordersUpdated(lastDays: period.rawValue)
        let report = BrickLink.StoreAnalytics(orders: account.orders.value ?? [], period: period, ending: account.orderDay)
        ScrollView {
            if report.orderCount > 0 {
                AnalyticsReport(report: report, isPartial: updated == nil)
                    .frame(maxWidth: 840)
                    .padding()
                    .frame(maxWidth: .infinity)
            }
        }
        .overlay {
            if report.orderCount == 0 {
                RemoteEmptyView(title: "No Sales in This Period", systemImage: BrickLinkSection.analytics.systemImage,
                                status: account.orders.status, hasValue: updated != nil, retry: refresh)
            }
        }
        .navigationTitle(Text(BrickLinkSection.analytics.title))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("Period", selection: $period) {
                    ForEach(BrickLink.StoreAnalytics.Period.allCases, id: \.self) { period in
                        Text("Last \(period.rawValue) Days").tag(period)
                    }
                }
                .pickerStyle(.menu)
            }
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                    .disabled(account.orders.isUpdating)
            }
        }
        .safeAreaBar(edge: .bottom) {
            RemoteStatusBar(status: account.orders.status, lastUpdated: updated)
        }
        .refreshable { await refresh() }
        .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        .task(id: period) { try? await account.refreshOrders(lastDays: period.rawValue) }
        .onReceive(NotificationCenter.default.publisher(for: .appDidBecomeActive)) { _ in
            Task { try? await account.refreshOrders(lastDays: period.rawValue) }
        }
    }

    private func refresh() async {
        try? await account.refreshOrders(lastDays: period.rawValue, force: true)
    }
}

private struct AnalyticsReport: View {
    let report: BrickLink.StoreAnalytics
    let isPartial: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(report.dates.lowerBound.localDate..<report.dates.upperBound.localDate, format: .interval.month().day().year())
                .font(.headline)
            if isPartial {
                Label("Showing downloaded orders only. This period may be incomplete.", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(report.sales) { sales in
                SalesChart(sales: sales)
            }
            if report.missingCurrencyCount > 0 {
                Text("^[\(report.missingCurrencyCount) order](inflect: true) without a currency excluded from sales amounts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            GroupBox("Overview") {
                VStack(spacing: 10) {
                    LabeledContent("Orders", value: report.orderCount, format: .number)
                    LabeledContent("Items Sold", value: report.itemCount, format: .number)
                    LabeledContent("Lots Sold", value: report.lotCount, format: .number)
                    Divider()
                    LabeledContent("Buyers", value: report.buyerCount, format: .number)
                    LabeledContent("Repeat Buyers", value: report.repeatBuyerCount, format: .number)
                }
                .monospacedDigit()
                .padding(.top, 6)
            }
            Text("Includes orders placed during this period marked Paid, Packed, Shipped, Received or Completed. Sales use item subtotals before shipping and credits. Repeat buyers placed more than one of these orders.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SalesChart: View {
    let sales: BrickLink.StoreAnalytics.Sales
    @State private var selectedDate: Date?

    private var selectedDay: BrickLink.StoreAnalytics.DailySales? {
        guard let selectedDate else { return nil }
        let day = BrickLink.Day(selectedDate)
        return sales.days.first { $0.id == day }
    }

    var body: some View {
        let currency = FloatingPointFormatStyle<Double>.Currency(code: sales.currencyCode)
        let selection = selectedDay
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(sales.subtotal, format: currency)
                    .font(.largeTitle.weight(.semibold))
                Text("^[\(sales.orderCount) order](inflect: true) · \(sales.averageOrder, format: currency) per order")
                    .foregroundStyle(.secondary)
                Chart(sales.days) { day in
                    BarMark(x: .value("Order Date", day.id.localDate, unit: .day),
                            y: .value("Item Sales", day.subtotal))
                        .foregroundStyle(.tint)
                        .opacity(selection == nil || selection?.id == day.id ? 1 : 0.4)
                        .accessibilityValue(Text(day.subtotal, format: currency))
                }
                .chartXSelection(value: $selectedDate)
                .frame(height: 200)
                if let day = selection {
                    Text("\(day.id.localDate, format: .dateTime.month().day()) · \(day.subtotal, format: currency) · ^[\(day.orderCount) order](inflect: true)")
                } else {
                    Text("Select a day to see its sales.")
                        .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .padding(.top, 6)
        } label: {
            Text("Item Sales (\(sales.currencyCode))")
        }
    }
}
