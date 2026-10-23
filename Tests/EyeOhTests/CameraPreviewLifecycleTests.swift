import AVFoundation
import XCTest
@testable import EyeOh

// MARK: - Engine (session start, switch and stop)

final class PreviewCaptureEngineTests: XCTestCase {
    private func makeEngine(
        session: FakePreviewSession = FakePreviewSession(),
        devices: [FakePreviewDevice]
    ) -> (PreviewCaptureEngine, FakePreviewSession) {
        let engine = PreviewCaptureEngine(session: session) { id in
            devices.first { $0.uniqueID == id }
        }
        return (engine, session)
    }

    func testStartingSameCameraTwiceDoesNotReconfigureOrRestart() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a")])

        XCTAssertNil(engine.start(cameraID: "a"))
        session.log.removeAll()

        XCTAssertNil(engine.start(cameraID: "a"))
        XCTAssertEqual(session.log, [])
    }

    func testStartingSameCameraWhileStoppedOnlyRestartsTheSession() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a")])
        XCTAssertNil(engine.start(cameraID: "a"))
        engine.pause()
        session.log.removeAll()

        XCTAssertNil(engine.start(cameraID: "a"))
        XCTAssertEqual(session.log, ["startRunning"])
    }

    func testFirstStartConfiguresInputPresetThenStarts() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a")])

        XCTAssertNil(engine.start(cameraID: "a"))

        XCTAssertEqual(
            session.log,
            ["begin", "detach", "attach a", "preset hd1920x1080", "commit", "startRunning"]
        )
        XCTAssertTrue(session.isRunning)
    }

    func testSwitchingCameraSwapsInputsInsideOneConfigurationBlock() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a"), FakePreviewDevice(id: "b")])
        XCTAssertNil(engine.start(cameraID: "a"))
        session.log.removeAll()

        XCTAssertNil(engine.start(cameraID: "b"))

        XCTAssertEqual(session.log, ["begin", "detach", "attach b", "preset hd1920x1080", "commit"])
        XCTAssertEqual(session.activeDeviceID, "b")
        XCTAssertTrue(session.isRunning)
    }

    func testFailedSwitchRestoresPreviousInputAndStopsCapture() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a"), FakePreviewDevice(id: "b")])
        XCTAssertNil(engine.start(cameraID: "a"))
        session.refusedDeviceIDs = ["b"]
        session.log.removeAll()

        XCTAssertEqual(engine.start(cameraID: "b"), .cannotConnect)

        XCTAssertEqual(session.log, ["begin", "detach", "attach b", "reattach a", "commit", "stopRunning"])
        XCTAssertEqual(session.activeDeviceID, "a")
        XCTAssertFalse(session.isRunning)
    }

    func testThrowingInputReportsErrorAndRestoresPreviousInput() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a"), FakePreviewDevice(id: "b")])
        XCTAssertNil(engine.start(cameraID: "a"))
        session.throwingDeviceIDs = ["b"]

        XCTAssertEqual(engine.start(cameraID: "b"), .other("Fake input error"))
        XCTAssertEqual(session.activeDeviceID, "a")
    }

    func testPresetFollowsWhatTheCameraSupports() {
        let device = FakePreviewDevice(id: "a", supported: [.hd1280x720])
        let (engine, session) = makeEngine(devices: [device])

        XCTAssertNil(engine.start(cameraID: "a"))

        XCTAssertTrue(session.log.contains("preset hd1280x720"))
    }

    func testSuspendedCameraIsNotOpened() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a", suspended: true)])

        XCTAssertEqual(engine.start(cameraID: "a"), .suspended)

        XCTAssertNil(session.activeDeviceID)
        XCTAssertFalse(session.log.contains("begin"))
        XCTAssertFalse(session.log.contains("startRunning"))
    }

    func testSuspendedSwitchStopsTheCameraThatWasRunning() {
        let (engine, session) = makeEngine(devices: [
            FakePreviewDevice(id: "a"),
            FakePreviewDevice(id: "b", suspended: true),
        ])
        XCTAssertNil(engine.start(cameraID: "a"))

        XCTAssertEqual(engine.start(cameraID: "b"), .suspended)

        XCTAssertFalse(session.isRunning)
    }

    func testMissingOrDisconnectedCameraIsUnavailable() {
        let (engine, _) = makeEngine(devices: [FakePreviewDevice(id: "a", connected: false)])

        XCTAssertEqual(engine.start(cameraID: "a"), .unavailable)
        XCTAssertEqual(engine.start(cameraID: "missing"), .unavailable)
    }

    func testStopReleasesTheCamera() {
        let (engine, session) = makeEngine(devices: [FakePreviewDevice(id: "a")])
        XCTAssertNil(engine.start(cameraID: "a"))
        session.log.removeAll()

        engine.stop()

        XCTAssertEqual(session.log, ["stopRunning", "begin", "detach", "commit"])
        XCTAssertNil(session.activeDeviceID)
        XCTAssertFalse(session.isRunning)
    }

    func testStopOnIdleSessionDoesNotCallStopRunning() {
        let (engine, session) = makeEngine(devices: [])

        engine.stop()

        XCTAssertFalse(session.log.contains("stopRunning"))
    }
}

// MARK: - Store (events, suspension, visibility, permission)

@MainActor
final class CameraPreviewLifecycleTests: XCTestCase {
    private func makeStore(
        status: AVAuthorizationStatus = .authorized,
        failure: CameraPreviewFailure? = nil
    ) -> (CameraPreviewStore, RecordingPreviewController, StubAuthorization) {
        let controller = RecordingPreviewController()
        controller.startFailure = failure
        let authorization = StubAuthorization(current: status)
        return (CameraPreviewStore(controller: controller, authorization: authorization), controller, authorization)
    }

    private func settle() async {
        for _ in 0..<6 { await Task.yield() }
    }

    func testPresentedStoreReachesPreviewing() async {
        let (store, controller, _) = makeStore()

        store.present(cameraID: "cam")
        await settle()

        XCTAssertEqual(store.state, .previewing)
        XCTAssertEqual(controller.startedIDs, ["cam"])
    }

    func testStopFromPreviewingCallsControllerStopOnceAndLeavesActiveStates() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        controller.stopCount = 0

        store.stop()

        XCTAssertEqual(controller.stopCount, 1)
        XCTAssertNotEqual(store.state, .previewing)
        XCTAssertNotEqual(store.state, .connecting)
    }

    func testLateStartCompletionAfterStopIsIgnored() async {
        let (store, controller, _) = makeStore()
        controller.holdsCompletions = true
        store.present(cameraID: "cam")
        store.stop()

        controller.releaseCompletions()
        await settle()

        XCTAssertNotEqual(store.state, .previewing)
    }

    func testMirrorToggleForwardsWithoutRestartingTheSession() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        controller.stopCount = 0

        store.setMirrored(false)
        store.setMirrored(true)

        XCTAssertEqual(controller.mirroredValues, [false, true])
        XCTAssertEqual(controller.startedIDs, ["cam"])
        XCTAssertEqual(controller.stopCount, 0)
        XCTAssertEqual(store.state, .previewing)
    }

    // AC9

    func testRuntimeErrorFailsWithMessageAndStopsCapture() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        controller.stopCount = 0

        store.handle(.runtimeError("Boom"))

        XCTAssertEqual(store.state, .failed)
        XCTAssertEqual(store.errorMessage, "The camera stopped working: Boom")
        XCTAssertEqual(controller.stopCount, 1)
    }

    func testInterruptionShowsMessageThenResumesWhenItEnds() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()

        store.handle(.interrupted)
        XCTAssertEqual(store.state, .interrupted)
        XCTAssertNotNil(store.errorMessage)

        store.handle(.interruptionEnded)
        XCTAssertEqual(store.state, .connecting)
        await settle()
        XCTAssertEqual(store.state, .previewing)
        XCTAssertEqual(controller.startedIDs, ["cam", "cam"])
    }

    func testDisconnectOfActiveCameraFailsAndStopsCapture() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        controller.stopCount = 0

        store.handle(.deviceDisconnected(id: "cam"))

        XCTAssertEqual(store.state, .failed)
        XCTAssertEqual(store.errorMessage, "That camera was disconnected.")
        XCTAssertEqual(controller.stopCount, 1)
    }

    func testEventsForAnotherCameraAreIgnored() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        controller.stopCount = 0

        store.handle(.deviceDisconnected(id: "other"))
        store.handle(.deviceSuspended(id: "other"))
        store.handle(.deviceResumed(id: "other"))

        XCTAssertEqual(store.state, .previewing)
        XCTAssertEqual(controller.stopCount, 0)
        XCTAssertEqual(controller.pauseCount, 0)
    }

    func testEventsAreIgnoredOnceThePreviewIsClosed() async {
        let (store, _, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        store.stop()

        store.handle(.runtimeError("late"))

        XCTAssertNotEqual(store.state, .failed)
    }

    func testRetryRestartsAfterAFailure() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        store.handle(.deviceDisconnected(id: "cam"))

        store.retry(cameraID: "cam")
        await settle()

        XCTAssertEqual(store.state, .previewing)
        XCTAssertEqual(controller.startedIDs, ["cam", "cam"])
    }

    // AC10

    func testSuspendedCameraShowsDistinctStateAndResumesAutomatically() async {
        let (store, controller, _) = makeStore(failure: .suspended)

        store.present(cameraID: "cam")
        await settle()
        XCTAssertEqual(store.state, .suspended)
        XCTAssertEqual(store.errorMessage, CameraPreviewFailure.suspended.message)

        controller.startFailure = nil
        store.handle(.deviceResumed(id: "cam"))
        await settle()

        XCTAssertEqual(store.state, .previewing)
    }

    func testCameraSuspendedMidPreviewPausesCaptureWithoutReleasingIt() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        controller.stopCount = 0

        store.handle(.deviceSuspended(id: "cam"))

        XCTAssertEqual(store.state, .suspended)
        XCTAssertEqual(controller.pauseCount, 1)
        XCTAssertEqual(controller.stopCount, 0)

        store.handle(.deviceResumed(id: "cam"))
        await settle()
        XCTAssertEqual(store.state, .previewing)
    }

    func testResumeEventIsIgnoredWhenNotSuspended() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()

        store.handle(.deviceResumed(id: "cam"))

        XCTAssertEqual(controller.startedIDs, ["cam"])
    }

    // AC11

    func testHidingStopsCaptureAndShowingRestartsWhenAuthorized() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        controller.stopCount = 0

        store.setVisible(false, cameraID: "cam")
        XCTAssertEqual(controller.stopCount, 1)
        XCTAssertEqual(store.state, .connecting)

        store.setVisible(false, cameraID: "cam")
        XCTAssertEqual(controller.stopCount, 1)

        store.setVisible(true, cameraID: "cam")
        await settle()
        XCTAssertEqual(store.state, .previewing)
        XCTAssertEqual(controller.startedIDs, ["cam", "cam"])
    }

    func testShowingWithoutPriorHideDoesNothing() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()

        store.setVisible(true, cameraID: "cam")

        XCTAssertEqual(controller.startedIDs, ["cam"])
    }

    func testCameraPickerChangeWhilePausedDoesNotStartCapture() async {
        let (store, controller, _) = makeStore()
        store.present(cameraID: "cam")
        await settle()
        store.setVisible(false, cameraID: "cam")

        store.prepare(cameraID: "other")

        XCTAssertEqual(controller.startedIDs, ["cam"])
    }

    func testWakeNeverPromptsForPermission() async {
        let (store, controller, authorization) = makeStore(status: .authorized)
        store.present(cameraID: "cam")
        await settle()
        store.setVisible(false, cameraID: "cam")
        authorization.current = .denied

        store.setVisible(true, cameraID: "cam")
        await settle()

        XCTAssertEqual(store.state, .denied)
        XCTAssertEqual(authorization.requestCount, 0)
        XCTAssertEqual(controller.startedIDs, ["cam"])
    }

    // AC12

    func testShortcutOpenNeverPromptsAndMapsEachPermissionState() async {
        let cases: [(AVAuthorizationStatus, CameraPreviewStore.State)] = [
            (.notDetermined, .permissionRequired),
            (.denied, .denied),
            (.restricted, .restricted),
            (.authorized, .previewing),
        ]
        for (status, expected) in cases {
            let (store, controller, authorization) = makeStore(status: status)
            store.present(cameraID: "cam")
            await settle()
            XCTAssertEqual(store.state, expected, "status \(status.rawValue)")
            XCTAssertEqual(authorization.requestCount, 0)
            XCTAssertEqual(controller.startedIDs.count, status == .authorized ? 1 : 0)
        }
    }

    func testNoCameraShowsMessageWithoutStarting() async {
        let (store, controller, _) = makeStore()

        store.present(cameraID: nil)

        XCTAssertEqual(store.state, .failed)
        XCTAssertEqual(store.errorMessage, "No camera is available to preview.")
        XCTAssertTrue(controller.startedIDs.isEmpty)
    }

    func testStartFailureShowsItsMessage() async {
        let (store, _, _) = makeStore(failure: .cannotConnect)

        store.present(cameraID: "cam")
        await settle()

        XCTAssertEqual(store.state, .failed)
        XCTAssertEqual(store.errorMessage, CameraPreviewFailure.cannotConnect.message)
    }

    // AC14

    func testTelemetryVocabularyIsUnchanged() {
        XCTAssertEqual(Diagnostics.Event.allCases.count, 6)
    }
}

// MARK: - Test doubles

final class FakePreviewSession: PreviewSessionAdapting {
    var log: [String] = []
    private(set) var isRunning = false
    private var inputs: [String] = []
    var refusedDeviceIDs: Set<String> = []
    var throwingDeviceIDs: Set<String> = []

    var activeDeviceID: String? { inputs.first }

    func beginConfiguration() { log.append("begin") }
    func commitConfiguration() { log.append("commit") }

    func detachInputs() -> AnyObject? {
        log.append("detach")
        let first = inputs.first
        inputs.removeAll()
        return first.map { $0 as NSString }
    }

    func attachInput(for device: PreviewCaptureDevice) throws -> Bool {
        log.append("attach \(device.uniqueID)")
        if throwingDeviceIDs.contains(device.uniqueID) {
            throw NSError(domain: "fake", code: 1, userInfo: [NSLocalizedDescriptionKey: "Fake input error"])
        }
        if refusedDeviceIDs.contains(device.uniqueID) { return false }
        inputs = [device.uniqueID]
        return true
    }

    func reattach(_ input: AnyObject) {
        guard let id = input as? NSString else { return }
        log.append("reattach \(id)")
        inputs = [id as String]
    }

    func setPreset(_ preset: AVCaptureSession.Preset) {
        log.append("preset \(presetName(preset))")
    }

    func startRunning() {
        log.append("startRunning")
        isRunning = true
    }

    func stopRunning() {
        log.append("stopRunning")
        isRunning = false
    }
}

private func presetName(_ preset: AVCaptureSession.Preset) -> String {
    switch preset {
    case .hd1920x1080: "hd1920x1080"
    case .hd1280x720: "hd1280x720"
    case .high: "high"
    case .low: "low"
    default: preset.rawValue
    }
}

struct FakePreviewDevice: PreviewCaptureDevice {
    let uniqueID: String
    var isConnected: Bool
    var isSuspended: Bool
    var supported: Set<AVCaptureSession.Preset>

    init(
        id: String,
        connected: Bool = true,
        suspended: Bool = false,
        supported: Set<AVCaptureSession.Preset> = [.hd1920x1080, .hd1280x720, .high, .low]
    ) {
        uniqueID = id
        isConnected = connected
        isSuspended = suspended
        self.supported = supported
    }

    func supportsPreset(_ preset: AVCaptureSession.Preset) -> Bool {
        supported.contains(preset)
    }
}

final class RecordingPreviewController: CameraPreviewControlling, @unchecked Sendable {
    let session = AVCaptureSession()
    var onEvent: (@Sendable (CameraPreviewEvent) -> Void)?
    var startFailure: CameraPreviewFailure?
    var holdsCompletions = false
    private(set) var startedIDs: [String] = []
    var stopCount = 0
    private(set) var pauseCount = 0
    private(set) var mirroredValues: [Bool] = []
    private var held: [@Sendable (CameraPreviewFailure?) -> Void] = []

    func start(cameraID: String, completion: @escaping @Sendable (CameraPreviewFailure?) -> Void) {
        startedIDs.append(cameraID)
        if holdsCompletions {
            held.append(completion)
        } else {
            completion(startFailure)
        }
    }

    func releaseCompletions() {
        let pending = held
        held = []
        pending.forEach { $0(nil) }
    }

    func stop() { stopCount += 1 }
    func pause() { pauseCount += 1 }
    func setMirrored(_ mirrored: Bool) { mirroredValues.append(mirrored) }
}

@MainActor
final class StubAuthorization: CameraAuthorizationControlling {
    var current: AVAuthorizationStatus
    private(set) var requestCount = 0

    init(current: AVAuthorizationStatus) {
        self.current = current
    }

    func status() -> AVAuthorizationStatus { current }

    func requestAccess() async -> Bool {
        requestCount += 1
        return true
    }
}
