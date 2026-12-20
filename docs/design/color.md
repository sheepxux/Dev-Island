# Color

Source: `IslandAppLib/Theme/AppearanceTone.swift` (how a role resolves, and
Apple's system hues), `Colors.swift` (island roles), `WindowPalette.swift`
(window roles), `OKLCH.swift` (the icon's `Sand` ramp, used only by the
Welcome stage). Views use roles only (see the layer rule in `DESIGN.md`).

## How a role resolves

Windows follow the Mac. Every window role is an `AppearanceTone`: four
values, for Light, Dark, Light + Increase Contrast and Dark + Increase
Contrast, resolved by AppKit at draw time the way `NSColor.labelColor` is.
Nothing forces an appearance except the Welcome tour (always Light until
its redesign).

Ink is neutral black or white at an alpha, like the system label colors, so
one role reads on the window, a group and the sidebar. The system's own
`secondaryLabelColor` falls under 4.5:1 on white, so Dev Island tunes the
alphas instead of using it; `WindowPaletteTests` composites every role over
every ground in all four states.

The island is always dark and does not resolve per appearance
(`IslandTone`): pure black so it is seamless with the notch, Apple's
neutral grays for type.

On macOS 26 and later the open panel can be Liquid Glass instead
(`IslandPanelLook`, off by default). It stays dark: the glass is the dark
variant with a black tint, and 35–85% of the panel's black is kept over it
(`IslandGlassStyle.blackRange`), so the same light type reads on it. The
bar is the notch's black in either look, and Reduce Transparency keeps the
whole island black.

## State

State uses Apple's system hues, and color still ranks urgency. Among a
session's states, only waiting is orange and earns a count, and orange means
nothing else; running work is blue.

| State | Island (on black) | Window text, Light | Window text, Dark |
| --- | --- | --- | --- |
| Waiting (needs you) | `#FF9F0A` | `#A85A00` | `#FF9F0A` |
| Failed | `#FF6961` | `#D70015` | `#FF6961` |
| Completed | `#22C55E` | `#1E7B34` | `#30D158` |
| Running | `#409CFF` | `#0066CC` | `#409CFF` |

A session compacting its context is purple (`#DA8FFF` for the card's line,
around `#BF5AF2` for the light), as Vibe Island marks it. Purple is not a
state: the session goes on working or resting underneath, and purple means
nothing else on the island (contract v7.2.66).

The island's completed green is not Apple's: it is the emerald Vibe Island
uses, measured off its island and converted from the display's colour space
to sRGB (about `#1EC45E`; `IslandTone.completed` is `#22C55E`, light step
`#4ADE80`). The owner asked for it on 2026-11-25. Windows keep Apple's
green.

The published light orange and green (`#FF9500`, `#34C759`) are under 3:1 on
white, so window text uses the darker values above; `#FF9500` stays as the
`attention` tile fill. Increase Contrast moves each window value one step
away from its ground (`SystemHue`).

Running is blue (the owner's call, 2026-11-21; Vibe Island lights work in
the Agent's blue-violet). It is Apple's accessible dark blue, about 7:1 on
black, so the light, the card badge and the edge glow say "working" at a
glance. It is one blue whatever tool the session calls: the hue says the
state, and only the light's motion tells thought from a tool call. Orange is
left to a session that waits on the user, so it never has to compete with a
screen of busy sessions in a neighbouring hue. The user's own stop (Esc)
asks nothing, so its card is neutral, not orange.

The published light `#007AFF` is about 4:1 on white, so window text uses
`#0066CC` in Light (`#0040DD` under Increase Contrast) and `#409CFF` in Dark
(`#70B8FF` under Increase Contrast). History draws a session live right now
as a dot in its window hue: blue while it works, orange while it waits.

Blue means a session at work and nothing else. Settings' checks and
services that ask nothing (checking, a retry, listening) take
`Palette.Window.stateNeutral`, and the panel's connection mark stays white
while a transport reconnects.

## Island roles (`Palette`)

| Role | Value | Tested minimum |
| --- | --- | --- |
| `textPrimary` (titles, row names) | `#F5F5F7` | ≥ 7:1 on cards |
| `textSecondary` (meta, messages) | `#A1A1A6`, Increased `#C7C7CC` | ≥ 4.5:1 on cards |
| `textTertiary` (counts, separators, clocks) | `#8E8E93`, Increased `#AEAEB2` | ≥ 4.5:1 on cards |
| `stateIdle` (marks only) | `#7C7C80`, Increased `#98989D` | ≥ 4.5:1 on black, ≥ 3:1 on cards |
| `hairline` / `islandBorder` | white at 10% / 8%, Increased 24% / 26% | rules only |
| `notchBlack` / `islandTop` / `islandWell` | `#000000` | must match the hardware notch |
| `islandRaised` | `#1C1C1E` | a card raised off the panel |

Which text color on the island?

```
Is it the title of a row, card or header?        → textPrimary
Is it a message, agent · branch line, or label?  → textSecondary
Is it a count, clock, separator or queued note?  → textTertiary
Is it a state word ("Approval", "Needs you")?    → the state color (stateWaiting, …)
```

Never apply `.opacity()` to a text role to make it quieter; pick the next
role. Opacity drops contrast below the tested minimums.

## Window roles (`Palette.Window`)

| Role | Light | Dark | Tested minimum |
| --- | --- | --- | --- |
| `canvas` | `#F3F3F5` | `#1E1E20` | the window |
| `canvasDeep` | `#E7E7EA` | `#29292C` | sidebar, wells |
| `surface` / `field` | `#FFFFFF` | `#2B2B2E` / `#232326` | groups / text fields |
| `ink` | black 86% | white 88% | ≥ 7:1 on every ground |
| `textSecondary` | black 66% | white 62% | ≥ 4.5:1 on every ground |
| `textTertiary` | black 57% | white 50% | ≥ 4.5:1 on every ground |
| `textPlaceholder` | black 30% | white 28% | placeholders and disabled labels only |
| `accent` / `onAccent` | `controlAccentColor` / white | same | the user's accent: one primary per view, selection, switches |
| `attention` / `onAttention` | `#FF9500` / black 86% | `#FF9F0A` / black 86% | the tile behind an Agent that needs action |
| `stage` / `stageDeep` | `Sand.s50` · 0.70 / `s100` · 0.78; opaque under Reduce Transparency | — | Welcome wash; no text sits on it |
| `stagePlate` | `Sand.s800` · 0.97, Increased `s850` | — | the plate behind what the tour points at. Never text |
| `stageSignal` | `Sand.s50` | — | the pulse on the Welcome stem. A mark, never text |

Which window text color?

```
Titles, row names, control labels         → ink
Descriptions, subtitles, status lines     → textSecondary
Footnotes, counts, timestamps             → textTertiary
Something asks for the user               → attentionText
Destructive action label                  → destructive (via Button role)
Disabled label, placeholder               → textPlaceholder
```

Do not tint controls with `ink`: switches, pickers and the primary button
take the user's accent color, as every Mac app does.

State marks drawn on a window use `TaskStatus.windowColor` /
`BarState.windowColor`. `.color` is tuned for black; the window colors are
the same hues tuned for each appearance.

```swift
// Correct — History row status mark on a window
DotMatrixMark(color: task.status.windowColor, size: 9, pattern: task.status.matrixPattern)

// Incorrect — the island's hues are tuned for black: on a white window its
// running blue is under 3:1 and its waiting orange about 2:1
DotMatrixMark(color: task.status.color, size: 9, pattern: task.status.matrixPattern)
```

## Increase Contrast

On the island, quiet roles step brighter and rules gain alpha. In windows,
every quiet role moves away from its ground in both appearances: darker ink
in Light, brighter ink in Dark, stronger rules in both. All read the same
system switch (`InterfaceContrastPolicy.systemPrefersIncreasedContrast`).
Only role tokens adapt, which is the practical reason for the layer rule.
The Welcome wash and plate are see-through, so their alpha answers Reduce
Transparency (both go opaque), while the plate's lightness answers Increase
Contrast (s800 → s850). One system switch per concern.
