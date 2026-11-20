import SwiftUI

extension IslandLiveTint {
    /// The tones the wave passes through while the session works, read
    /// off the reference clip: a near-black warm shadow, a warm middle,
    /// and a cream core. Cool for reading, amber for making, mint for a
    /// command; none of them the orange that means waiting.
    var ramp: PixelSpriteRamp {
        switch self {
        case .thinking: return PixelSpriteRamp(shadow: Color(hex: 0x2A1A16), mid: Color(hex: 0xC08F6C), high: Color(hex: 0xFFCFA6))
        case .reading: return PixelSpriteRamp(shadow: Color(hex: 0x14223A), mid: Color(hex: 0x7398CC), high: Color(hex: 0x9CD0FF))
        case .making: return PixelSpriteRamp(shadow: Color(hex: 0x2E1D08), mid: Color(hex: 0xC9934B), high: Color(hex: 0xFFC978))
        case .running: return PixelSpriteRamp(shadow: Color(hex: 0x0F2A1C), mid: Color(hex: 0x5FB58A), high: Color(hex: 0xA2F0C6))
        }
    }
}

extension BarState {
    /// Tones for the states that are not work: the island's urgency hues,
    /// each from its own near-black shadow to its own light core.
    var spriteRamp: PixelSpriteRamp {
        switch self {
        case .waiting: return PixelSpriteRamp(shadow: Color(hex: 0x3A1E05), mid: Palette.stateWaiting, high: Color(hex: 0xFFD79A))
        case .completed: return PixelSpriteRamp(shadow: Color(hex: 0x0E2E18), mid: Palette.stateCompleted, high: Color(hex: 0xB9F5C9))
        case .failed: return PixelSpriteRamp(shadow: Color(hex: 0x3A1010), mid: Palette.stateFailed, high: Color(hex: 0xFFB8B2))
        case .idle, .running: return PixelSpriteRamp(shadow: Color(hex: 0x2C2C2E), mid: Color(hex: 0x8E8E93), high: Color(hex: 0xE5E5EA))
        }
    }
}

/// The mark that keeps time beside a live line: a pixel sprite that works
/// in stepped frames while the session works, pulses while it waits, and
/// rests on its signature once it is done.
struct IslandLiveMark: View {
    let state: BarState
    var tint: IslandLiveTint = .thinking
    /// Continuous loops run only while the compact silhouette is at rest.
    var isLive: Bool = true
    var size: CGFloat = NotchMetrics.liveMarkSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A change of hue cross-fades: both marks share the wall-clock
        // phase, so only the colour blends while the wave keeps moving.
        ZStack {
            PixelSpriteMark(
                state: state,
                tint: tint,
                ramp: state == .running ? tint.ramp : state.spriteRamp,
                size: size,
                isAnimated: isLive && !reduceMotion
            )
            .id(hueKey)
            .transition(.opacity)
        }
        .animation(Motion.liveHueShift, value: hueKey)
    }

    private var hueKey: String { state == .running ? "work-\(tint)" : "state-\(state)" }
}
