import AppKit
import Darwin
import SwiftUI

private final class VergePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var panel: NSPanel?
    private var globalClickMonitor: Any?
    private var isClosing = false
    private var lastOpenedAt: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = createMenuBarIcon()
            button.action = #selector(togglePanel(_:))
            button.target = self
            button.toolTip = "Verge"
        }

        // Start multitouch edge & corner detection (UI stays lazily unallocated until opened)
        MultitouchEngine.shared.start()
        ScrubPreviewServer.shared.start()
        SystemControls.shared.refreshAccessibility(prompt: false)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        closePanel()
        MultitouchEngine.shared.stop()
        ScrubPreviewServer.shared.stop()
        SystemControls.shared.shutdown()
    }

    @objc private func togglePanel(_ sender: Any?) {
        if let existing = panel, existing.isVisible {
            closePanel()
            return
        }
        openPanel()
    }

    private func openPanel() {
        guard let button = statusItem.button,
              let buttonWindow = button.window else { return }

        SystemControls.shared.refreshAccessibility(prompt: false)
        SystemControls.shared.refreshAudioState()
        SystemControls.shared.refreshBrightnessState()
        SystemControls.shared.refreshKeyboardLightState()

        BrinkSettings.shared.popoverIsOpen = true

        let hosting = NSHostingView(rootView: BrinkPopoverView())
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        hosting.layoutSubtreeIfNeeded()
        let fit = hosting.fittingSize
        let width: CGFloat = 316
        let height = max(340, min(620, fit.height > 0 ? fit.height : 410))
        let size = NSSize(width: width, height: height)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        let rootView: NSView
        let isDark = BrinkSettings.shared.appearance == .dark
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = 18
            glass.style = .regular
            glass.appearance = appearance
            glass.tintColor = isDark ? NSColor(calibratedWhite: 0.08, alpha: 0.35) : NSColor(calibratedWhite: 0.96, alpha: 0.25)
            glass.contentView = hosting
            rootView = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.appearance = appearance
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 16
            effect.layer?.masksToBounds = true
            effect.addSubview(hosting)
            rootView = effect
        }

        let buttonRectInScreen = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Position centered under the menu bar icon, snugly connected with zero seam/arrow
        let rawX = buttonRectInScreen.midX - width / 2
        let x = max(visible.minX + 8, min(visible.maxX - width - 8, rawX))
        let targetY = min(visible.maxY - height - 4, buttonRectInScreen.minY - height - 4)
        let startY = targetY + 8
        let targetFrame = NSRect(x: x, y: targetY, width: width, height: height)
        let startFrame = NSRect(x: x, y: startY, width: width, height: height)

        let p = VergePanel(
            contentRect: startFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = false
        p.level = .popUpMenu
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.alphaValue = 0
        p.appearance = appearance
        p.collectionBehavior = [.moveToActiveSpace, .ignoresCycle]
        p.delegate = self
        p.contentView = rootView

        self.isClosing = false
        self.lastOpenedAt = CACurrentMediaTime()
        self.panel = p
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 1.0
            p.animator().setFrame(targetFrame, display: true)
        }

        // Dismiss on outside clicks (just like Control Center)
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self,
                  let panel = self.panel,
                  panel.isVisible,
                  (CACurrentMediaTime() - self.lastOpenedAt) > 0.18 else { return }
            let loc = NSEvent.mouseLocation
            if !panel.frame.contains(loc) && !buttonRectInScreen.contains(loc) {
                self.closePanel()
            }
        }
    }

    private func closePanel() {
        guard !isClosing, let p = panel else { return }
        isClosing = true

        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        p.delegate = nil
        BrinkSettings.shared.popoverIsOpen = false

        var endFrame = p.frame
        endFrame.origin.y += 6

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            p.animator().alphaValue = 0.0
            p.animator().setFrame(endFrame, display: true)
        }, completionHandler: { [weak self] in
            autoreleasepool {
                p.orderOut(nil)
                p.contentView = nil
            }
            if self?.panel === p {
                self?.panel = nil
            }
            self?.isClosing = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                malloc_zone_pressure_relief(nil, 0)
            }
        })
    }

    func windowDidResignKey(_ notification: Notification) {
        guard (CACurrentMediaTime() - lastOpenedAt) > 0.25 else { return }
        closePanel()
    }

    private func createMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let pad: CGFloat = 2.0
            let box = rect.insetBy(dx: pad, dy: pad + 1.0)
            let path = NSBezierPath(roundedRect: box, xRadius: 3.0, yRadius: 3.0)
            path.lineWidth = 1.5
            NSColor.labelColor.setStroke()
            path.stroke()

            let leftBar = NSBezierPath(roundedRect: NSRect(x: box.minX + 1.2, y: box.minY + 2.2, width: 1.7, height: box.height - 4.4), xRadius: 0.8, yRadius: 0.8)
            let rightBar = NSBezierPath(roundedRect: NSRect(x: box.maxX - 2.9, y: box.minY + 2.2, width: 1.7, height: box.height - 4.4), xRadius: 0.8, yRadius: 0.8)
            NSColor.labelColor.setFill()
            leftBar.fill()
            rightBar.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

@main
struct BrinkApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
