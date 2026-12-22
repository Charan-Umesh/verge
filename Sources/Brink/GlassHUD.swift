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

    var gradient: LinearGradient {
        switch self {
        case .brightness, .volume, .signal:
            return LinearGradient(colors: [Color.primary.opacity(0.85), Color.primary.opacity(0.85)], startPoint: .leading, endPoint: .trailing)
        }
    }
}

final class HUDState: ObservableObject {
    @Published var icon: String = "speaker.wave.2.fill"
    @Published var label: String = "Volume"
    @Published var value: Double? = 0.5
    @Published var style: HUDStyle = .volume
}

private struct GlassHUDView: View {
    @ObservedObject var state: HUDState
    @ObservedObject var settings = BrinkSettings.shared

    private var isDark: Bool { settings.appearance == .dark }

    var body: some View {
        HStack(spacing: 12) {
            AnimatedLevelIcon(iconName: state.icon, value: state.value, size: 17)
                .foregroundStyle(.primary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(state.label)
                        .font(.system(size: 12, weight: .semibold))
                        .animation(.easeOut(duration: 0.14), value: state.label)
                    Spacer()
                    if let v = state.value, !state.label.contains("/") {
                        numericPercent(v)
                    }
                }

                if let v = state.value {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(isDark ? 0.22 : 0.12))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(isDark ? 0.12 : 0.45), lineWidth: 0.5)
                                )
                            Capsule()
                                .fill(state.style.gradient)
                                .frame(width: v <= 0.001 ? 0 : max(6, geo.size.width * CGFloat(max(0, min(1, v)))))
                                .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.85), value: v)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                                )
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 240, height: 60)
        .environment(\.colorScheme, settings.appearance.colorScheme)
    }

    @ViewBuilder
    private func symbolIcon(_ name: String) -> some View {
        if #available(macOS 14.0, *) {
            Image(systemName: name)
                .contentTransition(.symbolEffect(.replace.downUp))
                .animation(.smooth(duration: 0.22), value: name)
        } else {
            Image(systemName: name)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.16), value: name)
        }
    }

    @ViewBuilder
    private func numericPercent(_ value: Double) -> some View {
        let pct = Int(round(max(0, min(1, value)) * 100))
        if #available(macOS 14.0, *) {
            Text("\(pct)%")
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(pct)))
                .animation(.smooth(duration: 0.16), value: pct)
        } else {
            Text("\(pct)%")
                .font(.system(size: 12, weight: .bold).monospacedDigit())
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

            let panel = self.ensurePanel()
            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                let size = NSSize(width: 240, height: 60)
                let x = frame.midX - size.width / 2
                let y = frame.minY + 90
                panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
            }
            let isDark = BrinkSettings.shared.appearance == .dark
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            panel.appearance = appearance
            if #available(macOS 26.0, *), let glass = panel.contentView as? NSGlassEffectView {
                glass.style = .regular
                glass.cornerRadius = 30
                glass.appearance = appearance
                glass.tintColor = nil
            }

            let targetAlpha: CGFloat = 1.0
            if !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    panel.animator().alphaValue = targetAlpha
                }
            } else {
                panel.alphaValue = targetAlpha
            }

            self.hideWorkItem?.cancel()
            self.releaseWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self = self, let panel = self.panel else { return }
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.25
                    panel.animator().alphaValue = 0
                }, completionHandler: {
                    panel.orderOut(nil)
                    // Release NSGlassEffectView + GPU backing surface after idle timeout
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
            self.hideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: item)
        }
    }

    func hideSoon(delay: TimeInterval = 0.15) {
        DispatchQueue.main.async {
            self.hideWorkItem?.cancel()
            self.releaseWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self = self, let panel = self.panel else { return }
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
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
            self.hideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel { return existing }
        let size = NSSize(width: 240, height: 60)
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
            glass.cornerRadius = 30
            glass.style = .regular
            glass.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            glass.tintColor = nil
            glass.autoresizingMask = [.width, .height]
            glass.contentView = hosting
            p.contentView = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 240, height: 60))
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 20
            effect.layer?.masksToBounds = true
            effect.addSubview(hosting)
            p.contentView = effect
        }
        self.panel = p
        return p
    }
}
