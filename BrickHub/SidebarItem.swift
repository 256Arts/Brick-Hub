import BrickWorkspace
import SwiftUI

/// The BrickLink account sources in the sidebar.
nonisolated enum BrickLinkSection: String, CaseIterable, Identifiable, Hashable {
    case storeInventory
    case locations
    case orders
    case analytics
    case wantedLists
    case carts
    case placedOrders

    /// Sections under “My BrickLink Store”.
    static let store: [BrickLinkSection] = [.storeInventory, .locations, .orders, .analytics]
    /// Sections for buying.
    static let buying: [BrickLinkSection] = [.wantedLists, .carts, .placedOrders]

    /// What the account service must support for this section (Brick Hub's has no carts or wanted lists).
    var requiredFeature: BrickLink.AccountFeatures {
        switch self {
        case .storeInventory, .locations: .storeInventory
        case .orders, .analytics: .receivedOrders
        case .placedOrders: .placedOrders
        case .wantedLists: .wantedLists
        case .carts: .carts
        }
    }

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .storeInventory: "Store Inventory"
        case .locations: "Locations"
        case .orders: "Orders Received"
        case .analytics: "Sales"
        case .placedOrders: "Orders Placed"
        case .wantedLists: "Wanted Lists"
        case .carts: "Carts"
        }
    }

    var systemImage: String {
        switch self {
        case .storeInventory: "storefront"
        case .locations: "tray.2"
        case .orders: "shippingbox"
        case .analytics: "chart.bar.xaxis"
        case .placedOrders: "bag"
        case .wantedLists: "heart"
        case .carts: "cart"
        }
    }
}

/// What the main window's sidebar can select. String-representable for `@SceneStorage`.
nonisolated enum SidebarItem: Hashable {
    case deals, scale
    case brickLink(BrickLinkSection)
    case inventory(InventoryID)
    case collectionLocations(InventoryID)
}

extension SidebarItem {
    /// The sections that list orders, carts, wanted lists or store locations in their own column, between the
    /// sidebar and the selected one.
    var listSection: BrickLinkSection? {
        switch self {
        case let .brickLink(section) where section != .storeInventory && section != .analytics: section
        default: nil
        }
    }
}

nonisolated extension SidebarItem: RawRepresentable {
    init?(rawValue: String) {
        guard let colon = rawValue.firstIndex(of: ":") else { return nil }
        let kind = rawValue[..<colon], value = String(rawValue[rawValue.index(after: colon)...])
        switch kind {
        case "tool" where value == "deals": self = .deals
        case "tool" where value == "scale": self = .scale
        case "bricklink": guard let section = BrickLinkSection(rawValue: value) else { return nil }; self = .brickLink(section)
        case "library": self = .inventory(.library(value))
        case "recent": guard let uuid = UUID(uuidString: value) else { return nil }; self = .inventory(.recent(uuid))
        case "collection-locations":
            guard value.hasPrefix("library:") || value.hasPrefix("recent:"),
                  case let .inventory(id)? = SidebarItem(rawValue: value) else { return nil }
            self = .collectionLocations(id)
        case "source":
            guard let source = try? JSONDecoder().decode(BrickLink.Source.self, from: Data(value.utf8)) else { return nil }
            self = .inventory(.brickLink(source))
        default: return nil
        }
    }

    var rawValue: String {
        switch self {
        case .deals: "tool:deals"
        case .scale: "tool:scale"
        case let .brickLink(section): "bricklink:\(section.rawValue)"
        case let .collectionLocations(id): "collection-locations:\(SidebarItem.inventory(id).rawValue)"
        case let .inventory(.library(fileName)): "library:\(fileName)"
        case let .inventory(.recent(uuid)): "recent:\(uuid.uuidString)"
        case let .inventory(.brickLink(source)): "source:" + String(decoding: (try? JSONEncoder().encode(source)) ?? Data(), as: UTF8.self)
        }
    }
}
