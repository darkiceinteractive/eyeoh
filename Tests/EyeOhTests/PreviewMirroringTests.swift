import XCTest
@testable import EyeOh

final class PreviewMirroringTests: XCTestCase {
    func testDisablesAutomaticAdjustmentBeforeSettingMirroring() {
        let connection = FakeMirrorConnection(supported: true, automatic: true)

        XCTAssertTrue(PreviewMirroring.apply(true, to: connection))

        XCTAssertEqual(connection.log, ["automatic=false", "mirrored=true"])
        XCTAssertFalse(connection.automaticallyAdjustsVideoMirroring)
        XCTAssertTrue(connection.isVideoMirrored)
    }

    func testCanTurnMirroringOffExplicitly() {
        let connection = FakeMirrorConnection(supported: true, automatic: true)

        XCTAssertTrue(PreviewMirroring.apply(false, to: connection))

        XCTAssertEqual(connection.log, ["automatic=false", "mirrored=false"])
    }

    func testUnsupportedConnectionIsLeftUntouched() {
        let connection = FakeMirrorConnection(supported: false, automatic: true)

        XCTAssertFalse(PreviewMirroring.apply(true, to: connection))

        XCTAssertTrue(connection.log.isEmpty)
        XCTAssertTrue(connection.automaticallyAdjustsVideoMirroring)
    }

    func testMissingConnectionReturnsFalse() {
        XCTAssertFalse(PreviewMirroring.apply(true, to: nil))
    }
}

private final class FakeMirrorConnection: VideoMirrorable {
    let isVideoMirroringSupported: Bool
    private(set) var log: [String] = []

    var automaticallyAdjustsVideoMirroring: Bool {
        didSet { log.append("automatic=\(automaticallyAdjustsVideoMirroring)") }
    }

    var isVideoMirrored = false {
        didSet { log.append("mirrored=\(isVideoMirrored)") }
    }

    init(supported: Bool, automatic: Bool) {
        isVideoMirroringSupported = supported
        automaticallyAdjustsVideoMirroring = automatic
        log.removeAll()
    }
}
