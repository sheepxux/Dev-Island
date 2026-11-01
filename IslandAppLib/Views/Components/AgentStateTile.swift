import IslandCore
import SwiftUI

/// Each row's leading mark. The tile fill says which group the Agent is in;
/// the vendor's brand mark says who it is (`AgentBrand`, monogram fallback).
/// A logo cannot show progress, so a busy row shows the system spinner.
struct AgentStateTile: View {
    let state: LocalAgentHookConnectionState?
    var isBusy = false
    var size: CGFloat = 28
    /// Task source whose brand mark identifies the row.
    var source: String? = nil

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * Palette.Window.Radius.tile / 28, style: .continuous)
                .fill(fill)
            if showsOutline {
                RoundedRectangle(cornerRadius: size * Palette.Window.Radius.tile / 28, style: .continuous)
                    .strokeBorder(Palette.Window.hairlineStrong, lineWidth: 0.75)
            }
            if let source, !isBusy {
                AgentLogoBadge(
                    source: source,
                    size: size * 0.8,
                    ink: dotColor,
                    badge: nil
                )
            } else if isBusy || state == nil {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(size / 32)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(dotColor)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var effectiveState: LocalAgentHookConnectionState? { isBusy ? nil : state }

    private var fill: Color {
        switch effectiveState {
        case .connected?: return Palette.Window.surface
        case .configured?, .updateRequired?: return Palette.Window.attention
        case .disconnected?, nil: return Palette.Window.canvasDeep
        }
    }

    private var showsOutline: Bool {
        switch effectiveState {
        case .configured?, .updateRequired?: return false
        case .connected?, .disconnected?, nil: return true
        }
    }

    /// Ink for the vendor mark and, while busy, the dots.
    private var dotColor: Color {
        switch effectiveState {
        case .connected?: return Palette.Window.ink
        case .configured?, .updateRequired?: return Palette.Window.onAttention
        case .disconnected?: return Palette.Window.textTertiary
        case nil: return Palette.Window.textSecondary
        }
    }

    private var symbol: String {
        switch effectiveState {
        case .connected?: return "checkmark"
        case .configured?, .updateRequired?: return "exclamationmark"
        case .disconnected?, nil: return "plus"
        }
    }
}
