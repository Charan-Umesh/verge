import AppKit
import ApplicationServices
import CoreAudio
import AudioToolbox
import Foundation
import IOKit
import IOKit.hidsystem

// NX_KEYTYPE constants from IOKit/hidsystem/ev_keymap.h
private enum MediaKeyType: Int32 {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case play = 16
    case next = 17
    case previous = 18
    case fast = 19
    case rewind = 20
    case illuminationUp = 21
    case illuminationDown = 22
    case illuminationToggle = 23
}

// MARK: - Private DisplayServices.framework ABI (brightness)

private typealias DSGetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias DSSetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
private typealias DSCanChangeBrightnessFn = @convention(c) (CGDirectDisplayID) -> Bool

// MARK: - Private MediaRemote.framework ABI (Now Playing media control)

private typealias MRMediaRemoteSendCommandFn = @convention(c) (Int32, CFDictionary?) -> Bool
private typealias MRMediaRemoteGetNowPlayingInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
private typealias MRMediaRemoteSetElapsedTimeFn = @convention(c) (Double) -> Void
private enum MRCommand: Int32 {
    case play = 0
    case pause = 1
    case togglePlayPause = 2
    case nextTrack = 4
    case previousTrack = 5
}

final class SystemControls {
    static let shared = SystemControls()

    private var pointerLocked = false
    private var lockedPosition: CGPoint = .zero
    private var hideCount = 0

    // Temporary event tap active ONLY while sliding an edge so click-to-cancel never clicks/pauses media underneath
    private var clickTap: CFMachPort?
    private var clickTapSource: CFRunLoopSource?
    fileprivate var onInterceptedClick: (() -> Void)?

    // DisplayServices handles
    private var dsHandle: UnsafeMutableRawPointer?
    private var dsGetBrightness: DSGetBrightnessFn?
    private var dsSetBrightness: DSSetBrightnessFn?
    private var dsCanChangeBrightness: DSCanChangeBrightnessFn?

    // CoreBrightness KeyboardBrightnessClient (Obj-C runtime)
    private var cbHandle: UnsafeMutableRawPointer?
    private var kbClient: NSObject?

    // MediaRemote handle
    private var mrHandle: UnsafeMutableRawPointer?
    private var mrSendCommand: MRMediaRemoteSendCommandFn?
    private var mrGetNowPlayingInfo: MRMediaRemoteGetNowPlayingInfoFn?
    private var mrSetElapsedTime: MRMediaRemoteSetElapsedTimeFn?

    // Media scrubbing session state (backed by lazy Apple-signed helper for macOS 15.4+/26/27 MediaRemote)
    private var scrubDuration: Double = 0
    private var scrubElapsed: Double = 0
    private var scrubAnchorElapsed: Double = 0
    private var scrubHasInfo: Bool = false
    private var scrubFetchInFlight: Bool = false
    private var lastScrubDispatchTime: CFTimeInterval = 0
    private var lastScrubIcon: String = "forward.fill"
    private var scrubAccumulatedFallback: Double = 0
    private var scrubHelper: Process?
    private var scrubStdin: FileHandle?
    private var scrubStdout: FileHandle?
    private var scrubReadBuffer = Data()
    private var scrubShutdownWorkItem: DispatchWorkItem?

    // Lazy IOHIDSystem connection for authentic hardware media keys (F7/F8/F9)
    private var hidConnect: io_connect_t = 0

    // Synchronized target cache so rapid multitouch frames don't read stale async UI state
    private let stateLock = NSLock()
    private var cachedBrightness: Double = 0.78
    private var cachedVolume: Double = 0.62
    private var cachedKeyboardLight: Double = 0.50

    // Snapshot values captured when a slide starts so pressing down cancels back to them
    private var anchorVolume: Double = 0.62
    private var anchorBrightness: Double = 0.78
    private var anchorKeyboardLight: Double = 0.50

    private var didSyncAudioOnce = false
    private var didSyncBrightnessOnce = false

    private init() {
        refreshAccessibility()
    }

    private func ensureDisplayServicesLoaded() {
        if dsHandle != nil { return }
        loadDisplayServices()
    }

    private func ensureAudioSynced() {
        if didSyncAudioOnce { return }
        didSyncAudioOnce = true
        refreshAudioState()
    }

    private func ensureBrightnessSynced() {
        if didSyncBrightnessOnce { return }
        didSyncBrightnessOnce = true
        refreshBrightnessState()
    }

    private func ensureCoreBrightnessLoaded() {
        if cbHandle != nil { return }
        loadCoreBrightness()
    }

    private func ensureMediaRemoteLoaded() {
        if mrHandle != nil { return }
        loadMediaRemote()
    }

    private func loadDisplayServices() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY) else { return }
        dsHandle = h
        if let sym = dlsym(h, "DisplayServicesGetBrightness") {
            dsGetBrightness = unsafeBitCast(sym, to: DSGetBrightnessFn.self)
        }
        if let sym = dlsym(h, "DisplayServicesSetBrightness") {
            dsSetBrightness = unsafeBitCast(sym, to: DSSetBrightnessFn.self)
        }
        if let sym = dlsym(h, "DisplayServicesCanChangeBrightness") {
            dsCanChangeBrightness = unsafeBitCast(sym, to: DSCanChangeBrightnessFn.self)
        }
    }

    private func loadCoreBrightness() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) else { return }
        cbHandle = h
        if let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
            kbClient = cls.init()
        }
    }

    private func loadMediaRemote() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) else { return }
        mrHandle = h
        if let sym = dlsym(h, "MRMediaRemoteSendCommand") {
            mrSendCommand = unsafeBitCast(sym, to: MRMediaRemoteSendCommandFn.self)
        }
        if let sym = dlsym(h, "MRMediaRemoteGetNowPlayingInfo") {
            mrGetNowPlayingInfo = unsafeBitCast(sym, to: MRMediaRemoteGetNowPlayingInfoFn.self)
        }
        if let sym = dlsym(h, "MRMediaRemoteSetElapsedTime") {
            mrSetElapsedTime = unsafeBitCast(sym, to: MRMediaRemoteSetElapsedTimeFn.self)
        }
    }

    private func activeDisplayID() -> CGDirectDisplayID {
        let mouseLoc = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            if NSMouseInRect(mouseLoc, screen.frame, false),
               let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                return CGDirectDisplayID(num.uint32Value)
            }
        }
        return CGMainDisplayID()
    }

    // MARK: - Accessibility

    @discardableResult
    func refreshAccessibility(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.async {
            BrinkSettings.shared.isAccessibilityGranted = trusted
        }
        return trusted
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Haptics

    func triggerHaptic(_ level: HapticLevel) {
        guard level != .off else { return }
        let performer = NSHapticFeedbackManager.defaultPerformer
        switch level {
        case .off:
            break
        case .light:
            performer.perform(.alignment, performanceTime: .now)
        case .medium:
            performer.perform(.generic, performanceTime: .now)
        case .strong:
            performer.perform(.levelChange, performanceTime: .now)
        }
    }

    // MARK: - Pointer Hold & Click-to-Cancel Swallowing

    func beginPointerHold(onClickCancel: (() -> Void)? = nil) {
        onInterceptedClick = onClickCancel
        startClickSwallowTap()
        guard BrinkSettings.shared.holdPointer, !pointerLocked else { return }
        if let event = CGEvent(source: nil) {
            lockedPosition = event.location
        } else {
            lockedPosition = NSEvent.mouseLocation
        }
        CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
        CGDisplayHideCursor(CGMainDisplayID())
        hideCount += 1
        pointerLocked = true
    }

    func maintainPointerHold() {
        guard pointerLocked else { return }
        CGWarpMouseCursorPosition(lockedPosition)
    }

    func endPointerHold() {
        onInterceptedClick = nil
        stopClickSwallowTap()
        guard pointerLocked else { return }
        CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        while hideCount > 0 {
            CGDisplayShowCursor(CGMainDisplayID())
            hideCount -= 1
        }
        pointerLocked = false
    }

    private func startClickSwallowTap() {
        guard clickTap == nil else { return }
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .leftMouseDown {
                let handler = SystemControls.shared.onInterceptedClick
                DispatchQueue.main.async {
                    handler?()
                }
                return nil // Swallow click so video player underneath does not pause
            } else if type == .leftMouseUp {
                return nil // Swallow matching mouse-up
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: nil
        ) else { return }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        clickTap = tap
        clickTapSource = source
        if let source = source {
            DispatchQueue.main.async {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
    }

    private func stopClickSwallowTap() {
        guard let tap = clickTap else { return }
        let source = clickTapSource
        clickTap = nil
        clickTapSource = nil
        DispatchQueue.main.async {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = source {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
        }
    }

    // MARK: - Audio (CoreAudio read + write)

    private func defaultOutputDevice() -> AudioObjectID {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return deviceID
    }

    func refreshAudioState() {
        let device = defaultOutputDevice()
        guard device != kAudioObjectUnknown else { return }

        var volume: Float32 = 0.5
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(device, &volAddr, 0, nil, &volSize, &volume) == noErr {
            let clamped = Double(max(0, min(1, volume)))
            stateLock.lock()
            cachedVolume = clamped
            stateLock.unlock()
            DispatchQueue.main.async {
                BrinkSettings.shared.liveVolume = clamped
            }
        }

        var muted: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(device, &muteAddr, 0, nil, &muteSize, &muted) == noErr {
            DispatchQueue.main.async {
                BrinkSettings.shared.isMuted = (muted != 0)
            }
        }
    }

    func setVolume(_ value: Double) {
        let clamped = Float32(max(0.0, min(1.0, value)))
        let device = defaultOutputDevice()
        if device != kAudioObjectUnknown {
            var vol = clamped
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &vol)
        }
        stateLock.lock()
        cachedVolume = Double(clamped)
        stateLock.unlock()
        DispatchQueue.main.async {
            BrinkSettings.shared.liveVolume = Double(clamped)
            if clamped > 0.001 && BrinkSettings.shared.isMuted {
                BrinkSettings.shared.isMuted = false
            }
        }
    }

    func adjustVolume(deltaSteps: Double, fine: Bool) {
        ensureAudioSynced()
        let stepSize = fine ? (1.0 / 64.0) : (1.0 / 16.0)
        let settings = BrinkSettings.shared
        stateLock.lock()
        let next = max(0, min(1, cachedVolume + deltaSteps * stepSize))
        cachedVolume = next
        stateLock.unlock()

        if settings.showPercentageHUD {
            setVolume(next)
            GlassHUDController.shared.show(
                icon: next <= 0.001 ? "speaker.slash.fill" : (next < 0.35 ? "speaker.wave.1.fill" : (next < 0.7 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")),
                label: "Volume",
                value: next,
                style: .volume
            )
        } else {
            let key: MediaKeyType = deltaSteps >= 0 ? .soundUp : .soundDown
            postMediaKey(key, fine: fine)
            DispatchQueue.main.async { settings.liveVolume = next }
        }
    }

    func toggleMute() {
        let device = defaultOutputDevice()
        guard device != kAudioObjectUnknown else { return }
        var muted: UInt32 = BrinkSettings.shared.isMuted ? 0 : 1
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let err = AudioObjectSetPropertyData(device, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muted)
        if err != noErr {
            postMediaKey(.mute, fine: false)
        }
        DispatchQueue.main.async {
            BrinkSettings.shared.isMuted = (muted != 0)
            if BrinkSettings.shared.showPercentageHUD {
                GlassHUDController.shared.show(
                    icon: muted != 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    label: muted != 0 ? "Muted" : "Unmuted",
                    value: muted != 0 ? 0 : BrinkSettings.shared.liveVolume,
                    style: .volume
                )
            }
        }
    }

    func toggleMicMute() {
        // Toggle default input device mute if supported
        var inputID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &inputID) == noErr,
              inputID != kAudioObjectUnknown else { return }

        var muted: UInt32 = 0
        var mSize = UInt32(MemoryLayout<UInt32>.size)
        var mAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(inputID, &mAddr, 0, nil, &mSize, &muted)
        muted = muted == 0 ? 1 : 0
        AudioObjectSetPropertyData(inputID, &mAddr, 0, nil, mSize, &muted)

        GlassHUDController.shared.show(
            icon: muted != 0 ? "mic.slash.fill" : "mic.fill",
            label: muted != 0 ? "Mic muted" : "Mic on",
            value: muted != 0 ? 0 : 1,
            style: .signal
        )
    }

    // MARK: - Brightness & Keyboard Light

    func refreshBrightnessState() {
        ensureDisplayServicesLoaded()
        let displayID = activeDisplayID()
        let fallbackID = CGMainDisplayID()
        let targetID: CGDirectDisplayID
        if let canFn = dsCanChangeBrightness, canFn(displayID) {
            targetID = displayID
        } else {
            targetID = fallbackID
        }
        guard let getFn = dsGetBrightness else { return }
        var level: Float = 0
        if getFn(targetID, &level) == 0 {
            let clamped = Double(max(0, min(1, level)))
            stateLock.lock()
            cachedBrightness = clamped
            stateLock.unlock()
            DispatchQueue.main.async {
                BrinkSettings.shared.liveBrightness = clamped
            }
        }
    }

    @discardableResult
    func setDisplayBrightness(_ value: Double) -> Bool {
        ensureDisplayServicesLoaded()
        let clamped = Float(max(0.0, min(1.0, value)))
        let displayID = activeDisplayID()
        let targetID: CGDirectDisplayID
        if let canFn = dsCanChangeBrightness, canFn(displayID) {
            targetID = displayID
        } else {
            targetID = CGMainDisplayID()
        }

        if let setFn = dsSetBrightness,
           let canFn = dsCanChangeBrightness,
           canFn(targetID) {
            let err = setFn(targetID, clamped)
            if err == 0 {
                return true
            }
        }
        return false
    }

    func adjustBrightness(deltaSteps: Double, fine: Bool) {
        ensureBrightnessSynced()
        let stepSize = fine ? (1.0 / 64.0) : (1.0 / 16.0)
        let settings = BrinkSettings.shared

        stateLock.lock()
        let next = max(0, min(1, cachedBrightness + deltaSteps * stepSize))
        cachedBrightness = next
        stateLock.unlock()

        let applied = setDisplayBrightness(next)
        if !applied {
            // Fallback to native media keys if DisplayServices cannot adjust this display
            let key: MediaKeyType = deltaSteps >= 0 ? .brightnessUp : .brightnessDown
            postMediaKey(key, fine: fine)
        }

        DispatchQueue.main.async { settings.liveBrightness = next }
        if settings.showPercentageHUD {
            GlassHUDController.shared.show(
                icon: next < 0.45 ? "sun.min.fill" : "sun.max.fill",
                label: "Brightness",
                value: next,
                style: .brightness
            )
        }
    }

    func refreshKeyboardLightState() {
        ensureCoreBrightnessLoaded()
        guard let client = kbClient else { return }
        let sel = NSSelectorFromString("brightnessForKeyboard:")
        guard client.responds(to: sel),
              let imp = client.method(for: sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Float
        let fn = unsafeBitCast(imp, to: Fn.self)
        let level = fn(client, sel, 1)
        if level >= 0 && level <= 1 {
            let clamped = Double(level)
            stateLock.lock()
            cachedKeyboardLight = clamped
            stateLock.unlock()
            DispatchQueue.main.async {
                BrinkSettings.shared.liveKeyboardLight = clamped
            }
        }
    }

    @discardableResult
    private func setKeyboardBrightness(_ value: Double) -> Bool {
        ensureCoreBrightnessLoaded()
        guard let client = kbClient else { return false }
        let sel = NSSelectorFromString("setBrightness:forKeyboard:")
        guard client.responds(to: sel),
              let imp = client.method(for: sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        let fn = unsafeBitCast(imp, to: Fn.self)
        return fn(client, sel, Float(max(0, min(1, value))), 1)
    }

    func adjustKeyboardLight(deltaSteps: Double, fine: Bool) {
        let stepSize = fine ? (1.0 / 64.0) : (1.0 / 16.0)
        let settings = BrinkSettings.shared

        stateLock.lock()
        let next = max(0, min(1, cachedKeyboardLight + deltaSteps * stepSize))
        cachedKeyboardLight = next
        stateLock.unlock()

        if !setKeyboardBrightness(next) {
            let key: MediaKeyType = deltaSteps >= 0 ? .illuminationUp : .illuminationDown
            postMediaKey(key, fine: fine)
        }

        DispatchQueue.main.async { settings.liveKeyboardLight = next }
        if settings.showPercentageHUD {
            GlassHUDController.shared.show(
                icon: "light.max",
                label: "Key light",
                value: next,
                style: .signal
            )
        }
    }

    // MARK: - Media

    private func sendMediaCommand(_ command: MRCommand, fallbackKey: MediaKeyType) {
        // Send the exact same hardware HID system-defined event as F7/F8/F9 on the keyboard.
        if postMediaKeyHID(fallbackKey, fine: false) {
            return
        }
        if AXIsProcessTrusted() {
            postMediaKey(fallbackKey, fine: false)
            return
        }
        ensureMediaRemoteLoaded()
        _ = mrSendCommand?(command.rawValue, nil)
    }

    func playPause() {
        sendMediaCommand(.togglePlayPause, fallbackKey: .play)
        GlassHUDController.shared.show(icon: "playpause.fill", label: "Play / Pause", value: nil, style: .signal)
    }

    func nextTrack() {
        sendMediaCommand(.nextTrack, fallbackKey: .next)
        GlassHUDController.shared.show(icon: "forward.fill", label: "Next track", value: nil, style: .signal)
    }

    func previousTrack() {
        sendMediaCommand(.previousTrack, fallbackKey: .previous)
        GlassHUDController.shared.show(icon: "backward.fill", label: "Previous track", value: nil, style: .signal)
    }

    func seekRelative(forward: Bool) {
        let key: MediaKeyType = forward ? .fast : .rewind
        if !postMediaKeyHID(key, fine: false) {
            ensureMediaRemoteLoaded()
            let info: [String: Any] = ["kMRMediaRemoteOptionSkipInterval": forward ? 5.0 : -5.0]
            let cmd: Int32 = forward ? 17 : 18 // kMRSkipForward / kMRSkipBackward
            _ = mrSendCommand?(cmd, info as CFDictionary)
        }
        GlassHUDController.shared.show(
            icon: forward ? "goforward.5" : "gobackward.5",
            label: forward ? "Forward 5s" : "Back 5s",
            value: nil,
            style: .signal
        )
    }

    // MARK: - Dynamic Media Scrubber (bottom edge 0% -> 100% slider)

    private static let scrubHelperScript = #"""
    import Foundation
    let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)!
    typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    typealias SetElapsedFn = @convention(c) (Double) -> Void
    let getInfo = unsafeBitCast(dlsym(h, "MRMediaRemoteGetNowPlayingInfo")!, to: GetInfoFn.self)
    let setElapsed = unsafeBitCast(dlsym(h, "MRMediaRemoteSetElapsedTime")!, to: SetElapsedFn.self)

    setbuf(stdout, nil)
    while let line = readLine() {
        let parts = line.split(separator: " ")
        guard let cmd = parts.first else { continue }
        if cmd == "INFO" {
            let sem = DispatchSemaphore(value: 0)
            getInfo(.global(qos: .userInteractive)) { raw in
                if let d = raw as NSDictionary? {
                    let e = (d["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0
                    let dur = (d["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
                    print("INFO \(e) \(dur)")
                } else {
                    print("INFO 0 0")
                }
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 1.5)
        } else if cmd == "SEEK", parts.count >= 2, let t = Double(parts[1]) {
            setElapsed(t)
        } else if cmd == "QUIT" {
            break
        }
    }
    """#

    private func ensureScrubHelperRunning() -> Bool {
        scrubShutdownWorkItem?.cancel()
        if let proc = scrubHelper, proc.isRunning, scrubStdin != nil {
            return true
        }
        stopScrubHelper()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        proc.arguments = ["-e", Self.scrubHelperScript]
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let self = self else { return }
            self.stateLock.lock()
            self.scrubReadBuffer.append(chunk)
            while let nlRange = self.scrubReadBuffer.firstRange(of: Data([0x0A])) {
                let lineData = self.scrubReadBuffer.subdata(in: self.scrubReadBuffer.startIndex..<nlRange.lowerBound)
                self.scrubReadBuffer.removeSubrange(self.scrubReadBuffer.startIndex...nlRange.lowerBound)
                if let line = String(data: lineData, encoding: .utf8) {
                    self.handleHelperLineLocked(line)
                }
            }
            self.stateLock.unlock()
        }

        do {
            try proc.run()
            scrubHelper = proc
            scrubStdin = inPipe.fileHandleForWriting
            scrubStdout = outPipe.fileHandleForReading
            return true
        } catch {
            return false
        }
    }

    private func handleHelperLineLocked(_ line: String) {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[0] == "INFO",
              let elapsed = Double(parts[1]),
              let dur = Double(parts[2]) else { return }
        scrubFetchInFlight = false
        if dur > 0.5 {
            let clampedElapsed = max(0, min(dur, elapsed))
            scrubDuration = dur
            scrubElapsed = clampedElapsed
            scrubAnchorElapsed = clampedElapsed
            scrubHasInfo = true
        }
    }

    private func writeScrubCommand(_ cmd: String) {
        guard let stdin = scrubStdin,
              let data = (cmd + "\n").data(using: .utf8) else { return }
        try? stdin.write(contentsOf: data)
    }

    private func scheduleScrubHelperShutdown() {
        scrubShutdownWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.stopScrubHelper()
        }
        scrubShutdownWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8.0, execute: item)
    }

    func shutdown() {
        stopScrubHelper()
        endPointerHold()
        if hidConnect != 0 {
            IOServiceClose(hidConnect)
            hidConnect = 0
        }
    }

    private func stopScrubHelper() {
        if let stdin = scrubStdin {
            try? stdin.write(contentsOf: Data("QUIT\n".utf8))
            try? stdin.close()
        }
        scrubStdout?.readabilityHandler = nil
        try? scrubStdout?.close()
        if let proc = scrubHelper, proc.isRunning {
            proc.terminate()
        }
        scrubHelper = nil
        scrubStdin = nil
        scrubStdout = nil
        stateLock.lock()
        scrubReadBuffer.removeAll(keepingCapacity: false)
        scrubFetchInFlight = false
        stateLock.unlock()
    }

    func beginMediaScrub() {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let inFlight = self.scrubFetchInFlight
            self.stateLock.unlock()
            if inFlight { return }

            guard self.ensureScrubHelperRunning() else { return }
            self.stateLock.lock()
            self.scrubHasInfo = false
            self.scrubFetchInFlight = true
            self.stateLock.unlock()
            self.writeScrubCommand("INFO")
        }
    }

    /// Scrubs smoothly from the current playback position (`scrubAnchorElapsed`) by `deltaFromStart`
    /// where `deltaFromStart` is normalized horizontal drag (-1...1 across the trackpad width).
    func scrubMediaRelative(deltaFromStart: Double, fine: Bool) -> (label: String, progress: Double?) {
        stateLock.lock()
        let hasInfo = scrubHasInfo
        let dur = scrubDuration
        let anchor = scrubAnchorElapsed
        stateLock.unlock()

        if hasInfo && dur > 0.5 {
            // Sweeping full trackpad width covers the entire video (or 60s in Fine control mode)
            let span = fine ? min(dur, 60.0) : dur
            let next = max(0.0, min(dur, anchor + deltaFromStart * span))
            let progress = next / dur
            let text = "\(Self.formatTime(next)) / \(Self.formatTime(dur))"

            stateLock.lock()
            let prevElapsed = scrubElapsed
            let prevProgress = dur > 0 ? prevElapsed / dur : 0
            let delta = next - prevElapsed
            if delta > 0.8 {
                lastScrubIcon = "forward.fill"
            } else if delta < -0.8 {
                lastScrubIcon = "backward.fill"
            }
            let icon = lastScrubIcon
            scrubElapsed = next
            let now = CACurrentMediaTime()
            let shouldPost = (now - lastScrubDispatchTime) >= 0.06
            if shouldPost { lastScrubDispatchTime = now }
            stateLock.unlock()

            // Subtle tactile tick every 5% of the video
            if Int(prevProgress * 20) != Int(progress * 20) {
                triggerHaptic(BrinkSettings.shared.haptics)
            }

            if shouldPost {
                writeScrubCommand(String(format: "SEEK %.3f", next))
                ScrubPreviewServer.shared.sendScrub(progress: progress, elapsed: next, duration: dur)
            }
            GlassHUDController.shared.show(
                icon: icon,
                label: text,
                value: progress,
                style: .signal
            )
            return (Self.formatTime(next), progress)
        } else {
            beginMediaScrub()
            return ("Seek", nil)
        }
    }

    func endMediaScrub() {
        stateLock.lock()
        let hasInfo = scrubHasInfo
        let target = scrubElapsed
        scrubHasInfo = false
        scrubAccumulatedFallback = 0
        stateLock.unlock()

        if hasInfo {
            writeScrubCommand(String(format: "SEEK %.3f", target))
        }
        ScrubPreviewServer.shared.sendEnd()
        scheduleScrubHelperShutdown()
    }

    func cancelMediaScrub() {
        stateLock.lock()
        let hasInfo = scrubHasInfo
        let anchor = scrubAnchorElapsed
        let dur = scrubDuration
        scrubElapsed = anchor
        scrubHasInfo = false
        scrubAccumulatedFallback = 0
        stateLock.unlock()

        if hasInfo {
            writeScrubCommand(String(format: "SEEK %.3f", anchor))
        }
        ScrubPreviewServer.shared.sendCancel()
        triggerHaptic(.strong)
        GlassHUDController.shared.show(
            icon: "arrow.uturn.backward",
            label: dur > 0.5 ? "Cancelled · \(Self.formatTime(anchor))" : "Cancelled",
            value: dur > 0.5 ? anchor / dur : nil,
            style: .signal
        )
        scheduleScrubHelperShutdown()
    }

    // MARK: - Edge Cancel Snapshots (Volume, Brightness, Key light)

    func captureEdgeAnchor(for edge: ActiveEdge) {
        let isVolume = BrinkSettings.shared.swapSides ? (edge == .left) : (edge == .right)
        stateLock.lock()
        switch edge {
        case .left, .right:
            if isVolume {
                anchorVolume = cachedVolume
            } else {
                anchorBrightness = cachedBrightness
            }
        case .top:
            anchorKeyboardLight = cachedKeyboardLight
        case .bottom, .none:
            break
        }
        stateLock.unlock()
    }

    func cancelEdgeAdjustment(for edge: ActiveEdge) {
        let isVolume = BrinkSettings.shared.swapSides ? (edge == .left) : (edge == .right)
        stateLock.lock()
        let v = anchorVolume
        let b = anchorBrightness
        let k = anchorKeyboardLight
        stateLock.unlock()

        triggerHaptic(.strong)
        switch edge {
        case .left, .right:
            if isVolume {
                setVolume(v)
                GlassHUDController.shared.show(icon: "arrow.uturn.backward", label: "Cancelled · \(Int(round(v * 100)))%", value: v, style: .volume)
            } else {
                stateLock.lock()
                cachedBrightness = b
                stateLock.unlock()
                _ = setDisplayBrightness(b)
                DispatchQueue.main.async { BrinkSettings.shared.liveBrightness = b }
                GlassHUDController.shared.show(icon: "arrow.uturn.backward", label: "Cancelled · \(Int(round(b * 100)))%", value: b, style: .brightness)
            }
        case .top:
            stateLock.lock()
            cachedKeyboardLight = k
            stateLock.unlock()
            _ = setKeyboardBrightness(k)
            DispatchQueue.main.async { BrinkSettings.shared.liveKeyboardLight = k }
            GlassHUDController.shared.show(icon: "arrow.uturn.backward", label: "Cancelled · \(Int(round(k * 100)))%", value: k, style: .signal)
        case .bottom:
            cancelMediaScrub()
        case .none:
            break
        }
    }

    private static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Corner Actions

    func performCornerAction(_ action: CornerAction) {
        guard action != .off else { return }
        triggerHaptic(BrinkSettings.shared.haptics)

        switch action {
        case .off:
            break
        case .mute:
            toggleMute()
        case .muteMic:
            toggleMicMute()
        case .playPause:
            playPause()
        case .nextTrack:
            nextTrack()
        case .missionControl:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        case .appWindows:
            postKeyCombo(keyCode: 125, flags: .maskControl) // Ctrl+Down
        case .showDesktop:
            postKeyCombo(keyCode: 103, flags: .maskSecondaryFn) // F11
        case .spotlight:
            postKeyCombo(keyCode: 49, flags: .maskCommand) // Cmd+Space
        case .screenshot:
            postKeyCombo(keyCode: 21, flags: [.maskCommand, .maskShift]) // Cmd+Shift+4
        case .lockScreen:
            postKeyCombo(keyCode: 12, flags: [.maskCommand, .maskControl]) // Ctrl+Cmd+Q
        case .sleepDisplay:
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["displaysleepnow"]
            try? process.run()
        }
    }

    // MARK: - Event Posting

    private func ensureHIDConnection() -> io_connect_t {
        if hidConnect != 0 { return hidConnect }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        if IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS {
            hidConnect = connect
        }
        return hidConnect
    }

    @discardableResult
    private func postMediaKeyHID(_ key: MediaKeyType, fine: Bool) -> Bool {
        let connect = ensureHIDConnection()
        guard connect != 0 else { return false }
        let baseFlags: IOOptionBits = fine ? IOOptionBits(NX_SHIFTMASK | NX_ALTERNATEMASK) : 0

        func send(down: Bool) -> kern_return_t {
            var ev = NXEventData()
            ev.compound.subType = Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS)
            ev.compound.misc.L.0 = (key.rawValue << 16) | ((down ? 0xa : 0xb) << 8)
            let loc = IOGPoint(x: 0, y: 0)
            let flags = baseFlags | IOOptionBits(down ? 0xa00 : 0xb00)
            return IOHIDPostEvent(connect, UInt32(NX_SYSDEFINED), loc, &ev, UInt32(kNXEventDataVersion), flags, 0)
        }

        let r1 = send(down: true)
        let r2 = send(down: false)
        return r1 == KERN_SUCCESS && r2 == KERN_SUCCESS
    }

    private func postMediaKey(_ key: MediaKeyType, fine: Bool) {
        func send(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: (down ? 0xa00 : 0xb00) | (fine ? (NSEvent.ModifierFlags.option.rawValue | NSEvent.ModifierFlags.shift.rawValue) : 0))
            let data1 = Int((key.rawValue << 16) | ((down ? 0xa : 0xb) << 8))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) else { return }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
        send(down: true)
        send(down: false)
    }

    private func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
