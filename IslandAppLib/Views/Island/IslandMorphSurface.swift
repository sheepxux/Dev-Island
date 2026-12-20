import SwiftUI

/// The island's one surface between bar and panel, and what rides on it.
///
/// It is told where the island is, or is heading: `surface` is the bar's
/// outline in one mode and the panel's in the other, `progress` is 0 or 1.
/// Whatever animation changes the island's mode animates all of them
/// together, so the outline, the panel's content coming into focus and the
/// bar's words dissolving keep one clock (`IslandBloom`).
///
/// Given in-between values and no animation it draws one frame of that
/// morph. `IslandMorphFilmstripTests` looks at the island that way: the
/// running app cannot be watched from a test, and a curve that is only
/// checked as numbers says nothing about what is on screen.
struct IslandMorphSurface<Panel: View, Bar: View>: View {
    /// The outline now, or the one being animated towards.
    var surface: IslandOutline
    /// The bar's own outline, in either mode. The bar's words are laid out
    /// in it.
    var compact: IslandOutline
    /// 0 at the bar, 1 at the panel.
    var progress: CGFloat
    /// Whether the bar's words are in the tree. They leave and return
    /// through a transition on the animation that changes the mode.
    var showsBar: Bool
    /// Where the bar's words are in the morph when a single frame is drawn.
    /// The live island leaves this at 0 and lets the transition carry them.
    var barProgress: CGFloat = 0
    /// False under Reduce Motion: nothing changes size, content only fades.
    var moves = true
    /// A hidden panel keeps its layout but should not keep a blur filter.
    var panelBlurs = true
    var borderWidth: CGFloat = 0.5
    /// The flare of the top corners on a display without a notch, now or
    /// where the island is heading: wider on the panel than on the bar.
    var shoulderRadius: CGFloat = 0
    /// The bar's own flare, in either mode.
    var compactShoulderRadius: CGFloat = 0
    /// Glass under the open panel, or nil for the black island. The bar is
    /// black either way; the glass shows as the black thins out.
    var glass: IslandGlassStyle? = nil
    /// Whether the glass is drawn at all. Off while the island rests as the
    /// bar, where the black covers it whole. Its own switch, so turning it
    /// on or off never touches the black, which rides the morph's animation.
    var drawsGlass = true
    /// The light on the edge while the island is the bar: the waiting ring,
    /// or a state's flash. It fades as the panel opens.
    var edgeGlow: IslandEdgeGlow? = nil
    @ViewBuilder var panel: Panel
    @ViewBuilder var bar: Bar

    var body: some View {
        let outline = Self.silhouette(cornerRadius: surface.cornerRadius, shoulderRadius: shoulderRadius)
        // The graphite of the panel arrives with it; the bar stays the
        // absolute black that blends into a physical notch.
        let tone = Double(IslandBloom.ramp(progress, from: 0, to: 1))
        ZStack(alignment: .top) {
            // What the surface is made of has the surface's own size. Left
            // to the stack it has the size of the stack's largest child,
            // the panel's content, which is at its resting size through the
            // whole morph: the fade and the light on the edge then sat
            // where the open panel ends, and the surface grew as plain
            // black until its edge reached them.
            ZStack {
                if glass != nil, drawsGlass {
                    IslandGlassBackdrop(outline: outline, clear: glass?.fades == true)
                }
                if let glass, glass.fades {
                    // Black at the top, thinning towards the bottom edge.
                    // The black over it is what the morph fades.
                    IslandGlassFade(style: glass, height: surface.height)
                }
                outline.fill(Palette.notchBlack).opacity(glass?.solidBlackOpacity(tone: tone) ?? 1)
                if glass?.fades == true, drawsGlass {
                    IslandGlassEdgeLight(outline: outline).opacity(tone * IslandGlassStyle.edgeLightStrength)
                }
                if glass == nil {
                    outline.fill(Palette.islandTop).opacity(tone)
                }
                outline.stroke(Palette.islandBorder.opacity(tone), lineWidth: borderWidth)
            }
            .frame(width: surface.width, height: surface.height)

            panel
                .modifier(IslandPanelBloom(progress: progress, moves: moves, blurs: panelBlurs))
                .frame(maxHeight: .infinity, alignment: .top)
        }
        // Top-aligned: the panel's content is taller than the surface for
        // most of the morph, and a frame centres what overflows it. Centred,
        // the content sat as much as ninety points above the top edge and
        // slid down into place as the surface opened.
        .frame(width: surface.width, height: surface.height, alignment: .top)
        .clipShape(outline)
        // Outside the clip, so the halo reaches past the edge.
        .overlay {
            ZStack {
                if let edgeGlow {
                    IslandEdgeGlowRing(outline: outline, glow: edgeGlow)
                        .transition(.opacity)
                }
            }
            .opacity(1 - tone)
            .animation(IslandEdgeGlow.rise, value: edgeGlow?.colors)
            .animation(IslandEdgeGlow.rise, value: edgeGlow == nil)
        }
        // The panel's shadow, cast by a plain copy of the outline behind
        // the surface, so it is the surface's size on every frame and
        // arrives with the panel's tone. The bar casts none: it is part of
        // the menu bar. Not the window's system shadow: the window server
        // computes that once, from whatever shape the window has when
        // asked, and the shape changes on every frame of the morph.
        .background {
            let shadow = outline
                .fill(Palette.notchBlack)
                .shadow(
                    color: .black.opacity(Self.shadowOpacity * tone),
                    radius: Self.shadowRadius,
                    y: Self.shadowOffset
                )
            if glass == nil {
                shadow
            } else {
                // Only the shadow: a black copy left inside the outline
                // would be what the glass shows through.
                shadow.mask {
                    Rectangle()
                        .padding(-(Self.shadowRadius * 3 + Self.shadowOffset))
                        .overlay { outline.blendMode(.destinationOut) }
                        .compositingGroup()
                }
            }
        }
        .overlay(alignment: .top) {
            if showsBar {
                bar
                    .frame(width: compact.width, height: compact.height, alignment: .top)
                    .clipShape(Self.silhouette(cornerRadius: compact.cornerRadius,
                                               shoulderRadius: compactShoulderRadius))
                    .modifier(IslandBarBloom(progress: barProgress))
                    // Under Reduce Motion the mode changes without an
                    // animation, and so does this.
                    .transition(moves ? .islandBarBloom : .opacity)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The panel's shadow at rest. Its reach (radius plus offset) stays
    /// inside the room the window keeps around the largest panel
    /// (`NotchMetrics.shadowPadding`), overshoot included.
    static var shadowOpacity: Double { 0.42 }
    static var shadowRadius: CGFloat { 12 }
    static var shadowOffset: CGFloat { 5 }

    /// The shape used for the backdrop, the clip and hit-testing.
    static func silhouette(cornerRadius: CGFloat, shoulderRadius: CGFloat = 0) -> NotchPanelShape {
        NotchPanelShape(cornerRadius: cornerRadius, shoulderRadius: shoulderRadius)
    }
}

extension View {
    /// The compact island resizing around its words: a session appearing,
    /// a status line changing length, the strip growing out of the band.
    ///
    /// This only ever ADDS an animation, and only while the island is
    /// compact. It used to be `.animation(compact ? resize : nil, value:)`.
    /// A click clears the hover widening in the same update that opens the
    /// panel, so the value changed while the island was no longer compact,
    /// and that nil switched the whole bar ⇄ panel morph off: the panel did
    /// not grow, it appeared. `IslandMorphFilmstripTests` holds this.
    func islandCompactResize<Value: Equatable>(
        following value: Value,
        isCompact: Bool,
        moves: Bool
    ) -> some View {
        transaction(value: value) { transaction in
            guard isCompact else { return }
            transaction.animation = moves ? Motion.compactResize : nil
        }
    }
}

/// The glass the open panel is laid on. Always the dark variant: the
/// island's type is light whatever the Mac's appearance.
///
/// It is the system's own Liquid Glass. macOS draws its bending of what is
/// behind only in a window that holds the keyboard, which the island does
/// after a click into it; in any other window the same glass is frosted.
private struct IslandGlassBackdrop: View {
    let outline: NotchPanelShape
    /// Fading Glass uses the system's clear glass: the black over it is
    /// the dimming Apple asks for under light text.
    var clear = false
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        // Fading Glass is see-through, not frosted. Without the keyboard
        // the system would frost it, so the glass is left out and the
        // desktop comes through the window itself, sharp.
        let holdsKeyboard = controlActiveState == .key
        ZStack {
            if #available(macOS 26, *), !clear || holdsKeyboard {
                Color.clear
                    .glassEffect(clear ? .clear : .regular.tint(.black.opacity(IslandGlassStyle.tintOpacity)),
                                 in: outline)
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: holdsKeyboard)
    }
}

/// Fading Glass's black: solid from the top, thinning along the fade to
/// the bottom edge. The fade is measured in points from the bottom, so a
/// taller panel does not turn more of its rows to glass.
private struct IslandGlassFade: View {
    let style: IslandGlassStyle
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Palette.notchBlack
            LinearGradient(
                stops: style.fadeBlack.map {
                    Gradient.Stop(color: Palette.notchBlack.opacity($0.opacity), location: $0.position)
                },
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: style.fadeHeight(panelHeight: height))
        }
        .allowsHitTesting(false)
    }
}

/// The light a thick pane of glass catches on its edge: faint up the
/// sides, strongest along the bottom, none on the top edge, which meets
/// the menu bar. The surface's clip keeps only its inner half.
private struct IslandGlassEdgeLight: View {
    let outline: NotchPanelShape

    private static let warm = Color(red: 1, green: 0.97, blue: 0.90)

    var body: some View {
        ZStack {
            outline.stroke(Self.warm.opacity(0.5), lineWidth: 8)
                .blur(radius: 12)
                .mask(Self.falloff(side: 0.24, low: 0.5))
            outline.stroke(Self.warm, lineWidth: 2)
                .mask(Self.falloff(side: 0.08, low: 0.38))
        }
        .allowsHitTesting(false)
    }

    private static func falloff(side: Double, low: Double) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .white.opacity(side), location: 0.15),
                .init(color: .white.opacity(side), location: 0.45),
                .init(color: .white.opacity(low), location: 0.75),
                .init(color: .white, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// The island's silhouette: its size and how round its bottom corners are.
/// The top edge is flat, where it meets the menu bar or the notch.
struct IslandOutline: Equatable {
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat

    /// The outline `fraction` of the way from this one to `other`, the way
    /// an animation interpolates it. Past 1 it keeps going: that is the
    /// spring running beyond the panel's edge.
    func interpolated(to other: IslandOutline, fraction: CGFloat) -> IslandOutline {
        IslandOutline(
            width: width + (other.width - width) * fraction,
            height: height + (other.height - height) * fraction,
            cornerRadius: cornerRadius + (other.cornerRadius - cornerRadius) * fraction
        )
    }
}
