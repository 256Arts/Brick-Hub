# Brick Hub

A BrickLink inventory manager for iPhone, iPad and Mac, built in SwiftUI.

![Brick Hub on Mac](.github/screenshot.png)

Brick Hub reads and writes BrickStore's `.bsx` files, so it works side by side with
[BrickStore](https://github.com/rgriebl/brickstore) by Robert Griebl.

## Features

- **Inventories** for a store, a collection, a build or a purchase, autosaved to iCloud Drive
- **BrickLink account**: store inventory and orders, with your own BrickLink API keys
- **Store sync**: refreshes merge with your local edits and show conflicts instead of overwriting them
- **Orders**: a to-do queue (to pick, to ship, awaiting payment), a picking sheet sorted by location,
  optional new-order notifications, and Put Away Parts for purchases
- **Analytics**: daily sales by currency, average order value, items, lots and repeat buyers over 7, 30 or 90 days
- **Labels**: part artwork for drawers, location names, and numbered bags for a set
- **Pricing**: price guides, one suggested-pricing strategy, and bulk edits such as "+10%"
- **Catalog browser** for adding items, changing item or color, and parting out sets
- **Import and export**: `.bsx`, BrickLink XML and CSV
- **Shortcuts and Spotlight** through App Intents, plus an optional local MCP server on Mac for AI assistants

## Personal collections

Choose **New Collection** without signing into a store. Browse sets, minifigures and loose parts in the
same inventory. Each lot has one location, or **No Location**. Use **Move to Location** to move selected
lots or split off a quantity. For example, moving three of ten bricks to a drawer leaves seven in the
original location. The move is one undo step. **Locations** shows the list or shelves and can print labels.

**Import Collection** previews Rebrickable Set List and Part List CSVs and Brickset owned sets and
minifigures. Use one export per list or explicitly choose a grouping column. Locations are optional and
never inferred from list names. Check the warnings before importing: a parts export can include the
contents of intact sets. Brickset's loose minifigure count takes precedence over its overall count.
Unmatched items retain their source IDs in `.bsx`; use **Change Item** to correct them. Matching uses
offline [Rebrickable data](https://rebrickable.com/downloads/) and the app's active catalog.

The optional [Brick Owl](https://www.brickowl.com/api_docs) connection reads your personal collection
with a dedicated key stored in this device's Keychain. Map the returned fields and save selected rows
as an independent collection. Refresh never updates local copies. Disconnect removes the key, not the
copies. The API's successful response shape hasn't been verified with a live account; unsupported
responses cannot be imported.

In a Build, **Check Against Collection** lists what to pick by location and what's still missing after
`Have`. It doesn't reserve stock, modify either inventory or count the contents of intact sets.

## Two apps, one codebase

| | **Brick Hub** | **BrickStock** |
|---|---|---|
| License | MIT | GPL-3 |
| Distribution | App Store (planned) | [Mac download](https://github.com/256Arts/Brick-Hub/releases), or build it yourself |
| Catalog | Our published catalog ([BrickKit](https://github.com/256Arts/BrickKit)) | BrickStore's catalog database |
| BrickLink sign-in | Your own BrickLink API keys | BrickStore access token |
| Carts and wanted lists | — | ✓ |

Both are built from the same sources in `BrickHub/`. Both use
[BrickKit](https://github.com/256Arts/BrickKit) and [PriceHistoryKit](https://github.com/256Arts/PriceHistoryKit).
Only `BrickStock` links [BrickStoreKit](https://github.com/256Arts/BrickStoreKit), the GPL-3 layer derived from
BrickStore. Each target's backend is set up in `Targets/<target>/Backend.swift`.

## Building

Requires Xcode 27 (iOS, iPadOS and macOS 27). Open `BrickHub.xcodeproj` and pick the `BrickHub` or `BrickStock` scheme.
Packages resolve from GitHub. To work on BrickKit or BrickStoreKit at the same time, clone them next to this repo
and drag their folders into the project: local packages override the remote ones.

The `Screenshots` scheme runs the UI tests that generate App Store screenshots.

Signing to your own team requires changing the bundle identifiers and iCloud container.

## Contributing

Issues and pull requests are welcome. Agent and contributor notes on the app's structure are in
[AGENTS.md](AGENTS.md); non-UI changes belong in BrickKit.

## License

The app's code is MIT; see [LICENSE](LICENSE). The BrickStock build links BrickStoreKit, which is derived from
BrickStore, © 2004–2026 Robert Griebl, so the combined BrickStock build is distributed under the
[GNU GPL v3](Targets/BrickStock/COPYING-GPL-3.0.txt).

All data from [bricklink.com](https://www.bricklink.com) is owned by BrickLink. BrickLink and LEGO are
trademarks of the LEGO Group, which does not sponsor, authorize or endorse this software.
