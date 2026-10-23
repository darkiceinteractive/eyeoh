import XCTest
@testable import EyeOh

@MainActor
final class CameraPreviewSettingsTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, () -> Void) {
        let suiteName = "EyeOhTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, { defaults.removePersistentDomain(forName: suiteName) })
    }

    func testDefaultsMirrorOnAndEverythingElseOff() {
        let (defaults, cleanup) = makeDefaults()
        defer { cleanup() }
        let settings = CameraPreviewSettings(defaults: defaults)

        XCTAssertTrue(settings.mirrorsPreview)
        XCTAssertFalse(settings.keepsWindowInFront)
        XCTAssertFalse(settings.closesWhenUnfocused)
        XCTAssertFalse(settings.showsFramingGuide)
    }

    func testChoicesPersistAcrossInstances() {
        let (defaults, cleanup) = makeDefaults()
        defer { cleanup() }
        let first = CameraPreviewSettings(defaults: defaults)
        first.mirrorsPreview = false
        first.keepsWindowInFront = true
        first.closesWhenUnfocused = true
        first.showsFramingGuide = true

        let second = CameraPreviewSettings(defaults: defaults)
        XCTAssertFalse(second.mirrorsPreview)
        XCTAssertTrue(second.keepsWindowInFront)
        XCTAssertTrue(second.closesWhenUnfocused)
        XCTAssertTrue(second.showsFramingGuide)
    }

    func testChangeCallbackFiresForEachSetting() {
        let (defaults, cleanup) = makeDefaults()
        defer { cleanup() }
        let settings = CameraPreviewSettings(defaults: defaults)
        var count = 0
        settings.onChange = { count += 1 }

        settings.mirrorsPreview = false
        settings.keepsWindowInFront = true
        settings.closesWhenUnfocused = true
        settings.showsFramingGuide = true

        XCTAssertEqual(count, 4)
    }
}
