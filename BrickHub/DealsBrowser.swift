import BrickLinkWeb
import BrickWorkspace
import ImageIO
import SwiftUI

struct DealsBrowser: View {
    var body: some View {
        let store = DealAlerts.shared.store
        MarketDeals(store: store).id(store.country)
    }
}

private struct MarketDeals: View {
    @Bindable var store: RetailDealStore
    @State private var path: [String] = []
    @State private var search = ""
    @State private var favoritesOnly = false
    @State private var theme = ""
    @State private var minimum = 0
    @Environment(\.scenePhase) private var phase

    private var filtered: [RetailDeal] {
        store.offers.filter { deal in
            (favoritesOnly ? store.favorites.contains(deal.id) : store.isListed(deal.id)) &&
            (theme.isEmpty || deal.theme == theme) &&
            deal.discount >= Double(minimum) / 100 - 0.000001 &&
            (search.isEmpty || deal.name.localizedStandardContains(search) || deal.id.contains(search) || deal.theme.localizedStandardContains(search))
        }
    }

    var body: some View {
        let deals = filtered
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(deals) { deal in
                        NavigationLink(value: deal.id) {
                            DealRow(deal: deal, currency: store.currency, favorite: store.favorites.contains(deal.id), listed: store.isListed(deal.id))
                        }
                        .contextMenu {
                            Toggle("Favorite", systemImage: "heart", isOn: $store[favorite: deal.id])
                        }
                    }
                } header: {
                    HStack {
                        Text("Brickset · \(store.country) · \(store.currency)")
                        Spacer()
                        if store.refreshing { ProgressView().controlSize(.small) }
                        else if let date = store.updated { Text(date, format: .relative(presentation: .named)) }
                    }
                }
            }
            .overlay {
                if deals.isEmpty && !store.refreshing {
                    if !search.isEmpty { ContentUnavailableView.search(text: search) }
                    else if favoritesOnly && store.favorites.isEmpty {
                        ContentUnavailableView("No Favorites", systemImage: "heart", description: Text("Open a set and tap the heart to follow its price in this region."))
                    } else if store.error == nil {
                        ContentUnavailableView("No Matching Deals", systemImage: "tag", description: Text("Try a different filter or region."))
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if let error = store.error {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle").font(.callout).padding()
                }
            }
            .navigationTitle(favoritesOnly ? "Favorites" : "Deals")
            .searchable(text: $search, prompt: "Set name, number or theme")
            .refreshable { await DealAlerts.refresh(store, force: true) }
            .toolbar {
                Toggle("Favorites", systemImage: "heart", isOn: $favoritesOnly)
                Menu("Filters", systemImage: "line.3.horizontal.decrease") {
                    Picker("Theme", selection: $theme) {
                        Text("All Themes").tag("")
                        ForEach(store.themes, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Minimum Discount", selection: $minimum) {
                        Text("Any Discount").tag(0)
                        ForEach([10, 20, 30, 40, 50], id: \.self) { value in
                            Text(Double(value) / 100, format: .percent).tag(value)
                        }
                    }
                    DealPreferences()
                }
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await DealAlerts.refresh(store, force: true) }
                }.disabled(store.refreshing)
            }
            .navigationDestination(for: String.self) { id in
                if let deal = store.deal(id) {
                    RetailDealDetail(deal: deal, currency: store.currency, history: store.history(id), listed: store.isListed(id), isFavorite: $store[favorite: id])
                }
            }
        }
        .task(id: phase) { if phase == .active { await DealAlerts.refresh(store) } }
        .onChange(of: NotificationRouter.shared.dealID, initial: true) { openNotification() }
        .onChange(of: store.updated) { openNotification() }
    }

    private func openNotification() {
        guard let id = NotificationRouter.shared.dealID, store === DealAlerts.shared.store, store.deal(id) != nil else { return }
        path = [id]
        NotificationRouter.shared.dealID = nil
    }
}

private struct DealPreferences: View {
    @Bindable private var alerts = DealAlerts.shared
    @AppStorage(DealAlerts.key) private var notify = false
    @State private var denied = false

    var body: some View {
        Picker("Region", selection: $alerts.country) {
            ForEach(BricksetDeals.currencies.keys.sorted(), id: \.self) { code in
                Text(Locale.current.localizedString(forRegionCode: code) ?? code).tag(code)
            }
        }
        Toggle("Favorite Price Alerts", systemImage: "bell", isOn: $notify)
            .onChange(of: notify) {
                Task {
                    if notify, !(await OrderAlerts.requestAuthorization()) {
                        notify = false
                        denied = true
                    }
                    #if !os(macOS)
                    OrderAlerts.scheduleBackgroundRefresh()
                    #endif
                }
            }
            .alert("Enable Notifications in System Settings", isPresented: $denied) {}
    }
}

private struct DealRow: View {
    let deal: RetailDeal
    let currency: String
    let favorite: Bool
    let listed: Bool

    var body: some View {
        HStack(spacing: 12) {
            DealPicture(setNumber: deal.id, thumbnail: true)
                .frame(width: 62, height: 54)
            VStack(alignment: .leading) {
                Text(deal.name).font(.headline).lineLimit(2)
                Text("\(deal.id) · \(deal.theme)").font(.caption).foregroundStyle(.secondary)
            }
            if favorite { Image(systemName: "heart.fill").foregroundStyle(.pink).accessibilityLabel("Favorite") }
            Spacer(minLength: 0)
            VStack(alignment: .trailing) {
                Text(deal.price, format: .currency(code: currency)).bold()
                if listed {
                    Text("\(deal.discount, format: .percent.precision(.fractionLength(0))) off").foregroundStyle(.green)
                } else { Text("Last Seen").foregroundStyle(.secondary) }
            }.monospacedDigit().fixedSize()
        }
    }
}

struct DealPicture: View {
    let setNumber: String
    let thumbnail: Bool
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        let url = URL(string: "https://images.brickset.com/sets/\(thumbnail ? "small" : "images")/\(setNumber).jpg")
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else if thumbnail || failed {
                Image(systemName: "shippingbox").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            failed = false
            guard let url else { failed = true; return }
            let result = await Self.load(url)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }

    @concurrent private static func load(_ url: URL) async -> CGImage? {
        guard let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return BrickLink.Picture.removingWhiteBackground(from: original) ?? original
    }
}
