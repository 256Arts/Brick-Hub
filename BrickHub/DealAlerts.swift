import BrickLinkWeb
import Observation
import UserNotifications

@MainActor @Observable
final class DealAlerts {
    static let shared = DealAlerts()
    static let key = "favoriteDealNotifications"
    static var enabled: Bool { !ScreenshotMode.isActive && UserDefaults.standard.bool(forKey: key) }
    private var stores: [String: RetailDealStore] = [:]
    private(set) var store: RetailDealStore
    var country: String {
        get { store.country }
        set {
            store = stores[newValue] ?? RetailDealStore(country: newValue)
            stores[store.country] = store
            UserDefaults.standard.set(store.country, forKey: "dealCountry")
        }
    }

    private init() {
        let code = UserDefaults.standard.string(forKey: "dealCountry") ?? Locale.current.region?.identifier ?? "US"
        store = RetailDealStore(country: code)
        stores[store.country] = store
    }

    static func check() async {
        guard enabled, !shared.store.favorites.isEmpty else { return }
        await refresh(shared.store)
    }

    static func refresh(_ store: RetailDealStore, force: Bool = false) async {
        await store.refresh(force: force) { improved in
            guard enabled, store === shared.store else { return }
            for deal in improved {
                let content = UNMutableNotificationContent()
                content.title = String(localized: "Better Deal: \(deal.name)")
                let price = deal.price.formatted(.currency(code: store.currency))
                let discount = deal.discount.formatted(.percent.precision(.fractionLength(0)))
                content.body = String(localized: "\(price) · \(discount) off retail")
                content.sound = .default
                content.threadIdentifier = "deals"
                content.userInfo = ["dealID": deal.id, "country": store.country]
                let request = UNNotificationRequest(identifier: "deal.\(store.country).\(deal.id)", content: content, trigger: nil)
                try? await UNUserNotificationCenter.current().add(request)
            }
        }
    }
}
