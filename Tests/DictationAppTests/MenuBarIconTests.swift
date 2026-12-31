import AppKit
import Testing
@testable import DictationRadar

@MainActor
struct MenuBarIconTests {
    @Test func readyAndUpgradeUseDistinctSmallColorImages() throws {
        _ = NSApplication.shared
        let before = NSApplication.shared.applicationIconImage?.size
        let ready = MenuBarIcon.ready
        let upgrade = MenuBarIcon.upgrade
        #expect(ready.size == NSSize(width: 20, height: 20))
        #expect(upgrade.size == ready.size)
        #expect(!ready.isTemplate && !upgrade.isTemplate)
        #expect(ready.accessibilityDescription == "Catchwind")
        #expect(upgrade.accessibilityDescription?.contains("suggestion") == true)
        let rendered = try #require(ready.tiffRepresentation)
        #expect(try #require(upgrade.tiffRepresentation) != rendered)
        #expect(NSApplication.shared.applicationIconImage?.size == before)
    }
}
