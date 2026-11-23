# Type

Source: `IslandAppLib/Theme/Typography.swift`. SF Pro for reading, SF Mono
only where characters must line up: counts, clocks, commands. Every text
size comes from a role; `.font(.system(size:))` is for SF Symbol glyphs only.

## Window roles

| Role | Size / weight | Use |
| --- | --- | --- |
| `display` | 28 bold | Welcome headline, one per step |
| `title` | 22 bold | Settings pane title, sheet title |
| `headline` | 15 semibold | Standalone group heading |
| `lead` | 14 | The one sentence under a Welcome headline |
| `body` / `bodyStrong` | 13 / 13 semibold | Pane description, paragraphs / row names |
| `callout` / `calloutStrong` | 12 / 12 medium | Status lines, subtitles / group labels |
| `caption` | 11 | Footnotes and hints. The floor |
| `control` / `controlStrong` / `controlLarge` | 13 / 13 medium / 14 semibold | Set by `WindowButtonStyle`, not by call sites; 13 is the system control size |
| `mono` / `numeric` | 12 mono / 12 medium mono | Commands / figures |

## Island roles

| Role | Size / weight | Use |
| --- | --- | --- |
| `islandHeadline` | 13 semibold | Panel header, the question a request asks |
| `islandTitle` | 13 medium | Session title in a row |
| `islandBody` | 12 | Request message, empty-state sentence |
| `islandMeta` | 11 | Agent · branch · phase line. The floor |
| `islandLabel` | 11 semibold | "Approval", "Question 1 of 2" |
| `islandNumeric` | 11 medium mono | Counts and countdowns |
| `islandCode` | 11.5 mono | Commands and plan code |
| `islandControl` | 12 semibold | Island buttons |
| `compactCount` / `compactLabel` | 11 bold SF Mono (`Typo.compactSize`; 13 until contract v7.2.55, measured against Vibe Island) | Compact island: session count; waiting Agent's name and the centred status (as Vibe Island sets it) |
| `barCount` | 11 medium mono | Notch wing counts |

```swift
// Correct
Text(snapshot.detail).font(Typo.islandMeta).foregroundStyle(Palette.textSecondary)

// Incorrect — off-scale size below the floor, quieted with opacity
Text(snapshot.detail).font(.system(size: 10.5)).foregroundStyle(Palette.textSecondary.opacity(0.82))
```

## Rules

- Floor: 11pt for anything that carries information. 9–10pt survives only
  on SF Symbol glyphs.
- Changing numbers get `.monospacedDigit()`: timers, counts, percentages.
  Proportional digits shift their neighbors on every tick.
- Hierarchy comes from role, weight and color. Never change weight on hover
  or selection; the text reflows by a pixel. Selection changes color only.
- Tracking: none by hand. SF Pro switches between Text and Display optical
  sizes and tracks itself per point size, so `.tracking` on a role fights
  the system. Small labels are sentence case; no uppercase mono eyebrows.
- Changing numbers do not animate. `.monospacedDigit()` is enough to keep
  them from shifting.
- Wrapping: headlines and Welcome copy use `.multilineTextAlignment(.center)`
  plus `.fixedSize(horizontal: false, vertical: true)`; single-line labels use
  `.lineLimit(1)` with `.truncationMode(.tail)` and an accessibility label
  carrying the full text.
- Use `…` (one character), never three periods. Verbatim commands use
  `Text(verbatim:)` and are never localized.
