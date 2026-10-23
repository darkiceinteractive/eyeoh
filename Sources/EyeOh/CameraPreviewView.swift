import AppKit
import AVFoundation
import SwiftUI

@MainActor
protocol CameraAuthorizationControlling {
    func status() -> AVAuthorizationStatus
    func requestAccess() async -> Bool
}

@MainActor
struct AVCameraAuthorizationClient: CameraAuthorizationControlling {
    func status() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }
}

@MainActor
@Observable
final class CameraPreviewStore {
    enum State {
        case permissionRequired
        case denied
        case restricted
        case connecting
        case previewing
        case interrupted
        case suspended
        case failed
    }

    let controller: any CameraPreviewControlling
    private let authorization: any CameraAuthorizationControlling

    private(set) var state: State = .permissionRequired
    private(set) var errorMessage: String?
    private var isVisible = false
    /// True while the window is open but capture is held off (covered, minimised or the Mac is asleep).
    private var isPaused = false
    private var activeCameraID: String?
    private var lifecycleGeneration = 0

    init(
        controller: any CameraPreviewControlling = CameraPreviewController(),
        authorization: any CameraAuthorizationControlling = AVCameraAuthorizationClient()
    ) {
        self.controller = controller
        self.authorization = authorization
        controller.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

    func present(cameraID: String?) {
        isVisible = true
        isPaused = false
        prepare(cameraID: cameraID)
    }

    func prepare(cameraID: String?) {
        guard isVisible, !isPaused else { return }
        guard let cameraID else {
            invalidateCapture()
            activeCameraID = nil
            state = .failed
            errorMessage = "No camera is available to preview."
            return
        }

        switch authorization.status() {
        case .authorized:
            start(cameraID: cameraID)
        case .notDetermined:
            invalidateCapture()
            state = .permissionRequired
            errorMessage = nil
        case .denied:
            invalidateCapture()
            state = .denied
            errorMessage = nil
        case .restricted:
            invalidateCapture()
            state = .restricted
            errorMessage = nil
        @unknown default:
            invalidateCapture()
            state = .failed
            errorMessage = "Camera access is unavailable."
        }
    }

    func retry(cameraID: String?) {
        prepare(cameraID: cameraID)
    }

    func requestAccess(cameraID: String?) {
        guard let cameraID else { return }
        lifecycleGeneration += 1
        let generation = lifecycleGeneration
        Task {
            let granted = await authorization.requestAccess()
            guard isVisible, generation == lifecycleGeneration else { return }
            if granted {
                start(cameraID: cameraID)
            } else {
                state = .denied
            }
        }
    }

    func stop() {
        isVisible = false
        isPaused = false
        activeCameraID = nil
        invalidateCapture()
        state = .permissionRequired
        errorMessage = nil
    }

    func setMirrored(_ mirrored: Bool) {
        controller.setMirrored(mirrored)
    }

    /// Called when the open window is covered, minimised or the Mac sleeps (`false`) and when it
    /// is back on screen (`true`). Never prompts for permission: resuming only restarts capture
    /// when access is already granted.
    func setVisible(_ visible: Bool, cameraID: String?) {
        guard isVisible else { return }
        if visible {
            guard isPaused else { return }
            isPaused = false
            prepare(cameraID: cameraID)
        } else {
            guard !isPaused else { return }
            isPaused = true
            invalidateCapture()
            if state == .previewing || state == .connecting {
                state = .connecting
            }
        }
    }

    func handle(_ event: CameraPreviewEvent) {
        guard isVisible, !isPaused, let activeCameraID else { return }
        switch event {
        case .interrupted:
            guard state == .previewing || state == .connecting else { return }
            lifecycleGeneration += 1
            state = .interrupted
            errorMessage = "The camera is being used by another app or was interrupted. The preview resumes automatically."
        case .interruptionEnded:
            guard state == .interrupted else { return }
            start(cameraID: activeCameraID)
        case .runtimeError(let message):
            failAndStopCapture("The camera stopped working: \(message)")
        case .deviceDisconnected(let id):
            guard id == activeCameraID else { return }
            failAndStopCapture("That camera was disconnected.")
        case .deviceSuspended(let id):
            guard id == activeCameraID else { return }
            lifecycleGeneration += 1
            controller.pause()
            show(.suspended)
        case .deviceResumed(let id):
            guard id == activeCameraID, state == .suspended else { return }
            start(cameraID: id)
        }
    }

    private func failAndStopCapture(_ message: String) {
        invalidateCapture()
        state = .failed
        errorMessage = message
    }

    private func show(_ failure: CameraPreviewFailure) {
        errorMessage = failure.message
        state = failure == .suspended ? .suspended : .failed
    }

    private func invalidateCapture() {
        lifecycleGeneration += 1
        controller.stop()
    }

    private func start(cameraID: String) {
        guard isVisible, !isPaused else { return }
        lifecycleGeneration += 1
        let generation = lifecycleGeneration
        activeCameraID = cameraID
        state = .connecting
        errorMessage = nil
        controller.start(cameraID: cameraID) { [weak self] failure in
            Task { @MainActor in
                guard let self,
                      self.isVisible,
                      !self.isPaused,
                      generation == self.lifecycleGeneration
                else { return }
                if let failure {
                    self.show(failure)
                } else {
                    self.state = .previewing
                }
            }
        }
    }
}

struct CameraPreviewWindow: View {
    let cameraStore: CameraDeviceStore
    let previewStore: CameraPreviewStore
    @Bindable var settings: CameraPreviewSettings
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Text("Camera Preview")
                    .font(.title2.weight(.semibold))
                Spacer()
                Toggle(isOn: $settings.mirrorsPreview) {
                    Image(systemName: "flip.horizontal")
                }
                .toggleStyle(.button)
                .help("Mirror the preview")
                .accessibilityLabel("Mirror preview")
                Toggle(isOn: $settings.showsFramingGuide) {
                    Image(systemName: "squareshape.split.3x3")
                }
                .toggleStyle(.button)
                .help("Show framing guide")
                .accessibilityLabel("Show framing guide")
                cameraPicker
                    .frame(maxWidth: 280)
            }

            previewContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack {
                Label("Live preview only — nothing is recorded", systemImage: "eye")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 430)
        .background {
            // Escape closes the window. A second button is needed because Done already owns Return.
            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onChange(of: cameraStore.selectedCameraID) { _, cameraID in
            previewStore.prepare(cameraID: cameraID)
        }
        .onChange(of: settings.mirrorsPreview) { _, mirrored in
            previewStore.setMirrored(mirrored)
        }
    }

    private var cameraPicker: some View {
        Picker("Preferred camera", selection: cameraSelection) {
            ForEach(cameraStore.cameras) { camera in
                Label(camera.name, systemImage: camera.kind.systemImage)
                    .tag(Optional(camera.id))
            }
        }
        .labelsHidden()
        .disabled(cameraStore.cameras.isEmpty)
        .accessibilityLabel("Preferred camera")
    }

    private var cameraSelection: Binding<String?> {
        Binding(
            get: { cameraStore.selectedCameraID },
            set: { cameraID in
                guard let cameraID,
                      let camera = cameraStore.cameras.first(where: { $0.id == cameraID })
                else { return }
                cameraStore.select(camera)
            }
        )
    }

    @ViewBuilder
    private var previewContent: some View {
        switch previewStore.state {
        case .permissionRequired:
            permissionView
        case .denied:
            statusView(
                title: "Camera access is off",
                message: "Allow camera access in Privacy & Security to show a preview.",
                systemImage: "video.slash",
                actionTitle: "Open Privacy & Security…",
                action: openCameraPrivacySettings
            )
        case .restricted:
            statusView(
                title: "Camera access is restricted",
                message: "Camera access is restricted on this Mac.",
                systemImage: "lock",
                actionTitle: nil,
                action: nil
            )
        case .connecting:
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("Connecting to \(cameraStore.selectedCamera?.name ?? "camera")…")
                    .foregroundStyle(.white)
            }
        case .previewing:
            CameraPreviewLayerView(
                session: previewStore.controller.session,
                mirrored: settings.mirrorsPreview
            )
            .overlay {
                if settings.showsFramingGuide {
                    FramingGuideOverlay(aspectRatio: cameraAspectRatio)
                }
            }
            .accessibilityLabel(
                    "Live preview from \(cameraStore.selectedCamera?.name ?? "the selected camera")"
                )
        case .interrupted:
            statusView(
                title: "Camera interrupted",
                message: previewStore.errorMessage ?? "The preview resumes automatically.",
                systemImage: "pause.circle",
                actionTitle: nil,
                action: nil
            )
        case .suspended:
            statusView(
                title: "Camera unavailable",
                message: previewStore.errorMessage ?? "The preview resumes when the camera is available.",
                systemImage: "video.slash",
                actionTitle: "Try Again",
                action: {
                    previewStore.retry(cameraID: cameraStore.selectedCameraID)
                }
            )
        case .failed:
            statusView(
                title: "Couldn’t start this camera",
                message: previewStore.errorMessage ?? "Close another app using it, then try again.",
                systemImage: "exclamationmark.triangle",
                actionTitle: "Try Again",
                action: {
                    previewStore.retry(cameraID: cameraStore.selectedCameraID)
                }
            )
        }
    }

    /// The selected camera's picture shape, so the guide lines sit on the video and not on the black bars.
    private var cameraAspectRatio: CGFloat {
        guard let id = cameraStore.selectedCameraID,
              let device = AVCaptureDevice(uniqueID: id)
        else { return FramingGuide.defaultAspectRatio }
        let size = device.activeFormat.formatDescription.dimensions
        guard size.width > 0, size.height > 0 else { return FramingGuide.defaultAspectRatio }
        return CGFloat(size.width) / CGFloat(size.height)
    }

    private var permissionView: some View {
        statusView(
            title: "Allow camera preview",
            message: "Camera access is used only while this preview window is open. Nothing is recorded.",
            systemImage: "video",
            actionTitle: "Allow Preview",
            action: {
                previewStore.requestAccess(cameraID: cameraStore.selectedCameraID)
            }
        )
    }

    private func statusView(
        title: String,
        message: String,
        systemImage: String,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 38))
                .foregroundStyle(.white.opacity(0.9))
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: 380)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
    }

    private func openCameraPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        ) else { return }
        NSWorkspace.shared.open(url)
    }
}

private struct CameraPreviewLayerView: NSViewRepresentable {
    let session: AVCaptureSession
    let mirrored: Bool

    func makeNSView(context: Context) -> PreviewLayerView {
        let view = PreviewLayerView(session: session)
        view.applyMirroring(mirrored)
        return view
    }

    func updateNSView(_ nsView: PreviewLayerView, context: Context) {
        nsView.previewLayer.session = session
        nsView.applyMirroring(mirrored)
    }
}

private final class PreviewLayerView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer = previewLayer
        previewLayer.videoGravity = .resizeAspect
        previewLayer.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The layer's connection only exists once the session has an input, so this is a no-op until then.
    func applyMirroring(_ mirrored: Bool) {
        PreviewMirroring.apply(mirrored, to: previewLayer.connection)
    }
}
