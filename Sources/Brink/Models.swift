import Foundation
import SwiftUI

enum HapticLevel: String, CaseIterable, Codable, Identifiable {
    case off = "Off"
    case light = "Light"
    case medium = "Medium"
    case strong = "Strong"

    var id: String { rawValue }

    var next: HapticLevel {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .medium }
        return all[(idx + 1) % all.count]
    }
}

enum ActiveArea: String, CaseIterable, Codable, Identifiable {
    case wholeEdge = "Whole edge"
    case bottomThreeQuarters = "Bottom ¾"
    case bottomHalf = "Bottom half"
    case bottomQuarter = "Bottom quarter"

    var id: String { rawValue }

    /// Maximum normalized Y (0 = bottom, 1 = top) where a side-edge slide may start.
    var maxNormalizedY: Float {
        switch self {
        case .wholeEdge: return 1.0
        case .bottomThreeQuarters: return 0.75
        case .bottomHalf: return 0.50
        case .bottomQuarter: return 0.25
        }
    }
}

enum CornerPosition: String, CaseIterable, Codable, Identifiable {
    case topLeft = "Top left"
    case topRight = "Top right"
    case bottomLeft = "Bottom left"
    case bottomRight = "Bottom right"

    var id: String { rawValue }
}

enum CornerAction: String, CaseIterable, Codable, Identifiable {
    case off = "Nothing"
    case mute = "Mute sound"
    case muteMic = "Mute microphone"
    case playPause = "Play or pause"
    case nextTrack = "Next track"
    case missionControl = "Mission Control"
    case appWindows = "App windows"
    case showDesktop = "Show desktop"
    case spotlight = "Spotlight"
    case screenshot = "Screenshot"
    case lockScreen = "Lock screen"
    case sleepDisplay = "Sleep display"

    var id: String { rawValue }
}

enum GlassBackdrop: String, CaseIterable, Codable, Identifiable {
    case ribbons = "Ribbons"
    case wallpaper = "Wallpaper"

    var id: String { rawValue }
}

enum AppearanceMode: String, CaseIterable, Codable, Identifiable {
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    var colorScheme: ColorScheme {
        switch self {
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum ActiveEdge: Equatable {
    case none
    case left
    case right
    case top
    case bottom
}

struct LiveTouchIndicator: Equatable {
    var edge: ActiveEdge = .none
    var normalizedX: Double = 0.5
    var normalizedY: Double = 0.5
    var label: String = ""
    var isFineControl: Bool = false
}

final class BrinkSettings: ObservableObject {
    static let shared = BrinkSettings()
    private let defaults = UserDefaults.standard

    // Core sliders
    @Published var sensitivity: Double { didSet { defaults.set(sensitivity, forKey: "sensitivity") } }
    @Published var edgeWidthPercent: Double { didSet { defaults.set(edgeWidthPercent, forKey: "edgeWidthPercent") } }

    // Main toggles
    @Published var haptics: HapticLevel { didSet { defaults.set(haptics.rawValue, forKey: "haptics") } }
    @Published var mediaStripEnabled: Bool { didSet { defaults.set(mediaStripEnabled, forKey: "mediaStripEnabled") } }
    @Published var keyLightEnabled: Bool { didSet { defaults.set(keyLightEnabled, forKey: "keyLightEnabled") } }

    // Corners
    @Published var cornerTopLeft: CornerAction { didSet { defaults.set(cornerTopLeft.rawValue, forKey: "cornerTopLeft") } }
    @Published var cornerTopRight: CornerAction { didSet { defaults.set(cornerTopRight.rawValue, forKey: "cornerTopRight") } }
    @Published var cornerBottomLeft: CornerAction { didSet { defaults.set(cornerBottomLeft.rawValue, forKey: "cornerBottomLeft") } }
    @Published var cornerBottomRight: CornerAction { didSet { defaults.set(cornerBottomRight.rawValue, forKey: "cornerBottomRight") } }

    // Edges
    @Published var swapSides: Bool { didSet { defaults.set(swapSides, forKey: "swapSides") } }
    @Published var activeArea: ActiveArea { didSet { defaults.set(activeArea.rawValue, forKey: "activeArea") } }
    @Published var requireModifier: Bool { didSet { defaults.set(requireModifier, forKey: "requireModifier") } }

    // While sliding
    @Published var holdPointer: Bool { didSet { defaults.set(holdPointer, forKey: "holdPointer") } }
    @Published var fineControl: Bool { didSet { defaults.set(fineControl, forKey: "fineControl") } }
    @Published var preciseSliding: Bool { didSet { defaults.set(preciseSliding, forKey: "preciseSliding") } }

    // Levels
    @Published var showPercentageHUD: Bool { didSet { defaults.set(showPercentageHUD, forKey: "showPercentageHUD") } }
    @Published var monitorBrightnessDDC: Bool { didSet { defaults.set(monitorBrightnessDDC, forKey: "monitorBrightnessDDC") } }

    // Media strip
    @Published var slideToSeek: Bool { didSet { defaults.set(slideToSeek, forKey: "slideToSeek") } }
    @Published var reverseMediaDirection: Bool { didSet { defaults.set(reverseMediaDirection, forKey: "reverseMediaDirection") } }
    @Published var doubleTapPlayPause: Bool { didSet { defaults.set(doubleTapPlayPause, forKey: "doubleTapPlayPause") } }

    // Window gestures
    @Published var windowTopGestures: Bool { didSet { defaults.set(windowTopGestures, forKey: "windowTopGestures") } }
    @Published var dockGestures: Bool { didSet { defaults.set(dockGestures, forKey: "dockGestures") } }
    @Published var dragDividers: Bool { didSet { defaults.set(dragDividers, forKey: "dragDividers") } }
    @Published var keyboardShortcuts: Bool { didSet { defaults.set(keyboardShortcuts, forKey: "keyboardShortcuts") } }

    // General
    @Published var magicMouseMode: Bool { didSet { defaults.set(magicMouseMode, forKey: "magicMouseMode") } }
    @Published var glassBackdrop: GlassBackdrop { didSet { defaults.set(glassBackdrop.rawValue, forKey: "glassBackdrop") } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    @Published var openAtLogin: Bool { didSet { defaults.set(openAtLogin, forKey: "openAtLogin") } }

    // Runtime state (not persisted)
    var popoverIsOpen: Bool = false
    @Published var isPaused: Bool = false
    @Published var isAccessibilityGranted: Bool = false
    @Published var liveVolume: Double = 0.62
    @Published var liveBrightness: Double = 0.78
    @Published var liveKeyboardLight: Double = 0.50
    @Published var isMuted: Bool = false
    @Published var liveIndicator: LiveTouchIndicator = LiveTouchIndicator()

    private init() {
        let d = defaults
        func boolVal(_ key: String, default fallback: Bool) -> Bool {
            d.object(forKey: key) as? Bool ?? fallback
        }
        func doubleVal(_ key: String, default fallback: Double) -> Double {
            d.object(forKey: key) as? Double ?? fallback
        }

        sensitivity = doubleVal("sensitivity", default: 2.0)
        edgeWidthPercent = doubleVal("edgeWidthPercent", default: 12.0)
        haptics = HapticLevel(rawValue: defaults.string(forKey: "haptics") ?? "") ?? .medium
        mediaStripEnabled = boolVal("mediaStripEnabled", default: true)
        keyLightEnabled = boolVal("keyLightEnabled", default: true)

        cornerTopLeft = CornerAction(rawValue: defaults.string(forKey: "cornerTopLeft") ?? "") ?? .off
        cornerTopRight = CornerAction(rawValue: defaults.string(forKey: "cornerTopRight") ?? "") ?? .mute
        cornerBottomLeft = CornerAction(rawValue: defaults.string(forKey: "cornerBottomLeft") ?? "") ?? .off
        cornerBottomRight = CornerAction(rawValue: defaults.string(forKey: "cornerBottomRight") ?? "") ?? .off

        swapSides = boolVal("swapSides", default: false)
        activeArea = ActiveArea(rawValue: defaults.string(forKey: "activeArea") ?? "") ?? .wholeEdge
        requireModifier = boolVal("requireModifier", default: false)

        holdPointer = boolVal("holdPointer", default: true)
        fineControl = boolVal("fineControl", default: true)
        preciseSliding = boolVal("preciseSliding", default: false)

        showPercentageHUD = boolVal("showPercentageHUD", default: true)
        monitorBrightnessDDC = boolVal("monitorBrightnessDDC", default: true)

        slideToSeek = boolVal("slideToSeek", default: true)
        reverseMediaDirection = boolVal("reverseMediaDirection", default: false)
        doubleTapPlayPause = boolVal("doubleTapPlayPause", default: false)

        windowTopGestures = boolVal("windowTopGestures", default: true)
        dockGestures = boolVal("dockGestures", default: true)
        dragDividers = boolVal("dragDividers", default: true)
        keyboardShortcuts = boolVal("keyboardShortcuts", default: false)

        magicMouseMode = boolVal("magicMouseMode", default: false)
        glassBackdrop = GlassBackdrop(rawValue: defaults.string(forKey: "glassBackdrop") ?? "") ?? .ribbons
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .dark
        openAtLogin = boolVal("openAtLogin", default: true)
    }

    func action(for corner: CornerPosition) -> CornerAction {
        switch corner {
        case .topLeft: return cornerTopLeft
        case .topRight: return cornerTopRight
        case .bottomLeft: return cornerBottomLeft
        case .bottomRight: return cornerBottomRight
        }
    }

    func setAction(_ action: CornerAction, for corner: CornerPosition) {
        switch corner {
        case .topLeft: cornerTopLeft = action
        case .topRight: cornerTopRight = action
        case .bottomLeft: cornerBottomLeft = action
        case .bottomRight: cornerBottomRight = action
        }
    }

    var cornerSummary: String {
        let active: [(CornerPosition, CornerAction)] = CornerPosition.allCases.compactMap { pos in
            let act = action(for: pos)
            return act == .off ? nil : (pos, act)
        }
        guard let first = active.first else { return "None active" }
        if active.count == 1 {
            return "\(first.0.rawValue): \(first.1.rawValue)"
        }
        return "\(active.count) corners active"
    }

    var hasActiveCorner: Bool {
        CornerPosition.allCases.contains { action(for: $0) != .off }
    }
}
