# Motion

Source: `IslandAppLib/Theme/Animations.swift`. Anything that animates names a
`Motion` token; inline curves are a bug.

| Token | Value | Use |
| --- | --- | --- |
| `islandMorph` | spring, response 0.5s, bounce 0.25 (`islandMorphSpring`), blend 0.125s | Bar → panel expand, at the tempo of the open-source notch apps people call smooth (0.4 to 0.5s, bounce 0.2 to 0.3). Half way at about 0.12s, at full size at 0.29s, 2.8% past its edge at about 0.38s, at rest by 0.6s (`islandMorphDuration`) |
| `islandMorphInteractiveDelay` | 0.38s | When the panel takes clicks: where the surface turns at the far end of its overshoot. The change re-evaluates the panel, and the surface is still there |
| `islandCollapse` | spring 0.4s, no bounce, blend 0.125s | Panel → bar collapse, along the path it came by (shorter than the expand, and never past the notch it returns to) |
| panel shadow | black 0.42 × progress, radius 12, y 5 | Cast by a copy of the outline behind the surface, so it is the surface's size on every frame. Never the window's system shadow: that is computed once and kept |
| `IslandBloom` | functions of the morph's progress | What rides the surface. The bar's words fade and blur out over progress 0 to 0.3 (blur 6pt). The panel's content starts there, is all there by 0.85 and sharp by 0.92 (blur 10pt). It does not change size or move: it rests pinned to the top edge and the surface opens over it. No curves of their own |
| `islandCompactResize` | adds `compactResize` while compact, otherwise nothing | The compact island resizing around its words. It must never pass a nil animation: that switched the whole bar ⇄ panel morph off on every click from 2026-11-01 to 2026-11-17 |
| `layout` | smooth 0.24s | Task-list and row height changes |
| `tourStep` | smooth 0.24s | Welcome step change (card, plate, stem); the plate, stem and card share one curve, and ride `islandMorph` when the island itself moved |
| `tourExit` | easeIn 0.12s | Outgoing Welcome card lines; they fade in place, no offset |
| `tourRetract` | smooth 0.18s | The Welcome plate leaving into the menu-bar band when a step has no target |
| `guideDraw` | easeOut 0.22s | The Welcome stem being drawn from the plate toward the card |
| `stagedReveal` + `stagedRevealStep` | easeOut 0.22s, +0.06s per line | Welcome card lines following the card in |
| `guideLoopDelay` | `tourStepDuration` + 0.04s | Welcome loops start only after the plate and card settle (the Welcome twin of `IslandPanelActivityTiming.liveEffectsDelay`) |
| `guideTravelDwell` | 0.25 of the period | The Welcome pulse rests hidden for the last quarter of each pass; it runs on `runningOrbitPeriod`, sharing the island's wall-clock phase through `StatusPhase.cyclePhase` (TimelineView; rests at the card under Reduce Motion) |
| `contentReveal` | easeOut 0.18s | Content fading in after its surface settles |
| `questionPageReveal` | easeOut 0.14s | The next question page |
| `colorTransition` | easeInOut 0.18s | State color cross-fade; the Welcome eyebrow and ledger marks |
| `hoverHighlight` | easeOut 0.10s | Row and button hover wash |
| `hover` | smooth 0.16s | The collapsed island widening under the pointer, and nothing else |
| `press` | easeOut 0.12s | Press scale to 0.96 |
| `runningOrbitPeriod` / `waitingBreathPeriod` | 1.8s / 1.4s | Status matrix loops (Core Animation) |

Use `Motion.islandMorph(expanding:)` and `Motion.islandMorphDuration(expanding:)`
wherever the direction of the morph is known.

## Reduce Motion

Read `@Environment(\.accessibilityReduceMotion)` in views and
`Motion.systemPrefersReducedMotion` in AppKit code.

- Geometry (size, offset, scale) does not move: check
  `Motion.allowsSpatialFeedback(reduceMotion)` and snap.
- Opacity and color keep a short fade:
  `Motion.respectingReducedMotion(reduceMotion, preferred:)` falls back to
  easeOut 0.14s, following Apple's guidance to replace motion with dissolves.
- Status matrices stop looping and rest on their full pattern, never on one
  dim frame of the loop.

```swift
// Correct
withAnimation(Motion.respectingReducedMotion(reduceMotion, preferred: Motion.contentReveal)) {
    liveSignal = latched
}

// Incorrect — inline curve, and it still moves under Reduce Motion
withAnimation(.easeInOut(duration: 0.4)) { liveSignal = latched }
```

## Rules

- Nothing animates on a keyboard shortcut result or on arrow-key navigation.
- The panel folds 0.15 s after the pointer leaves it
  (`IslandCoordinator.collapseDelay`, Vibe Island's measured pause); coming
  back within that time keeps it. The fold itself is `islandCollapse`. With
  "Close When the Pointer Leaves" off (`IslandCollapseOnLeave`), leaving
  never folds it; Esc and a click outside still do.
- The collapsed island opens after the pointer has rested on it for the
  chosen time (`IslandHoverOpen`: 0.4 s by default, 0 s with "At once",
  never with "Click only").
- Hover never animates geometry, with one exception: the collapsed island
  widens slightly under the pointer (`Motion.hover`) to show it is clickable.
  Buttons, rows and cards never grow on hover.
- Continuous loops run only while visible: pass `isLive` and stop at
  `paused: !isLive` or `isAnimated: false`. The panel starts loops only after
  the morph settles (`IslandPanelActivityTiming.liveEffectsDelay`). The
  Welcome pulse is the stage's only loop; it shares `runningOrbitPeriod` with
  the island's orbiting dots and never resets its phase on a step change,
  only pauses for `guideLoopDelay`.
- Attach `.animation(_:value:)` to the narrowest value that changes. An
  animation keyed to a whole model animates everything that model touches.
- Durations stay at or under 0.30s; exits are shorter than entrances. The
  one exception is the island's own bar ⇄ panel morph, which is a spring
  with a visible return from its overshoot: a surface that large stopping
  dead at its edge read as fast and abrupt.
- Content keeps its surface's clock. On the island everything reads one
  progress value on one animation (`IslandBloom`), so the content cannot
  arrive ahead of or behind the surface. Under Reduce Motion it only
  fades.
- A frame has about six milliseconds on a 160 Hz display, and SwiftUI
  steps a layout animation on the main thread. Measured on the island:
  never animate a scale on live content with many rows (it rebuilds the
  display list every frame); put a fade or a blur on one
  `compositingGroup()`, not on a subtree; never write `Text("\(n)")`
  (a localization key, re-parsed from the strings file on every
  resolve under the app's locale override); and make state changes that
  re-evaluate a large view where the motion is still, not where it is
  fastest.
- A curve's numbers are not the motion. Check that the thing moves (a
  real-time test that it passes through in-between values) and look at
  frames of it (`IslandMorphFilmstripTests`,
  `DEV_ISLAND_MORPH_FILMSTRIP_DIR`) before saying it is right.
- Never pass a nil animation to `.animation(_, value:)` above something
  that another animation moves: nil does not mean "nothing to add", it
  switches animation off for that subtree whenever the value changes.
