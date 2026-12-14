import BrickStoreKit
import Foundation

/// BrickStock (GPL-3: built from source or a notarized download): BrickStoreKit's backends — BrickStore's catalog
/// database and affiliate price guides, and the BrickStore access token (with carts and wanted lists).
enum Backend {
    /// The app's GitHub repository (Help menu).
    static let repositoryURL = URL(string: "https://github.com/256Arts/Brick-Hub")!
    /// Where the catalog's data comes from (Settings > Catalog), when it needs crediting.
    static let catalogCredit: LocalizedStringResource? = nil

    @MainActor
    static func workspace(library: Library = Library(), recents: RecentFiles = RecentFiles(), demo: Bool = false,
                          pickProgress: PickProgress? = nil, brickLinkFolderURL: URL? = nil) -> Workspace {
        .brickStore(library: library, recents: recents, account: .brickStore(demo: demo), pickProgress: pickProgress,
                    brickLinkFolderURL: brickLinkFolderURL ?? Workspace.brickStoreFolderURL.appending(path: "BrickLink"))
    }
}
