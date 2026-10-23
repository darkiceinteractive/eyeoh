import AppKit
import SwiftUI

@main
@MainActor
struct EyeOhApp: App {
    @State private var store: AudioDeviceStore
    @State private var cameraStore: CameraDeviceStore
    @State private var preferences: AppPreferences
    @State private var launchAtLogin: LaunchAtLoginController
    @State private var softwareUpdater: SoftwareUpdateController
    @State private var micMute: MicMuteController
    @State private var hotkeyPreferences: HotkeyPreferences
    @State private var hotkeyCenter: HotkeyCenter
    @State private var shortcutCoordinator: ShortcutCoordinator
    @State private var cameraPreview: CameraPreviewWindowController

    init() {
        let store = AudioDeviceStore(controller: CoreAudioClient())
        store.startMonitoring()
        let preferences = AppPreferences()
        preferences.reconcileProviderAvailability(
            statisticsAvailable: Telemetry.shared.hasStatisticsProvider,
            crashReportingAvailable: Telemetry.shared.hasCrashReportingProvider
        )
        preferences.activateTelemetry()
        Diagnostics.record(.appLaunched)
        let micMute = MicMuteController(client: CoreAudioMicMuteClient())
        micMute.startMonitoring()
        store.globalMuteSource = { micMute.isGlobalMuteActive }
        let hotkeyPreferences = HotkeyPreferences()
        let hotkeyCenter = HotkeyCenter(preferences: hotkeyPreferences)
        let cameraStore = CameraDeviceStore(controller: AVCameraClient(), persistence: CameraPersistence())
        cameraStore.startMonitoring()
        let cameraPreview = CameraPreviewWindowController(cameraStore: cameraStore)
        let coordinator = ShortcutCoordinator(store: store, micMute: micMute, cameraPreview: cameraPreview)
        hotkeyCenter.onAction = { coordinator.handle($0) }
        hotkeyCenter.start()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { micMute.restoreOnQuit() }
        }
        _micMute = State(initialValue: micMute)
        _hotkeyPreferences = State(initialValue: hotkeyPreferences)
        _hotkeyCenter = State(initialValue: hotkeyCenter)
        _shortcutCoordinator = State(initialValue: coordinator)
        _store = State(initialValue: store)
        _cameraStore = State(initialValue: cameraStore)
        _cameraPreview = State(initialValue: cameraPreview)
        _preferences = State(initialValue: preferences)
        _launchAtLogin = State(initialValue: LaunchAtLoginController())
        _softwareUpdater = State(initialValue: SoftwareUpdateController())
    }

    var body: some Scene {
        MenuBarExtra {
            EyeOhMenuView(
                store: store,
                cameraStore: cameraStore,
                preferences: preferences,
                softwareUpdater: softwareUpdater,
                micMute: micMute,
                hotkeyPreferences: hotkeyPreferences,
                cameraPreview: cameraPreview
            )
        } label: {
            HStack(spacing: 3) {
                if micMute.isSilenced {
                    Image(systemName: "mic.slash.fill")
                } else {
                    Image(nsImage: IORouteStatusIcon.image)
                        .opacity(store.selectedDevice == nil ? 0.48 : 1)
                }
                Text(store.menuBarTitle)
            }
            .accessibilityLabel(
                "\(store.statusAccessibilityLabel)\(micMute.isSilenced ? " Microphone muted." : "") Preferred camera: \(cameraStore.selectedCamera?.name ?? "No camera")."
            )
        }
        .menuBarExtraStyle(.window)

        Settings {
            EyeOhSettingsView(
                store: store,
                cameraStore: cameraStore,
                preferences: preferences,
                launchAtLogin: launchAtLogin,
                softwareUpdater: softwareUpdater,
                hotkeyPreferences: hotkeyPreferences,
                hotkeyCenter: hotkeyCenter,
                cameraPreviewSettings: cameraPreview.settings
            )
        }
        .defaultSize(width: 620, height: 540)
    }
}
