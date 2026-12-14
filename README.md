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
  and optional new-order notifications
- **Pricing**: price guides, one suggested-pricing strategy, and bulk edits such as "+10%"
- **Catalog browser** for adding items, changing item or color, and parting out sets
- **Import and export**: `.bsx`, BrickLink XML and CSV
- **Shortcuts and Spotlight** through App Intents, plus an optional local MCP server on Mac for AI assistants

## Two apps, one codebase

| | **Brick Hub** | **BrickStock** |
|---|---|---|
| License | MIT | GPL-3 |
| Get it | App Store | Notarized Mac download, or build it yourself |
| Catalog | Our published catalog ([BrickKit](https://github.com/256Arts/BrickKit)) | BrickStore's catalog database |
| BrickLink sign-in | Your own BrickLink API keys | BrickStore access token |
| Carts and wanted lists | — | ✓ |

Both are built from the same sources in `BrickHub/`. The `BrickHub` target links only the MIT
[BrickKit](https://github.com/256Arts/BrickKit) packages. The `BrickStock` target also links
[BrickStoreKit](https://github.com/256Arts/BrickStoreKit), the GPL-3 layer derived from BrickStore, so
BrickStock builds are distributed under the GPL v3. Each target's backend is set up in `Targets/<target>/Backend.swift`.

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
BrickStore, © 2004–2026 Robert Griebl, and licensed under the [GNU GPL v3](https://www.gnu.org/licenses/gpl-3.0.html),
so BrickStock as a whole is distributed under the GPL v3.

All data from [bricklink.com](https://www.bricklink.com) is owned by BrickLink. BrickLink and LEGO are
trademarks of the LEGO Group, which does not sponsor, authorize or endorse this software.
