import BrickCatalog
import BrickLinkAPI
import BrickLinkAPIAccount
import BrickWorkspace
import Foundation

/// Brick Hub (MIT, App Store): our published catalog, and BrickLink's official API with the member's own keys
/// (store inventory, orders and price guides; no carts or wanted lists). "demo" signs in to an offline demo account.
enum Backend {
    /// Where the catalog (`catalog-v2.bkct.xz`) is published.
    static let catalogURL = URL(string: "https://github.com/256Arts/BrickKit/releases/latest/download")!

    /// The app's GitHub repository (Help menu).
    static let repositoryURL = URL(string: "https://github.com/256Arts/Brick-Hub")!

    @MainActor
    static func workspace(library: Library = Library(), recents: RecentFiles = RecentFiles(), demo: Bool = false,
                          pickProgress: PickProgress? = nil, brickLinkFolderURL: URL? = nil) -> Workspace {
        let client = BrickLinkAPIClient(credentials: .empty)
        let service = BrickLinkAPIAccountService(client: client)
        // "demo" in the sign-in form opens the offline demo account (App Review).
        let switching = BrickLink.DemoSwitchingAccountService(service)
        let account = demo
            ? BrickLinkAccount(service: switching,
                               credentials: BrickLink.InMemoryCredentialStore(credential: BrickLink.DemoAccountService.credential),
                               orderCacheURL: nil)
            : BrickLinkAccount(service: switching)
        let catalog = CatalogStore(source: PublishedCatalogSource(baseURL: catalogURL),
                                   directory: URL.applicationSupportDirectory.appending(path: "BrickCatalog", directoryHint: .isDirectory))
        return Workspace(catalog: catalog, priceGuides: { _ in StoreAPIPriceGuideProvider(client: client) },
                         library: library, recents: recents, account: account,
                         pickProgress: pickProgress, brickLinkFolderURL: brickLinkFolderURL ?? Workspace.defaultBrickLinkFolderURL)
    }
}
