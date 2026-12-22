import AppKit
import Darwin
import SwiftUI

/// Native macOS glass backdrop: uses Liquid Glass (`NSGlassEffectView`) on macOS 26+
/// so it adapts live to the system Clear/Tinted Liquid Glass slider in System Settings,
/// falling back to `NSVisualEffectView` on older macOS versions.
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active
    var cornerRadius: CGFloat = 0
    var isDark: Bool = true

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            glass.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            glass.tintColor = nil
            return glass
        } else {
            let view = NSVisualEffectView()
            view.material = material
            view.blendingMode = blendingMode
            view.state = state
            view.isEmphasized = false
            view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            return view
        }
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            glass.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            glass.tintColor = nil
        } else if let view = nsView as? NSVisualEffectView {
            view.material = material
            view.blendingMode = blendingMode
            view.state = state
            view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        }
    }
}

enum HUDStyle {
    case brightness
    case volume
    case signal

    var minIcon: String {
        switch self {
        case .volume: return "speaker.fill"
        case .brightness: return "sun.min.fill"
        case .signal: return "backward.fill"
        }
    }

    var maxIcon: String {
        switch self {
        case .volume: return "speaker.wave.3.fill"
        case .brightness: return "sun.max.fill"
        case .signal: return "forward.fill"
        }
    }
}

final class HUDState: ObservableObject {
    @Published var icon: String = "speaker.wave.3.fill"
    @Published var label: String = "Volume"
    @Published var value: Double? = 0.5
    @Published var style: HUDStyle = .volume
}

/// Exact macOS 26/27 top-right Liquid Glass HUD layout:
/// - Top row: Title (left) + optional tabular percentage (right)
/// - Bottom row: min icon — crisp thin white bar with 16 tick dots — max animated icon
private struct GlassHUDView: View {
    @ObservedObject var state: HUDState
    @ObservedObject var settings = BrinkSettings.shared

    private var isDark: Bool { settings.appearance == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: state.value != nil ? 7 : 0) {
            if let v = state.value {
                HStack {
                    Text(state.label)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .animation(.easeOut(duration: 0.14), value: state.label)
                    Spacer()
                    if !state.label.contains("/") && !state.label.contains("·") {
                        numericPercent(v)
                    }
                }

                HStack(spacing: 9) {
                    minEndpointIcon(value: v)
                        .frame(width: 14, height: 14)

                    // Thin crisp native bar with 16 step tick dots underneath + floating YouTube-style preview bubble when scrubbing
                    VStack(spacing: 3.5) {
                        GeometryReader { geo in
                            let clamped = max(0, min(1, v))
                            let fillW = clamped <= 0.001 ? 0 : max(4, geo.size.width * CGFloat(clamped))
                            let isScrubbing = state.label.contains("/")

                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(isDark ? 0.24 : 0.16))
                                Capsule()
                                    .fill(Color.primary.opacity(0.95))
                                    .frame(width: fillW)
                                    .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.88), value: clamped)

                                if isScrubbing {
                                    // Scrubber knob
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 9, height: 9)
                                        .shadow(color: .black.opacity(0.35), radius: 2, y: 0.5)
                                        .offset(x: max(0, min(geo.size.width - 9, fillW - 4.5)))

                                    // Floating YouTube-style preview timestamp bubble directly above the knob
                                    let currentTimestamp = state.label.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? state.label
                                    Text(currentTimestamp)
                                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(
                                            Capsule()
                                                .fill(Color.black.opacity(0.72))
                                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5))
                                        )
                                        .fixedSize()
                                        .offset(
                                            x: max(-8, min(geo.size.width - 36, fillW - 22)),
                                            y: -21
                                        )
                                        .animation(.interactiveSpring(response: 0.12, dampingFraction: 0.88), value: clamped)
                                }
                            }
                        }
                        .frame(height: 3.5)

                        HStack(spacing: 0) {
                            ForEach(0..<16, id: \.self) { _ in
                                Circle()
                                    .fill(Color.primary.opacity(isDark ? 0.28 : 0.22))
                                    .frame(width: 2, height: 2)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }

                    maxEndpointIcon(value: v)
                        .frame(width: 16, height: 16)
                }
            } else {
                // Compact action popup (Play/Pause, Next, Previous, etc.)
                HStack(spacing: 10) {
                    AnimatedLevelIcon(iconName: state.icon, value: nil, size: 16)
                        .foregroundStyle(.primary)
                    Text(state.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 268, height: state.value != nil ? (state.label.contains("/") ? 70 : 58) : 48)
        .environment(\.colorScheme, settings.appearance.colorScheme)
    }

    @ViewBuilder
    private func minEndpointIcon(value: Double) -> some View {
        let name: String = {
            if state.icon == "light.max" || state.icon == "light.min" {
                return "light.min"
            }
            if state.icon == "speaker.slash.fill" {
                return "speaker.slash.fill"
            }
            return state.style.minIcon
        }()
        Image(systemName: name)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.primary.opacity(0.88))
    }

    @ViewBuilder
    private func maxEndpointIcon(value: Double) -> some View {
        let name: String = {
            if state.icon == "light.max" || state.icon == "light.min" {
                return "light.max"
            }
            if state.icon == "arrow.uturn.backward" {
                return "arrow.uturn.backward"
            }
            return state.style.maxIcon
        }()
        AnimatedLevelIcon(iconName: name, value: value, size: 12.5)
            .foregroundStyle(.primary.opacity(0.95))
    }

    @ViewBuilder
    private func numericPercent(_ value: Double) -> some View {
        let pct = Int(round(max(0, min(1, value)) * 100))
        if #available(macOS 14.0, *) {
            Text("\(pct)%")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(pct)))
                .animation(.smooth(duration: 0.16), value: pct)
        } else {
            Text("\(pct)%")
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

final class GlassHUDController {
    static let shared = GlassHUDController()

    private let state = HUDState()
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?
    private var releaseWorkItem: DispatchWorkItem?

    private init() {}

    func show(icon: String, label: String, value: Double?, style: HUDStyle) {
        DispatchQueue.main.async {
            self.state.icon = icon
            self.state.label = label
            self.state.value = value
            self.state.style = style

            let isScrub = label.contains("/")
            let height: CGFloat = value != nil ? (isScrub ? 70 : 58) : 48
            let size = NSSize(width: 268, height: height)
            let cornerRadius = isScrub ? 22 : (height / 2.0)

            let panel = self.ensurePanel(size: size, cornerRadius: cornerRadius)
            // Keep HUD centered near the bottom of the screen
            if let screen = NSScreen.main {
                let visible = screen.visibleFrame
                let x = visible.midX - size.width / 2
                let y = visible.minY + 90
                panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
            }

            let isDark = BrinkSettings.shared.appearance == .dark
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            panel.appearance = appearance
            if #available(macOS 26.0, *), let glass = panel.contentView as? NSGlassEffectView {
                glass.style = .regular
                glass.cornerRadius = cornerRadius
                glass.appearance = appearance
                glass.tintColor = nil
            }

            if !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    panel.animator().alphaValue = 1.0
                }
            } else {
                panel.alphaValue = 1.0
            }

            self.scheduleHide(delay: 1.15)
        }
    }

    func hideSoon(delay: TimeInterval = 0.12) {
        DispatchQueue.main.async {
            self.scheduleHide(delay: delay)
        }
    }

    private func scheduleHide(delay: TimeInterval) {
        hideWorkItem?.cancel()
        releaseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, let panel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
                let release = DispatchWorkItem { [weak self] in
                    autoreleasepool {
                        self?.panel?.contentView = nil
                        self?.panel = nil
                    }
                    malloc_zone_pressure_relief(nil, 0)
                }
                self.releaseWorkItem = release
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: release)
            })
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func ensurePanel(size: NSSize, cornerRadius: CGFloat) -> NSPanel {
        if let existing = panel { return existing }
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let hosting = NSHostingView(rootView: GlassHUDView(state: state))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        if #available(macOS 26.0, *) {
            let isDark = BrinkSettings.shared.appearance == .dark
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            glass.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            glass.tintColor = nil
            glass.autoresizingMask = [.width, .height]
            glass.contentView = hosting
            p.contentView = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.masksToBounds = true
            effect.autoresizingMask = [.width, .height]
            effect.addSubview(hosting)
            p.contentView = effect
        }
        self.panel = p
        return p
    }
}
