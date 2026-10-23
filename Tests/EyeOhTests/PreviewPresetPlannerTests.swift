import AVFoundation
import XCTest
@testable import EyeOh

final class PreviewPresetPlannerTests: XCTestCase {
    func testPrefersFullHDWhenSupported() {
        XCTAssertEqual(PreviewPresetPlanner.preset { _ in true }, .hd1920x1080)
    }

    func testFallsBackToHDThenHighThenLow() {
        XCTAssertEqual(PreviewPresetPlanner.preset { $0 != .hd1920x1080 }, .hd1280x720)
        XCTAssertEqual(
            PreviewPresetPlanner.preset { $0 != .hd1920x1080 && $0 != .hd1280x720 },
            .high
        )
        XCTAssertEqual(PreviewPresetPlanner.preset { _ in false }, .low)
    }

    func testNeverAsksForMoreThanFullHD() {
        var asked: [AVCaptureSession.Preset] = []
        _ = PreviewPresetPlanner.preset { preset in
            asked.append(preset)
            return false
        }
        XCTAssertEqual(asked, [.hd1920x1080, .hd1280x720, .high])
    }
}
