# EyeOh findings: instant camera preview (studied: Hand Mirror 4.0.5)

Track branch: `rea/eyeoh`, worktree `/Users/mattcrombie/Dev/Projects/rea-work/eyeoh`.
Base commit: `7257de3` (release/0.5.0, "Shortcuts: reject system-reserved combos, help text; add GitHub link").
Matt's checkout at `/Users/mattcrombie/Dev/Projects/EyeOh` had 1 modified file (`Sources/EyeOh/EyeOhMenuView.swift`, a 7 line menu scroll-height change) and an untracked `.claude/` folder when this was written. Neither is in this base. The menu change does not touch the camera section, but the build stage will need to rebase or merge if Matt commits it first.

Labels used below: **observed** (seen directly in REA, otool, nm, strings or Apple SDK headers), **inferred** (reasoned from observed facts), **unverified** (not checked, or not checkable here).

## 1. Summary

**Studied.** Hand Mirror (Mac App Store build 4.0.5, build 1732, universal arm64 and x86_64, Swift, AppKit plus SwiftUI) as a static target. It is a menu-bar camera mirror that shows a live preview the moment you click its icon or press a hotkey. I looked at how it starts and stops capture, what container it shows the preview in, how it picks and remembers a camera, how it mirrors, how it treats permission, and what it does when a camera misbehaves. Nothing was launched or driven. The app was analysed from the installed copy on this Mac only.

**What EyeOh already has (observed in source).** A preview window (`Window("Camera Preview")`) reachable only from the menu row "Preview preferred camera…", a `CameraPreviewStore` state machine with correct permission handling and stale-completion guards (generation counter), a serial-queue `AVCaptureSession` controller, the system preferred camera API (`userPreferredCamera`) with hold-and-restore persistence, and a Carbon global-hotkey layer with four actions. The README says the product is for "checking the camera framing", and the scope guardrails allow "optional shortcuts" that make the job faster but forbid camera controls, effects and recording.

**What will be built (one focused session).** "Instant, trustworthy camera preview":

1. A global shortcut action to show and hide the preview (press again to close), backed by an AppKit-owned preview window so it can be toggled from outside SwiftUI.
2. A persisted mirror toggle that sets mirroring explicitly on the preview connection instead of leaving it to AVFoundation's automatic choice.
3. A hardened capture lifecycle: idempotent start, in-place camera swap, a capped preset ladder, and handling for interruption, runtime error, disconnect and a suspended camera (lid closed or privacy shutter).
4. Window behaviours that matter for a framing check: keep in front, close on losing focus, remembered frame, capture stops whenever the window is not visible.
5. Optional stretch: a rule-of-thirds and centre framing guide drawn over the preview.

**Why this gap.** It is the only camera feature that is both inside the stated scope and visibly behind the target. EyeOh needs a menu open plus a click to see yourself; Hand Mirror needs one keystroke. EyeOh also never reacts to a camera that dies mid-preview (the window just sits black), and its mirroring depends on AVFoundation's default for each camera type, which makes a built-in camera and a USB camera look different. None of it needs private API, new entitlements, new telemetry events or a companion app, and V2_PHONE_CAMERA.md (EyeOh Link) stays separate.

Explicitly **not** copied or built: snapshots and Photos saving, reactions and video effects, zoom and rotation sliders, window masks, notch trigger, mic check, purchases and tip jar, Dock icon options, onboarding. They are either out of EyeOh's scope or are Hand Mirror product features.

## 2. Evidence

All raw evidence is outside the repo in `/Users/mattcrombie/Dev/Projects/rea-work/_evidence/eyeoh/`. Nothing from it is copied into this repo.

### 2.1 Commands run and what each showed

| Command (REA = `node /Users/mattcrombie/Dev/Projects/rea-darkice/scripts/rea.mjs`) | Output file | Result |
|---|---|---|
| `$REA inspect-macho "/Applications/Hand Mirror.app" --format json` | `inspect-macho.json` (ev_25897300c070…) | Universal Mach-O, arm64 slice at offset 1949696, min macOS 14.4, SDK 26.5. 46 dependencies. |
| `$REA inspect-signature …` | `inspect-signature.json` (ev_f1a3087b98f2…) | Signed by "Apple Mac OS Application Signing" (Mac App Store build). Sandbox on. Entitlements: camera, audio-input, user-selected files, Photos library. |
| `$REA inspect-plist …/Info.plist` | `inspect-plist.json` (ev_fd4b40a715ac…) | Camera, microphone and Photos usage strings. `LSMinimumSystemVersion` 14.4. Main storyboard present. |
| `$REA decode-interface-builder …` | `decode-ib.json` (ev_c4cde4f9c982…) | Only the stock main menu and a single hosting view controller. The UI is SwiftUI hosted in AppKit, not storyboard-driven. |
| `otool -L`, `nm -u`, `strings -a` on the thinned arm64 slice | `otool-L.txt`, `nm-undefined.txt`, `nm-undef-demangled.txt`, `strings.txt` | Linked frameworks, imported AVFoundation, AppKit and SwiftUI symbols, log message text, Swift type and Objective-C class names. The binary is stripped, so internal function names are not available. |
| `$REA trace … "Starting a new session" --snapshot hopper-snapshot.json` plus 24 further literal traces (log messages) | `trace-start-session.json` (ev_f68d4267c475…), `traces/t1.json` to `t25.json` | Mapped each lifecycle log message to its containing function address (Hopper provider, arm64 slice). |
| `$REA trace … <selector>` for `startRunning`, `stopRunning`, `setAutomaticallyAdjustsVideoMirroring`, `setVideoGravity`, `isCenterStageActive`, `isSuspended`, `isConnected`, and negative checks for `setVideoMirrored`, `userPreferredCamera`, `systemPreferredCamera`, `videoZoomFactor`, `setAffineTransform`, `setTransform` | `traces/q-*.json` | Who calls which AVFoundation API, and which APIs are absent. |
| `$REA decompile … <address> --snapshot …` for 24 functions (session start, session stop, session configure, input swap, device list, device-preference lookup, preview-layer setup, popover close, camera switch) | `dec/*.txt`, `dec-100096354.json` (ev_9f9c02e1abb7…) | Hopper pseudocode, read for control flow and Objective-C message sends only. |
| `swift test --filter "CameraPreviewStoreTests\|CameraDeviceStoreTests\|CameraPersistenceTests"` in this worktree | `baseline-swift-test.txt` | 21 tests, 0 failures on the base commit. Swift 6.4 toolchain. |
| SDK header reads (`AVCaptureSession.h`, `AVCaptureDevice.h`, macOS SDK) | not saved | Confirmed API availability and documented behaviour used in section 3.4 and 4. |

Hopper was used (it opened without a licence or demo prompt) and was quit when the work finished (`pgrep` showed no Hopper process afterwards). REA CLI calls here are one-shot, so there was no REA session left to `close-binary`.

### 2.2 Coverage gaps and unknowns

- No dynamic observation. Hand Mirror was not run, so start latency, memory, the exact default for mirroring, and visual behaviour are **unverified**.
- The binary is stripped. Function bodies were read for control flow only. Swift value-type logic (settings structs, the popover sizing) was not recovered.
- The caller chain from "popover closed" to "stop capture" is **not fully traced**. I saw the stop function (stops the session on a private serial queue only if running), saw it invoked from a notification-style handler, and saw the popover-closed handler dispatch work to the main queue, but I did not follow the last hop. The claim that capture stops on close is **inferred**.
- Hot-plug handling: no reference to the connect or disconnect notifications was found in strings or imports. The device list is rebuilt at each controller start and on an internal refresh. Whether it also refreshes on hot-plug is **unknown** (absence of a symbol is bounded evidence, not proof).
- The mirror implementation is **inferred** (see 3.4). Settings screens (general, smart window, window mask, notch trigger, mic check, reactions) were enumerated by name only.
- Behaviour on Intel (x86_64 slice) was not examined; the arm64 slice was.
- Hand Mirror's licence terms were not read beyond signing and entitlement facts. See section 5.

## 3. How the target does it

### 3.1 Capture session lifecycle (fast start, clean teardown)

- **One long-lived `AVCaptureSession`** owned by a camera-session object, created lazily the first time it is asked for and then reused. Observed (lazy getter allocates and initialises it once).
- **All start, stop and reconfiguration run on a private serial dispatch queue** (queue label names it a session queue); UI callbacks hop back to the main queue. Observed.
- **Start is idempotent.** The start routine first asks the session whether it is already running. If so it skips reconfiguration and only posts a main-queue completion. If not, it logs, calls `beginConfiguration`, configures inputs and outputs, calls `commitConfiguration`, then `startRunning`, then posts the main-queue completion. Observed.
- **Every start re-reads the device list first** and re-resolves the selected camera, then optionally sets up the microphone (only when the user enabled mic metering), then starts the session. With no usable camera it logs and goes to a "no camera" state instead of starting. Observed.
- **Stop** dispatches to the session queue, and there calls `stopRunning` only if the session is running. It does not tear the session down or release it. Observed. Whether it also removes inputs afterwards is not established (a separate cleanup routine runs after dispatch; not decompiled in detail).
- **Camera switching happens inside the running session.** The switch path removes the current input and adds the new `AVCaptureDeviceInput` within a configuration block, checks `canAddInput` first, and logs "can't add input" on failure. It skips the work when the requested device is already the current input. Observed.
- **Preset ladder.** The preset is chosen per device by testing `supportsSessionPreset` in order 3840x2160, then 1920x1080, then 1280x720, then the "low" preset. Observed. (The session is configured with the highest the camera supports; EyeOh will deliberately cap lower, see 4.)
- **Outputs.** A video-data output is added when `canAddOutput` allows it; an audio-data output exists only for the optional mic meter. The preview itself uses `AVCaptureVideoPreviewLayer`, not the video-data output. Observed (imports) and inferred (role).
- **Session notifications observed (imported symbols and log text):** did start running, did stop running, was interrupted, interruption ended, runtime error (with the error key). Each is logged; whether the UI changes state in response is **unverified**.
- **Device availability.** The camera list is the discovery-session result filtered to devices that are `isConnected` and not `isSuspended`. Observed (both selectors are referenced from the device-list function). Apple documents `isSuspended` as true for a notebook's internal camera when the lid is closed and for an external camera with its privacy iris shut.
- **Discovery device types referenced:** built-in wide angle and external only. No Continuity Camera or Desk View type. Observed (imports). EyeOh already lists both of those, which is better.
- **Reading effects state:** Center Stage and Portrait effect flags are read on the device and only logged. No effect control is exposed by the preview. Observed.
- **No pre-warming** was found: nothing starts the session at launch or login. Capture begins when the user opens the preview. **Inferred** from the start path being driven by a notification/handler rather than app launch.

### 3.2 Container choice: popover first, detachable, optional floating window

- The default container is an `NSPopover` anchored to the status item. The app delegate implements the detach hooks (should-detach, did-detach, detachable window for popover), so the user can drag the popover out into a free window. Observed.
- A second container, an `NSWindow` subclass ("smart window"), is a user setting: window type picker, display picker, preset or custom position, "keep window in front", "close window when unfocused", "lock aspect ratio", and a remembered size. Observed (settings labels, `initWithContentRect:styleMask:backing:defer:`, key-window resign notification).
- The popover/window is hosted SwiftUI (`NSHostingView`) with a purpose-built preview view whose layer is an `AVCaptureVideoPreviewLayer`. Observed.
- **Notch-aware icon handling.** A status-item visibility checker uses the Accessibility element-at-position API plus `auxiliaryTopLeftArea` and `auxiliaryTopRightArea` to detect an icon hidden behind the notch or overflowing, then warns and suggests a shortcut. Observed. This needs Accessibility trust and is not recommended for EyeOh (a hotkey already solves the same problem).

### 3.3 Camera selection and persistence

- Hand Mirror keeps **its own** default-camera setting in preferences (a stored preference key with a sentinel meaning "none saved", plus the camera's localised name), not the system preference. The binary imports and references neither `userPreferredCamera` nor `systemPreferredCamera`. Observed (negative traces).
- Resolution order at refresh: saved preference if it matches a connected device, otherwise the first available device; if none, log an error. Observed (logic) and inferred (matching by unique ID, based on a "camera not found with id" message).
- Changing camera in the UI saves the choice and posts an internal "switched camera input" notification that drives the in-session swap. A "switch camera" action cycles to the next device and logs when there is none. Observed.
- EyeOh is ahead here: it sets macOS's `userPreferredCamera`, has hold-and-restore logic and a rate limiter. That should be kept unchanged.

### 3.4 Mirroring

- The preview layer is configured with `videoGravity` aspect-fill and `automaticallyAdjustsVideoMirroring = false` on the layer's connection. Observed.
- The same routine sets a video **rotation angle** on that connection from a published setting, after checking `isVideoRotationAngleSupported`. Observed.
- `setVideoMirrored:` is **not referenced anywhere** in the binary; neither are `setTransform`, `setAffineTransform` or `videoZoomFactor`. SwiftUI `scaleEffect`, `rotationEffect` and `rotation3DEffect` modifiers are imported. So mirroring and zoom are most likely **view-level transforms in SwiftUI** (a 180 degree Y-axis rotation or negative X scale). **Inferred.**
- Consequence for EyeOh: the public, cleaner route is the connection's own mirroring property, but only after turning automatic adjustment off. This is the standard API and avoids transforming a hosting view. See 4.
- There is a separate "photo is mirrored" flag for saved snapshots. Not relevant to EyeOh.

### 3.5 Hotkeys

- A single user-configurable global shortcut toggles the popover or window. Implemented with the open-source KeyboardShortcuts library (Carbon hot keys: `RegisterEventHotKey` family, symbolic hot-key checks to warn about system conflicts, recorder control). Observed (bundle, class names, strings).
- The Toggle path logs separate branches for popover and main window, so the same shortcut opens, and (when already shown) closes. **Inferred** from the "toggle request" log text for each branch.
- EyeOh already has the same mechanism (Carbon, no Accessibility permission) plus a system-shortcut guard. Reuse it.

### 3.6 Permissions and the camera-in-use indicator

- Camera permission is requested during first-run onboarding (step one asks for it), using `requestAccessForMediaType:completionHandler:`; a "gave camera permissions" notification starts the session once granted. Observed.
- Hand Mirror is sandboxed (camera entitlement) and has no code that touches the system camera indicator. There is no app-controllable indicator on macOS; the green dot and Control Center camera entry follow any running capture session. Observed (no API) and standard platform behaviour.
- Because the dot follows `startRunning`/`stopRunning`, the right privacy behaviour is to run the session only while the preview is visible and to stop it promptly. Hand Mirror does stop on a session queue (3.1).
- It also reads and keeps a hidden-by-notch/accessibility state; none of that is camera-permission related.

### 3.7 Edge cases visible in the target

- No cameras: log and show a "no camera selected" state.
- Input cannot be added: logged, session left as it was.
- Same camera already running: do nothing.
- Closed notebook lid or shut privacy shutter: camera filtered from the list (via `isSuspended`).
- Interruption and runtime error notifications are subscribed to and logged.
- The display the window appears on can change; the window is resized and repositioned when it does.

## 4. Build spec for EyeOh

All of this uses public AVFoundation and AppKit API. No new entitlements, no Info.plist keys, no new `Diagnostics.Event` values, no telemetry. `NSCameraUsageDescription` and the camera entitlement already exist (Scripts/package_app.sh, Config/EyeOh-Direct.entitlements, Config/EyeOh-MAS.entitlements).

### 4.1 Files and modules

**Add**

| File | Purpose |
|---|---|
| `Sources/EyeOh/CameraPreviewSettings.swift` | `@MainActor @Observable final class CameraPreviewSettings`: `mirrorsPreview: Bool` (default `true`, key `camera.preview.mirrored`), `keepsWindowInFront: Bool` (default `false`, key `camera.preview.keepInFront`), `closesWhenUnfocused: Bool` (default `false`, key `camera.preview.closeWhenUnfocused`), `showsFramingGuide: Bool` (default `false`, key `camera.preview.framingGuide`). Injectable `UserDefaults`. |
| `Sources/EyeOh/CameraPreviewWindowController.swift` | `@MainActor final class CameraPreviewWindowController`. Owns one `NSWindow` hosting `CameraPreviewWindow` through `NSHostingController`. API: `show()`, `hide()`, `toggle()`, `isVisible`. Depends on a small `PreviewWindowHosting` protocol so tests can use a fake window. |
| `Sources/EyeOh/PreviewMirroring.swift` | `protocol VideoMirrorable` (`isVideoMirroringSupported`, `automaticallyAdjustsVideoMirroring {get set}`, `isVideoMirrored {get set}`), `extension AVCaptureConnection: VideoMirrorable`, and `enum PreviewMirroring { static func apply(_ mirrored: Bool, to: VideoMirrorable?) -> Bool }`. |
| `Sources/EyeOh/PreviewPresetPlanner.swift` | `enum PreviewPresetPlanner { static func preset(supports: (AVCaptureSession.Preset) -> Bool) -> AVCaptureSession.Preset }` with ladder `.hd1920x1080`, `.hd1280x720`, `.high`, `.low`. |
| `Sources/EyeOh/FramingGuideOverlay.swift` (stretch) | SwiftUI `Shape` or `Canvas` drawing thirds lines and centre ticks inside the aspect-fit video rect. |
| `Tests/EyeOhTests/PreviewMirroringTests.swift`, `PreviewPresetPlannerTests.swift`, `CameraPreviewSettingsTests.swift`, `CameraPreviewWindowControllerTests.swift`, `CameraPreviewLifecycleTests.swift` | See acceptance criteria. |

**Change**

| File | Change |
|---|---|
| `Sources/EyeOh/HotkeyPreferences.swift` | Append `case toggleCameraPreview` as the **last** `HotkeyAction` case, title "Show / hide camera preview". Append, do not insert: `HotkeyCenter` uses the index in `allCases` as the Carbon hot-key ID. |
| `Sources/EyeOh/ShortcutCoordinator.swift` | Add an injected `cameraPreview: CameraPreviewWindowController` (or closure) and handle the new action by calling `toggle()`. No HUD needed. |
| `Sources/EyeOh/EyeOhApp.swift` | Remove `Window("Camera Preview", id: "camera-preview")`. Create the `CameraPreviewWindowController` in `init()` next to `ShortcutCoordinator`, and pass it to the coordinator and the menu. |
| `Sources/EyeOh/EyeOhMenuView.swift` | "Preview preferred camera…" calls `previewController.show()` (still records `Diagnostics.previewOpened`) instead of `openWindow`. Show the bound shortcut as secondary text if present. Remove the `openWindow` environment use if unused. |
| `Sources/EyeOh/CameraPreviewView.swift` | `CameraPreviewStore` and window view changes below. Replace `dismissWindow` with a `onClose` closure. Drive start and stop explicitly from the window controller, not from `onAppear`/`onDisappear`, because a reused `NSWindow` does not reliably fire `onDisappear` on order-out. Add mirror toggle and (stretch) guide toggle to the header, with accessibility labels. |
| `Sources/EyeOh/CameraPreviewController.swift` | Lifecycle hardening below. Keep `CameraPreviewControlling` as the test seam; extend it (see interface). |
| `Sources/EyeOh/AppWindowPresenter.swift` | No change expected; reuse `bringToFront(title:)` or call its private `present` through a new `present(_ window:)` internal entry point if the controller needs it. |
| `README.md`, `CHANGELOG.md` (Unreleased > Added) | One bullet each. Scope guardrail wording stays: preview is live-only, nothing recorded. |

### 4.2 Interfaces

```swift
// CameraPreviewController.swift
protocol CameraPreviewControlling: AnyObject, Sendable {
    var session: AVCaptureSession { get }
    /// No-op success when the same camera is already running.
    func start(cameraID: String, completion: @escaping @Sendable (CameraPreviewFailure?) -> Void)
    func stop()
    func setMirrored(_ mirrored: Bool)
    /// Called on the main actor for interruption, runtime error, disconnect, suspend/unsuspend.
    var onEvent: (@Sendable (CameraPreviewEvent) -> Void)? { get set }
}

enum CameraPreviewEvent: Equatable, Sendable {
    case interrupted, interruptionEnded
    case runtimeError(String)
    case deviceDisconnected(id: String)
    case deviceSuspended(id: String), deviceResumed(id: String)
}

enum CameraPreviewFailure: Equatable, Sendable { case unavailable, suspended, cannotConnect, other(String) }
```

`CameraPreviewStore.State` gains `.interrupted` and `.suspended`. `failed` keeps `errorMessage`. Add `func handle(_ event: CameraPreviewEvent)`, `func retry(cameraID:)` and `func setVisible(_ visible: Bool, cameraID: String?)` (used for occlusion, minimise and sleep).

Capture steps in `CameraPreviewController` (all on the existing serial queue):

1. `guard let device = AVCaptureDevice(uniqueID:)`, check `device.isConnected` and `!device.isSuspended` before opening it. If suspended, return `.suspended` without touching the session.
2. If `session.isRunning` and the current input's `device.uniqueID == cameraID`, complete success immediately (no stop, no start).
3. Otherwise `beginConfiguration()`; remember the previous input; `removeInput`; create `AVCaptureDeviceInput(device:)`; if `canAddInput` then `addInput`, else **re-add the previous input** so the session is never left empty; set `sessionPreset` from `PreviewPresetPlanner` using `device.supportsSessionPreset`; `commitConfiguration()`; `startRunning()` only if not already running.
4. `stop()` = on the queue, `stopRunning()` if running, then remove inputs under a configuration block. Never keep a session running while no preview window is visible.
5. Subscribe once (token stored, removed in `deinit`) to `AVCaptureSession.runtimeErrorNotification`, `wasInterruptedNotification`, `interruptionEndedNotification` for this session, `AVCaptureDevice.wasDisconnectedNotification` (compare `uniqueID` with the active input), and KVO on the active device's `isSuspended`. Translate to `CameraPreviewEvent`.
6. `setMirrored(_:)` finds the preview connection and applies `PreviewMirroring.apply`. Because the preview layer's connection exists only once an input is attached, the SwiftUI layer view calls `apply` when the layer is created, after each input change, and whenever `mirrorsPreview` changes.

`PreviewMirroring.apply` contract: return `false` and do nothing for a nil connection or `isVideoMirroringSupported == false`; otherwise set `automaticallyAdjustsVideoMirroring = false` **first**, then `isVideoMirrored = mirrored`. Setting `isVideoMirrored` while automatic adjustment is on, or when mirroring is unsupported, raises `NSInvalidArgumentException` (Apple header comment), which would crash the app.

`CameraPreviewWindowController` behaviour:

- Window: titled, closable, miniaturizable, resizable; title "Camera Preview"; `isReleasedWhenClosed = false`; `setFrameAutosaveName("EyeOhCameraPreview")`; `collectionBehavior` includes `.moveToActiveSpace`; minimum content size 560 by 430 (same as today).
- `show()`: if hidden, refresh cameras, call `previewStore.present(cameraID:)`, then bring forward and activate (the app is `LSUIElement`, so activation is needed). If already visible, bring it to front.
- `toggle()`: visible and key or merely visible -> `hide()`; otherwise `show()`.
- `hide()`: `previewStore.stop()` then `orderOut`/`close`. The delegate's `windowWillClose` also calls `previewStore.stop()` so the red button, Done, Escape and the shortcut all converge on one path.
- `level = .floating` when `keepsWindowInFront`, else `.normal`. Observe `NSWindow.didResignKeyNotification` and close when `closesWhenUnfocused`.
- Observe `NSWindow.didChangeOcclusionStateNotification`, `NSWindow.didMiniaturizeNotification`/`didDeminiaturizeNotification`, and `NSWorkspace.willSleepNotification`/`didWakeNotification`: stop capture when the window is not visible or the Mac sleeps; restart through `setVisible(true, …)` when it is visible again.
- Escape closes (`keyboardShortcut(.cancelAction)` on a hidden button, or `cancelOperation(_:)`).

### 4.3 Acceptance criteria

Unit-testable with fakes unless marked **MANUAL**.

- **AC1** `HotkeyAction.toggleCameraPreview` exists, is the last case of `allCases`, has a title, is unset by default, persists and clears via `HotkeyPreferences`, is rejected as a duplicate of another action's binding, and appears in the Shortcuts settings list (the view iterates `allCases`).
- **AC2** `CameraPreviewWindowController.toggle()` on a hidden window shows it and calls `previewStore.present` once; on a visible window hides it and calls `stop` once. Verified with a fake `PreviewWindowHosting`.
- **AC3** Every close path (window close button, Done, Escape, shortcut, menu row when already open) results in exactly one `controller.stop()` and `state` no longer `connecting` or `previewing`. Late `start` completions after close are ignored (existing generation-counter test must still pass).
- **AC4** Starting the same camera ID twice while running does not call stop, `beginConfiguration` or `startRunning` the second time and completes with success. Verified with a fake session adapter.
- **AC5** Switching camera while running swaps inputs inside one `beginConfiguration`/`commitConfiguration` pair. If the new input cannot be added, the previous input is restored and the failure is reported. Fake session adapter records call order.
- **AC6** `PreviewPresetPlanner.preset` returns the first supported of 1080p, 720p, `.high`, `.low` and never throws. Table tests with a closure per case, including "nothing supported" returns `.low`.
- **AC7** `PreviewMirroring.apply`: with automatic adjustment on and mirroring supported, the recorded call order is `automaticallyAdjustsVideoMirroring = false` then `isVideoMirrored = value`; with mirroring unsupported or a nil connection, no property is touched and it returns `false`.
- **AC8** `CameraPreviewSettings` defaults (mirror on, others off), persist across new instances using a throwaway `UserDefaults` suite, and the mirror toggle in the preview header calls `setMirrored` without restarting the session (fake controller sees no `stop` or `start`).
- **AC9** `handle(.runtimeError)`, `handle(.interrupted)` and `handle(.deviceDisconnected(id))` for the active camera move the store out of `previewing` with a specific message and, for runtime error and disconnect, stop capture. `handle(.interruptionEnded)` returns to `connecting` then `previewing` if the window is visible. Events for a different camera ID are ignored. "Try Again" restarts.
- **AC10** If the camera is suspended at start, the store shows a distinct "unavailable (lid closed or privacy shutter)" state and does not open the session. `deviceResumed` for that ID starts capture automatically while the window is visible.
- **AC11** `setVisible(false, …)` (occluded, minimised, system sleep) stops capture; `setVisible(true, …)` restarts it only if permission is `.authorized`. Permission prompts still occur only from the "Allow Preview" button, never from the shortcut or from a wake.
- **AC12** Permission regression: `notDetermined`, `denied`, `restricted` and `authorized` produce the same states as before when opened by the shortcut. All existing `CameraPreviewStoreTests`, `CameraDeviceStoreTests` and `CameraPersistenceTests` pass unchanged.
- **AC13** `keepsWindowInFront` maps to `NSWindow.level == .floating` and back; `closesWhenUnfocused` closes on `didResignKey` only when enabled. Both default off. Frame autosave name is set.
- **AC14** No new `Diagnostics.Event` case and no change to `TELEMETRY.md`; `Diagnostics.Event.allCases.count` is still 6.
- **AC15** Full `swift test` passes with no hardware-dependent tests added; `shellcheck Scripts/*.sh run-menubar.sh stop-menubar.sh` unchanged and clean.
- **AC16** README (one shortcut line) and CHANGELOG (Unreleased > Added) updated; wording keeps "nothing is recorded".
- **AC17 (stretch, optional)** `showsFramingGuide` draws thirds and centre ticks inside the aspect-fit video rect only, is off by default, persists, and has an accessibility label. Pure geometry function `FramingGuide.lines(in: CGRect) -> [Line]` is unit-tested.
- **AC18 MANUAL** (Matt, with a real camera): pressing the shortcut shows live video; pressing it again hides it and the green camera indicator in the menu bar goes away within about a second; repeating 20 times leaves no stuck indicator. Not run here.
- **AC19 MANUAL** Mirror on/off matches expectation for the built-in camera and a USB camera (text in view reads reversed when mirror is off for a webcam that previously looked mirrored). **Unverified** which cameras AVFoundation mirrors by default, hence the explicit setting.
- **AC20 MANUAL** Unplug a USB camera and close the MacBook lid with an external display during preview: window shows the specific message and recovers when plugged back or lid reopened.

### 4.4 Build and test commands

Run from `/Users/mattcrombie/Dev/Projects/rea-work/eyeoh`:

```bash
swift build
swift test --filter "CameraPreview|CameraDeviceStore|CameraPersistence|Hotkey|PreviewMirroring|PreviewPresetPlanner"
swift test
shellcheck Scripts/*.sh run-menubar.sh stop-menubar.sh
```

`./run-menubar.sh --test` (README) also runs the suite. Do not run `EYEOH_RUN_HARDWARE_TESTS=1`. Do not launch the app GUI on Matt's MacBook as part of the build stage (not approved); the first launch belongs to AC18 to AC20.

Baseline recorded on the base commit: the three camera test classes ran 21 tests with 0 failures on Swift 6.4 (`_evidence/eyeoh/baseline-swift-test.txt`). The full suite and `swift build` were not run in this stage.

### 4.5 Cannot be verified on this Mac (or without Matt)

- Real preview start latency, indicator timing, mirror defaults, Continuity Camera, Desk View, Center Stage and Portrait behaviour: need camera hardware and an interactive TCC grant.
- Camera permission prompt flow (TCC state belongs to the logged-in user).
- Lid-closed `isSuspended`, privacy shutter, hot-unplug, other-app-already-using-camera.
- Mac App Store sandbox behaviour (needs the MAS candidate build and a signing identity).
- Intel (x86_64) behaviour.

### 4.6 Decisions to keep deliberate

- **Preset cap at 1080p** is a design choice for lower power and faster start, not something Hand Mirror does (it takes the highest). Reasoning is **inferred**; measure before claiming a speed gain.
- **No pre-warming** the session at launch or login: it would light the camera indicator without the user asking. Keep it off.
- **List filtering by `isSuspended`** (Hand Mirror does this) is deliberately left out of `AVCameraClient.cameras()` in this spec, because hiding the built-in camera would interact with the 0.5.0 hold-and-restore logic and its tests. Only the preview handles suspension. Option for Matt: also filter the menu list (small change in `AVCameraClient.cameras()`, needs new `CameraDeviceStore` tests).
- **Keep `userPreferredCamera`** as the source of truth. Do not adopt Hand Mirror's own default-camera key.

## 5. Risks and action items for Matt

**Private API.** None required. Everything in section 4 is public AVFoundation and AppKit API (`AVCaptureConnection` mirroring, session notifications, `AVCaptureDevice.isSuspended`, `NSWindow` level and notifications, Carbon `RegisterEventHotKey` already in use). The Accessibility-based icon-visibility trick in Hand Mirror is intentionally not adopted.

**App Store and platform policy.** No new entitlements, usage strings or sandbox exceptions. `APP_REVIEW_NOTES.md` already justifies camera use as an explicitly opened live preview, never recorded; the shortcut opens the same preview and the notes should get one sentence saying so. Mac App Store review is unaffected by the window being AppKit-owned.

**Licence and terms.** Hand Mirror is a commercial, closed-source Mac App Store app with an in-app purchase. This stage was static analysis of the installed copy to understand behaviour. The spec is written in my own words from observed behaviour and public Apple API; no code, strings, artwork, sounds, copy or settings layout from Hand Mirror are to be reproduced. Apple's standard App Store licence terms generally restrict reverse engineering of licensed apps, and Hand Mirror's own terms were not read; whether that limits this analysis is a question for Matt, and the clean-room separation here (behavioural spec only, raw evidence outside the repo) is the mitigation. I am not giving legal advice. Hand Mirror also embeds the MIT-licensed KeyboardShortcuts library; EyeOh does not need it.

**Privacy.** Capture runs only while the preview window is visible, stops on every close, hide, minimise, full occlusion and sleep path, and never records, saves or sends frames. The framing guide (stretch) is drawn locally over the preview and not stored. No new telemetry.

**Blockers and action items.**

1. Rebase caveat: Matt's uncommitted `EyeOhMenuView.swift` change is not in this worktree; both touch the same file. Decide whether to commit that first.
2. Manual checks AC18 to AC20 need Matt at the Mac with a camera and are not approved for unattended GUI control.
3. Decide whether to include the stretch framing guide (AC17). It is inside the README's "framing check" purpose but Hand Mirror itself does not have one, so it is original design, not studied behaviour.
4. Decide whether to also filter the menu camera list on `isSuspended` (4.6).
5. Default for mirroring is `true` (a mirror feels natural for a framing check). Confirm.
6. Telemetry stays at six events. If Matt wants shortcut-usage stats, `TELEMETRY.md` and `Diagnostics.Event` would need a deliberate change; not included.

## Build result

Status: **done, with AC18 to AC20 awaiting Matt** (they need a camera and an interactive session). Build tool output tail: `docs/rea/eyeoh-build-log.txt`. Everything below was run in this worktree on Swift 6.4 (arm64).

### Commits (rea/eyeoh, on top of the findings commit)

1. `feat(camera): add explicit preview mirroring, preset planner and preview settings`
2. `feat(camera): harden preview capture lifecycle and recover from camera events`
3. `feat(camera): toggle the preview with a global shortcut from an AppKit-owned window`
4. `docs: describe the camera preview shortcut and recovery behaviour`

### Files changed

Added (Sources/EyeOh): `CameraPreviewSettings.swift`, `CameraPreviewWindowController.swift` (controller, `PreviewWindowHosting`, real `AppKitPreviewWindowHost`), `PreviewMirroring.swift`, `PreviewPresetPlanner.swift`, `PreviewCaptureEngine.swift` (session logic behind `PreviewSessionAdapting`/`PreviewCaptureDevice` test seams, plus the real AVFoundation adapters), `FramingGuideOverlay.swift`.

Changed: `CameraPreviewController.swift` (events, pause, mirroring, device watch), `CameraPreviewView.swift` (store states and methods, header toggles, Escape, mirrored layer view, guide overlay), `HotkeyPreferences.swift` (new last case), `ShortcutCoordinator.swift`, `EyeOhApp.swift` (the SwiftUI `Window` scene is gone; the controller is created in `init()`), `EyeOhMenuView.swift` (row calls `show()` and shows the bound shortcut), `EyeOhSettingsView.swift` (Camera preview section: keep in front, close when it loses focus), `AppWindowPresenter.swift` (`present(_:)` made internal), `README.md`, `CHANGELOG.md`, `APP_REVIEW_NOTES.md`.

Tests added (Tests/EyeOhTests): `PreviewMirroringTests`, `PreviewPresetPlannerTests`, `CameraPreviewSettingsTests`, `CameraPreviewLifecycleTests` (engine, store and test doubles), `CameraPreviewWindowControllerTests` (window controller, shortcut action, framing guide). Full suite: 150 tests, 1 skipped (the existing hardware test, `EYEOH_RUN_HARDWARE_TESTS` unset), 0 failures. `TELEMETRY.md`, `Package.swift`, `Config/` and `Scripts/` are untouched.

### Acceptance criteria

All unit evidence is from `swift test` (full suite 150 tests, 0 failures) unless stated.

| AC | Result | Evidence |
|---|---|---|
| AC1 | PASS | `CameraPreviewShortcutTests` (3): last case of `allCases`, existing IDs unchanged, title, unset by default, persists and clears, duplicate of another action rejected. Appearing in the Shortcuts list is by code reading only: `ShortcutsSettingsView` iterates `HotkeyAction.allCases`; the screen was not opened. |
| AC2 | PASS | `testToggleOnHiddenWindowShowsItAndStartsPreviewOnce`, `testToggleOnVisibleWindowHidesItAndStopsOnce` (fake `PreviewWindowHosting`). |
| AC3 | PASS (Escape key binding unverified) | `testEveryClosePathStopsCaptureExactlyOnce` covers shortcut, `hide()` (used by Done and Escape) and the red button, each with exactly one `stop()` and state not `connecting`/`previewing`. `testLateStartCompletionAfterStopIsIgnored` and the unchanged existing generation-counter tests pass. That the hidden `.cancelAction` button actually receives Escape needs a real window: NOT VERIFIED (see AC18). Menu row when already open only brings the window forward (`testShowWhileAlreadyVisibleOnlyBringsItForward`), it does not close it. |
| AC4 | PASS | `testStartingSameCameraTwiceDoesNotReconfigureOrRestart` (empty call log on the second start) and `testStartingSameCameraWhileStoppedOnlyRestartsTheSession`. |
| AC5 | PASS | `testSwitchingCameraSwapsInputsInsideOneConfigurationBlock` (begin, detach, attach, preset, commit) and `testFailedSwitchRestoresPreviousInputAndStopsCapture` (begin, detach, attach b, reattach a, commit, stopRunning). |
| AC6 | PASS | `PreviewPresetPlannerTests` (3), including nothing supported returns `.low` and never asking above 1080p. |
| AC7 | PASS | `PreviewMirroringTests` (4): call order `automatic=false` then `mirrored=value`; unsupported and nil connection touch nothing and return `false`. |
| AC8 | PASS (view wiring unverified) | `CameraPreviewSettingsTests` (defaults, persistence in a throwaway suite, change callback) and `testMirrorToggleForwardsWithoutRestartingTheSession` (store forwards to `setMirrored`, no start or stop). The SwiftUI `onChange` that connects the header toggle to the store is not unit tested. |
| AC9 | PASS | `testRuntimeErrorFailsWithMessageAndStopsCapture`, `testInterruptionShowsMessageThenResumesWhenItEnds`, `testDisconnectOfActiveCameraFailsAndStopsCapture`, `testEventsForAnotherCameraAreIgnored`, `testRetryRestartsAfterAFailure`. |
| AC10 | PASS | `testSuspendedCameraShowsDistinctStateAndResumesAutomatically`, `testSuspendedCameraIsNotOpened` (engine never calls `beginConfiguration` or `startRunning`), `testCameraSuspendedMidPreviewPausesCaptureWithoutReleasingIt`. |
| AC11 | PASS | Store: `testHidingStopsCaptureAndShowingRestartsWhenAuthorized`, `testWakeNeverPromptsForPermission`, `testCameraPickerChangeWhilePausedDoesNotStartCapture`. Window: `testCoveringTheWindowStopsCaptureAndUncoveringRestartsIt`, `testSleepStopsCaptureAndWakeRestartsIt` (a private `NotificationCenter` stands in for `NSWorkspace`). Real occlusion, minimise and sleep events were not produced. |
| AC12 | PASS | `testShortcutOpenNeverPromptsAndMapsEachPermissionState` (four statuses, zero `requestAccess` calls). Existing `CameraPreviewStoreTests`, `CameraDeviceStoreTests` and `CameraPersistenceTests` pass with their assertions unchanged. The mock inside `CameraPreviewStoreTests.swift` needed signature updates only (new protocol shape, see deviations). |
| AC13 | PASS | `testKeepInFrontMapsToFloatingLevelAndBack`, `testSavedKeepInFrontIsAppliedWhenShown`, `testLosingFocusClosesOnlyWhenEnabled`, and `testRealWindowHostUsesFloatingLevelAndFrameAutosave` (a real, never-shown `NSWindow`: level round-trips, autosave name `EyeOhCameraPreview`). Both settings default off. |
| AC14 | PASS | `testTelemetryVocabularyIsUnchanged` (6 events). `git diff 957157d HEAD -- TELEMETRY.md Package.swift Config Scripts` is empty. |
| AC15 | PASS | `swift test`: 150 tests, 1 skipped, 0 failures. `shellcheck Scripts/*.sh run-menubar.sh stop-menubar.sh`: exit 0. No hardware tests added. |
| AC16 | PASS | README (one sentence), CHANGELOG (Unreleased > Added, three bullets), APP_REVIEW_NOTES (one clause). Wording keeps "nothing is recorded". |
| AC17 | PASS (stretch, built) | `FramingGuideTests` (4): aspect-fit rect, degenerate input, thirds plus centre marks inside the rect. Off by default and persisted (`CameraPreviewSettingsTests`). The accessibility label is set in code; no screen reader was run. |
| AC18 | NOT VERIFIED | Needs a real camera, an interactive camera permission grant and the app launched. GUI launch is not approved for this stage. |
| AC19 | NOT VERIFIED | Same reason; also needs a USB camera. |
| AC20 | NOT VERIFIED | Same reason; needs hot-unplug and a closed lid. |

Other checks: `swift build -c release` compiles (log). `./Scripts/package_app.sh` does **not** complete on this Mac (see follow-ups), so no `.app` bundle was produced and nothing was launched.

### Deviations from the spec (all deliberate)

- `CameraPreviewControlling` also gained `pause()`. It stops capture but keeps watching the camera, so a camera suspended by a closed lid can report that it came back. `stop()` still fully releases the camera and the watch.
- When a start or switch fails (`cannotConnect`, `suspended`, `unavailable`), the engine stops a session that was still running the previous camera, after restoring the previous input. The spec said to leave the session as it was, but the window shows an error then, and a lit camera indicator behind an error is a privacy surprise.
- `CameraPreviewStore.stop()` now resets `state` to `permissionRequired` (the idle state) so AC3's "no longer connecting or previewing" holds. `present()` recomputes it on the next show.
- Mirroring is applied in two places that both call `PreviewMirroring.apply`: the preview layer's own connection (on creation and whenever the setting changes) and any video connections on the session (via `setMirrored`). Whether `session.connections` includes the preview layer connection was not checked; the layer path is the one that matters.
- Keep in front and close when unfocused live in Settings > General (Camera preview section). The header carries only the mirror and framing guide toggles.
- Close on losing focus is skipped while the store is in `permissionRequired`, so the system camera prompt cannot close the window mid-request.
- The guide's aspect ratio comes from the selected camera's `activeFormat` dimensions, falling back to 16:9.
- Escape closes via a hidden `.cancelAction` button, because Done already owns Return.

### How Matt can try it

Automated, from the worktree:

```bash
cd /Users/mattcrombie/Dev/Projects/rea-work/eyeoh
swift build
swift test
swift test --filter "CameraPreview|PreviewCaptureEngine|PreviewMirroring|PreviewPresetPlanner|FramingGuide|Hotkey"
shellcheck Scripts/*.sh run-menubar.sh stop-menubar.sh
```

Interactive (AC18 to AC20): `./run-menubar.sh` builds a bundle through `Scripts/package_app.sh`. On this Mac's Swift 6.4 that script fails at the `cp` step (follow-up 1), so use whichever toolchain your main checkout builds with, or fix the script first. Then:

1. Settings > Shortcuts: set "Show / hide camera preview" (for example ⌃⌥P). Grant camera access from the "Allow Preview" button the first time.
2. Press the shortcut: live video shows. Press it again: it closes and the camera indicator should clear within about a second. Repeat 20 times.
3. Toggle the mirror button in the header with the built-in and a USB camera. Try the framing guide button.
4. Settings > General > Camera preview: try Keep in front and Close when it loses focus. Press Escape and Done.
5. Unplug a USB camera, then close the lid with an external display, during a preview. Cover the window with a full-screen app and confirm the indicator clears.

### Follow-ups

1. `Scripts/package_app.sh` copies from `.build/channels/source/<arch>-apple-macosx/<config>/EyeOh`, but Swift 6.4 here builds to `.build/channels/source/out/Products/<Config>/EyeOh`. A fix would be to ask `swift build --show-bin-path`. Not changed here (out of scope), but it blocks `./run-menubar.sh`, `make run` and packaging on this toolchain.
2. Rebase caveat from section 5 still stands: Matt's uncommitted `EyeOhMenuView.swift` scroll-height change is not in this branch. This branch edits the same file (the preview row, `menuRowLabel` and two new properties), so expect a small conflict if he commits first.
3. Decide on filtering the menu camera list by `isSuspended` (4.6), the mirror default (on), and whether to keep the framing guide.
4. `testRealWindowHostUsesFloatingLevelAndFrameAutosave` creates an `NSWindow` (never shown). It passed here; a headless CI runner without a window server may need it skipped.
5. Start latency, indicator timing and the real default mirroring of each camera type are still unmeasured. The 1080p cap is a design choice, not a measured speed-up.
