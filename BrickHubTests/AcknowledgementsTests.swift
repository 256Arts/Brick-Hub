import Foundation
import Testing

/// The notices exist twice: `Credits.rtf` (the Mac's About panel) and `Settings.bundle` (the Settings app elsewhere).
struct AcknowledgementsTests {
    @Test func settingsBundleMatchesCredits() throws {
        let rtf = try #require(Bundle.main.url(forResource: "Credits", withExtension: "rtf"))
        let credits = try NSAttributedString(url: rtf, options: [:], documentAttributes: nil).string

        let settings = try #require(Bundle.main.url(forResource: "Settings", withExtension: "bundle"))
        let data = try Data(contentsOf: settings.appending(path: "Acknowledgements.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let specifiers = try #require(plist["PreferenceSpecifiers"] as? [[String: String]])
        // Settings can't show links, so it spells their addresses out.
        let shown = specifiers.compactMap { $0["FooterText"] }.joined(separator: "\n\n")
            .replacing(/\ \((library|creativecommons|rebrickable)[^)]*\)/, with: "")

        #expect(shown == credits.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
