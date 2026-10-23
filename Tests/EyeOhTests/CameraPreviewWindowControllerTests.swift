import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import EyeOh

@MainActor
final class CameraPreviewWindowControllerTests: XCTestCase {
    private struct Harness {
        let controller: CameraPreviewWindowController
        let host: FakePreviewWindowHost
        let preview: RecordingPreviewController
        let settings: CameraPreviewSettings
        let workspace: NotificationCenter
        let defaults: UserDefaults
        let suite: String
    }

    private func makeHarness(status: AVAuthorizationStatus = .authorized) -> Harness {
        let suite = "EyeOhTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let cameras = StubCameraDeviceController()
        cameras.devices = [CameraDevice(id: "cam", name: "Test Camera", kind: .builtIn)]
        cameras.preferredID = "cam"
        let cameraStore = CameraDeviceStore(controller: cameras)
        let preview = RecordingPreviewController()
        let previewStore = CameraPreviewStore(controller: preview, authorization: StubAuthorization(current: status))
        let settings = CameraPreviewSettings(defaults: defaults)
        let host = FakePreviewWindowHost()
        let workspace = NotificationCenter()
        let controller = CameraPreviewWindowController(
            cameraStore: cameraStore,
            settings: settings,
            previewStore: previewStore,
            workspaceCenter: workspace,
            makeHost: { _ in host }
        )
        return Harness(
            controller: controller, host: host, preview: preview, settings: settings,
            workspace: workspace, defaults: defaults, suite: suite
        )
    }

    private func settle() async {
        for _ in 0..<6 { await Task.yield() }
    }

    // AC2

    func testToggleOnHiddenWindowShowsItAndStartsPreviewOnce() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }

        h.controller.toggle()
        await settle()

        XCTAssertEqual(h.host.presentCount, 1)
        XCTAssertEqual(h.preview.startedIDs, ["cam"])
        XCTAssertEqual(h.controller.previewStore.state, .previewing)
        XCTAssertTrue(h.controller.isVisible)
    }

    func testToggleOnVisibleWindowHidesItAndStopsOnce() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.controller.toggle()
        await settle()
        h.preview.stopCount = 0

        h.controller.toggle()

        XCTAssertEqual(h.host.closeCount, 1)
        XCTAssertEqual(h.preview.stopCount, 1)
        XCTAssertFalse(h.controller.isVisible)
    }

    func testShowWhileAlreadyVisibleOnlyBringsItForward() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.controller.show()
        await settle()
        h.preview.stopCount = 0

        h.controller.show()
        await settle()

        XCTAssertEqual(h.host.presentCount, 2)
        XCTAssertEqual(h.preview.startedIDs, ["cam"])
        XCTAssertEqual(h.preview.stopCount, 0)
    }

    func testReopeningAfterCloseStartsCaptureAgain() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.controller.toggle()
        await settle()
        h.controller.toggle()

        h.controller.toggle()
        await settle()

        XCTAssertEqual(h.preview.startedIDs, ["cam", "cam"])
        XCTAssertEqual(h.controller.previewStore.state, .previewing)
    }

    // AC3

    func testEveryClosePathStopsCaptureExactlyOnce() async {
        let closers: [(String, (Harness) -> Void)] = [
            ("shortcut", { $0.controller.toggle() }),
            ("done or escape", { $0.controller.hide() }),
            ("red button", { $0.host.userClosesWindow() }),
        ]
        for (name, close) in closers {
            let h = makeHarness()
            defer { h.defaults.removePersistentDomain(forName: h.suite) }
            h.controller.show()
            await settle()
            h.preview.stopCount = 0

            close(h)
            // A second close request after the window is gone must not stop again.
            h.controller.hide()

            XCTAssertEqual(h.preview.stopCount, 1, name)
            XCTAssertNotEqual(h.controller.previewStore.state, .connecting, name)
            XCTAssertNotEqual(h.controller.previewStore.state, .previewing, name)
        }
    }

    // AC11 (window side)

    func testCoveringTheWindowStopsCaptureAndUncoveringRestartsIt() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.controller.show()
        await settle()
        h.preview.stopCount = 0

        h.host.isOnScreen = false
        h.host.onVisibilityChange?()
        XCTAssertEqual(h.preview.stopCount, 1)

        h.host.isOnScreen = true
        h.host.onVisibilityChange?()
        await settle()
        XCTAssertEqual(h.preview.startedIDs, ["cam", "cam"])
        XCTAssertEqual(h.controller.previewStore.state, .previewing)
    }

    func testSleepStopsCaptureAndWakeRestartsIt() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.controller.show()
        await settle()
        h.preview.stopCount = 0

        h.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(h.preview.stopCount, 1)

        h.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await settle()
        XCTAssertEqual(h.preview.startedIDs, ["cam", "cam"])
    }

    func testSleepWithNoOpenWindowDoesNothing() {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }

        h.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        h.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)

        XCTAssertEqual(h.preview.stopCount, 0)
        XCTAssertTrue(h.preview.startedIDs.isEmpty)
    }

    // AC13

    func testKeepInFrontMapsToFloatingLevelAndBack() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.controller.show()
        XCTAssertEqual(h.host.level, .normal)

        h.settings.keepsWindowInFront = true
        XCTAssertEqual(h.host.level, .floating)

        h.settings.keepsWindowInFront = false
        XCTAssertEqual(h.host.level, .normal)
    }

    func testSavedKeepInFrontIsAppliedWhenShown() {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.settings.keepsWindowInFront = true

        h.controller.show()

        XCTAssertEqual(h.host.level, .floating)
    }

    func testLosingFocusClosesOnlyWhenEnabled() async {
        let h = makeHarness()
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.controller.show()
        await settle()

        h.host.onResignKey?()
        XCTAssertTrue(h.controller.isVisible)

        h.settings.closesWhenUnfocused = true
        h.host.onResignKey?()
        XCTAssertFalse(h.controller.isVisible)
        XCTAssertEqual(h.host.closeCount, 1)
    }

    func testLosingFocusDuringPermissionPromptKeepsWindowOpen() async {
        let h = makeHarness(status: .notDetermined)
        defer { h.defaults.removePersistentDomain(forName: h.suite) }
        h.settings.closesWhenUnfocused = true
        h.controller.show()
        await settle()
        XCTAssertEqual(h.controller.previewStore.state, .permissionRequired)

        h.host.onResignKey?()

        XCTAssertTrue(h.controller.isVisible)
    }

    func testRealWindowHostUsesFloatingLevelAndFrameAutosave() {
        _ = NSApplication.shared
        let host = AppKitPreviewWindowHost(rootView: Color.clear)
        XCTAssertEqual(host.frameAutosaveName, "EyeOhCameraPreview")
        XCTAssertEqual(host.level, .normal)
        host.level = .floating
        XCTAssertEqual(host.level, .floating)
        XCTAssertFalse(host.isShown)
    }
}

// MARK: - AC1 shortcut action

@MainActor
final class CameraPreviewShortcutTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, () -> Void) {
        let suiteName = "EyeOhTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, { defaults.removePersistentDomain(forName: suiteName) })
    }

    func testActionIsAppendedLastSoExistingHotKeyIDsStayStable() {
        XCTAssertEqual(HotkeyAction.allCases.last, .toggleCameraPreview)
        XCTAssertEqual(
            Array(HotkeyAction.allCases.dropLast()),
            [.toggleMicMute, .nextInput, .nextOutput, .openMenu]
        )
        XCTAssertEqual(HotkeyAction.toggleCameraPreview.title, "Show / hide camera preview")
    }

    func testActionIsUnsetPersistsAndClears() {
        let (defaults, cleanup) = makeDefaults()
        defer { cleanup() }
        let binding = HotkeyBinding(keyCode: 46, modifiers: UInt32(256 | 512))
        let first = HotkeyPreferences(defaults: defaults)
        XCTAssertNil(first.binding(for: .toggleCameraPreview))

        XCTAssertEqual(first.set(binding, for: .toggleCameraPreview), .assigned)
        XCTAssertEqual(HotkeyPreferences(defaults: defaults).binding(for: .toggleCameraPreview), binding)

        first.set(nil, for: .toggleCameraPreview)
        XCTAssertNil(HotkeyPreferences(defaults: defaults).binding(for: .toggleCameraPreview))
    }

    func testBindingAlreadyUsedByAnotherActionIsRejected() {
        let (defaults, cleanup) = makeDefaults()
        defer { cleanup() }
        let preferences = HotkeyPreferences(defaults: defaults)
        let binding = HotkeyBinding(keyCode: 46, modifiers: UInt32(256 | 512))
        XCTAssertEqual(preferences.set(binding, for: .toggleMicMute), .assigned)

        XCTAssertEqual(preferences.set(binding, for: .toggleCameraPreview), .conflict(.toggleMicMute))
        XCTAssertNil(preferences.binding(for: .toggleCameraPreview))
    }
}

// MARK: - AC17 framing guide

final class FramingGuideTests: XCTestCase {
    func testWideVideoInTallBoxIsLetterboxed() {
        let rect = FramingGuide.videoRect(aspectRatio: 2, in: CGSize(width: 400, height: 400))
        XCTAssertEqual(rect, CGRect(x: 0, y: 100, width: 400, height: 200))
    }

    func testTallVideoInWideBoxIsPillarboxed() {
        let rect = FramingGuide.videoRect(aspectRatio: 0.5, in: CGSize(width: 400, height: 200))
        XCTAssertEqual(rect, CGRect(x: 150, y: 0, width: 100, height: 200))
    }

    func testDegenerateInputGivesEmptyRectAndNoLines() {
        XCTAssertEqual(FramingGuide.videoRect(aspectRatio: 0, in: CGSize(width: 10, height: 10)), .zero)
        XCTAssertEqual(FramingGuide.videoRect(aspectRatio: 1, in: .zero), .zero)
        XCTAssertTrue(FramingGuide.lines(in: .zero).isEmpty)
    }

    func testLinesAreThirdsPlusCentreMarksInsideTheVideoRect() {
        let rect = CGRect(x: 10, y: 20, width: 300, height: 150)
        let lines = FramingGuide.lines(in: rect)

        XCTAssertEqual(lines.count, 6)
        XCTAssertEqual(lines[0], FramingGuideLine(start: CGPoint(x: 110, y: 20), end: CGPoint(x: 110, y: 170)))
        XCTAssertEqual(lines[1], FramingGuideLine(start: CGPoint(x: 210, y: 20), end: CGPoint(x: 210, y: 170)))
        XCTAssertEqual(lines[2], FramingGuideLine(start: CGPoint(x: 10, y: 70), end: CGPoint(x: 310, y: 70)))
        XCTAssertEqual(lines[3], FramingGuideLine(start: CGPoint(x: 10, y: 120), end: CGPoint(x: 310, y: 120)))
        for line in lines {
            for point in [line.start, line.end] {
                XCTAssertTrue(rect.insetBy(dx: -0.001, dy: -0.001).contains(point))
            }
        }
        XCTAssertEqual(lines[4].start.y, rect.midY)
        XCTAssertEqual(lines[5].start.x, rect.midX)
    }
}

// MARK: - Doubles

@MainActor
final class FakePreviewWindowHost: PreviewWindowHosting {
    private(set) var isShown = false
    var isOnScreen = true
    var level: NSWindow.Level = .normal
    var onWillClose: (() -> Void)?
    var onResignKey: (() -> Void)?
    var onVisibilityChange: (() -> Void)?
    private(set) var presentCount = 0
    private(set) var closeCount = 0

    func present() {
        presentCount += 1
        isShown = true
    }

    func close() {
        closeCount += 1
        windowClosed()
    }

    /// The user clicking the red close button: the window closes without the controller being asked.
    func userClosesWindow() {
        windowClosed()
    }

    private func windowClosed() {
        guard isShown else { return }
        isShown = false
        onWillClose?()
    }
}

@MainActor
final class StubCameraDeviceController: CameraDeviceControlling {
    var devices: [CameraDevice] = []
    var preferredID: String?

    func cameras() -> [CameraDevice] { devices }
    func preferredCameraID() -> String? { preferredID }
    func setPreferredCamera(_ id: String) throws { preferredID = id }
}
