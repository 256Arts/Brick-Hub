import BrickLinkWeb
import BrickWorkspace
import PriceHistoryKit
import SwiftUI

struct RetailDealDetail: View {
    let deal: RetailDeal
    let currency: String
    let history: [RetailPrice]
    let listed: Bool
    @Binding var isFavorite: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !listed {
                    Label("No longer listed among the top deals. Prices and ratings reflect the last offer seen.", systemImage: "clock")
                        .foregroundStyle(.secondary)
                }
                RetailOffer(deal: deal, currency: currency)
                RetailPartOut(setNumber: deal.id, price: deal.price, year: deal.year, currency: currency)
                RetailHistory(history: history, currency: currency)
                RetailCatalogLinks(setNumber: deal.id)
            }
            .id(deal.id)
            .frame(maxWidth: 680)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(deal.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle("Favorite", systemImage: isFavorite ? "heart.fill" : "heart", isOn: $isFavorite)
                    .toggleStyle(.button)
            }
        }
    }
}

private struct RetailOffer: View {
    let deal: RetailDeal
    let currency: String

    var body: some View {
        let number = deal.id.hasSuffix("-1") ? String(deal.id.dropLast(2)) : deal.id
        VStack(alignment: .leading, spacing: 12) {
            AsyncImage(url: URL(string: "https://images.brickset.com/sets/images/\(deal.id).jpg")) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else if phase.error == nil {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 300)
            .accessibilityHidden(true)

            HStack {
                Text("#\(number)")
                Text(deal.theme)
                if let year = deal.year { Text(String(year)) }
            }
            .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline) {
                Text(deal.price, format: .currency(code: currency)).font(.title.bold())
                if deal.discount > 0 {
                    Text(deal.retail, format: .currency(code: currency)).strikethrough().foregroundStyle(.secondary)
                    Text(-deal.discount, format: .percent.precision(.fractionLength(0))).bold().foregroundStyle(.red)
                }
            }
            .font(.headline)

            Link(destination: deal.url) {
                Text("Buy on Amazon").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            if let lego = URL(string: "https://www.lego.com/product/\(number)") {
                Link(destination: lego) {
                    Text("Buy on LEGO").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
    }
}

private struct RetailPartOut: View {
    let setNumber: String
    let price: Double
    let year: Int?
    let currency: String
    @Environment(Workspace.self) private var workspace
    @State private var dollars: Double?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        let rate = currency == "USD" ? 1.0 : workspace.exchangeRates.rate(from: "USD", to: currency)
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Part Out Value") {
                if let dollars {
                    if let rate {
                        Text(dollars * rate, format: .currency(code: currency))
                    } else {
                        Text(dollars, format: .currency(code: "USD").presentation(.isoCode))
                    }
                } else if failed {
                    Button("Retry") { attempt += 1 }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .font(.headline)
            if let dollars, let rate,
               let score = PartOutValue.rating(value: dollars * rate, price: price, releaseYear: year) {
                Gauge(value: min(score, 1)) {
                    Text("Deal Value")
                } currentValueLabel: {
                    Text(score, format: .percent.precision(.fractionLength(0)))
                }
                .tint(LinearGradient(colors: [.red, .yellow, .green], startPoint: .leading, endPoint: .trailing))
            }
            Link("BrickLink · Last 6 Months of Sales", destination: PartOutValue.pageURL(setNumber: setNumber))
                .font(.caption)
        }
        .task(id: attempt) {
            failed = false
            let rates = workspace.exchangeRates
            if currency != "USD" { try? await rates.refreshIfStale() }
            guard !Task.isCancelled, dollars == nil else { return }
            do {
                let value = try await PartOutValue.fetch(setNumber: setNumber)
                if !Task.isCancelled { dollars = value }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct RetailHistory: View {
    let history: [RetailPrice]
    let currency: String

    var body: some View {
        VStack(alignment: .leading) {
            Text("Price History").font(.headline)
            if history.count > 1 {
                let series = history.map { PriceHistoryPoint(date: $0.date, price: $0.price) }
                PriceHistoryChart(series: series, currencyCode: currency)
                    .frame(height: 210)
            } else {
                Text("Price history will appear after another price is recorded.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct RetailCatalogLinks: View {
    let setNumber: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let url = URL(string: "https://www.bricklink.com/v2/catalog/catalogitem.page?S=\(setNumber)") {
                Link("View on BrickLink", destination: url)
            }
            if let url = URL(string: "https://brickset.com/sets/\(setNumber)") {
                Link("View on Brickset", destination: url)
            }
            if let url = URL(string: "https://rebrickable.com/sets/\(setNumber)") {
                Link("View on Rebrickable", destination: url)
            }
        }
    }
}
