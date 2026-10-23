import AVFoundation

/// The slice of `AVCaptureConnection` that mirroring needs, so the ordering rules can be tested without a camera.
protocol VideoMirrorable: AnyObject {
    var isVideoMirroringSupported: Bool { get }
    var automaticallyAdjustsVideoMirroring: Bool { get set }
    var isVideoMirrored: Bool { get set }
}

extension AVCaptureConnection: VideoMirrorable {}

enum PreviewMirroring {
    /// Sets mirroring explicitly instead of leaving it to AVFoundation's per-camera default.
    ///
    /// AVFoundation raises an Objective-C exception if `isVideoMirrored` is set while automatic
    /// adjustment is on, or when mirroring is unsupported, so both are checked before anything is
    /// written. Returns `false` and changes nothing when there is no usable connection.
    @discardableResult
    static func apply(_ mirrored: Bool, to connection: VideoMirrorable?) -> Bool {
        guard let connection, connection.isVideoMirroringSupported else { return false }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = mirrored
        return true
    }
}
