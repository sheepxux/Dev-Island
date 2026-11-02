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

    /// Large bar ↔ panel geometry change. A spring with a damping ratio of
    /// 0.9: the panel settles past its edge by well under a point and never
    /// swings back, so it lands with weight instead of wobbling. Its top edge
    /// is held by the root's stack, so only the sides and bottom move.
    /// Springs start from rest, which keeps the silhouette's edge crisp
    /// through the first frames where sub-pixel reflow would show as a seam.
    static let islandMorphDuration: TimeInterval = 0.32
    static let islandMorph = Animation.spring(duration: islandMorphDuration, bounce: 0.1)
    /// Collapse is the exit half of the morph, critically damped: any
    /// overshoot would pull the bar narrower than the notch it returns to.
    /// The user has already moved on, so it runs faster than the expand.
    static let islandCollapseDuration: TimeInterval = 0.22
    static let islandCollapse = Animation.smooth(duration: islandCollapseDuration, extraBounce: 0)

    /// The morph for a transition toward `expanded`.
    static func islandMorph(expanding: Bool) -> Animation {
        expanding ? islandMorph : islandCollapse
    }

    static func islandMorphDuration(expanding: Bool) -> TimeInterval {
        expanding ? islandMorphDuration : islandCollapseDuration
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
    /// The live mark changing hue with the kind of work: the reference
    /// blends from cream to blue over about a second, never cuts.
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
/// Content may begin its quiet opacity reveal once the capsule has room, but
/// compositor loops and the row/header-local second clocks wait until geometry
/// animation has fully settled. A 20-session Running panel can otherwise add
/// 189 opacity keyframe animations (header + 20 rows, nine dots each) near the
/// first morph frames.
enum IslandPanelActivityTiming {
    static let contentRevealDelay: TimeInterval = 0.04
    static let liveEffectsDelay: TimeInterval = Motion.islandMorphDuration + 0.04

    static func liveEffectsDelay(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : liveEffectsDelay
    }
}
