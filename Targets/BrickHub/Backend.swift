import BrickCatalog
import BrickLinkAPI
import BrickLinkAPIAccount
import BrickWorkspace
import Foundation

/// Brick Hub (MIT, App Store): our published catalog (Rebrickable data, downloaded on first launch and updated weekly), and
/// BrickLink's official API with the member's own keys (store inventory, orders and price guides; no carts or wanted lists).
/// Items the catalog lacks are fetched from BrickLink into this device's `CatalogSupplement`. "demo" signs in to an offline demo account.
enum Backend {
    /// Where the catalog (`catalog-v2.bkct.xz`) is published: BrickKit's `catalog` release (`publish-catalog.yml`).
    static let catalogURL = URL(string: "https://github.com/256Arts/BrickKit/releases/download/catalog")!

    /// The app's GitHub repository (Help menu).
    static let repositoryURL = URL(string: "https://github.com/256Arts/Brick-Hub")!
    /// Where the catalog's data comes from (Settings > Catalog), when it needs crediting.
    static let catalogCredit: LocalizedStringResource? = "Catalog data is sourced from [Rebrickable](https://rebrickable.com)."

    @MainActor
    static func workspace(library: Library = Library(), recents: RecentFiles = RecentFiles(), demo: Bool = false,
                          pickProgress: PickProgress? = nil, brickLinkFolderURL: URL? = nil) -> Workspace {
        let supplement = CatalogSupplement()
        let client = BrickLinkAPIClient(credentials: .empty)
        let service = BrickLinkAPIAccountService(client: client, supplement: supplement)
        // "demo" in the sign-in form opens the offline demo account (App Review).
        let switching = BrickLink.DemoSwitchingAccountService(service)
        let account = demo
            ? BrickLinkAccount(service: switching,
                               credentials: BrickLink.InMemoryCredentialStore(credential: BrickLink.DemoAccountService.credential),
                               orderCacheURL: nil)
            : BrickLinkAccount(service: switching)
        let catalog = CatalogStore(source: PublishedCatalogSource(baseURL: catalogURL),
                                   directory: URL.applicationSupportDirectory.appending(path: "BrickCatalog", directoryHint: .isDirectory),
                                   supplement: supplement)
        return Workspace(catalog: catalog, priceGuides: { _ in StoreAPIPriceGuideProvider(client: client) },
                         library: library, recents: recents, account: account,
                         pickProgress: pickProgress, brickLinkFolderURL: brickLinkFolderURL ?? Workspace.defaultBrickLinkFolderURL,
                         catalogGaps: { lots, catalog in await service.fillCatalogGaps(for: lots, catalog: catalog) })
    }
}
