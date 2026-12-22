import SwiftUI

/// Genuine Apple SF Symbols with smooth native level transitions:
/// - Volume: `speaker.wave.3.fill` with continuous `variableValue` (sound arcs fade in/out)
/// - Brightness: `sun.min.fill` / `sun.max.fill` with smooth replace transition + subtle scale
/// - Key light: `light.min` / `light.max` with smooth replace transition + opacity
/// - Other icons: native SF Symbol with smooth replace transition
struct AnimatedLevelIcon: View {
    let iconName: String
    let value: Double?
    var size: CGFloat = 16

    private var clampedValue: Double {
        max(0, min(1, value ?? 1))
    }

    var body: some View {
        Group {
            if iconName.hasPrefix("sun.") {
                SunLevelIcon(level: clampedValue, size: size)
            } else if iconName == "light.max" || iconName == "light.min" {
                KeyLightLevelIcon(level: clampedValue, size: size)
            } else if iconName.hasPrefix("speaker."), iconName != "speaker.slash.fill", clampedValue > 0.001 {
                SpeakerLevelIcon(level: clampedValue, size: size)
            } else {
                if #available(macOS 14.0, *) {
                    Image(systemName: iconName)
                        .font(.system(size: size, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace.downUp))
                        .animation(.smooth(duration: 0.2), value: iconName)
                } else {
                    Image(systemName: iconName)
                        .font(.system(size: size, weight: .semibold))
                }
            }
        }
        .frame(width: size * 1.35, height: size * 1.35)
    }
}

/// Official Apple SF Symbol sun (`sun.min.fill` ↔ `sun.max.fill`) with smooth scaling/ray transition.
struct SunLevelIcon: View {
    let level: Double
    var size: CGFloat = 16

    var body: some View {
        let clamped = max(0, min(1, level))
        let name = clamped < 0.45 ? "sun.min.fill" : "sun.max.fill"
        let scale: CGFloat = 0.86 + 0.16 * CGFloat(clamped)

        Group {
            if #available(macOS 14.0, *) {
                Image(systemName: name, variableValue: clamped)
                    .font(.system(size: size, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .scaleEffect(scale)
                    .animation(.interactiveSpring(response: 0.2, dampingFraction: 0.82), value: clamped)
            } else {
                Image(systemName: name)
                    .font(.system(size: size, weight: .medium))
                    .scaleEffect(scale)
                    .animation(.easeOut(duration: 0.16), value: clamped)
            }
        }
    }
}

/// Official Apple SF Symbol keyboard backlight (`light.min` ↔ `light.max`) with smooth transition.
struct KeyLightLevelIcon: View {
    let level: Double
    var size: CGFloat = 16

    var body: some View {
        let clamped = max(0, min(1, level))
        let name = clamped < 0.45 ? "light.min" : "light.max"
        let scale: CGFloat = 0.90 + 0.12 * CGFloat(clamped)

        Group {
            if #available(macOS 14.0, *) {
                Image(systemName: name, variableValue: clamped)
                    .font(.system(size: size, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .scaleEffect(scale)
                    .opacity(0.45 + 0.55 * clamped)
                    .animation(.interactiveSpring(response: 0.2, dampingFraction: 0.82), value: clamped)
            } else {
                Image(systemName: name)
                    .font(.system(size: size, weight: .medium))
                    .scaleEffect(scale)
                    .opacity(0.45 + 0.55 * clamped)
                    .animation(.easeOut(duration: 0.16), value: clamped)
            }
        }
    }
}

/// Official Apple SF Symbol speaker (`speaker.wave.3.fill`) with continuous variableValue wave arcs.
struct SpeakerLevelIcon: View {
    let level: Double
    var size: CGFloat = 16

    var body: some View {
        let clamped = max(0, min(1, level))
        Image(systemName: "speaker.wave.3.fill", variableValue: clamped)
            .font(.system(size: size, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .animation(.easeOut(duration: 0.14), value: clamped)
    }
}
