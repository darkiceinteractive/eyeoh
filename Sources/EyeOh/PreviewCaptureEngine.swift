import AVFoundation
import Foundation

/// The camera facts the preview needs, so session logic can be tested without hardware.
protocol PreviewCaptureDevice {
    var uniqueID: String { get }
    var isConnected: Bool { get }
    var isSuspended: Bool { get }
    func supportsPreset(_ preset: AVCaptureSession.Preset) -> Bool
}

/// The slice of `AVCaptureSession` the preview drives. Calls are made from the controller's serial queue.
protocol PreviewSessionAdapting: AnyObject {
    var isRunning: Bool { get }
    var activeDeviceID: String? { get }
    func beginConfiguration()
    func commitConfiguration()
    /// Removes every input and returns the first one so it can be put back if a swap fails.
    func detachInputs() -> AnyObject?
    /// Returns `false` when the session refuses the input.
    func attachInput(for device: PreviewCaptureDevice) throws -> Bool
    func reattach(_ input: AnyObject)
    func setPreset(_ preset: AVCaptureSession.Preset)
    func startRunning()
    func stopRunning()
}

enum CameraPreviewFailure: Equatable, Sendable {
    case unavailable
    case suspended
    case cannotConnect
    case other(String)

    var message: String {
        switch self {
        case .unavailable:
            "That camera disconnected."
        case .suspended:
            "This camera is unavailable right now. A closed laptop lid or a shut privacy shutter will do this. The preview resumes when it opens."
        case .cannotConnect:
            "The camera could not be connected to the preview."
        case .other(let message):
            message
        }
    }
}

/// Start, switch and stop logic for the preview session. Not thread safe by itself:
/// `CameraPreviewController` calls it from one serial queue.
final class PreviewCaptureEngine {
    private let session: PreviewSessionAdapting
    private let lookup: (String) -> PreviewCaptureDevice?

    init(session: PreviewSessionAdapting, lookup: @escaping (String) -> PreviewCaptureDevice?) {
        self.session = session
        self.lookup = lookup
    }

    /// Idempotent. Returns nil on success, including when this camera is already running.
    func start(cameraID: String) -> CameraPreviewFailure? {
        guard let device = lookup(cameraID), device.isConnected else {
            pause()
            return .unavailable
        }
        guard !device.isSuspended else {
            pause()
            return .suspended
        }

        if session.activeDeviceID == cameraID {
            if !session.isRunning { session.startRunning() }
            return nil
        }

        session.beginConfiguration()
        let previous = session.detachInputs()
        let failure: CameraPreviewFailure?
        do {
            failure = try session.attachInput(for: device) ? nil : .cannotConnect
        } catch {
            failure = .other(error.localizedDescription)
        }
        if let failure {
            // Never leave the session without an input.
            if let previous { session.reattach(previous) }
            session.commitConfiguration()
            // The window shows an error, so a camera left running would only keep the indicator lit.
            pause()
            return failure
        }
        session.setPreset(PreviewPresetPlanner.preset(supports: device.supportsPreset))
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        return nil
    }

    /// Stops capture but keeps the input, so the same camera can resume quickly.
    func pause() {
        if session.isRunning { session.stopRunning() }
    }

    /// Stops capture and releases the camera.
    func stop() {
        pause()
        session.beginConfiguration()
        _ = session.detachInputs()
        session.commitConfiguration()
    }
}

struct AVPreviewDevice: PreviewCaptureDevice {
    let device: AVCaptureDevice

    var uniqueID: String { device.uniqueID }
    var isConnected: Bool { device.isConnected }
    var isSuspended: Bool { device.isSuspended }

    func supportsPreset(_ preset: AVCaptureSession.Preset) -> Bool {
        device.supportsSessionPreset(preset)
    }
}

final class AVPreviewSessionAdapter: PreviewSessionAdapting {
    private let session: AVCaptureSession

    init(session: AVCaptureSession) {
        self.session = session
    }

    var isRunning: Bool { session.isRunning }

    var activeDeviceID: String? {
        (session.inputs.first as? AVCaptureDeviceInput)?.device.uniqueID
    }

    func beginConfiguration() { session.beginConfiguration() }
    func commitConfiguration() { session.commitConfiguration() }

    func detachInputs() -> AnyObject? {
        let inputs = session.inputs
        inputs.forEach(session.removeInput)
        return inputs.first
    }

    func attachInput(for device: PreviewCaptureDevice) throws -> Bool {
        guard let device = device as? AVPreviewDevice else { return false }
        let input = try AVCaptureDeviceInput(device: device.device)
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        return true
    }

    func reattach(_ input: AnyObject) {
        guard let input = input as? AVCaptureInput, session.canAddInput(input) else { return }
        session.addInput(input)
    }

    func setPreset(_ preset: AVCaptureSession.Preset) {
        guard session.canSetSessionPreset(preset) else { return }
        session.sessionPreset = preset
    }

    func startRunning() { session.startRunning() }
    func stopRunning() { session.stopRunning() }
}
