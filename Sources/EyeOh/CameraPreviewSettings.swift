import Foundation
import Observation

enum CameraPreviewSettingKeys {
    static let mirrored = "camera.preview.mirrored"
    static let keepInFront = "camera.preview.keepInFront"
    static let closeWhenUnfocused = "camera.preview.closeWhenUnfocused"
    static let framingGuide = "camera.preview.framingGuide"
}

/// Per-user choices for the live camera preview window. Mirroring is on by default because
/// a mirror image is what people expect when checking their own framing.
@MainActor
@Observable
final class CameraPreviewSettings {
    private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    var mirrorsPreview: Bool {
        didSet {
            defaults.set(mirrorsPreview, forKey: CameraPreviewSettingKeys.mirrored)
            onChange?()
        }
    }

    var keepsWindowInFront: Bool {
        didSet {
            defaults.set(keepsWindowInFront, forKey: CameraPreviewSettingKeys.keepInFront)
            onChange?()
        }
    }

    var closesWhenUnfocused: Bool {
        didSet {
            defaults.set(closesWhenUnfocused, forKey: CameraPreviewSettingKeys.closeWhenUnfocused)
            onChange?()
        }
    }

    var showsFramingGuide: Bool {
        didSet {
            defaults.set(showsFramingGuide, forKey: CameraPreviewSettingKeys.framingGuide)
            onChange?()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mirrorsPreview = defaults.object(forKey: CameraPreviewSettingKeys.mirrored) as? Bool ?? true
        keepsWindowInFront = defaults.bool(forKey: CameraPreviewSettingKeys.keepInFront)
        closesWhenUnfocused = defaults.bool(forKey: CameraPreviewSettingKeys.closeWhenUnfocused)
        showsFramingGuide = defaults.bool(forKey: CameraPreviewSettingKeys.framingGuide)
    }
}
