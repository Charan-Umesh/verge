import AppKit
import Foundation

// MARK: - Private MultitouchSupport.framework ABI (loaded dynamically)

private struct MTPoint {
    var x: Float
    var y: Float
}

private struct MTVector {
    var position: MTPoint
    var velocity: MTPoint
}

private struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var identifier: Int32
    var state: Int32        // 4 = touching, 7 = lifting
    var fingerID: Int32
    var handID: Int32
    var normalized: MTVector
    var size: Float
    var zero1: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var absolute: MTVector
    var zero2: Int32
    var zero3: Int32
    var density: Float
}

private typealias MTDeviceRef = UnsafeMutableRawPointer
private typealias MTContactCallback = @convention(c) (MTDeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
private typealias MTRegisterContactFrameCallbackFn = @convention(c) (MTDeviceRef, MTContactCallback?) -> Void
private typealias MTDeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Void
private typealias MTDeviceStopFn = @convention(c) (MTDeviceRef) -> Void

private func globalTouchCallback(
    device: MTDeviceRef?,
    data: UnsafeMutableRawPointer?,
    count: Int32,
    timestamp: Double,
    frame: Int32
) -> Int32 {
    guard let raw = data, count > 0 else {
        MultitouchEngine.shared.processEmptyFrame()
        return 0
    }
    let touchesPtr = raw.assumingMemoryBound(to: MTTouch.self)
    MultitouchEngine.shared.processTouchBuffer(touchesPtr, count: Int(count), timestamp: timestamp)
    return 0
}

final class MultitouchEngine {
    static let shared = MultitouchEngine()

    private var handle: UnsafeMutableRawPointer?
    private var devices: [MTDeviceRef] = []
    private var mtStop: MTDeviceStopFn?
    private var isRunning = false

    // Gesture tracking state (guarded by lock)
    private let lock = NSLock()
    private var trackedID: Int32?
    private var activeEdge: ActiveEdge = .none
    private var suppressedUntilAllLift = false
    private var startX: Float = 0
    private var startY: Float = 0
    private var lastX: Float = 0
    private var lastY: Float = 0
    private var accumulatedSteps: Double = 0
    private var didMoveThreshold = false
    private var touchStartTime: Double = 0

    // Double-tap corner tracking
    private var lastTapCorner: CornerPosition?
    private var lastTapTime: Double = 0
    private var lastBottomCenterTapTime: Double = 0

    private init() {}

    func start() {
        guard !isRunning else { return }
        guard let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY) else {
            return
        }
        handle = lib

        guard let createListSym = dlsym(lib, "MTDeviceCreateList"),
              let registerSym = dlsym(lib, "MTRegisterContactFrameCallback"),
              let startSym = dlsym(lib, "MTDeviceStart"),
              let stopSym = dlsym(lib, "MTDeviceStop") else {
            return
        }

        let createList = unsafeBitCast(createListSym, to: MTDeviceCreateListFn.self)
        let registerCB = unsafeBitCast(registerSym, to: MTRegisterContactFrameCallbackFn.self)
        let mtStart = unsafeBitCast(startSym, to: MTDeviceStartFn.self)
        self.mtStop = unsafeBitCast(stopSym, to: MTDeviceStopFn.self)

        guard let cfArray = createList()?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(cfArray)
        for i in 0..<count {
            if let raw = CFArrayGetValueAtIndex(cfArray, i) {
                let dev = UnsafeMutableRawPointer(mutating: raw)
                registerCB(dev, globalTouchCallback)
                mtStart(dev, 0)
                devices.append(dev)
            }
        }
        isRunning = !devices.isEmpty
    }

    func stop() {
        guard isRunning else { return }
        if let stopFn = mtStop {
            for dev in devices {
                stopFn(dev)
            }
        }
        devices.removeAll()
        SystemControls.shared.endPointerHold()
        isRunning = false
    }

    // MARK: - Touch Processing

    fileprivate func processEmptyFrame() {
        lock.lock()
        let wasActive = activeEdge != .none
        trackedID = nil
        activeEdge = .none
        suppressedUntilAllLift = false
        didMoveThreshold = false
        accumulatedSteps = 0
        lock.unlock()

        if wasActive {
            SystemControls.shared.endPointerHold()
            DispatchQueue.main.async {
                BrinkSettings.shared.liveIndicator = LiveTouchIndicator()
            }
        }
    }

    fileprivate func processTouchBuffer(_ ptr: UnsafeMutablePointer<MTTouch>, count: Int, timestamp: Double) {
        let settings = BrinkSettings.shared
        guard !settings.isPaused else { return }

        // Read modifier flags via CoreGraphics (zero Obj-C/autorelease churn vs NSEvent.modifierFlags)
        let cgFlags = CGEventSource.flagsState(.hidSystemState)
        let hasFnOrOpt = cgFlags.contains(.maskSecondaryFn) || cgFlags.contains(.maskAlternate)
        let isFine = settings.preciseSliding || (settings.fineControl && cgFlags.contains(.maskShift) && cgFlags.contains(.maskAlternate))

        // Zero-allocation single pass over the C buffer
        var presentCount = 0
        var activeCount = 0
        var singleActiveIndex = -1
        var twoFingerAvgX: Float = 0
        var twoFingerAvgY: Float = 0
        var twoFingerInBottom = 0
        let edgeWidth = Float(settings.edgeWidthPercent / 100.0)
        let horizontalZone = max(edgeWidth, 0.08)

        for i in 0..<count {
            let st = ptr[i].state
            if st >= 1 && st <= 4 {
                presentCount += 1
                if st >= 3 {
                    activeCount += 1
                    singleActiveIndex = i
                    twoFingerAvgX += ptr[i].normalized.position.x
                    twoFingerAvgY += ptr[i].normalized.position.y
                    if ptr[i].normalized.position.y <= horizontalZone &&
                       ptr[i].normalized.position.x > edgeWidth &&
                       ptr[i].normalized.position.x < (1.0 - edgeWidth) {
                        twoFingerInBottom += 1
                    }
                }
            }
        }

        // Two-finger Media Strip mode: ONLY two fingers inside the bottom strip activate media scrubbing/skipping
        if activeCount == 2 && presentCount == 2 && settings.mediaStripEnabled {
            let avgX = twoFingerAvgX / 2.0
            let avgY = twoFingerAvgY / 2.0

            lock.lock()
            let alreadyBottom = (activeEdge == .bottom)
            let suppressed = suppressedUntilAllLift
            lock.unlock()

            if !suppressed && (alreadyBottom || twoFingerInBottom == 2) {
                lock.lock()
                if activeEdge != .bottom {
                    trackedID = -2
                    activeEdge = .bottom
                    startX = avgX
                    startY = avgY
                    lastX = avgX
                    lastY = avgY
                    accumulatedSteps = 0
                    didMoveThreshold = false
                    touchStartTime = timestamp
                    lock.unlock()
                    if settings.slideToSeek {
                        DispatchQueue.global(qos: .userInteractive).async {
                            SystemControls.shared.beginMediaScrub()
                        }
                    }
                    return
                }

                let dx = avgX - lastX
                let totalMove = hypot(avgX - startX, avgY - startY)
                lastX = avgX
                lastY = avgY

                if !didMoveThreshold {
                    if totalMove <= 0.02 || (timestamp - touchStartTime) < 0.04 {
                        lock.unlock()
                        return
                    }
                    if abs(avgY - startY) > abs(avgX - startX) * 0.9 {
                        suppressedUntilAllLift = true
                        activeEdge = .none
                        lock.unlock()
                        return
                    }
                    didMoveThreshold = true
                    lock.unlock()
                    SystemControls.shared.captureEdgeAnchor(for: .bottom)
                    SystemControls.shared.beginPointerHold { [weak self] in
                        guard let self = self else { return }
                        self.lock.lock()
                        let stillActive = self.activeEdge == .bottom
                        if stillActive {
                            self.suppressedUntilAllLift = true
                            self.activeEdge = .none
                            self.didMoveThreshold = false
                            self.accumulatedSteps = 0
                        }
                        self.lock.unlock()
                        if stillActive {
                            SystemControls.shared.cancelEdgeAdjustment(for: .bottom)
                            SystemControls.shared.endPointerHold()
                        }
                    }
                } else {
                    lock.unlock()
                }

                // Exit immediately if fingers leave the bottom media strip
                if avgY > (horizontalZone + 0.06) {
                    lock.lock()
                    activeEdge = .none
                    suppressedUntilAllLift = true
                    didMoveThreshold = false
                    accumulatedSteps = 0
                    lock.unlock()
                    if settings.slideToSeek {
                        SystemControls.shared.endMediaScrub()
                    }
                    SystemControls.shared.endPointerHold()
                    GlassHUDController.shared.hideSoon(delay: 0.12)
                    if settings.popoverIsOpen {
                        DispatchQueue.main.async { settings.liveIndicator = LiveTouchIndicator() }
                    }
                    return
                }

                SystemControls.shared.maintainPointerHold()
                let cgFlags = CGEventSource.flagsState(.hidSystemState)
                let isFine = settings.preciseSliding || (settings.fineControl && cgFlags.contains(.maskShift) && cgFlags.contains(.maskAlternate))

                if settings.slideToSeek {
                    var deltaFromStart = Double(avgX - startX)
                    if settings.reverseMediaDirection {
                        deltaFromStart = -deltaFromStart
                    }
                    let result = SystemControls.shared.scrubMediaRelative(deltaFromStart: deltaFromStart, fine: isFine)
                    if settings.popoverIsOpen {
                        let ind = LiveTouchIndicator(edge: .bottom, normalizedX: Double(avgX), normalizedY: Double(avgY), label: result.label, isFineControl: isFine)
                        DispatchQueue.main.async { settings.liveIndicator = ind }
                    }
                } else {
                    let signedDx = settings.reverseMediaDirection ? -dx : dx
                    lock.lock()
                    accumulatedSteps += Double(signedDx)
                    let steps = accumulatedSteps
                    if steps > 0.12 || steps < -0.12 { accumulatedSteps = 0 }
                    lock.unlock()
                    if steps > 0.12 {
                        SystemControls.shared.triggerHaptic(settings.haptics)
                        SystemControls.shared.nextTrack()
                    } else if steps < -0.12 {
                        SystemControls.shared.triggerHaptic(settings.haptics)
                        SystemControls.shared.previousTrack()
                    }
                }
                return
            }
        }

        // Multi-finger contact (including approaching fingers, state 1..4) suppresses single-finger edges (Notification Center safe)
        if presentCount > 1 {
            lock.lock()
            let wasActive = activeEdge != .none
            let wasBottom = activeEdge == .bottom
            trackedID = nil
            activeEdge = .none
            suppressedUntilAllLift = true
            didMoveThreshold = false
            accumulatedSteps = 0
            lock.unlock()

            if wasActive {
                if wasBottom && settings.slideToSeek {
                    SystemControls.shared.endMediaScrub()
                }
                SystemControls.shared.endPointerHold()
                GlassHUDController.shared.hideSoon(delay: 0.12)
                if settings.popoverIsOpen {
                    DispatchQueue.main.async {
                        settings.liveIndicator = LiveTouchIndicator()
                    }
                }
            }
            return
        }

        if presentCount == 0 {
            processEmptyFrame()
            return
        }

        lock.lock()
        let suppressed = suppressedUntilAllLift
        let currentTrackedID = trackedID
        lock.unlock()
        if suppressed {
            return
        }

        // Check if our tracked finger lifted (state >= 5 or disappeared from buffer)
        if let id = currentTrackedID {
            var found = false
            var lifted = false
            for i in 0..<count {
                if ptr[i].identifier == id {
                    found = true
                    if ptr[i].state >= 5 { lifted = true }
                    break
                }
            }
            if !found || lifted {
                lock.lock()
                let sx = startX
                let sy = startY
                let moved = didMoveThreshold
                let startT = touchStartTime
                let wasActive = activeEdge != .none
                trackedID = nil
                activeEdge = .none
                didMoveThreshold = false
                accumulatedSteps = 0
                lock.unlock()

                if wasActive {
                    SystemControls.shared.endPointerHold()
                    DispatchQueue.main.async {
                        settings.liveIndicator = LiveTouchIndicator()
                    }
                }
                if !moved && (timestamp - startT) < 0.30 {
                    handleTap(x: sx, y: sy, cornerZone: max(0.14, Float(settings.edgeWidthPercent / 100.0) * 1.15), timestamp: timestamp, settings: settings)
                }
                return
            }
        }

        // Only handle single-finger edge slides
        guard activeCount == 1, singleActiveIndex >= 0 else { return }
        let rawTouch = ptr[singleActiveIndex]
        let t = (id: rawTouch.identifier, x: rawTouch.normalized.position.x, y: rawTouch.normalized.position.y, state: rawTouch.state)

        let cornerZone = max(0.14, edgeWidth * 1.15)
        let sensitivity = settings.sensitivity

        lock.lock()
        defer { lock.unlock() }

        // Beginning of a new touch
        if trackedID != t.id {
            if settings.requireModifier && !hasFnOrOpt {
                return
            }

            let edge = classifyEdge(x: t.x, y: t.y, edgeWidth: edgeWidth, settings: settings)
            let corner = classifyCorner(x: t.x, y: t.y, zone: cornerZone)

            if edge == .none && corner == nil {
                trackedID = nil
                activeEdge = .none
                return
            }

            trackedID = t.id
            activeEdge = edge
            startX = t.x
            startY = t.y
            lastX = t.x
            lastY = t.y
            accumulatedSteps = 0
            didMoveThreshold = false
            touchStartTime = timestamp

            // Pre-fetch Now Playing info off the multitouch lock so scrubbing has zero latency
            if edge == .bottom && settings.slideToSeek {
                DispatchQueue.global(qos: .userInteractive).async {
                    SystemControls.shared.beginMediaScrub()
                }
            }
            return
        }

        // Ongoing touch
        let dx = t.x - lastX
        let dy = t.y - lastY
        let totalMove = hypot(t.x - startX, t.y - startY)
        lastX = t.x
        lastY = t.y

        // Detect lift/tap end on state >= 5
        if t.state >= 5 {
            if !didMoveThreshold && (timestamp - touchStartTime) < 0.25 {
                handleTap(x: startX, y: startY, cornerZone: cornerZone, timestamp: timestamp, settings: settings)
            }
            trackedID = nil
            activeEdge = .none
            didMoveThreshold = false
            accumulatedSteps = 0
            SystemControls.shared.endPointerHold()
            DispatchQueue.main.async {
                settings.liveIndicator = LiveTouchIndicator()
            }
            return
        }

        guard activeEdge != .none else { return }

        if !didMoveThreshold {
            let totalDx = abs(t.x - startX)
            let totalDy = abs(t.y - startY)
            // Wait slightly so staggered two-finger swipes (e.g. Notification Center) land first
            if totalMove <= 0.025 || (timestamp - touchStartTime) < 0.06 {
                return
            }

            // Direction lock: side edges only respond to vertical slides;
            // top/bottom edges only respond to horizontal slides.
            if activeEdge == .left || activeEdge == .right {
                if totalDx > totalDy * 0.9 {
                    suppressedUntilAllLift = true
                    activeEdge = .none
                    return
                }
            } else if activeEdge == .top || activeEdge == .bottom {
                if totalDy > totalDx * 0.9 {
                    suppressedUntilAllLift = true
                    activeEdge = .none
                    return
                }
            }

            didMoveThreshold = true
            let edgeForCancel = activeEdge
            SystemControls.shared.captureEdgeAnchor(for: edgeForCancel)
            SystemControls.shared.beginPointerHold { [weak self] in
                guard let self = self else { return }
                self.lock.lock()
                let stillActive = self.activeEdge != .none
                if stillActive {
                    self.suppressedUntilAllLift = true
                    self.activeEdge = .none
                    self.didMoveThreshold = false
                    self.accumulatedSteps = 0
                }
                self.lock.unlock()
                if stillActive {
                    SystemControls.shared.cancelEdgeAdjustment(for: edgeForCancel)
                    SystemControls.shared.endPointerHold()
                    if BrinkSettings.shared.popoverIsOpen {
                        DispatchQueue.main.async { BrinkSettings.shared.liveIndicator = LiveTouchIndicator() }
                    }
                }
            }
        }

        // Stop immediately when the finger leaves the edge's active zone instead of continuing until lift
        let leftZone = activeEdge == .left && t.x > (edgeWidth + 0.04)
        let rightZone = activeEdge == .right && t.x < (1.0 - edgeWidth - 0.04)
        let topZone = activeEdge == .top && t.y < (1.0 - horizontalZone - 0.05)
        let bottomZone = activeEdge == .bottom && t.y > (horizontalZone + 0.05)
        if leftZone || rightZone || topZone || bottomZone {
            let exitingEdge = activeEdge
            activeEdge = .none
            suppressedUntilAllLift = true
            didMoveThreshold = false
            accumulatedSteps = 0
            if exitingEdge == .bottom && settings.slideToSeek {
                SystemControls.shared.endMediaScrub()
            }
            SystemControls.shared.endPointerHold()
            GlassHUDController.shared.hideSoon(delay: 0.12)
            if settings.popoverIsOpen {
                DispatchQueue.main.async { settings.liveIndicator = LiveTouchIndicator() }
            }
            return
        }

        // Pressing/clicking down on the trackpad cancels ANY active edge adjustment and restores its start value
        if CGEventSource.buttonState(.hidSystemState, button: .left) {
            let edgeToCancel = activeEdge
            SystemControls.shared.cancelEdgeAdjustment(for: edgeToCancel)
            suppressedUntilAllLift = true
            activeEdge = .none
            didMoveThreshold = false
            accumulatedSteps = 0
            SystemControls.shared.endPointerHold()
            if settings.popoverIsOpen {
                DispatchQueue.main.async { settings.liveIndicator = LiveTouchIndicator() }
            }
            return
        }

        SystemControls.shared.maintainPointerHold()

        let baseStepsPerFullEdge = isFine ? 64.0 : 16.0
        let multiplier = baseStepsPerFullEdge * (sensitivity / 2.0)

        switch activeEdge {
        case .left, .right:
            let delta = Double(dy) * multiplier
            accumulatedSteps += delta
            let wholeSteps = Int(accumulatedSteps)
            if wholeSteps != 0 {
                accumulatedSteps -= Double(wholeSteps)
                let isVolume = settings.swapSides ? (activeEdge == .left) : (activeEdge == .right)
                SystemControls.shared.triggerHaptic(settings.haptics)
                if isVolume {
                    SystemControls.shared.adjustVolume(deltaSteps: Double(wholeSteps), fine: isFine)
                } else {
                    SystemControls.shared.adjustBrightness(deltaSteps: Double(wholeSteps), fine: isFine)
                }
            }
            if settings.popoverIsOpen {
                let isVol = settings.swapSides ? (activeEdge == .left) : (activeEdge == .right)
                let pct = Int(round((isVol ? settings.liveVolume : settings.liveBrightness) * 100))
                let ind = LiveTouchIndicator(edge: activeEdge, normalizedX: Double(t.x), normalizedY: Double(t.y), label: "\(pct)%", isFineControl: isFine)
                DispatchQueue.main.async { settings.liveIndicator = ind }
            }

        case .top:
            guard settings.keyLightEnabled else { return }
            let delta = Double(dx) * multiplier
            accumulatedSteps += delta
            let wholeSteps = Int(accumulatedSteps)
            if wholeSteps != 0 {
                accumulatedSteps -= Double(wholeSteps)
                SystemControls.shared.triggerHaptic(settings.haptics)
                SystemControls.shared.adjustKeyboardLight(deltaSteps: Double(wholeSteps), fine: isFine)
            }
            if settings.popoverIsOpen {
                let pct = Int(round(settings.liveKeyboardLight * 100))
                let ind = LiveTouchIndicator(edge: .top, normalizedX: Double(t.x), normalizedY: Double(t.y), label: "\(pct)%", isFineControl: isFine)
                DispatchQueue.main.async { settings.liveIndicator = ind }
            }

        case .bottom:
            guard settings.mediaStripEnabled else { return }
            if settings.slideToSeek {
                // Scrub relative to current playback position from wherever your finger starts
                var deltaFromStart = Double(t.x - startX)
                if settings.reverseMediaDirection {
                    deltaFromStart = -deltaFromStart
                }
                let result = SystemControls.shared.scrubMediaRelative(deltaFromStart: deltaFromStart, fine: isFine)
                if settings.popoverIsOpen {
                    let ind = LiveTouchIndicator(edge: .bottom, normalizedX: Double(t.x), normalizedY: Double(t.y), label: result.label, isFineControl: isFine)
                    DispatchQueue.main.async { settings.liveIndicator = ind }
                }
            } else {
                let signedDx = settings.reverseMediaDirection ? -dx : dx
                accumulatedSteps += Double(signedDx)
                if accumulatedSteps > 0.12 {
                    accumulatedSteps = 0
                    SystemControls.shared.triggerHaptic(settings.haptics)
                    SystemControls.shared.nextTrack()
                } else if accumulatedSteps < -0.12 {
                    accumulatedSteps = 0
                    SystemControls.shared.triggerHaptic(settings.haptics)
                    SystemControls.shared.previousTrack()
                }
                if settings.popoverIsOpen {
                    let ind = LiveTouchIndicator(edge: .bottom, normalizedX: Double(t.x), normalizedY: Double(t.y), label: "Media", isFineControl: false)
                    DispatchQueue.main.async { settings.liveIndicator = ind }
                }
            }

        case .none:
            break
        }
    }

    private func classifyEdge(x: Float, y: Float, edgeWidth: Float, settings: BrinkSettings) -> ActiveEdge {
        // Keep side edges tight to the user's edgeWidth, but give horizontal top/bottom strips
        // at least an 8% hit zone so a thin 4% side width doesn't make Media/Key light hard to hit.
        let horizontalZone = max(edgeWidth, 0.08)
        if x <= edgeWidth && y <= settings.activeArea.maxNormalizedY {
            return .left
        }
        if x >= (1.0 - edgeWidth) && y <= settings.activeArea.maxNormalizedY {
            return .right
        }
        if settings.keyLightEnabled && y >= (1.0 - horizontalZone) && x > edgeWidth && x < (1.0 - edgeWidth) {
            return .top
        }
        // Bottom media strip is now activated ONLY with two fingers (handled in processTouchBuffer)
        return .none
    }

    private func classifyCorner(x: Float, y: Float, zone: Float) -> CornerPosition? {
        if x <= zone && y >= (1.0 - zone) { return .topLeft }
        if x >= (1.0 - zone) && y >= (1.0 - zone) { return .topRight }
        if x <= zone && y <= zone { return .bottomLeft }
        if x >= (1.0 - zone) && y <= zone { return .bottomRight }
        return nil
    }

    private func handleTap(x: Float, y: Float, cornerZone: Float, timestamp: Double, settings: BrinkSettings) {
        if let corner = classifyCorner(x: x, y: y, zone: cornerZone) {
            let action = settings.action(for: corner)
            if action != .off {
                if lastTapCorner == corner && (timestamp - lastTapTime) < 0.38 {
                    lastTapCorner = nil
                    lastTapTime = 0
                    DispatchQueue.main.async {
                        SystemControls.shared.performCornerAction(action)
                    }
                    return
                } else {
                    lastTapCorner = corner
                    lastTapTime = timestamp
                }
            }
        }

        // Bottom edge tap zones (Previous / Play-Pause / Next)
        let edgeWidth = Float(settings.edgeWidthPercent / 100.0)
        let horizontalZone = max(edgeWidth, 0.08)
        if settings.mediaStripEnabled && y <= horizontalZone && x > edgeWidth && x < (1.0 - edgeWidth) {
            if x < 0.33 {
                DispatchQueue.main.async {
                    SystemControls.shared.triggerHaptic(settings.haptics)
                    SystemControls.shared.previousTrack()
                }
            } else if x > 0.67 {
                DispatchQueue.main.async {
                    SystemControls.shared.triggerHaptic(settings.haptics)
                    SystemControls.shared.nextTrack()
                }
            } else {
                if settings.doubleTapPlayPause {
                    if (timestamp - lastBottomCenterTapTime) < 0.38 {
                        lastBottomCenterTapTime = 0
                        DispatchQueue.main.async {
                            SystemControls.shared.triggerHaptic(settings.haptics)
                            SystemControls.shared.playPause()
                        }
                    } else {
                        lastBottomCenterTapTime = timestamp
                    }
                } else {
                    DispatchQueue.main.async {
                        SystemControls.shared.triggerHaptic(settings.haptics)
                        SystemControls.shared.playPause()
                    }
                }
            }
        }
    }
}
