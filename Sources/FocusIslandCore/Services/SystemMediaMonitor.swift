import Foundation
import AppKit
import CoreAudio
import CoreMediaIO
import CoreGraphics

/// What the system's Now Playing session looks like right now.
public enum NowPlayingState: Equatable, Sendable {
    /// Something is audibly playing: the system Music island is showing.
    case playing
    /// Paused, but the player still holds a track: the system island lingers for a while.
    case pausedWithItem
    /// Nothing is loaded (player quit or never started): the system island is gone.
    case inactive
}

/// Monitors system audio, camera/microphone capture, and full-screen menu bar visibility
/// so FocusIsland seamlessly acts as:
/// - `.centerPrimary` when idle or in Full-Screen Spaces (where system Music island hides)
/// - `.rightSecondaryMusic` / `.rightSecondaryCamera` (33pt circle, 7.5pt from the system island) when 1 system island is active
/// - `.leftCompactPill` when 2+ system activities (e.g. Camera/Mic + Music) occupy both center and right.
///
/// Signals come from public APIs (CoreAudio "device running somewhere", CoreMediaIO camera state,
/// `CGWindowListCopyWindowInfo` window metadata — names/bounds only, no screen contents) polled
/// once a second, plus the `NowPlayingHelper` child process for the real Now Playing state.
/// Nothing here needs Accessibility or Screen Recording permission.
@MainActor
public final class SystemMediaMonitor: ObservableObject {
    @Published public private(set) var resolvedSlotMode: IslandSlotMode = .centerPrimary
    @Published public var slotOverride: IslandSlotOverride = .automatic {
        didSet {
            // Leaving a fixed position: the probes were skipped meanwhile, so read them fresh now
            // instead of deciding on values up to a whole poll old.
            if Self.slotNeedsSignals(slotOverride) && !Self.slotNeedsSignals(oldValue) {
                applySignals()
            } else {
                recomputeSlotMode()
            }
        }
    }

    private var menuBarVisible: Bool = true
    private var audioActive: Bool = false
    private var captureActive: Bool = false
    private var explicitPlayerPlaying: Bool = false
    private var fullscreenRevealLatched: Bool = false
    private var lastFullscreenBackdropSeen: Bool = false
    private var lastMouseProbeAt: Date = .distantPast

    /// The window-list, CoreAudio and CoreMediaIO probes are blocking IPC to WindowServer /
    /// coreaudiod / the camera daemon; they run here, never on the main thread.
    private static let probeQueue = DispatchQueue(
        label: "io.github.nervousxixi.FocusIsland.mediaProbe",
        qos: .utility
    )
    /// `.menuBarOnly` (pointer moved) reads just the window list; `.full` (timer, Space change,
    /// player notification) also asks the camera and audio devices.
    private enum ProbeKind: Int { case menuBarOnly = 0, full = 1 }
    /// At most one probe runs at a time; requests arriving meanwhile collapse into one follow-up.
    private var probeInFlight = false
    private var pendingProbeMode: ProbeKind?
    /// Last CoreAudio answer for the default output device, reused by `.menuBarOnly` probes.
    private var outputDeviceRunning: Bool = false
    private var isShutDown = false

    /// True while the pointer's distance from the top edge matters (in or just leaving a
    /// Full-Screen Space); otherwise pointer moves need no menu bar probe at all.
    public var needsTopEdgeMouseTracking: Bool { lastFullscreenBackdropSeen || fullscreenRevealLatched }

    /// What the system's own Now Playing state says, reported by `NowPlayingHelper`. `nil` while
    /// the helper has nothing fresh to say; then the CoreAudio heuristic is used instead.
    private var nowPlayingState: NowPlayingState?
    private var nowPlayingHelper: NowPlayingHelper?
    /// The Now Playing state the pending pause debounce was armed for, so a later change
    /// (paused track -> player quit) can re-arm it with the right delay.
    private var pauseDebounceArmedState: NowPlayingState?

    private var distributedObservers: [NSObjectProtocol] = []
    private var spaceObserver: NSObjectProtocol?
    private var pauseDebounceWorkItem: DispatchWorkItem?
    private var fullscreenHideGraceWorkItem: DispatchWorkItem?
    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = SystemMediaMonitor.pollInterval

    public init() {
        setupObservers()
        refreshAllSignals()
        schedulePollTimer(interval: Self.pollInterval, tolerance: Self.pollTolerance)
    }

    private func schedulePollTimer(interval: TimeInterval, tolerance: TimeInterval) {
        pollTimer?.invalidate()
        currentPollInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAllSignals()
            }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func setPollInterval(_ interval: TimeInterval, tolerance: TimeInterval) {
        guard abs(interval - currentPollInterval) > 0.01 else { return }
        schedulePollTimer(interval: interval, tolerance: tolerance)
    }

    deinit {
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
        nowPlayingHelper?.stop()
        pollTimer?.invalidate()
        pauseDebounceWorkItem?.cancel()
        fullscreenHideGraceWorkItem?.cancel()
    }

    /// Called when the app quits: stops the `osascript` helper right away instead of leaving it to
    /// notice the parent is gone, and stops polling. `deinit` never runs for this app-lifetime object.
    public func shutdown() {
        isShutDown = true
        pendingProbeMode = nil
        nowPlayingHelper?.stop()
        pollTimer?.invalidate()
        pollTimer = nil
        cancelPauseDebounce()
        fullscreenHideGraceWorkItem?.cancel()
        fullscreenHideGraceWorkItem = nil
    }

    // MARK: - Pure Testable Slot & Menu Bar Evaluators

    public struct MenuBarProbeSnapshot: Equatable, Sendable {
        public let hasFullscreenBackdrop: Bool
        public let hasVisibleFullscreenTitlebarOverlay: Bool
        public let mouseDistanceFromTop: CGFloat?

        public init(
            hasFullscreenBackdrop: Bool,
            hasVisibleFullscreenTitlebarOverlay: Bool,
            mouseDistanceFromTop: CGFloat?
        ) {
            self.hasFullscreenBackdrop = hasFullscreenBackdrop
            self.hasVisibleFullscreenTitlebarOverlay = hasVisibleFullscreenTitlebarOverlay
            self.mouseDistanceFromTop = mouseDistanceFromTop
        }
    }

    /// A Full-Screen Space is only considered settled on this display when its backdrop's center
    /// is within 40pt of the display center (prevents slow mid-swipe transitions from triggering).
    public nonisolated static func isFullscreenBackdropSettled(backdropMidX: CGFloat, screenMidX: CGFloat) -> Bool {
        abs(backdropMidX - screenMidX) < 40
    }

    /// Layer used by macOS `WindowManager` for "Fullscreen Backdrop"
    /// (`kCGDesktopWindowLevel + 1 == -2147483622`; "Wallpaper" sits at `kCGDesktopWindowLevel - 1 == -2147483624`).
    public nonisolated static let fullscreenBackdropWindowLayer: Int = Int(CGWindowLevelForKey(.desktopWindow)) + 1

    /// Whether a window-list entry is the Full-Screen Space backdrop settled on the given screen.
    ///
    /// Without Screen Recording permission the window list leaves out `kCGWindowName` for other
    /// processes' windows, so a missing name falls back to the backdrop's window layer. The bounds
    /// must cover the screen itself (not just line up horizontally), so a backdrop on a display
    /// stacked above or below this one does not count.
    public nonisolated static func isFullscreenBackdropWindow(
        owner: String,
        windowName: String?,
        windowLayer: Int,
        bounds: CGRect,
        screenFrame: CGRect,
        screenTopY: CGFloat
    ) -> Bool {
        guard owner == "WindowManager" else { return false }
        let midX = bounds.origin.x + bounds.size.width * 0.5
        guard isFullscreenBackdropSettled(backdropMidX: midX, screenMidX: screenFrame.midX) else { return false }
        guard abs(bounds.origin.y - screenTopY) < 40,
              abs(bounds.size.width - screenFrame.width) < 40,
              abs(bounds.size.height - screenFrame.height) < 40 else {
            return false
        }
        if let name = windowName, !name.isEmpty {
            return name == "Fullscreen Backdrop"
        }
        return windowLayer == fullscreenBackdropWindowLayer
    }

    /// Top edge of a screen in window-list (Quartz) coordinates, whose origin is the top-left of
    /// the primary display. Only 0 when the screen is the primary one or level with its top.
    public nonisolated static func quartzTopY(ofScreenFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGFloat {
        primaryScreenHeight - frame.maxY
    }

    /// The bar a full-screen app slides down under the menu bar, measured from the screen's own
    /// top edge (an external primary display offset vertically used to break the old `y` test).
    public nonisolated static func isFullscreenTitlebarOverlay(
        windowY: CGFloat,
        width: CGFloat,
        height: CGFloat,
        screenTopY: CGFloat,
        screenWidth: CGFloat
    ) -> Bool {
        let offset = windowY - screenTopY
        return offset >= 35 && offset <= 55
            && height >= 20 && height <= 90
            && width >= screenWidth - 40
    }

    /// Pure state transition for built-in menu bar visibility (handles hysteresis on full-screen top edge).
    public static func evaluateMenuBarVisible(
        snapshot: MenuBarProbeSnapshot,
        previouslyRevealedInFullscreen: Bool
    ) -> (menuBarVisible: Bool, nextFullscreenRevealed: Bool) {
        // Regular Desktop Space (no Fullscreen Backdrop): Menu Bar is ALWAYS visible
        // (immune to horizontal Space-swipe x-offset glitches!).
        guard snapshot.hasFullscreenBackdrop else {
            return (true, false)
        }
        if snapshot.hasVisibleFullscreenTitlebarOverlay {
            return (true, true)
        }
        if let dist = snapshot.mouseDistanceFromTop {
            if dist <= 5 {
                return (true, true)
            }
            if previouslyRevealedInFullscreen && dist <= 54 {
                return (true, true)
            }
        }
        return (false, false)
    }

    /// How long to keep yielding the center after playback stops while the menu bar is visible.
    ///
    /// The system keeps its Music island on screen for a good while after a pause as long as the
    /// player still holds a track, so jumping back to the center early would land underneath it.
    /// Once the player has nothing loaded the island disappears almost at once.
    /// `nil` means the helper has no answer and the CoreAudio guess is in use.
    public static func pauseDebounceInterval(for state: NowPlayingState?) -> TimeInterval {
        switch state {
        case .pausedWithItem: return 12.0
        case .inactive: return 0.8
        case .playing, .none: return 4.0
        }
    }

    public static func resolveSlot(
        override: IslandSlotOverride,
        menuBarVisible: Bool,
        audioActive: Bool,
        captureActive: Bool
    ) -> IslandSlotMode {
        switch override {
        case .forceCenter:
            return .centerPrimary
        case .forceRightBubble:
            return .rightSecondaryMusic
        case .forceLeftPill:
            return .leftCompactPill
        case .alwaysYieldWhenMediaActive:
            switch (audioActive, captureActive) {
            case (false, false): return .centerPrimary
            case (true, false): return .rightSecondaryMusic
            case (false, true): return .rightSecondaryCamera
            case (true, true): return .leftCompactPill
            }
        case .automatic:
            if !menuBarVisible {
                return .centerPrimary
            }
            switch (audioActive, captureActive) {
            case (false, false): return .centerPrimary
            case (true, false): return .rightSecondaryMusic
            case (false, true): return .rightSecondaryCamera
            case (true, true): return .leftCompactPill
            }
        }
    }

    // MARK: - Signal Collection

    private func setupObservers() {
        let names = [
            "com.spotify.client.PlaybackStateChanged",
            "com.apple.Music.playerInfo",
            "com.apple.iTunes.playerInfo"
        ]
        for name in names {
            let obs = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name),
                object: nil,
                queue: .main
            ) { [weak self] notif in
                let stateStr = notif.userInfo?["Player State"] as? String
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let stateStr {
                        self.explicitPlayerPlaying = (stateStr == "Playing")
                    }
                    self.refreshAllSignals()
                }
            }
            distributedObservers.append(obs)
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAllSignals()
            }
        }
    }

    /// Strict on-demand policy for the `osascript` Now Playing helper: only runs when the
    /// Dynamic Island is enabled, using the floating pill style on a hardware-cutout screen,
    /// and in an automatic/media-yielding slot mode.
    public nonisolated static func shouldRunNowPlayingHelper(
        showDynamicIsland: Bool,
        presentationStyle: IslandPresentationStyle,
        slotOverride: IslandSlotOverride,
        hasHardwareCutout: Bool
    ) -> Bool {
        showDynamicIsland
            && presentationStyle == .floatingPill
            && slotNeedsSignals(slotOverride)
            && hasHardwareCutout
    }

    public func setNowPlayingHelperEnabled(_ enabled: Bool) {
        if enabled {
            guard nowPlayingHelper == nil else { return }
            let helper = NowPlayingHelper { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self, self.nowPlayingState != state else { return }
                    self.nowPlayingState = state
                    self.refreshAllSignals()
                }
            }
            helper.start()
            nowPlayingHelper = helper
        } else if let helper = nowPlayingHelper {
            helper.stop()
            nowPlayingHelper = nil
            if nowPlayingState != nil {
                nowPlayingState = nil
                refreshAllSignals()
            }
        }
    }

    public static let pollInterval: TimeInterval = 1.0
    public static let pollTolerance: TimeInterval = 0.1

    /// Whether the slot for this override depends on the menu bar / audio / camera signals at all.
    /// The three fixed positions ignore them (see `resolveSlot`), so the once-a-second window-list,
    /// CoreAudio and camera probes are skipped while one of those is chosen.
    public nonisolated static func slotNeedsSignals(_ override: IslandSlotOverride) -> Bool {
        switch override {
        case .automatic, .alwaysYieldWhenMediaActive: return true
        case .forceCenter, .forceRightBubble, .forceLeftPill: return false
        }
    }

    public func refreshAllSignals() {
        guard Self.slotNeedsSignals(slotOverride) else {
            recomputeSlotMode()
            return
        }
        applySignals()
    }

    /// Called on pointer movement so hovering to/away from the top edge in Full-Screen updates
    /// the island immediately instead of waiting for the 1s poll timer.
    public func handleMousePositionChanged() {
        guard needsTopEdgeMouseTracking,
              Self.slotNeedsSignals(slotOverride) else { return }
        let now = Date()
        guard now.timeIntervalSince(lastMouseProbeAt) >= 0.06 else { return }
        lastMouseProbeAt = now
        applySignals(mode: .menuBarOnly)
    }

    /// What one background probe found. The capture / audio fields are nil for `.menuBarOnly`.
    private struct ProbeResult: Sendable {
        let snapshot: MenuBarProbeSnapshot
        let captureRunning: Bool?
        let outputRunning: Bool?
    }

    /// Starts one probe on `probeQueue` and applies its result back on the main actor. Only cheap
    /// screen metadata is read here; a request made while a probe is running is merged into a
    /// single follow-up (`.full` wins over `.menuBarOnly`).
    private func applySignals(mode: ProbeKind = .full) {
        guard !isShutDown else { return }
        if probeInFlight {
            pendingProbeMode = (mode == .full || pendingProbeMode == .full) ? .full : .menuBarOnly
            return
        }
        probeInFlight = true

        // The 1512×993 fallback is only used when no screen is available at all.
        let preferredScreenFrame = DynamicIslandGeometry.preferredScreen()?.frame
            ?? CGRect(x: 0, y: 0, width: 1512, height: 993)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? preferredScreenFrame.maxY
        let mouseLocation = NSEvent.mouseLocation
        let isFull = (mode == .full)

        Self.probeQueue.async { [weak self] in
            let snapshot = SystemMediaMonitor.captureBuiltInMenuBarSnapshot(
                screenFrame: preferredScreenFrame,
                primaryHeight: primaryHeight,
                mouse: mouseLocation
            )
            var captureRunning: Bool?
            var outputRunning: Bool?
            if isFull {
                captureRunning = SystemMediaMonitor.isAnyCameraRunning()
                    || SystemMediaMonitor.isAudioDeviceRunning(input: true)
                outputRunning = SystemMediaMonitor.isAudioDeviceRunning(input: false)
            }
            let result = ProbeResult(
                snapshot: snapshot,
                captureRunning: captureRunning,
                outputRunning: outputRunning
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.probeInFlight = false
                guard !self.isShutDown else { return }
                // A fixed position chosen meanwhile ignores the signals; nothing to apply.
                if Self.slotNeedsSignals(self.slotOverride) {
                    self.applyProbeResult(result)
                }
                if let next = self.pendingProbeMode {
                    self.pendingProbeMode = nil
                    if Self.slotNeedsSignals(self.slotOverride) {
                        self.applySignals(mode: next)
                    }
                }
            }
        }
    }

    private func applyProbeResult(_ result: ProbeResult) {
        let probe = result.snapshot
        lastFullscreenBackdropSeen = probe.hasFullscreenBackdrop
        let eval = Self.evaluateMenuBarVisible(
            snapshot: probe,
            previouslyRevealedInFullscreen: fullscreenRevealLatched
        )
        fullscreenRevealLatched = eval.nextFullscreenRevealed
        let rawMenuBarVisible = eval.menuBarVisible

        if let outputRunning = result.outputRunning {
            outputDeviceRunning = outputRunning
        }
        // A menu-bar-only probe keeps the capture / audio answers of the last full one.
        let newCapture = result.captureRunning ?? captureActive
        let rawAudio = nowPlayingState.map { $0 == .playing }
            ?? (outputDeviceRunning || explicitPlayerPlaying)

        if rawMenuBarVisible {
            fullscreenHideGraceWorkItem?.cancel()
            fullscreenHideGraceWorkItem = nil
            menuBarVisible = true
        } else if menuBarVisible {
            if !probe.hasFullscreenBackdrop {
                fullscreenHideGraceWorkItem?.cancel()
                fullscreenHideGraceWorkItem = nil
                menuBarVisible = false
            } else if fullscreenHideGraceWorkItem == nil {
                // Match macOS's menu bar slide-up delay (~0.35s) before claiming the center island.
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.fullscreenHideGraceWorkItem = nil
                    self.menuBarVisible = false
                    self.recomputeSlotMode()
                }
                fullscreenHideGraceWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
            }
        }

        captureActive = newCapture

        if rawAudio {
            cancelPauseDebounce()
            audioActive = true
            recomputeSlotMode()
        } else if audioActive {
            // Instant snap-back if menu bar hides (Full-Screen): no system island is on screen
            // there. Otherwise wait as long as the system's own Music island lingers, so a track
            // change or pause does not put us behind it. The wait depends on the Now Playing
            // state, and is re-armed when that state changes underneath a pending wait
            // (a paused track whose player is then quit goes from 12s to 0.8s).
            if !menuBarVisible {
                cancelPauseDebounce()
                audioActive = false
                recomputeSlotMode()
            } else if pauseDebounceWorkItem == nil || pauseDebounceArmedState != nowPlayingState {
                cancelPauseDebounce()
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pauseDebounceWorkItem = nil
                    self.pauseDebounceArmedState = nil
                    self.audioActive = false
                    self.recomputeSlotMode()
                }
                pauseDebounceWorkItem = item
                pauseDebounceArmedState = nowPlayingState
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + Self.pauseDebounceInterval(for: nowPlayingState),
                    execute: item
                )
            }
        } else {
            recomputeSlotMode()
        }
    }

    private func cancelPauseDebounce() {
        pauseDebounceWorkItem?.cancel()
        pauseDebounceWorkItem = nil
        pauseDebounceArmedState = nil
    }

    private func recomputeSlotMode() {
        let next = Self.resolveSlot(
            override: slotOverride,
            menuBarVisible: menuBarVisible,
            audioActive: audioActive,
            captureActive: captureActive
        )
        if resolvedSlotMode != next {
            resolvedSlotMode = next
        }
    }

    // MARK: - Low-Level Hardware / Window Probes

    /// Full-screen detection without any special permission: a settled Full-Screen Space shows up
    /// in the window list as a `WindowManager` "Fullscreen Backdrop" window covering the display
    /// (recognised by its window layer when the name is withheld, see `isFullscreenBackdropWindow`).
    /// While in one, the menu bar is hidden unless the app's title bar overlay has slid
    /// down or the pointer is at the very top edge (with hysteresis, see `evaluateMenuBarVisible`).
    ///
    /// Runs on `probeQueue`: the screen frame, primary display height and pointer position are
    /// read on the main actor by the caller and passed in, so nothing here touches `NSScreen` /
    /// `NSEvent` off the main thread.
    private nonisolated static func captureBuiltInMenuBarSnapshot(
        screenFrame: CGRect,
        primaryHeight: CGFloat,
        mouse: CGPoint
    ) -> MenuBarProbeSnapshot {
        var hasFullscreenBackdrop = false
        var hasVisibleTitlebarOverlay = false
        let screenTopY = Self.quartzTopY(ofScreenFrame: screenFrame, primaryScreenHeight: primaryHeight)

        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            for w in list {
                guard let owner = w[kCGWindowOwnerName as String] as? String,
                      let b = w[kCGWindowBounds as String] as? [String: Double],
                      let x = b["X"], let y = b["Y"],
                      let width = b["Width"], let height = b["Height"] else {
                    continue
                }
                let midX = x + width * 0.5
                guard Self.isFullscreenBackdropSettled(backdropMidX: midX, screenMidX: screenFrame.midX) else { continue }

                let layer = w[kCGWindowLayer as String] as? Int ?? -1
                if Self.isFullscreenBackdropWindow(
                    owner: owner,
                    windowName: w[kCGWindowName as String] as? String,
                    windowLayer: layer,
                    bounds: CGRect(x: x, y: y, width: width, height: height),
                    screenFrame: screenFrame,
                    screenTopY: screenTopY
                ) {
                    hasFullscreenBackdrop = true
                }

                let alpha = w[kCGWindowAlpha as String] as? Double ?? 0
                if layer == 0, alpha > 0.05,
                   Self.isFullscreenTitlebarOverlay(
                       windowY: y, width: width, height: height,
                       screenTopY: screenTopY, screenWidth: screenFrame.width
                   ) {
                    hasVisibleTitlebarOverlay = true
                }
            }
        }

        let distFromTop: CGFloat? = (mouse.x >= screenFrame.minX && mouse.x <= screenFrame.maxX
            && mouse.y >= screenFrame.minY && mouse.y <= screenFrame.maxY + 2)
            ? max(0, screenFrame.maxY - mouse.y)
            : nil

        return MenuBarProbeSnapshot(
            hasFullscreenBackdrop: hasFullscreenBackdrop,
            hasVisibleFullscreenTitlebarOverlay: hasVisibleTitlebarOverlay,
            mouseDistanceFromTop: distFromTop
        )
    }

    private nonisolated static func isAudioDeviceRunning(input: Bool) -> Bool {
        var devID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let s1 = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        guard s1 == noErr, devID != 0 else { return false }

        var isRunning: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let s2 = AudioObjectGetPropertyData(devID, &runAddr, 0, nil, &size, &isRunning)
        return s2 == noErr && isRunning != 0
    }

    private nonisolated static func isAnyCameraRunning() -> Bool {
        var prop = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        var dataUsed: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil, dataSize, &dataUsed, &devices) == noErr else {
            return false
        }
        for dev in devices {
            var runProp = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            var running: UInt32 = 0
            var runUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(dev, &runProp, 0, nil, UInt32(MemoryLayout<UInt32>.size), &runUsed, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }
}

/// Reports whether the system's Now Playing app is actually playing: the thing that puts a media
/// island in the cutout.
///
/// macOS only answers MediaRemote queries from Apple-signed processes, so an ad-hoc signed app
/// always hears "not playing". The query therefore runs inside `/usr/bin/osascript` (Apple-signed),
/// as one long-lived child that prints a line when the state changes plus a heartbeat every 5s.
/// The child exits by itself when this app is gone.
final class NowPlayingHelper: @unchecked Sendable {
    private static let script = """
    ObjC.import("AppKit");
    function run(argv) {
        const parentPid = parseInt(argv[0], 10);
        $.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/MediaRemote.framework/").load;
        const Request = $.NSClassFromString("MRNowPlayingRequest");
        let last = null;
        let beats = 0;
        while (true) {
            if ($.NSRunningApplication.runningApplicationWithProcessIdentifier(parentPid).isNil()) { return; }
            let playing = false;
            try { playing = !!Request.localIsPlaying; } catch (e) { console.log("E"); return; }
            let hasItem = false;
            try { hasItem = !Request.localNowPlayingItem.isNil(); } catch (e) { hasItem = false; }
            const state = playing ? "2" : (hasItem ? "1" : "0");
            beats += 1;
            if (state !== last || beats >= 10) { console.log(state); last = state; beats = 0; }
            delay(0.5);
        }
    }
    """

    private let onChange: @Sendable (NowPlayingState?) -> Void
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    /// Exits in a row that came too soon after their launch (see `NowPlayingRestartPolicy`).
    private var quickFailureCount = 0
    private var launchedAt: TimeInterval = 0
    private var pending = Data()

    init(onChange: @escaping @Sendable (NowPlayingState?) -> Void) {
        self.onChange = onChange
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, process == nil else { return }
        launchedAt = ProcessInfo.processInfo.systemUptime

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-l", "JavaScript", "-e", Self.script, String(ProcessInfo.processInfo.processIdentifier)]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardError = pipe // JXA's console.log writes here, unbuffered

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self, !chunk.isEmpty else { return }
            self.consume(chunk)
        }
        proc.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            self?.handleExit()
        }
        do {
            try proc.run()
            process = proc
        } catch {
            onChange(nil)
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        let proc = process
        process = nil
        lock.unlock()
        proc?.terminate()
    }

    private func consume(_ chunk: Data) {
        lock.lock()
        pending.append(chunk)
        let parsed = NowPlayingOutputParser.drain(&pending)
        lock.unlock()
        if let latest = parsed {
            onChange(latest)
        }
    }

    private func handleExit() {
        lock.lock()
        process = nil
        pending.removeAll()
        let uptime = ProcessInfo.processInfo.systemUptime - launchedAt
        quickFailureCount = NowPlayingRestartPolicy.failureCount(afterExitWithUptime: uptime, previous: quickFailureCount)
        let delay = stopped ? nil : NowPlayingRestartPolicy.restartDelay(forConsecutiveFailures: quickFailureCount)
        lock.unlock()
        // Unknown from here on: the monitor falls back to its CoreAudio guess.
        onChange(nil)
        if let delay {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.start()
            }
        }
    }
}

/// Turns the helper's stderr into Now Playing states.
public enum NowPlayingOutputParser {
    /// A line longer than this without a newline is garbage; it is dropped rather than buffered.
    public static let maxPendingBytes = 4096

    /// Consumes every complete line in `buffer` (leaving a trailing partial line in place) and
    /// returns the last meaningful report: `.some(state)` for "2"/"1"/"0", `.some(nil)` when the
    /// helper reported an error or printed something unknown, or `nil` when nothing new was said
    /// (only blank lines, or no complete line yet).
    public static func drain(_ buffer: inout Data) -> NowPlayingState?? {
        var latest: NowPlayingState??
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            switch parseLine(lineData) {
            case .blank: continue
            case .state(let state): latest = .some(state)
            case .unknown: latest = .some(nil)
            }
        }
        if buffer.count > maxPendingBytes {
            buffer.removeAll()
            latest = .some(nil)
        }
        return latest
    }

    public enum Line: Equatable {
        case blank
        case state(NowPlayingState)
        case unknown
    }

    public static func parseLine(_ data: Data) -> Line {
        // Invalid UTF-8 decodes lossily instead of failing, so odd bytes never crash or stall parsing.
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch text {
        case "": return .blank
        case "2": return .state(.playing)
        case "1": return .state(.pausedWithItem)
        case "0": return .state(.inactive)
        default: return .unknown
        }
    }
}

/// When to relaunch the Now Playing helper after it exits.
///
/// A helper that ran for a while and then died (killed, system update) is relaunched after a short
/// wait. One that keeps dying right after launch backs off exponentially and is given up on after
/// `maxQuickFailures` attempts, so a broken helper can never spin up `osascript` in a tight loop.
public enum NowPlayingRestartPolicy {
    /// Running at least this long counts as a healthy run and resets the failure count.
    public static let healthyUptime: TimeInterval = 60
    public static let baseDelay: TimeInterval = 5
    public static let maxDelay: TimeInterval = 300
    public static let maxQuickFailures = 6

    public static func failureCount(afterExitWithUptime uptime: TimeInterval, previous: Int) -> Int {
        uptime >= healthyUptime ? 1 : previous + 1
    }

    /// Seconds to wait before the next launch, or nil to stop trying.
    /// 1 -> 5s, 2 -> 10s, 3 -> 20s, 4 -> 40s, 5 -> 80s, 6 -> 160s, then give up.
    public static func restartDelay(forConsecutiveFailures failures: Int) -> TimeInterval? {
        guard failures >= 1, failures <= maxQuickFailures else { return failures < 1 ? baseDelay : nil }
        return min(maxDelay, baseDelay * pow(2, Double(failures - 1)))
    }
}
