import SwiftUI

// MARK: - Native macOS System Settings Tokens

enum BrinkTheme {
    static func cardFill(dark: Bool) -> Color {
        dark ? Color.white.opacity(0.055) : Color.white.opacity(0.55)
    }

    static func cardBorder(dark: Bool) -> Color {
        dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    static func subtleTrack(dark: Bool) -> Color {
        dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    static var separator: Color {
        Color(nsColor: .separatorColor).opacity(0.55)
    }
}

// MARK: - Root Popover

struct BrinkPopoverView: View {
    @ObservedObject var settings = BrinkSettings.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showSettings = false
    @State private var editingCorners = false

    private var isDark: Bool { settings.appearance == .dark }

    private var needsAccessibility: Bool {
        settings.holdPointer || settings.windowTopGestures || settings.dockGestures || settings.dragDividers || settings.keyboardShortcuts
    }

    var body: some View {
        ZStack {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            }

            if showSettings {
                BrinkSettingsView(onBack: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSettings = false
                    }
                })
                .transition(.opacity)
            } else {
                mainView
                    .transition(.opacity)
            }
        }
        .frame(width: 316)
        .environment(\.colorScheme, settings.appearance.colorScheme)
        .onAppear {
            SystemControls.shared.refreshAccessibility(prompt: false)
            SystemControls.shared.refreshAudioState()
            SystemControls.shared.refreshBrightnessState()
            SystemControls.shared.refreshKeyboardLightState()
        }
    }

    // MARK: - Main View (System Settings style)

    private var mainView: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "rectangle.and.hand.point.up.left")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Text("Verge")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer()

                Toggle(isOn: Binding(
                    get: { !settings.isPaused },
                    set: { settings.isPaused = !$0 }
                )) {
                    Text(settings.isPaused ? "Paused" : "Active")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .tint(Color.accentColor)
                .controlSize(.mini)
            }
            .padding(.horizontal, 2)

            if !settings.isPaused && !settings.isAccessibilityGranted && needsAccessibility {
                accessibilityRow
            }

            // Minimal macOS Trackpad diagram
            trackpadDiagramCard

            // Grouped System Settings–style controls
            settingsGroup {
                nativeRow(
                    title: "Haptics",
                    subtitle: nil
                ) {
                    Picker("", selection: $settings.haptics) {
                        ForEach(HapticLevel.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 96)
                }

                rowDivider

                nativeRow(
                    title: "Media strip",
                    subtitle: "Bottom edge"
                ) {
                    Toggle("", isOn: $settings.mediaStripEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(Color.accentColor)
                        .controlSize(.mini)
                }

                rowDivider

                nativeRow(
                    title: "Keyboard light",
                    subtitle: "Top edge"
                ) {
                    Toggle("", isOn: $settings.keyLightEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(Color.accentColor)
                        .controlSize(.mini)
                }

                rowDivider

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        editingCorners.toggle()
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Corner double-tap")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.primary)
                            Text(settings.cornerSummary)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: editingCorners ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 5)
            }

            // Sliders group
            settingsGroup {
                VStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Sensitivity")
                                .font(.system(size: 12.5))
                            Spacer()
                            Text(formatSensitivity(settings.sensitivity))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.sensitivity, in: 0.5...3.0, step: 0.25)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                    }

                    Divider().overlay(BrinkTheme.separator)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Edge width")
                                .font(.system(size: 12.5))
                            Spacer()
                            Text("\(Int(round(settings.edgeWidthPercent)))%")
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.edgeWidthPercent, in: 3...15, step: 1)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }

            // Footer
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSettings = true
                    }
                } label: {
                    Label("Settings…", systemImage: "gearshape")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Menu {
                    Button(settings.isPaused ? "Resume Verge" : "Pause Verge") {
                        settings.isPaused.toggle()
                    }
                    Divider()
                    Button("Quit Verge") {
                        NSApp.terminate(nil)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.top, 2)
        }
        .padding(14)
    }

    // MARK: - Accessibility Notice

    private var accessibilityRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 1) {
                Text("Accessibility Required")
                    .font(.system(size: 12, weight: .medium))
                Text("Allows pointer hold and system keys.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Allow…") {
                SystemControls.shared.refreshAccessibility(prompt: true)
                SystemControls.shared.openAccessibilitySettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(BrinkTheme.cardFill(dark: isDark))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(BrinkTheme.cardBorder(dark: isDark), lineWidth: 0.75))
        )
    }

    // MARK: - Minimal Native Trackpad Diagram

    private var trackpadDiagramCard: some View {
        ZStack {
            if editingCorners {
                cornerEditorGrid
            } else {
                HStack(spacing: 10) {
                    let leftIsVolume = settings.swapSides

                    EdgeLevelBar(
                        value: leftIsVolume ? settings.liveVolume : settings.liveBrightness,
                        icon: leftIsVolume
                            ? (settings.isMuted || settings.liveVolume <= 0.001 ? "speaker.slash.fill" : (settings.liveVolume < 0.35 ? "speaker.wave.1.fill" : (settings.liveVolume < 0.7 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")))
                            : (settings.liveBrightness < 0.45 ? "sun.min.fill" : "sun.max.fill"),
                        isActive: settings.liveIndicator.edge == .left,
                        fingerNormalizedY: settings.liveIndicator.edge == .left ? settings.liveIndicator.normalizedY : nil,
                        isMuted: leftIsVolume && settings.isMuted,
                        isDark: isDark
                    )

                    VStack(spacing: 6) {
                        HStack(spacing: 5) {
                            KeyLightLevelIcon(level: settings.keyLightEnabled ? settings.liveKeyboardLight : 0, size: 11.5)
                            Text("Key light")
                                .font(.system(size: 11))
                        }
                        .foregroundStyle(
                            settings.liveIndicator.edge == .top
                                ? AnyShapeStyle(Color.accentColor)
                                : (settings.keyLightEnabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
                        )

                        Spacer()

                        if settings.liveIndicator.edge != .none {
                            Text(settings.liveIndicator.label)
                                .font(.system(size: 26, weight: .regular).monospacedDigit())
                                .foregroundStyle(.primary)
                        } else {
                            HStack(spacing: 18) {
                                levelReadout(
                                    label: leftIsVolume ? "Volume" : "Brightness",
                                    value: leftIsVolume ? settings.liveVolume : settings.liveBrightness
                                )
                                levelReadout(
                                    label: leftIsVolume ? "Brightness" : "Volume",
                                    value: leftIsVolume ? settings.liveBrightness : settings.liveVolume
                                )
                            }
                        }

                        Spacer()

                        HStack(spacing: 16) {
                            Button { SystemControls.shared.previousTrack() } label: {
                                Image(systemName: "backward.fill").font(.system(size: 10.5))
                            }.buttonStyle(.plain)
                            Button { SystemControls.shared.playPause() } label: {
                                Image(systemName: "playpause.fill").font(.system(size: 11))
                            }.buttonStyle(.plain)
                            Button { SystemControls.shared.nextTrack() } label: {
                                Image(systemName: "forward.fill").font(.system(size: 10.5))
                            }.buttonStyle(.plain)
                        }
                        .foregroundStyle(
                            settings.liveIndicator.edge == .bottom
                                ? AnyShapeStyle(Color.accentColor)
                                : (settings.mediaStripEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                        )
                    }
                    .frame(maxWidth: .infinity)

                    EdgeLevelBar(
                        value: leftIsVolume ? settings.liveBrightness : settings.liveVolume,
                        icon: leftIsVolume
                            ? (settings.liveBrightness < 0.45 ? "sun.min.fill" : "sun.max.fill")
                            : (settings.isMuted || settings.liveVolume <= 0.001 ? "speaker.slash.fill" : (settings.liveVolume < 0.35 ? "speaker.wave.1.fill" : (settings.liveVolume < 0.7 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))),
                        isActive: settings.liveIndicator.edge == .right,
                        fingerNormalizedY: settings.liveIndicator.edge == .right ? settings.liveIndicator.normalizedY : nil,
                        isMuted: !leftIsVolume && settings.isMuted,
                        isDark: isDark
                    )
                }
                .padding(10)
            }
        }
        .frame(height: 126)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(BrinkTheme.cardFill(dark: isDark))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(BrinkTheme.cardBorder(dark: isDark), lineWidth: 0.75)
                )
        )
    }

    private func levelReadout(label: String, value: Double) -> some View {
        let pct = Int(round(max(0, min(1, value)) * 100))
        return VStack(spacing: 1) {
            if #available(macOS 14.0, *) {
                Text("\(pct)%")
                    .font(.system(size: 16, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText(value: Double(pct)))
                    .animation(.smooth(duration: 0.16), value: pct)
            } else {
                Text("\(pct)%")
                    .font(.system(size: 16, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private var cornerEditorGrid: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                cornerPicker(.topLeft)
                cornerPicker(.topRight)
            }
            HStack(spacing: 8) {
                cornerPicker(.bottomLeft)
                cornerPicker(.bottomRight)
            }
        }
        .padding(10)
    }

    private func cornerPicker(_ position: CornerPosition) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(position.rawValue)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Picker("", selection: Binding(
                get: { settings.action(for: position) },
                set: { settings.setAction($0, for: position) }
            )) {
                ForEach(CornerAction.allCases) { act in
                    Text(act.rawValue).tag(act)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Helpers

    private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(reduceTransparency ? Color(nsColor: .controlBackgroundColor) : BrinkTheme.cardFill(dark: isDark))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            contrast == .increased ? Color.primary.opacity(0.28) : BrinkTheme.cardBorder(dark: isDark),
                            lineWidth: contrast == .increased ? 1.0 : 0.75
                        )
                )
        )
    }

    private var rowDivider: some View {
        Divider()
            .overlay(BrinkTheme.separator)
            .padding(.vertical, 3)
    }

    private func nativeRow<Accessory: View>(title: String, subtitle: String?, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                if let sub = subtitle {
                    Text(sub)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            accessory()
        }
        .padding(.vertical, 3)
    }

    private func formatSensitivity(_ val: Double) -> String {
        val == floor(val) ? "\(Int(val))×" : String(format: "%.2g×", val)
    }
}

// MARK: - Minimal Edge Level Indicator

private struct EdgeLevelBar: View {
    let value: Double
    let icon: String
    let isActive: Bool
    let fingerNormalizedY: Double?
    let isMuted: Bool
    let isDark: Bool

    var body: some View {
        let clamped = max(0, min(1, value))
        VStack(spacing: 5) {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(BrinkTheme.subtleTrack(dark: isDark))

                    Capsule()
                        .fill(isMuted ? Color.secondary.opacity(0.45) : (isActive ? Color.accentColor : Color.primary.opacity(isDark ? 0.65 : 0.45)))
                        .frame(height: clamped <= 0.001 ? 0 : max(6, geo.size.height * CGFloat(clamped)))
                        .animation(.easeOut(duration: 0.08), value: clamped)

                    if let fy = fingerNormalizedY {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 11, height: 11)
                            .shadow(color: Color.black.opacity(0.32), radius: 2, y: 0.5)
                            .position(
                                x: geo.size.width / 2,
                                y: geo.size.height * CGFloat(1.0 - max(0.08, min(0.92, fy)))
                            )
                            .transition(.opacity.combined(with: .scale(scale: 0.7)))
                    }
                }
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isActive ? Color.accentColor.opacity(0.75) : BrinkTheme.cardBorder(dark: isDark),
                            lineWidth: isActive ? 1.0 : 0.6
                        )
                )
            }
            .frame(width: 16)

            AnimatedLevelIcon(
                iconName: icon,
                value: isMuted ? 0 : clamped,
                size: 12
            )
            .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
        }
        .frame(width: 24)
    }
}
