import BrickWorkspace
import Observation
import UserNotifications
#if !os(macOS)
import BackgroundTasks
#endif

/// New-order awareness, opt-in (Settings > Orders > Notifications): received orders are checked every
/// 15 minutes while the app runs (Mac and iOS alike) and by a background app refresh task on iOS. New
/// ones post a notification; the app icon's badge counts the orders to pick, ship or invoice.
@MainActor
enum OrderAlerts {
    /// Listed under `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
    static let refreshTaskID = "\(Bundle.main.bundleIdentifier ?? "com.256arts.brickhub").refreshOrders"
    static let interval: TimeInterval = 15 * 60

    static var isEnabled: Bool {
        !ScreenshotMode.isActive && UserDefaults.standard.bool(forKey: AppSettings.newOrderNotifications)
    }

    /// Asks to show notifications and badge the icon; `false` if the user declined.
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Sets up notification taps and the periodic check (from `App.init`).
    static func start(_ workspace: Workspace) {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                await check(workspace)
                await DealAlerts.check()
            }
        }
    }

    /// Applies the Settings toggle.
    static func settingsChanged(_ workspace: Workspace) {
        updateBadge(count: workspace.actionableOrderCount)
        #if !os(macOS)
        scheduleBackgroundRefresh()
        #endif
        if isEnabled { Task { await check(workspace) } }
    }

    /// Downloads recent orders (far enough back to cover every order still to do) and announces the
    /// received ones that are new. Skipped when the orders were downloaded in the last few minutes:
    /// then they were just on screen.
    static func check(_ workspace: Workspace) async {
        guard isEnabled else { return }
        await workspace.start()
        let account = workspace.account
        guard account.isSignedIn, !account.isDemo,
              account.orders.lastUpdated.map({ $0.timeIntervalSinceNow < -5 * 60 }) ?? true else { return }
        do {
            let new = try await account.updateOrdersReportingNew(lastDays: workspace.fulfillmentRefreshDays(minimumDays: 7))
            for order in new where workspace.step(for: order) != nil { await notify(order) }
        } catch {
            // Offline or signed out: the next check tries again.
        }
        updateBadge(count: workspace.actionableOrderCount)
    }

    /// The app icon's badge: orders to pick, ship or invoice (none while the setting is off).
    static func updateBadge(count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(isEnabled ? count : 0)
    }

    private static func notify(_ order: BrickLink.Order) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "New Order from \(order.otherParty)")
        let total = order.grandTotal.formatted(.currency(code: order.currencyCodeOrUSD))
        content.body = String(AttributedString(localized: "Order #\(order.id) · ^[\(order.lotCount) lot](inflect: true) · \(total)").characters)
        content.sound = .default
        content.threadIdentifier = "orders"
        content.userInfo = ["orderID": order.id]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "order.\(order.id)", content: content, trigger: nil))
    }

    #if !os(macOS)
    /// Asks for the next background refresh (or cancels it when the setting is off).
    static func scheduleBackgroundRefresh() {
        guard isEnabled || DealAlerts.enabled else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshTaskID) }
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = .now.addingTimeInterval(isEnabled ? interval : 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// The background app refresh task: schedules the next one, then checks.
    static func backgroundRefresh(_ workspace: Workspace) async {
        scheduleBackgroundRefresh()
        async let orders: Void = check(workspace)
        await DealAlerts.check()
        await orders
    }
    #endif
}

/// Where a tapped new-order notification asks to go; the first main window to see it shows Orders.
@MainActor @Observable
final class NotificationRouter {
    static let shared = NotificationRouter()
    var showsOrders = false
    var dealID: String?
}

nonisolated private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let id = info["dealID"] as? String
        let country = info["country"] as? String
        await MainActor.run {
            if let id, let country {
                DealAlerts.shared.country = country
                NotificationRouter.shared.dealID = id
            } else {
                NotificationRouter.shared.showsOrders = true
            }
        }
    }
}
