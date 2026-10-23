import AppKit
import SwiftUI

/// What the controller needs from a window, so show, hide and toggle can be tested without AppKit.
@MainActor
protocol PreviewWindowHosting: AnyObject {
    /// Open on screen, including minimised to the Dock.
    var isShown: Bool { get }
    /// Shown, not minimised and not completely covered.
    var isOnScreen: Bool { get }
    var level: NSWindow.Level { get set }
    var onWillClose: (() -> Void)? { get set }
    var onResignKey: (() -> Void)? { get set }
    var onVisibilityChange: (() -> Void)? { get set }
    func present()
    func close()
}

/// Owns the camera preview window so a global shortcut can show and hide it from anywhere.
/// Every way of closing it (red button, Done, Escape, shortcut) ends in `windowDidClose()`,
/// which is the one place capture is stopped, so the camera never stays on behind a hidden window.
@MainActor
final class CameraPreviewWindowController {
    typealias HostFactory = @MainActor (CameraPreviewWindowController) -> PreviewWindowHosting

    let previewStore: CameraPreviewStore
    let settings: CameraPreviewSettings
    private let cameraStore: CameraDeviceStore
    private let makeHost: HostFactory
    private let workspaceCenter: NotificationCenter
    private var host: PreviewWindowHosting?
    private var isOpen = false
    private var isAsleep = false
    private nonisolated(unsafe) var workspaceTokens: [NSObjectProtocol] = []

    init(
        cameraStore: CameraDeviceStore,
        settings: CameraPreviewSettings = CameraPreviewSettings(),
        previewStore: CameraPreviewStore = CameraPreviewStore(),
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        makeHost: HostFactory? = nil
    ) {
        self.cameraStore = cameraStore
        self.settings = settings
        self.previewStore = previewStore
        self.workspaceCenter = workspaceCenter
        self.makeHost = makeHost ?? { controller in
            AppKitPreviewWindowHost(
                rootView: CameraPreviewWindow(
                    cameraStore: cameraStore,
                    previewStore: previewStore,
                    settings: settings,
                    onClose: { [weak controller] in controller?.hide() }
                )
            )
        }
        settings.onChange = { [weak self] in self?.applySettings() }
        observeSleepAndWake()
    }

    deinit {
        workspaceTokens.forEach(workspaceCenter.removeObserver)
    }

    var isVisible: Bool { isOpen && host?.isShown == true }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let host = host ?? makeAndWireHost()
        if isVisible {
            host.present()
            return
        }
        isOpen = true
        isAsleep = false
        cameraStore.refresh()
        applySettings()
        previewStore.present(cameraID: cameraStore.selectedCameraID)
        host.present()
    }

    func hide() {
        guard isOpen, let host else { return }
        host.close()
    }

    private func makeAndWireHost() -> PreviewWindowHosting {
        let host = makeHost(self)
        host.onWillClose = { [weak self] in self?.windowDidClose() }
        host.onResignKey = { [weak self] in self?.windowDidResignKey() }
        host.onVisibilityChange = { [weak self] in self?.updateCaptureVisibility() }
        self.host = host
        return host
    }

    private func windowDidClose() {
        guard isOpen else { return }
        isOpen = false
        previewStore.stop()
    }

    private func windowDidResignKey() {
        guard isOpen, settings.closesWhenUnfocused else { return }
        // The system permission prompt takes focus from the window, so don't close it mid-request.
        guard previewStore.state != .permissionRequired else { return }
        hide()
    }

    private func applySettings() {
        host?.level = settings.keepsWindowInFront ? .floating : .normal
    }

    /// Capture runs only while the window can actually be seen and the Mac is awake.
    private func updateCaptureVisibility() {
        guard isOpen, let host else { return }
        previewStore.setVisible(host.isOnScreen && !isAsleep, cameraID: cameraStore.selectedCameraID)
    }

    private func observeSleepAndWake() {
        workspaceTokens = [
            workspaceCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isAsleep = true
                    self?.updateCaptureVisibility()
                }
            },
            workspaceCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isAsleep = false
                    self?.updateCaptureVisibility()
                }
            },
        ]
    }
}

@MainActor
final class AppKitPreviewWindowHost: NSObject, PreviewWindowHosting, NSWindowDelegate {
    static let frameAutosaveName = "EyeOhCameraPreview"

    private let window: NSWindow
    var onWillClose: (() -> Void)?
    var onResignKey: (() -> Void)?
    var onVisibilityChange: (() -> Void)?

    init(rootView: some View) {
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        window = NSWindow(contentViewController: hosting)
        super.init()
        window.title = "Camera Preview"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 560, height: 430)
        window.setContentSize(NSSize(width: 680, height: 500))
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.delegate = self
        if !window.setFrameUsingName(Self.frameAutosaveName) {
            window.center()
        }
        window.setFrameAutosaveName(Self.frameAutosaveName)
    }

    var isShown: Bool { window.isVisible || window.isMiniaturized }

    var isOnScreen: Bool {
        window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    var level: NSWindow.Level {
        get { window.level }
        set { window.level = newValue }
    }

    var frameAutosaveName: String { window.frameAutosaveName }

    func present() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        AppWindowPresenter.present(window)
    }

    func close() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        onWillClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        onResignKey?()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        onVisibilityChange?()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        onVisibilityChange?()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        onVisibilityChange?()
    }
}
