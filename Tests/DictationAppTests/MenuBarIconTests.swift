import AppKit
import Testing
@testable import DictationRadar

@MainActor
struct MenuBarIconTests {
    @Test func readyAndUpgradeUseDistinctTemplateImages() throws {
        _ = NSApplication.shared
        let before = NSApplication.shared.applicationIconImage?.size
        let ready = MenuBarIcon.ready
        let upgrade = MenuBarIcon.upgrade
        #expect(ready.size == NSSize(width: 20, height: 20))
        #expect(upgrade.size == ready.size)
        #expect(ready.isTemplate && upgrade.isTemplate)
        #expect(ready.accessibilityDescription == "Catchwind")
        #expect(upgrade.accessibilityDescription?.contains("suggestion") == true)
        let rendered = try #require(ready.tiffRepresentation)
        let pixels = try #require(NSBitmapImageRep(data: rendered))
        let center = try #require(pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 2))
        #expect(center.alphaComponent == 0)
        let column = (0..<pixels.pixelsHigh).compactMap { pixels.colorAt(x: pixels.pixelsWide / 2, y: $0) }
        #expect(column.contains { $0.alphaComponent > 0.4 })
        #expect(try #require(upgrade.tiffRepresentation) != rendered)
        #expect(NSApplication.shared.applicationIconImage?.size == before)
    }
}
