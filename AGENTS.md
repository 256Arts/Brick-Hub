# Brick Hub

Multiplatform SwiftUI app (iOS, iPadOS, macOS, visionOS 27; BrickStock has no visionOS), MIT. One source folder (`BrickHub/`), two app targets:
- **BrickHub** (`com.256arts.brickhub`, App Store, MIT): uses **BrickKit** (`../BrickKit`) — `BrickWorkspace`
  (workspace, documents, account over any `AccountService`, actions, App Intents, MCP), `BrickCatalog` (published catalog),
  `BrickLinkAPIAccount` (official API, member's own keys; no carts/wanted lists).
- **BrickStock** (`com.256arts.brickstock`, GPL-3, notarized download): also links **BrickStoreKit** (`../BrickStoreKit`,
  GPL: BrickStore's catalog DB, affiliate price guides, BrickStore-token account incl. carts/wanted lists).
Per-target code is only `Targets/<target>/Backend.swift` (`Backend.workspace(...)`); shared code imports `BrickWorkspace`,
never BrickStoreKit. Gate features on `workspace.account.features`, not on the target. Non-UI code goes in BrickKit.

BrickStock releases: `Scripts/release-brickstock.rs` (usage in its header) builds and notarizes the download from its own
source archive; upload both plus `SHA256SUMS`.
Third-party code or data goes in each shipping target's `Credits.rtf` (`Targets/<target>/`; Mac About panel). Brick Hub repeats it, with link
addresses spelled out, in `Settings.bundle/Acknowledgements.plist` (iOS Settings app); `AcknowledgementsTests` checks they match.

**Clean room:** this repo and BrickKit are MIT — never copy or translate code from `../BrickStore` (rgriebl/brickstore, GPL-3)
or BrickStoreKit; port features from behaviour only. This repo is public: no secrets, account data or personal paths in commits.

## Design

- `WindowGroup` + `NavigationSplitView`, not `DocumentGroup`: most inventories come from the
  BrickLink account (store inventory, orders, wanted lists, carts). Local inventories are `.bsx`
  files in the app's iCloud Documents folder, listed in the sidebar. Each open inventory owns an `UndoManager`.
- Mac: `WindowGroup(for: InventoryID.self)` opens an inventory in its own window; the MCP server
  (`MCPService` from BrickWorkspace) runs only in the Mac app (`#if os(macOS)`): owned by `BrickHubApp`, off by default,
  Settings > Assistants (`MCPSettingsView`) sets enabled/port/permissions, `AppSettings.applyMCPSettings` applies them.
  Sandbox: `ENABLE_INCOMING_NETWORK_CONNECTIONS` (network.server).
- No document-era vocabulary: inventories autosave (no Save; a failed save is a quiet status-bar state). File menu =
  Open… / Duplicate / Export…. One Open (`WindowModel.open`, also `onOpenURL` and drops on the window) takes
  `BrickLink.ImportFormat`s: `.bsx` opens in place — outside the library it's a security-scoped `RecentFiles` entry
  listed in the sidebar's Library with an external marker (Remove from Library; no Open Recent) — BrickLink XML becomes a
  library inventory, CSV/TSV goes through `ImportTool` first. Importing into an inventory = drop/paste onto its lots
  (`lotImportDestination`). Duplicate (`Workspace.duplicate`, "Name copy"; "Duplicate to Parts Lists" for BrickLink sources)
  continues with the copy; Export… = `fileExporter` of `ExportFile` (.bsx / BrickLink XML / CSV).
- Undo: Edit > Undo/Redo (`AppCommands`) target the focused `InventoryDocument`'s UndoManager, not the window's.
  Window-level panels and selection live in `WindowModel`, exposed to commands via `focusedSceneValue`.
- Lots: `InventoryViewModel` (per shown inventory) caches filtered/sorted rows keyed on `InventoryDocument.revision`; `LotsView`
  shows them per `LotViewMode` (toolbar View menu / Mac View ⌘1–3, `AppSettings.lotViewMode`): Table = `LotTable` (regular) or
  `LotList` (compact), Rows/Cards = `LotGrid` of `LotCard`s (click selects, double-click edits); they share cells (`LotCells.swift`,
  commit-on-submit), context menu (`LotMenuItems`) and `LotEditor`. Pick mode (`model.isPicking`, any inventory): lots lead with
  picked count + check (table: Picked column, no selection), the grid groups by `PickList.plan`, `PickBar` replaces the status bar;
  progress in `workspace.pickProgress` under `model.pickID` by `LotRow.index`.
  Filtering = scope bar (`BrickLink.LotScope`: All/Changed/Needs Attention/Excluded, counts, empty ones hidden, opens on All)
  + plain search over `Filter.textFields`; field filters are tokens (suggestions, "Filter by This Color"). `field:value` still parses.
  `BrickLink.Status` (BSX) has no picker: Exclude/Extra are toggles (`statusToggle`), excluded rows dimmed, no Exclude on the
  BrickLink store; the `.status` column is the unnamed `LotIndicator` (conflict > not in catalog > changed), tags via `LotTags`.
- Purpose (`BrickLink.InventoryPurpose`: Store/Collection/Build/Purchase, `InventoryPurpose.swift`) only changes defaults:
  per-purpose `LotTable` column layout (Store keeps the old `lotTableColumns` key), `LotEditor` sections + More Fields,
  `PurposeActions` in the toolbar, `PurposeStatisticsText`. Changed from the title menu (local inventories only; BrickLink
  sources take theirs from the source). Build/Purchase use `Lot.have` (Have/Need, Received).
- Pricing (`Pricing.swift`): one `BrickLink.PricingStrategy` (`@AppStorage(AppSettings.pricingStrategy)`, Settings > Pricing)
  drives Add Items' suggested price (empty Price field = suggestion) and Apply Suggested Prices
  (⇧⌘G). Its `Rounding` patterns use the inventory currency's minor unit and fall back to it past a 10% change.
- Lot inspector (`InspectorView`, laid out like Brick Deals): picture, a sideways-scrolling stats row (`ItemStats`: sold in 6 months,
  new/used lots for sale from the price guide, then catalog details), and `PriceHistoryChart` of monthly average sales. BrickLink has
  no API for monthly sales: `SalesHistoryStore` (BrickKit's BrickLinkWeb, linked by the app) reads catalogPG.asp in a hidden `WebPage`
  (bot challenge), converts to USD, caches a day. Forecast = PriceHistoryKit (`.lego` with a set's release / an item's discontinued date, else `.replay`).
  An end year equal to the catalog's year = still produced (`Item.isInProduction`, shown "1999+"). Scraping is for this graph only;
  pricing (suggested prices, listings) stays on the price guide API.
- Global sales (`SaleRule.swift`, `SaleRules.key`, Settings > Pricing): an ordered list of percent + optional item type/category/condition/color filters, first match wins; lots added via Add Items and Part Out get it automatically; Apply Sale Prices applies it to existing lots. Don't make a Codable type's `RawRepresentable` encode itself (infinite recursion): encode the plain payload.
- Create Listing… (More menu / File / lot context menu → `MarketplaceListingSheet`; app-only `MarketplaceListing.swift`):
  marketplace ads. Sets: one listing each, or combined; minifigures: combined. Combined listings can split by theme (category's
  top level; themes under a minimum count share an "Assorted Themes" listing), ≤20 per square `ListingImage`, numbered as in
  the description, bundle discount tiers. `ListingPricing`: the pricing strategy's price guide value (or the lot's price for
  commented/no-data lots) in the system currency + listing Adjust By/Minimum, round whole numbers, no currency shown.
- Bulk edits: field changes are direct — cells and the inspector's multi-selection fields (`SelectionFields`, mixed =
  "Multiple") take values or relative entries (`BrickLink.NumericOperation(entry:)`: "+10%", "×2" → `InventoryEdit.modify`). Edits with
  options (`EditTools.swift`: Consolidate, Suggested Prices, Apply Sale Prices, Tier Prices, Spread Cost, Currency) open a
  `ToolPanel` in the inspector (not a sheet: it'd hide the preview; not a popover: menus give it no anchor; Consolidate/Spread Cost need 2+ lots); its preview's `proposedLots`/`removedLots` → `InventoryViewModel.proposal` → `shownRows`,
  tinted in place until Apply. They're Edit-menu / context / More-menu items — no Tools menu. Consolidate > As I Go… =
  `ConsolidationWalkView` sheet: merges same-place/same-comments lots on open (`ConsolidationPlan.freeMerges`), then
  move cards (opposite-condition drawers first, then fullest), routes chained A→H→T; a card's Missing Parts removes instead of moving.
- Catalog browser (`ItemBrowser` + `ItemBrowserModel`, `ColorChooser`): shared by Add Items (`AddItemsView`) and Change
  Item/Color (`CatalogSheet.swift`, routed via `InventoryViewModel.catalogTask`). Search runs over `Workspace.catalogIndex()`
  off-main; the search field keeps focus while ↑/↓ move the selection. Layout adapts to the sheet's width, not the platform.
  `PartOutView` (items with an inventory): Add Items' Add Parts… adds the parts; the lots' Part Out… (`catalogTask`) replaces them.
- BrickLink: sidebar section shows a sign-in prompt until signed in (`SignInView` renders the service's `SignInForm`; `AccountSettingsView` = Mac Settings
  scene / iOS sidebar sheet). Store Inventory = `InventoryDetail(.brickLink(.store))`. Orders, Carts and
  Wanted Lists are list columns (`SidebarItem.listSection`): signed in, they make the window three columns (`ContentView.splitView`:
  sidebar | `OrdersView`/`CartsView`/`WantedListsView` (Sort menu) | `SourceDetail` of `WindowModel.selectedSource` — an order's
  `OrderView`, a cart's/list's lots; `compactColumn` drives the collapsed stack). Locations (under Store Inventory) is one too:
  `LocationsView` (`StoreLocation`: lots + quantity + condition (or Mixed) + 1–8 biggest-lot picture previews per remarks location, scaled by lot count (log scale, centered on 5), "" = No Location; Rename = `Lot.renameLocation` over its lots, one undo step; store lots drag onto a row as `LotReference` → `Lot.moveLocation` out of the view's location) | the store's `InventoryView` fixed to
  `WindowModel.selectedLocation` (`InventoryViewModel.location`, not a token); location filters/tokens also take "" (`location:""`). `brickLinkInventory(_:model:)` adds upload (`UploadSheet`: change summary → pasteboard XML for
  mass update + mass upload, in batches of 1,000 unless turned off (`Upload.batches`), browser → on return `Workspace.syncStore()` re-downloads and clears what BrickLink has; no honor system),
  changed-lots review, Duplicate to Library. Refresh (⌘R = `FocusedValues.refreshAction`, pull-to-refresh, on open/foreground when
  >15 min old) = `Workspace.refresh`: the store three-way merges (never discards; result + conflicts in the status bar via
  `RefreshStatusView`, conflicts in the inspector via `ConflictSection`); read-only sources are replaced, saved to Library first if edited.
- Orders Received opens on To Do (`OrdersView`, `Workspace.fulfillmentQueue()`: To Pick → To Ship → To Invoice (Pending/Updated/Processing) → Waiting for Payment (Ready = invoice sent),
  oldest first; refreshes reach back to the oldest queued order); All Orders = a list (Sort and Filter menu). The selected order shows `OrderView`
  (one page: summary + lots + payment/totals; next step = primary toolbar action; Open as Inventory pushes the lot table).
  The page only shows picked state; its Pick button pushes the order's lots in pick mode (by location; remarks split by
  `AppSettings.tagSeparator` (Settings; also Consolidate's Combine joiner; default ", ") are a lot's locations (`Lot.locations(separator:)`; `moveLocation` replaces the source in place, `renameLocation` merges duplicates), `PickList.plan` picks it at a stop already on the route, card says "Also in"); `workspace.pickProgress` (iCloud KVS, per order ID) — all picked = "Picked" (local).
  Statuses are set through the account (`.orderStatus`): To Ship's primary action = Mark as Shipped, the toolbar's Status menu sets any
  seller status; invoices are still sent on bricklink.com. Shipped-or-later orders show `OrderFeedbackSection` (`.feedback`; Leave Feedback…
  sheet). Settings > Orders: notifications + feedback for buyers (`AppSettings.feedback*`, default rating/comment; automatic trigger →
  `account.automaticFeedback` via `AppSettings.applyFeedbackSettings`, only orders changed since it was turned on).
  `OrderAlerts` (opt-in, Settings > Orders): 15-min check while running + `BGAppRefreshTask` on iOS → notification for
  new received orders; icon badge = orders to pick, ship or invoice (same as the sidebar badge).
- Locations can switch from Split View to Shelves (`ShelfView`), a detail stack pushing `LocationDetail` by exact remarks name.
  `BrickLink.ShelfLayout` parses each name and wraps nested grids per segment; the lot Location filter and Show on Shelves
  picker use the same segment hierarchy without changing the underlying names. Sorting applies only to Split View.
- Sales (`AnalyticsView`, `.receivedOrders`) is a sidebar detail, not a list column. `BrickLink.StoreAnalytics`
  groups paid-through-completed item subtotals by seller currency and day. Sales and Orders use
  `BrickLinkAccount.refreshOrders(lastDays:force:)` to check full date coverage before skipping a download.
- Orders Placed > Put Away Parts… (`OrderDistributionSheet`) applies `BuildDistribution` to local Have counts.
- `PrintPDF` renders inventory pages and numbered bag labels for `PDFPrinter`. Print Bag Labels… (`catalogTask`)
  is available only in a single set lot’s context menu. Location Labels print names only, on sheets or tape.
- Icons: SF Symbols only. Standard actions (undo, copy, save, print, zoom…) get system commands and
  their built-in symbols — don't hand-pick icons for them. Country flags are emoji.
- App Intents: intents/entities come from BrickWorkspace (`BrickWorkspaceAppIntents`); `AppIntents.swift` here holds the
  package include + `BrickHubShortcuts`. `workspace.registerForAppIntents()` runs in `App.init`; `ContentView` shows
  `workspace.requestedInventory` (OpenIntent/Spotlight) and refreshes Spotlight + shortcut parameters when the library changes.
  `InventoryDetail`/`OrderView` annotate their `InventoryEntity`/`OrderEntity` (`.appEntityIdentifier`, Siri's "this"),
  checked by `OnScreenEntityUITests` (AppIntentsTesting; UI tests run from the Screenshots scheme).
- One code path across platforms; ask before forking per platform.
- visionOS: `VisionSupport.swift` declares stand-ins for SwiftUI API it lacks (`inspector` = trailing ornament, `ToolbarSpacer`,
  `navigationSubtitle`, `copyable`/`pasteDestination` do nothing) so call sites stay shared; bars use `adaptiveBar`, not `safeAreaBar`.
  Use `#if !os(macOS)` for iOS + visionOS. Icon: `App.solidimagestack`. Keep the default window at 1280 wide: from 1440, trailing toolbar
  items drop out of the accessibility tree.
- Part pictures: `LotPicture` defaults to BrickLink; Settings > Catalog can prefer `PartArt` (offline LDraw projections
  tinted with the lot color, exact part IDs only). Drawer Labels use the same artwork in 1-bit or grayscale, text if missing.
  `Scripts/generate-part-art.py` builds `BrickHub/PartArt.bin` offline; no model files or 3D renderer in the app.
- Out of scope: in-app LDraw 3D rendering, the part scanner, user scripts.
