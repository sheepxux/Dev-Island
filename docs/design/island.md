# Island

Source: `IslandAppLib/Views/NotchBar/`, `Views/NotchPanel/`,
`Views/Components/DotMatrixMark.swift`, `AnimatedDotMatrixMark.swift`.

## The status matrix

A fixed 3×3 grid; the footprint never changes. State is carried by pattern
and color together, so it survives color blindness and Reduce Motion:

| State | Pattern | Motion | Color |
| --- | --- | --- | --- |
| Idle | `.field`, all quiet | still | `stateIdle` |
| Running | `.orbit` | a bright point orbits (1.8s) | `stateRunning`, blue |
| Waiting | `.ring`, centre-led | ripple (1.4s), trough stays lit | `stateWaiting`, most vivid |
| Completed | `.plus` | still | `stateCompleted` |
| Failed | `.cross` | still | `stateFailed` |

Use `StatusDot(state:)` for bar states and `AnimatedDotMatrixMark` for
looping marks inside the panel (`isAnimated: isLive && !reduceMotion`). A
static mark is `DotMatrixMark(color:size:phase:motion:pattern:intensity:)`
(labels in that order; all but `color` and `size` have defaults); a static
waiting mark passes `motion: .still`, because a frozen ripple frame is too
dim. Never a plain `Circle()` status dot. On a window, pass
`status.windowColor`.

## Compact island

On a display without a notch the compact island has Vibe Island's size and
edge, measured against it on the same display (contract v7.2.55): 194 × 30
pt, bottom corners a continuous 12.5 pt, top corners flaring out into the
screen's edge on a concave 5 pt quarter circle (`NotchShoulders`), type at
11 pt SF Mono bold, the light 10 pt tall. A long status truncates at 86 pt;
the island does not widen for it. Nothing sits beside it: a second live
session shows in the count and in the panel, never as a mark of its own
outside the island (contract v7.2.56).

Laid out as Vibe Island's: `[light] … [n]`. The leading slot is the light
animation (`IslandLiveMark`, in the state's hue: running blue whatever the
tool, waiting orange; the kind of work changes only its wave); the trailing
slot is the number of sessions in SF Mono bold, `textPrimary`. No
logo. On a display without a notch the capsule centres one short status
(the session's phase, else its state word), as Vibe Island does there;
beside a notch the camera takes the middle. While something waits on the
user, a notched display's leading slot becomes the Agent (its icon as a
white app icon and its name in SF Mono bold); a display without a notch
keeps the light, orange with its "?", and centres what waits, as Vibe Island
does there: the tool and the first line of the command to approve ("Bash:
npm run build", obvious secrets masked), or the file an edit would change
(`IslandAttentionItem.compactLine`).

Beside the light, a 3 × 5 pixel glyph in the state's hue says what the
state asks (`IslandStateGlyph`): a "?" that rises one pixel and settles
while something waits (1.2 s), a cursor bar that blinks once the session is
done (1.06 s), a "!" that dims and returns after a failure (1.6 s). Running
has none; the light says it. While anything waits, an orange bell in a dark
16pt disc stands before the count (`BarAttentionBell`). A result leads the
island only while it is fresh (a failure for a minute, a finish for 15 s,
`TaskPresentationPolicy`) and then makes way for live work; until its
session is opened or moves on, a 7pt dot in its hue stays before the count
(`BarResultDot`: red for a failure, else green for an unread finish; none
while the island itself is in that state, or beside the bell). The glyph loops on
the compositor in discrete steps, keeps the wall-clock beat, and is not
restarted by layout; the cursor and the "!" loop for about 30 s and then
rest lit, like the sprite, so a quiet island costs nothing. Still under
Reduce Motion or while the silhouette morphs. Beside a hardware notch the two slots sit in the ears;
without one they sit at the capsule's ends. The island is never narrower
than the compact bar and never wider than the panel; an Agent's name widens
both ears alike (`IslandBarMetrics`).

The island glows by state (`IslandEdgeGlow`): a soft halo under its lower
edge and round its lower corners, with no line on the edge itself, in the
state's own colour (the owner's call, 2026-11-25). When it lights is as it
was with the ring: steady in orange while anything waits on the user, and
one flash when a session starts (blue), finishes (green) or fails (red),
held 1.2 s and faded. It is not on for the whole of a working turn. On the two sides it fades out towards the top, so it does not
climb to the menu bar. The halo is cut away inside the outline, so the
island stays black; it fades out as the panel opens.

The running mark's light goes round the 3×3 block, clockwise
(`PixelSpriteWave.working`), also the owner's call that day. The words
that say what a session is doing are English whatever the interface
language (`DevIslandLanguage.sessionStatus`): "Thinking", "Compacting ·
12s", "Read sidebar.tsx · 741 lines".

## Panel


- Settings › Display opens with the island as it is now over the desktop
  picture (`IslandLivePreview`, contract v7.2.97, where Vibe Island has its
  own): the same bar view, drawn from a copy of the island's own values
  (`IslandBarMirror`), at its real size, hanging from the top edge.
- Looks (Settings › Display › Panel look, macOS 26 and later):
  Black, the default; Liquid Glass, one even black over dark glass; and
  Fading Glass, the owner's own (contract v7.2.91). Fading Glass stays
  black from the top and thins only along the last 100pt above the bottom
  edge (never more than 45% of the panel), on a curve measured off Apple's
  dark glass panel, with a warm light on the side and bottom edges. It is
  see-through, not frosted: while the island does not hold the keyboard
  nothing is drawn under the fade and the desktop shows sharp. While it
  does, the system's clear glass is under it and macOS bends what is
  behind. The island is a panel that does not activate its app; with a
  glass look it holds the keyboard once as the app starts, for a third of
  a second, and from then on keeps the loss of the keyboard from its
  views, which is what would frost the glass (contract v7.2.96). So the
  glass is in full however the panel opens, and opening it never takes
  the keyboard. The bar is black in every look.
  While the island opens, the fade and the edge light ride the surface's
  own bottom edge on the morph's spring (contract v7.2.92): what the
  surface is made of has the surface's size, not the panel content's.
  Fading Glass ends in a fixed line (`IslandPanelFooter`, contract
  v7.2.93, the owner's own): a 100pt part under the list, as tall as the
  fade, empty but for one line near the bottom edge: counts by state on
  the left, attention first, and usage on the right once it is on (it
  moves down from the header). The list gives up that height, so rows
  never stand on glass and the tallest panel is no taller.
  Each side of the line stands on a dark capsule plate (contract
  v7.2.95): the desktop behind it may be a white page with text on it.
- Header, usage on, no notch: the usage strip stands where the state word
  would (`UsageHeaderStrip`, contract v7.2.78, measured off Vibe Island's):
  per provider a 12pt logo, then per window "5h 5% 3h27m" in SF Mono 11
  (`islandUsage`), the window and its percent bold, the time to the reset
  in `textTertiary`, a hairline rule between windows. The percent is
  `stateCompleted` below the user's alert threshold and `stateFailed` from
  it on; never orange, which means "needs you". A reading that is not
  current shows no number; an old one is all `textTertiary`. A click opens
  Usage & Limits. Beside a notch usage keeps its own row under the header.
- Header otherwise: `[state matrix] [state word] [count] · [n sessions]`. The state
  word names what the count counts: Needs you / Failed / Completed /
  Running; No sessions when idle, with no count. Beside a hardware notch the
  wing is 88–120pt, so `ViewThatFits` drops the total, then the word; it
  never truncates. VoiceOver always hears the full summary.
- The connection mark appears only while a transport is reconnecting or
  broken. A healthy connection shows nothing.
- On a display without a notch the panel has the size and outline of Vibe
  Island's, measured on 2026-11-25 (contract v7.2.77): 648pt wide, as tall
  as its content up to 560pt, bottom corners of 21pt, and shoulders that
  grow from the bar's 5pt to 16pt as it opens. Beside a hardware notch it
  stays at the notch plus 240pt, at most 440pt.
- The list is flat: no project headings, no gap between rows. A session
  that finished and whose result has been seen, with nothing hanging under
  it, takes one 40pt line (`TaskCardPresentation.restsOnOneLine`): a small
  grey dot, the first line in `textSecondary`, the label and the time. (A
  grey pixel mark going round was tried in v7.2.83 and taken back in
  v7.2.85: the owner had meant the tile's badge, and a turning mark read
  as work.)
- Rows are laid out as Vibe Island's session card (`TaskCard`): the
  Agent's logo on a tile with its state in a corner badge
  (`AgentStatusTile`: the island's own 3×3 pixel mark at 12pt on a black
  plate, moving as the island's does: running blue going round, waiting
  orange pulsing, done a green plus, failed a red cross; a stopped turn
  keeps a neutral stop; contract v7.2.84), then three lines starting 69pt
  from the panel's edge. First, on one line (`islandRowTitle`, 12pt
  semibold, `textPrimary`), "project ⎇ branch · title": the branch in
  `textSecondary`, giving way first when the row is narrow. Second, "You:
  …" (`islandMeta`, `textSecondary`), the first line of the latest prompt,
  when the Agent reports it and it is not the title itself. Third, the step
  in flight, else the turn's phase, with the model and speed after it in
  `textTertiary`. At the right of the first line: the Agent's name as a
  neutral label and a time capsule ("<1m", "5m", "2h", "3d";
  `islandRowLabel`, 10pt medium, on `islandTile` rounded rectangles); an
  unread finish shows its green dot in the capsule's place,
  and under the pointer a chevron takes it. State leads the row; the logo
  identifies. Leading marks, the header mark and receipts share one column
  (`TaskCardMetrics.horizontalPadding`). Under the pointer the row gains a
  tint and a `hairline` ring; the row the island opened for has a stronger
  tint and a `textTertiary` ring, since a tint alone is indistinguishable
  from hover.
- A running row whose Agent reports the tool it is calling carries a third
  line (Claude Code through its Hooks; Codex, which reports no calls through
  Hooks, from the step its own session log records, `CodexToolActivity`):
  the tool in `islandToolName` blue and what it acts on in
  `textSecondary`, both `islandCode`; the result, once there is one, in
  `textTertiary`. The compact island of a display without a notch centres
  the same call (tool and subject), at most 168pt wide, and keeps that
  whole width while the session works so it never breathes with each call.
- A hook request that left without an answer (it timed out, or its turn
  stopped, failed or ended while it waited) leaves a receipt at the top,
  drawn as the OpenClaw "Approval expired" receipt (`islandRaised` card,
  Agent tile): what happened in `islandLabel`, where it can still be
  answered in `islandMeta`, the command in `islandCode`, all `textSecondary`;
  a quiet "Go to session ↗" pill while the session is on the island, and a
  close cross at the top right. Requests cut off together share one receipt
  (contract v7.2.86).
- A waiting request's card ends its header line, after the time left, in a
  small "↗" capsule (`IslandQuietActionButtonStyle(compact: true)`, 18pt,
  laid out no taller than the line's text) while the session is on the
  island. It takes the session row's own jump, into the Agent's app or
  terminal tab; it has no key, and VoiceOver offers it as the header's
  "Go to session" action (contract v7.2.88).
- Empty state: the header already names the state; the body is one
  sentence plus "Connect an agent", aligned under the header text.

### Finished and stopped turns

A turn the user stopped (Esc) is not a failure (`AgentTask.isUserInterruption`):
the island counts it with the finished sessions and rests green with the
cursor, it sinks below live work at once, and its card shows a neutral
stop badge with the phase in `textSecondary` (not orange: orange means the
session needs the user, and a stop asks nothing). A turn that finishes
live is unread (`CompletionReadMarks`) until the user opens that session
from Dev Island or its next turn starts: a 7pt `stateCompleted` dot sits
where the row's chevron appears on hover, and gives way to it under the
pointer.

### Putting a session away

Under the pointer a session's time capsule gives way to a hide button (a
struck-out eye in the capsule's place). A hidden session leaves the count,
the compact line and the list until it needs the user or starts a new
turn; the list's last row, "Show N hidden sessions", brings them all back.
A session that waits on the user cannot be hidden. The session switcher
goes through the sessions the island shows, so a hidden one is not in its
round. `HiddenSessions`, `IslandSessionList`, contracts v7.2.63 and v7.2.71.

### Out of sight

The island fades out (0.25 s) while another app's window fills its whole
display, unless something waits on the user or the user opened the panel
("Hide in Full Screen", on by default); out of sight it takes no pointer
either. With "Hide When Idle" on (off by default) it also fades out after
30 s with no session working or waiting, and returns with activity or when
the pointer reaches its place. `IslandVisibility`, contract v7.2.62.

### Brief reveal

When a task finishes, the island opens by itself showing only that
session's row, with "Show all N sessions" under it when there are others
(the same row as the approval focus), stays for its dwell (5 s by default)
and folds again (`IslandCoordinator.expandBriefly`, contracts v7.2.59 and
v7.2.60). The island opens once the hidden panel reports that one row laid
out (0.25 s at most), so the silhouette goes straight to its height, and
the row stays while the reveal folds (contract v7.2.61). A failure does the
same from a collapsed island. Pointing at the panel takes it over: it then
folds when the pointer leaves, like a panel the user opened. Esc ends it
early; a click in another app leaves it alone unless the owner chose
otherwise. A finished task never opens over a request, a panel that is
already open, or the Welcome tour. A request that waits on the user is
never a brief reveal.

### Approval focus

When the panel opens by itself for a request (`expandForAttention`, from a
collapsed island), it shows only the oldest request, plus the one the
system-wide decision chord would act on when that is another, and the row
of the session it opened for when that session has no card, then one row
under them:
"Show all N sessions" in `islandMeta`, `textSecondary`, brighter under the
pointer (`AttentionShowAllRow`). Answering brings the next request into
focus; with none left the list returns. While anything waits on the user,
focused or not and however the panel was opened, leaving with the pointer
does not collapse it (`AttentionFocusPolicy.holdsPanelOpen`); Escape and a
click outside do, and once nothing waits a panel the pointer already left
folds as it would have. A panel the user opened shows everything, as
before, and so does an open for a failure. The island does not open by
itself for a session whose own app is already in front (`SmartSuppression`,
a setting, on by default): the request still shows on the compact island
and in the list. One exception, the owner's (contract v7.2.80): a request
of a session that lives in Codex's own desktop app opens the island even
while Codex is in front; a finished or failed Codex turn does not. The hidden panel is laid out focused a frame before it opens, so
the silhouette morphs to the focused height in one spring.

## Request card

The one thing in the panel that asks for something, raised as a card
(`islandRaised`, `hairline` ring, radius 12):

1. One header line: `[waiting mark] Approval · Codex · <task title>  1:30`.
   When the title does not fit, it moves to a second line under the label
   rather than shrinking. The kind label is the only orange text on the card.
   A hash-style session reference replaces the task title only when the
   request's row is not in the panel. "+N queued" sits on its own line above
   the actions.
2. The question (`islandHeadline`, `textPrimary`), then the message
   (`islandBody`, `textSecondary`).
3. The command in an `islandWell`, at full strength: it is what is being
   approved.
4. Actions on the right: secondary, then primary. The request that owns
   shortcuts shows `⌃N` / `⌃Y` on its buttons. On the paired full-width
   Deny / Allow once, as Vibe Island places them, the title stays centred
   and the key sits at the button's far end, faint at rest (45%) so it can
   still be found, and fully present under the pointer
   (`ActionDecisionLabel`).

```swift
// Correct — kind label once, context from the task
Text(headerLabel).font(Typo.islandLabel).foregroundStyle(Palette.stateWaiting)

// Incorrect — uppercase mono eyebrow below the floor
Text("APPROVAL").font(.system(size: 9.5, weight: .semibold, design: .monospaced)).tracking(0.8)
```

## Welcome demo

The tour draws no lookalike island. Its example — three sessions, an
approval and a question with two options (`WelcomeDemoContent`) — is shown
by the real island through `IslandCoordinator.tutorialDemo`, so the compact
bar, the rows and the request card above apply unchanged, and the user
answers on the island itself. The coaching card's eyebrow says the island is
showing an example; from the Connect step on the island shows only real
sessions.
