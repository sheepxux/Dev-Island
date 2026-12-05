import AppKit
import SwiftUI

/// Product-wide motion tokens — the single source of truth for how the
/// island moves. Anything that animates names a token here instead of
/// inlining its own curve, so "the bar and the panel feel like one object"
/// keeps holding as the UI grows.
///
/// Keep spatial changes on the `smooth` / `snappy` family so velocity is
/// continuous when several pieces move together. Opacity changes are kept
/// shorter: the island should feel responsive first, expressive second.
enum Motion {

    // MARK: - One-shot curves

    /// The bar growing into the panel. The island is one elastic object:
    /// the surface, the panel's content and the bar's words all ride this
    /// one spring (`IslandBloom`), so nothing can arrive ahead of or
    /// behind the surface.
    ///
    /// Response 0.5, bounce 0.25: the tempo the well-regarded open-source
    /// notch apps keep (0.4 to 0.5 s, bounce 0.2 to 0.3). Half the way in
    /// about 117 ms, nine tenths in about 223 ms, at full size at 291 ms.
    /// It then runs 2.8% of the distance past its edge (ten points at the
    /// bottom of the tallest panel, three and a half at each side), turns
    /// at about 378 ms and comes back to rest. That return is the
    /// elasticity. 0.6 s was tried first and was slower than any of them.
    /// The top edge is held by the root's stack, so only the sides and
    /// bottom move.
    static let islandMorphResponse: TimeInterval = 0.5
    static let islandMorphBounce: Double = 0.25
    static let islandMorphSpring = Spring(duration: islandMorphResponse, bounce: islandMorphBounce)
    /// A change of direction part way (open, then closed before it has
    /// opened) blends from one spring to the other over this long instead
    /// of switching.
    static let islandMorphBlend: TimeInterval = 0.125
    static let islandMorph = Animation.spring(islandMorphSpring, blendDuration: islandMorphBlend)
    /// When the expand is at rest: within a third of a percent of its final
    /// size, about a point on the tallest panel. Loops and clocks wait for
    /// this (`IslandPanelActivityTiming`).
    static let islandMorphDuration: TimeInterval = 0.6
    /// When the panel takes clicks: at the far end of its overshoot, with
    /// its content sharp and every control within a point or two of where
    /// it rests. Not sooner, at the moment it first reaches full size: the
    /// change re-evaluates the panel, and a late frame there lands while
    /// the surface is moving fastest. At the turn the surface is still.
    static let islandMorphInteractiveDelay: TimeInterval = 0.38
    /// The panel shrinking back into the bar, along the path it came by
    /// (contract v7.2.111). It leaves as fast as it always did and then
    /// takes its time over the last few points: half the way in about
    /// 110 ms, nine tenths in about 265 ms, and at rest a little after
    /// half a second.
    ///
    /// That is the tempo measured on Vibe Island 1.0.57 (2026-12-02, one
    /// recording at about 48 frames a second): half the way at about
    /// 107 ms, then 80, 90, 95 and 98 % at 96, 163, 226 and 292 ms after
    /// that. Until v7.2.110 this was a critically damped spring of the same
    /// 0.4 s, which got there 14, 22, 29 and 16 ms sooner (measured on the
    /// real screen the same way, 2026-12-05).
    ///
    /// The tail comes from damping the spring slightly past critical, a
    /// bounce below zero. It can therefore never run past the bar, which
    /// would pull it narrower than the notch.
    static let islandCollapseResponse: TimeInterval = 0.4
    static let islandCollapseBounce: Double = -0.05
    static let islandCollapseSpring = Spring(duration: islandCollapseResponse, bounce: islandCollapseBounce)
    static let islandCollapse = Animation.spring(islandCollapseSpring, blendDuration: islandMorphBlend)
    /// When the collapse is at rest: within a third of a percent of the
    /// bar, the same measure as `islandMorphDuration`. The panel is let go
    /// then, and not before: until here the surface is still closing.
    static let islandCollapseDuration: TimeInterval = 0.57
    /// When the bar answers to the pointer again. Not held back until the
    /// tail is over, as the panel is not held back until its spring has
    /// stopped: the surface is within a fortieth of the way by now, a few
    /// points from where the bar rests.
    static let islandCollapseInteractiveDelay: TimeInterval = 0.4

    /// The morph for a transition toward `expanded`.
    static func islandMorph(expanding: Bool) -> Animation {
        expanding ? islandMorph : islandCollapse
    }

    /// When the surface is at rest after a change of mode.
    static func islandMorphDuration(expanding: Bool) -> TimeInterval {
        expanding ? islandMorphDuration : islandCollapseDuration
    }

    /// How long after a mode change the island answers to the pointer in
    /// its new mode: the panel's controls at the turn of its overshoot, the
    /// bar once the surface is nearly its size again.
    static func islandMorphInteractiveDelay(expanding: Bool) -> TimeInterval {
        expanding ? islandMorphInteractiveDelay : islandCollapseInteractiveDelay
    }
    /// The collapsed bar growing out of the notch when a session appears and
    /// returning to it when the last one ends. A Dynamic Island resize: a
    /// little energy, settled well inside half a second.
    /// A second live session's circle splitting off the bar rides the same
    /// curve.
    static let compactResize = Animation.spring(response: 0.42, dampingFraction: 0.82)
    /// One status symbol replacing another in the compact bar, the system
    /// `.replace` feel: the new symbol springs in as the old one shrinks out.
    static let symbolSwap = Animation.spring(response: 0.34, dampingFraction: 0.68)
    /// Small hover and press geometry changes can carry a hint of energy.
    static let hover = Animation.smooth(duration: 0.16, extraBounce: 0)
    /// Content enters after its containing surface has begun to settle.
    static let contentReveal = Animation.easeOut(duration: 0.18)
    /// Progressive questions replace semantically different pages. Animate
    /// only the new page's opacity after an animation-free state swap so old
    /// and new labels never crossfade through each other.
    static let questionPageReveal = Animation.easeOut(duration: 0.14)
    /// Task-list and empty-state height changes.
    static let layoutDuration: TimeInterval = 0.24
    static let layout = Animation.smooth(duration: layoutDuration, extraBounce: 0)
    /// Welcome Tour page choreography. The travel is intentionally short:
    /// the fixed instrument should feel as though its content is refocusing,
    /// not as though an entire web carousel is sliding through the window.
    static let tourStepDuration: TimeInterval = 0.24
    static let tourStep = Animation.smooth(duration: tourStepDuration, extraBounce: 0)
    /// Outgoing Welcome card lines. Exits are shorter than entrances, and
    /// they fade in place: no offset on the way out.
    static let tourExit = Animation.easeIn(duration: 0.12)
    /// The Welcome plate leaving into the menu-bar band when a step has no
    /// target; shorter than the `tourStep` it reverses, as `islandCollapse`
    /// is to `islandMorph`.
    static let tourRetract = Animation.smooth(duration: 0.18, extraBounce: 0)
    /// The Welcome stem being drawn from the plate toward the card.
    static let guideDraw = Animation.easeOut(duration: 0.22)
    /// Lines of a Welcome coaching card follow the card in, one after the
    /// other, so the eye lands on the title first.
    static let stagedReveal = Animation.easeOut(duration: 0.22)
    static let stagedRevealStep: TimeInterval = 0.06
    /// Press acknowledgement. Short enough to feel immediate, long enough
    /// that the 0.96 press scale reads as a press rather than a jump.
    static let press = Animation.easeOut(duration: 0.12)
    /// Color cross-fade between states.
    static let colorTransitionDuration: TimeInterval = 0.18
    static let colorTransition = Animation.easeInOut(duration: colorTransitionDuration)
    /// Row background following the cursor. Shorter than `colorTransition`
    /// on purpose: skimming down a list shouldn't leave a trail of rows
    /// fading out behind the pointer.
    static let hoverHighlight = Animation.easeOut(duration: 0.10)

    // MARK: - Loop periods

    // The running / waiting loops are compositor-owned opacity keyframes.
    // These periods are also used by the pure `StatusPhase` helper so new
    // layers join a shared wall-clock phase rather than visibly restarting.

    static let runningOrbitPeriod: TimeInterval = 1.8
    static let waitingBreathPeriod: TimeInterval = 1.4
    /// The live strip's mark shimmers on a slower clock than the orbit: it
    /// sits beside reading text, so it should feel alive, not urgent.
    static let liveTwinklePeriod: TimeInterval = 2.6
    /// One status line replacing another in the live strip: the new line
    /// sharpens in as the old one blurs out, with the island resizing
    /// around them on `compactResize`.
    static let liveLineSwap = Animation.easeInOut(duration: 0.22)
    /// The live mark changing state (its hue) or between thought and a tool
    /// call (its wave): the reference blends over about a second, never
    /// cuts.
    static let liveHueShift = Animation.easeInOut(duration: 0.9)
    /// Welcome guidance: one light pulse travels the stem from the plate to
    /// the card on `runningOrbitPeriod`, sharing the island's orbit clock
    /// through `StatusPhase.cyclePhase`, so the mark and the island's dots
    /// breathe to one wall-clock phase. It rests hidden for this fraction
    /// of each period so it reads as a signal arriving, not a conveyor belt.
    /// Rests at the card under Reduce Motion.
    static let guideTravelDwell: Double = 0.25
    /// Welcome loops wait until the plate and card have settled: the step
    /// curve plus the same margin `IslandPanelActivityTiming.liveEffectsDelay`
    /// leaves after the island's morph.
    static let guideLoopDelay: TimeInterval = tourStepDuration + 0.04

    // MARK: - Accessibility

    /// Accessibility helper for one-shot opacity and color transitions.
    /// Geometry-changing call sites must use `allowsSpatialFeedback` instead:
    /// a shorter curve still moves width, offset and scale through space.
    static func respectingReducedMotion(
        _ reduceMotion: Bool,
        preferred: Animation,
        fallbackDuration: Double = 0.14
    ) -> Animation {
        reduceMotion ? .easeOut(duration: fallbackDuration) : preferred
    }

    /// Whether a geometry-changing affordance may move at all. A short
    /// fallback curve is appropriate for opacity, but applying that same
    /// curve to width, offset or scale still creates spatial motion. Keep
    /// this decision explicit at geometry call sites.
    static func allowsSpatialFeedback(_ reduceMotion: Bool) -> Bool {
        !reduceMotion
    }

    /// System-wide "Reduce motion", readable outside a SwiftUI view.
    /// `IslandCoordinator` drives the bar ⇄ panel morph from AppKit-side
    /// code where `@Environment(\.accessibilityReduceMotion)` isn't
    /// reachable, and both paths must agree or the silhouette and its
    /// contents would animate on different curves.
    static var systemPrefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// Stages expensive panel activity outside the silhouette's critical morph.
/// The panel's content rides the surface from the first frame
/// (`IslandBloom`), but compositor loops and the row/header-local second
/// clocks wait until the geometry has come to rest. A 20-session Running
/// panel can otherwise add 189 opacity keyframe animations (header + 20
/// rows, nine dots each) near the first morph frames.
enum IslandPanelActivityTiming {
    static let liveEffectsDelay: TimeInterval = Motion.islandMorphDuration + 0.04

    static func liveEffectsDelay(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : liveEffectsDelay
    }
}

/// How the island's content rides its surface between bar and panel.
///
/// Everything is a function of one number, the morph's progress: 0 is the
/// bar, 1 is the panel, and the spring carries it a little past 1 before it
/// settles. The surface's size, the panel's content and the bar's words all
/// read that number on the same frame, on the one animation that changes
/// the mode, so nothing can arrive ahead of or behind the surface.
///
/// The content does not change size. It was tried: drawn at the surface's
/// own scale it looked right in a still frame, but a scale that changes
/// every frame makes SwiftUI rebuild the whole panel's display list every
/// frame. Sampled on a 160 Hz display with twenty sessions, that doubled
/// the main thread's work during the morph (about 50% of its time against
/// 26%), and a frame there has 6 ms. The content stays where it rests,
/// pinned to the surface's top edge, and comes into focus as the surface
/// opens over it.
enum IslandBloom {
    /// The bar's words are gone by here, in about the first hundred
    /// milliseconds, while the surface is moving fastest and nothing else
    /// is being drawn on it.
    static let barGoneAt: CGFloat = 0.3
    static let barBlur: CGFloat = 6
    /// The panel's content starts to appear where the bar's words end, so
    /// the two are never read through each other. Before that the surface
    /// is too narrow for it anyway: the content sits at its resting place
    /// and a surface this far open would cut it off at both sides.
    static let panelFadeStart: CGFloat = barGoneAt
    /// And is fully there by here, while the surface is still opening. By
    /// now the surface's sides are inside the content's own margins, so
    /// nothing that can be seen is clipped by them.
    static let panelFadeEnd: CGFloat = 0.85
    /// Its blur is gone by here: the text is sharp before the surface
    /// reaches its edge.
    static let panelSharpAt: CGFloat = 0.92
    static let panelBlur: CGFloat = 10

    static func panelOpacity(progress: CGFloat) -> Double {
        Double(ramp(progress, from: panelFadeStart, to: panelFadeEnd))
    }

    static func panelBlur(progress: CGFloat) -> CGFloat {
        panelBlur * (1 - ramp(progress, from: panelFadeStart, to: panelSharpAt))
    }

    static func barOpacity(progress: CGFloat) -> Double {
        Double(1 - ramp(progress, from: 0, to: barGoneAt))
    }

    static func barBlur(progress: CGFloat) -> CGFloat {
        barBlur * ramp(progress, from: 0, to: barGoneAt)
    }

    /// 0 below `from`, 1 above `to`, a straight line between.
    static func ramp(_ value: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat {
        guard to > from else { return value >= to ? 1 : 0 }
        return min(max((value - from) / (to - from), 0), 1)
    }
}

/// The panel's content on the morphing surface. `progress` is animated by
/// whatever animates the surface, so the two cannot drift apart.
///
/// Under Reduce Motion pass `moves: false`: no blur, and the fade follows
/// `progress` directly.
struct IslandPanelBloom: ViewModifier, Animatable {
    var progress: CGFloat
    var moves = true
    /// Whether the blur is applied at all. A hidden panel keeps its layout
    /// in the tree; it should not keep a filter with it.
    var blurs = true

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            // One layer for the whole panel, then one fade and one blur on
            // it. Without this each is handed down to every leaf: eight
            // separate blurs for a three-row panel, and rows that show
            // through each other while they fade.
            .compositingGroup()
            .opacity(moves
                ? IslandBloom.panelOpacity(progress: progress)
                : Double(IslandBloom.ramp(progress, from: 0, to: 1)))
            .blur(radius: moves && blurs ? IslandBloom.panelBlur(progress: progress) : 0)
    }
}

/// The bar's words on the morphing surface: `progress` 0 is the bar at
/// rest, and they dissolve as it rises.
struct IslandBarBloom: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .compositingGroup()
            .opacity(IslandBloom.barOpacity(progress: progress))
            .blur(radius: IslandBloom.barBlur(progress: progress))
    }
}

extension AnyTransition {
    /// The compact bar's words leaving as the panel opens and returning as
    /// it closes. No curve of its own: it rides the animation that changes
    /// the island's mode, the same one the surface is on.
    static var islandBarBloom: AnyTransition {
        .modifier(
            active: IslandBarBloom(progress: 1),
            identity: IslandBarBloom(progress: 0)
        )
    }
}
