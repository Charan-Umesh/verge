import ServiceManagement
import SwiftUI

struct BrinkSettingsView: View {
    @ObservedObject var settings = BrinkSettings.shared
    let onBack: () -> Void

    private var isDark: Bool { settings.appearance == .dark }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Text("Settings")
                    .font(.system(size: 13.5, weight: .semibold))

                Spacer()

                Text("v1.0.0")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().overlay(BrinkTheme.separator)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    section("Edges") {
                        toggleRow("Swap sides", subtitle: "Volume on left, brightness on right", isOn: $settings.swapSides)
                        rowDivider
                        pickerRow("Active area", selection: $settings.activeArea) {
                            ForEach(ActiveArea.allCases) { area in
                                Text(area.rawValue).tag(area)
                            }
                        }
                        rowDivider
                        toggleRow("Require Fn or ⌥", subtitle: "Prevents accidental resting-thumb slides", isOn: $settings.requireModifier)
                    }

                    section("While sliding") {
                        toggleRow("Hold pointer", subtitle: "Keep cursor still while sliding an edge", isOn: $settings.holdPointer)
                        rowDivider
                        toggleRow("Fine control", subtitle: "Hold ⇧⌥ for quarter steps", isOn: $settings.fineControl)
                        rowDivider
                        toggleRow("Precise sliding", subtitle: "Use quarter steps by default", isOn: $settings.preciseSliding)
                    }

                    section("Feedback & displays") {
                        toggleRow("Show percentage HUD", subtitle: "Use Verge's floating readout", isOn: $settings.showPercentageHUD)
                        rowDivider
                        toggleRow("External monitor DDC/CI", subtitle: "Adjust external display brightness", isOn: $settings.monitorBrightnessDDC)
                    }

                    section("Media strip") {
                        toggleRow("Slide to seek", subtitle: "Turn off to swipe for previous/next track", isOn: $settings.slideToSeek)
                        rowDivider
                        toggleRow("Reverse direction", subtitle: "Swipe left to go forward", isOn: $settings.reverseMediaDirection)
                        rowDivider
                        toggleRow("Double-tap to play/pause", subtitle: "Prevents accidental center taps", isOn: $settings.doubleTapPlayPause)
                    }

                    section("Window gestures") {
                        toggleRow("Top of a window", subtitle: "Two-finger swipe on titlebar", isOn: $settings.windowTopGestures)
                        rowDivider
                        toggleRow("Dock icons", subtitle: "Two-finger swipe on Dock apps", isOn: $settings.dockGestures)
                        rowDivider
                        toggleRow("Drag dividers", subtitle: "Resize side-by-side windows together", isOn: $settings.dragDividers)
                        rowDivider
                        toggleRow("Keyboard shortcuts", subtitle: "⌃⌥ arrows, U I J K, D F G, E T, C", isOn: $settings.keyboardShortcuts)
                    }

                    section("General") {
                        toggleRow("Magic Mouse mode", subtitle: "Slide along the mouse's sides", isOn: $settings.magicMouseMode)
                        rowDivider
                        segmentedRow("Appearance", selection: $settings.appearance)
                        rowDivider
                        toggleRow("Open at login", subtitle: nil, isOn: Binding(
                            get: { settings.openAtLogin },
                            set: { newValue in
                                settings.openAtLogin = newValue
                                updateLoginItem(enabled: newValue)
                            }
                        ))
                    }
                }
                .padding(14)
            }
            .frame(maxHeight: 380)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(BrinkTheme.cardFill(dark: isDark))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(BrinkTheme.cardBorder(dark: isDark), lineWidth: 0.75)
                    )
            )
        }
    }

    private var rowDivider: some View {
        Divider()
            .overlay(BrinkTheme.separator)
            .padding(.vertical, 4)
    }

    private func toggleRow(_ title: String, subtitle: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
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
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color.accentColor)
                .controlSize(.mini)
        }
        .padding(.vertical, 2)
    }

    private func pickerRow<T: Hashable, Content: View>(_ title: String, selection: Binding<T>, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
            Spacer()
            Picker("", selection: selection, content: content)
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 132)
        }
        .padding(.vertical, 2)
    }

    private func segmentedRow<T: CaseIterable & Identifiable & RawRepresentable & Hashable>(_ title: String, selection: Binding<T>) -> some View where T.RawValue == String {
        HStack {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
            Spacer()
            Picker("", selection: selection) {
                ForEach(Array(T.allCases)) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: 130)
        }
        .padding(.vertical, 2)
    }

    private func updateLoginItem(enabled: Bool) {
        if #available(macOS 13.0, *) {
            if enabled {
                try? SMAppService.mainApp.register()
            } else {
                try? SMAppService.mainApp.unregister()
            }
        }
    }
}
