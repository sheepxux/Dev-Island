import SwiftUI

extension BarState {
    /// The sprite's tones for each state: the island's state hue, from its
    /// own near-black shadow to its own light core. Running is one blue
    /// whatever the tool, so the hue says the state and only the motion
    /// tells thought from a tool call; orange is left to waiting alone.
    var spriteRamp: PixelSpriteRamp {
        switch self {
        case .running: return PixelSpriteRamp(shadow: Color(hex: 0x0A1A33), mid: Palette.stateRunning, high: Color(hex: 0x9ACBFF))
        case .waiting: return PixelSpriteRamp(shadow: Color(hex: 0x3A1E05), mid: Palette.stateWaiting, high: Color(hex: 0xFFD79A))
        // The finished mark (a disc) rests on the ramp's top tone. That used to be a
        // near-white mint (#B9F5C9), which read as pale next to the green of
        // the text and the dot; it is the green's own light step now, as
        // Vibe Island's sprite is drawn in its green and not in white.
        case .completed: return PixelSpriteRamp(shadow: Color(hex: 0x0B2E1A), mid: Palette.stateCompleted,
                                                high: Color(hex: IslandTone.completedLight))
        case .failed: return PixelSpriteRamp(shadow: Color(hex: 0x3A1010), mid: Palette.stateFailed, high: Color(hex: 0xFFB8B2))
        case .idle: return PixelSpriteRamp(shadow: Color(hex: 0x2C2C2E), mid: Color(hex: 0x8E8E93), high: Color(hex: 0xE5E5EA))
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
    /// The session is compacting its context: the same mark, in purple.
    var isCompacting: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A change of state, or between thought and a tool call, cross-fades:
        // both marks share the wall-clock phase, so the hue or the wave
        // blends while the light keeps moving.
        ZStack {
            PixelSpriteMark(
                state: state,
                tint: tint,
                ramp: ramp,
                size: size,
                isAnimated: isLive && !reduceMotion
            )
            .id(markKey)
            .transition(.opacity)
        }
        .animation(Motion.liveHueShift, value: markKey)
    }

    /// The state's tones whatever the work: running is one blue for
    /// thought and every tool alike.
    var ramp: PixelSpriteRamp { isCompacting ? Self.compactingRamp : state.spriteRamp }

    /// Around Apple's dark-mode purple; the card's text uses the lighter,
    /// accessible one (`Palette.stateCompacting`).
    static let compactingRamp = PixelSpriteRamp(shadow: Color(hex: 0x24103A), mid: Color(hex: 0xBF5AF2),
                                                high: Color(hex: 0xE5B8FF))

    /// Only the flow differs between kinds of work (thought, or any tool),
    /// so a switch between two tools of the same flow keeps the same mark.
    var markKey: String {
        if isCompacting { return "compacting-\(state)" }
        // Thought and every tool move alike, so work is one mark.
        return "state-\(state)"
    }
}
