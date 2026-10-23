import AVFoundation

enum PreviewPresetPlanner {
    /// A framing check does not need more than 1080p, and a lower preset starts faster and uses less power.
    static let ladder: [AVCaptureSession.Preset] = [.hd1920x1080, .hd1280x720, .high]

    static func preset(supports: (AVCaptureSession.Preset) -> Bool) -> AVCaptureSession.Preset {
        ladder.first(where: supports) ?? .low
    }
}
