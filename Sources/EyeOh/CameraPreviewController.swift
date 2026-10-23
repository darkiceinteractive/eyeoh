import AVFoundation
import Foundation

enum CameraPreviewEvent: Equatable, Sendable {
    case interrupted
    case interruptionEnded
    case runtimeError(String)
    case deviceDisconnected(id: String)
    case deviceSuspended(id: String)
    case deviceResumed(id: String)
}

protocol CameraPreviewControlling: AnyObject, Sendable {
    var session: AVCaptureSession { get }
    /// No-op success when the same camera is already running.
    func start(cameraID: String, completion: @escaping @Sendable (CameraPreviewFailure?) -> Void)
    /// Stops capture and releases the camera.
    func stop()
    /// Stops capture but keeps watching the camera, so a suspended one can be resumed.
    func pause()
    func setMirrored(_ mirrored: Bool)
    /// Delivered on an arbitrary thread; hop to the main actor before touching UI state.
    var onEvent: (@Sendable (CameraPreviewEvent) -> Void)? { get set }
}

final class CameraPreviewController: CameraPreviewControlling, @unchecked Sendable {
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "au.com.darkice.eyeoh.camera-preview")
    private let engine: PreviewCaptureEngine
    private let lock = NSLock()
    private var eventHandler: (@Sendable (CameraPreviewEvent) -> Void)?
    private var mirrored = true
    private var watchedDeviceID: String?
    private var suspensionObservation: NSKeyValueObservation?
    private var notificationTokens: [NSObjectProtocol] = []

    init() {
        engine = PreviewCaptureEngine(
            session: AVPreviewSessionAdapter(session: session),
            lookup: { AVCaptureDevice(uniqueID: $0).map(AVPreviewDevice.init) }
        )
        subscribeToNotifications()
    }

    deinit {
        notificationTokens.forEach(NotificationCenter.default.removeObserver)
    }

    var onEvent: (@Sendable (CameraPreviewEvent) -> Void)? {
        get { lock.withLock { eventHandler } }
        set { lock.withLock { eventHandler = newValue } }
    }

    func start(cameraID: String, completion: @escaping @Sendable (CameraPreviewFailure?) -> Void) {
        queue.async { [self] in
            watch(deviceID: cameraID)
            let failure = engine.start(cameraID: cameraID)
            if failure == nil { applyMirroring() }
            completion(failure)
        }
    }

    func stop() {
        queue.async { [self] in
            engine.stop()
            watch(deviceID: nil)
        }
    }

    func pause() {
        queue.async { [self] in
            engine.pause()
        }
    }

    func setMirrored(_ mirrored: Bool) {
        lock.withLock { self.mirrored = mirrored }
        queue.async { [self] in
            applyMirroring()
        }
    }

    private func applyMirroring() {
        let value = lock.withLock { mirrored }
        for connection in session.connections where connection.inputPorts.contains(where: { $0.mediaType == .video }) {
            PreviewMirroring.apply(value, to: connection)
        }
    }

    private func emit(_ event: CameraPreviewEvent) {
        onEvent?(event)
    }

    /// Watches one camera for a disconnect or a lid or shutter suspension. Called on the session queue.
    private func watch(deviceID: String?) {
        suspensionObservation = nil
        lock.withLock { watchedDeviceID = deviceID }
        guard let deviceID, let device = AVCaptureDevice(uniqueID: deviceID) else { return }
        suspensionObservation = device.observe(\.isSuspended, options: [.old, .new]) { [weak self] _, change in
            guard let old = change.oldValue, let new = change.newValue, old != new else { return }
            self?.emit(new ? .deviceSuspended(id: deviceID) : .deviceResumed(id: deviceID))
        }
    }

    private func subscribeToNotifications() {
        let center = NotificationCenter.default
        let session = session
        notificationTokens = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
                self?.emit(.runtimeError(error?.localizedDescription ?? "Unknown camera error."))
            },
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
                self?.emit(.interrupted)
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
                self?.emit(.interruptionEnded)
            },
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: nil) { [weak self] note in
                guard let self,
                      let device = note.object as? AVCaptureDevice,
                      lock.withLock({ watchedDeviceID }) == device.uniqueID
                else { return }
                emit(.deviceDisconnected(id: device.uniqueID))
            },
        ]
    }
}
