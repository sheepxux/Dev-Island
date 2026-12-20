import XCTest
@testable import IslandCore
@testable import IslandAppLib

/// The compact island is sized before SwiftUI lays its slots out, so the
/// silhouette, the click-through region and the slots must agree on the
/// same numbers.
final class IslandLiveActivityGeometryTests: XCTestCase {
    private let notched = NotchMetrics.Layout(
        hasNotch: true, barHeight: 32, notchHeight: 32, menuBarHeight: 32,
        notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0
    )
    private let plain = NotchMetrics.Layout(
        hasNotch: false, barHeight: 24, notchHeight: 0, menuBarHeight: 24,
        notchWidth: NotchMetrics.defaultNotchWidth, topMargin: 0
    )

    // MARK: - Compact island, laid out as Vibe Island's

    func testTheAgentStandsInForTheLightOnlyWhileItWaitsBesideANotch() {
        func identity(_ state: BarState, _ attention: Int, _ source: String?, notch: Bool = true) -> Bool {
            NotchBarView.showsAgentIdentity(state: state, attentionCount: attention, source: source, hasNotch: notch)
        }
        XCTAssertFalse(identity(.running, 0, "codex"))
        XCTAssertFalse(identity(.completed, 0, "codex"))
        XCTAssertTrue(identity(.waiting, 0, "codex"))
        XCTAssertTrue(identity(.running, 2, "codex"))
        XCTAssertFalse(identity(.waiting, 1, nil), "no Agent to name: the light stays")
        // Without a notch Vibe Island keeps the light and centres what waits.
        XCTAssertFalse(identity(.waiting, 1, "codex", notch: false))
        XCTAssertFalse(identity(.running, 2, "codex", notch: false))
    }

    func testSlotsAreMeasuredFromWhatTheyShow() {
        XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .idle), 0)
        XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: false, source: "codex", state: .running),
                       IslandBarMetrics.markSize, "the light alone, no logo")
        let codex = IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .waiting)
        let claude = IslandBarMetrics.leadingWidth(showsIdentity: true, source: "claude-code", state: .waiting)
        XCTAssertGreaterThan(codex, IslandBarMetrics.iconSize + NotchBarView.identitySpacing)
        XCTAssertGreaterThan(claude, codex, "a longer name takes more room")
        XCTAssertEqual(codex, codex.rounded(), "whole points keep the silhouette edge crisp")

        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 0), 0, "no sessions, no number")
        XCTAssertGreaterThan(IslandBarMetrics.trailingWidth(total: 12), IslandBarMetrics.trailingWidth(total: 9))
    }

    func testEachStateSaysWhatItAsksBesideTheLight() {
        XCTAssertNil(IslandStateGlyphKind.glyph(for: .running), "work is said by the light alone")
        XCTAssertNil(IslandStateGlyphKind.glyph(for: .idle))
        XCTAssertEqual(IslandStateGlyphKind.glyph(for: .waiting), .question)
        XCTAssertEqual(IslandStateGlyphKind.glyph(for: .completed), .cursor, "done: a cursor waits for the next prompt")
        XCTAssertEqual(IslandStateGlyphKind.glyph(for: .failed), .exclamation)
        for kind in [IslandStateGlyphKind.question, .cursor, .exclamation] {
            XCTAssertEqual(kind.cells.count, 15, "a 3 × 5 pixel grid")
            XCTAssertTrue(kind.cells.contains(true))
            XCTAssertGreaterThan(kind.period, 0.5, "a calm loop, not a flicker")
        }
        // The glyph's width is reserved before SwiftUI lays the slot out.
        let glyph = IslandStateGlyph.width(forHeight: IslandBarMetrics.markSize)
        XCTAssertEqual(glyph, IslandBarMetrics.markSize / 5 * 3)
        for state in [BarState.waiting, .completed, .failed] {
            XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: false, source: nil, state: state),
                           IslandBarMetrics.markSize + IslandBarMetrics.glyphSpacing + glyph)
        }
        // The Agent's name replaces the light and its glyph alike.
        XCTAssertEqual(IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .waiting),
                       IslandBarMetrics.leadingWidth(showsIdentity: true, source: "codex", state: .running))
    }

    func testTheBellComesBeforeTheCountOnlyWhileSomethingWaits() {
        XCTAssertTrue(NotchBarView.showsBell(state: .waiting))
        for state in [BarState.idle, .running, .completed, .failed] {
            XCTAssertFalse(NotchBarView.showsBell(state: state))
        }
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 3, showsBell: true),
                       IslandBarMetrics.trailingWidth(total: 3) + BarAttentionBell.diameter + BarAttentionBell.spacing,
                       accuracy: 1)
        XCTAssertEqual(IslandBarMetrics.trailingWidth(total: 0, showsBell: true), 0, "no sessions, no bell")
    }

    func testTheIslandStaysBetweenTheCompactBarAndThePanel() {
        for layout in [notched, plain] {
            let panel = NotchMetrics.panelWidth(for: layout)
            XCTAssertEqual(IslandBarMetrics.width(leading: IslandBarMetrics.markSize, trailing: 10, for: layout),
                           layout.totalWidth, "the light and a number fit the bar as it is")
            XCTAssertEqual(IslandBarMetrics.width(leading: 10_000, trailing: 10, for: layout), panel,
                           "never wider than the panel it opens into")
        }
        // A name wider than the notched ear widens both ears alike.
        let wide = IslandBarMetrics.width(leading: 90, trailing: 10, for: notched)
        XCTAssertEqual(wide, notched.notchWidth + 2 * (90 + 2 * IslandBarMetrics.earInset))
        XCTAssertLessThan(wide, NotchMetrics.panelWidth(for: notched))
        // The capsule grows around both slots.
        XCTAssertEqual(IslandBarMetrics.width(leading: 200, trailing: 30, for: plain),
                       200 + 30 + IslandBarMetrics.slotGap + 2 * NotchMetrics.capsuleInset)
    }

    func testACentredStatusKeepsEqualRoomEitherSide() {
        let center = IslandBarMetrics.centerWidth("Compacting")
        XCTAssertGreaterThan(center, 0)
        XCTAssertEqual(IslandBarMetrics.centerWidth(nil), 0)
        XCTAssertEqual(IslandBarMetrics.centerWidth(""), 0)
        // Short: the capsule keeps its own width.
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, center: center, trailing: 10, for: plain), plain.totalWidth)
        // Long: room for the wider side on both sides, so it stays centred.
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, center: 300, trailing: 10, for: plain),
                       min(300 + 2 * (15 + IslandBarMetrics.slotGap) + 2 * NotchMetrics.capsuleInset,
                           NotchMetrics.panelWidth(for: plain)))
        // Beside a notch the middle is the camera's: no room is made for it.
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, center: 300, trailing: 10, for: notched), notched.totalWidth)
    }

    func testALongCentreTruncatesAndAToolCallHoldsOneWidth() {
        let long = String(repeating: "mcp__computer-use__", count: 4)
        XCTAssertEqual(IslandBarMetrics.centerWidth(long), IslandBarMetrics.maxCenterWidth,
                       "a long status truncates instead of stretching the island")
        XCTAssertEqual(IslandBarMetrics.centerWidth("Read a.ts", reservesToolCallWidth: true),
                       IslandBarMetrics.maxCenterWidth)
        XCTAssertEqual(IslandBarMetrics.centerWidth("Bash npm run build -- --verbose", reservesToolCallWidth: true),
                       IslandBarMetrics.maxCenterWidth, "every call: the same width, so the island does not breathe")
        XCTAssertLessThan(IslandBarMetrics.centerWidth("Done"), IslandBarMetrics.maxCenterWidth)
        XCTAssertEqual(IslandBarMetrics.centerWidth(nil, reservesToolCallWidth: true), 0)
        let island = IslandBarMetrics.width(leading: 15, center: IslandBarMetrics.maxCenterWidth, trailing: 10, for: plain)
        XCTAssertLessThan(island, NotchMetrics.panelWidth(for: plain))
    }

    func testHoverWidensTheCompactIsland() {
        let hovered = plain.hovered()
        XCTAssertEqual(IslandBarMetrics.width(leading: 15, trailing: 10, for: hovered),
                       plain.totalWidth + NotchMetrics.hoverWidthBoostCapsule)
        XCTAssertEqual(IslandBarMetrics.width(leading: 10_000, trailing: 10, for: hovered),
                       NotchMetrics.panelWidth(for: plain) + NotchMetrics.hoverWidthBoostCapsule)
    }

    func testAStateThatAppearsOrFinishesLightsTheEdgeInItsHue() {
        let start = TaskStatusSummary(running: 2, completed: 1)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1, completed: 2)),
                       Palette.stateCompleted)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1, failed: 1, completed: 1)),
                       Palette.stateFailed)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 3, completed: 1)),
                       Palette.stateRunning)
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: start, to: .init(running: 2, failed: 1, completed: 2)),
                       Palette.stateFailed, "a failure outranks a finish")
        XCTAssertNil(IslandEdgeGlow.flashColor(from: start, to: start))
        XCTAssertNil(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1, waiting: 1, completed: 1)),
                     "waiting is the steady ring, not a flash")
        XCTAssertNil(IslandEdgeGlow.flashColor(from: start, to: .init(running: 1)), "a session leaving lights nothing")
    }

    func testTheHaloLightsWhenItDidAsARing() {
        // The owner's rules (2026-11-25): the halo is the state's own
        // colour, and it lights when the ring used to. Steady only while
        // something waits; a working turn does not keep it on.
        XCTAssertEqual(IslandEdgeGlow.glow(state: .waiting, flashColor: nil, flashStrength: 0),
                       IslandEdgeGlow(color: Palette.stateWaiting, strength: 1))
        for state in [BarState.running, .idle, .completed, .failed] {
            XCTAssertNil(IslandEdgeGlow.glow(state: state, flashColor: nil, flashStrength: 0), "\(state)")
        }
    }

    func testAFlashIsItsStatesColourAndNeverCoversTheWaitingHalo() {
        // A session starting flashes blue, as it did.
        XCTAssertEqual(IslandEdgeGlow.flashColor(from: .init(running: 1), to: .init(running: 2)), Palette.stateRunning)
        XCTAssertEqual(IslandEdgeGlow.glow(state: .running, flashColor: Palette.stateRunning, flashStrength: 1),
                       IslandEdgeGlow(color: Palette.stateRunning, strength: 1))
        let finished = IslandEdgeGlow(color: Palette.stateCompleted, strength: 0.6)
        XCTAssertEqual(IslandEdgeGlow.glow(state: .running, flashColor: Palette.stateCompleted, flashStrength: 0.6), finished)
        XCTAssertEqual(IslandEdgeGlow.glow(state: .completed, flashColor: Palette.stateCompleted, flashStrength: 0.6), finished)
        XCTAssertEqual(IslandEdgeGlow.glow(state: .waiting, flashColor: Palette.stateFailed, flashStrength: 1),
                       IslandEdgeGlow(color: Palette.stateWaiting, strength: 1), "the one that asks outranks the rest")
        XCTAssertNil(IslandEdgeGlow.glow(state: .running, flashColor: Palette.stateCompleted, flashStrength: 0),
                     "a flash that has faded leaves the island dark")
    }

    func testTheHaloIsOneHueWithALighterStepAndFadesOutUpTheSides() {
        let halo = IslandEdgeGlow(color: Palette.stateRunning, strength: 1)
        XCTAssertEqual(halo.colors.count, 3)
        XCTAssertEqual(halo.colors.first, Palette.stateRunning)
        XCTAssertEqual(halo.colors.last, Palette.stateRunning)
        XCTAssertNotEqual(halo.colors[1], Palette.stateRunning)
        // Nothing near the top of the sides, full by the lower corners.
        XCTAssertGreaterThan(IslandEdgeGlow.sideFadeStart, 0)
        XCTAssertLessThan(IslandEdgeGlow.sideFadeStart, IslandEdgeGlow.sideFadeEnd)
        XCTAssertLessThanOrEqual(IslandEdgeGlow.sideFadeEnd, 1)
        // The mask leaves the blurred bands room to spread.
        XCTAssertGreaterThanOrEqual(IslandEdgeGlow.reach, IslandEdgeGlow.washWidth / 2 + 2 * IslandEdgeGlow.washBlur)
    }

    // MARK: - Twinkle

    func testTwinkleKeepsEveryPointWithinRangeAndNoTwoPointsInStep() {
        let samples = 48
        var traces: [[Double]] = Array(repeating: [], count: 9)
        for sample in 0...samples {
            let phase = CGFloat(sample) / CGFloat(samples)
            for row in 0..<3 {
                for column in 0..<3 {
                    let opacity = DotMatrixMark.opacity(
                        pattern: .orbit, motion: .twinkle, intensity: 0.97,
                        row: row, column: column, phase: phase
                    )
                    XCTAssertGreaterThanOrEqual(opacity, 0)
                    XCTAssertLessThanOrEqual(opacity, 1)
                    traces[row * 3 + column].append(opacity)
                }
            }
        }

        for trace in traces {
            XCTAssertGreaterThan(trace.max()! - trace.min()!, 0.5, "every point visibly pulses")
            XCTAssertEqual(trace.first!, trace.last!, accuracy: 0.001, "the loop is seamless")
        }
        for first in 0..<9 {
            for second in (first + 1)..<9 {
                XCTAssertNotEqual(traces[first], traces[second], "neighbours never pulse together")
            }
        }
    }

    func testTwinkleRestsOnItsFullPatternWithoutMotion() {
        for row in 0..<3 {
            for column in 0..<3 {
                XCTAssertEqual(
                    DotMatrixMark.opacity(pattern: .orbit, motion: .still, intensity: 1,
                                          row: row, column: column, phase: 0.5),
                    1
                )
            }
        }
    }
}

/// On a display without a notch the compact island's centre says what
/// waits, as Vibe Island does there ("Bash: echo h…").
final class IslandAttentionCompactLineTests: XCTestCase {
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "synthetic-owner")

    private func permission(title: String = "Approve Bash", detail: String?,
                            fileChange: AgentFileChange? = nil) -> IslandAttentionItem {
        .action(AgentActionRequest(source: "codex", sessionId: "s1", kind: .permission, title: title,
                                   message: "Allow this?", detail: detail, fileChange: fileChange))
    }

    func testAPendingCommandReadsAsItsToolAndFirstLine() {
        XCTAssertEqual(permission(detail: "npm run build\necho done").compactLine, "Bash: npm run build")
        XCTAssertEqual(permission(detail: nil).compactLine, "Bash", "no details reported: the tool alone")
        XCTAssertEqual(permission(detail: "   ").compactLine, "Bash")
        XCTAssertEqual(permission(title: "Approve github: search", detail: "{\"q\":\"x\"}").compactLine,
                       "github: search: {\"q\":\"x\"}")
    }

    func testObviousSecretsAreMaskedOnTheAlwaysVisibleIsland() {
        XCTAssertEqual(permission(detail: "GITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123 gh api user").compactLine,
                       "Bash: GITHUB_TOKEN=••• gh api user")
    }

    func testAFileChangeNamesItsFileOnly() throws {
        let change = try XCTUnwrap(AgentFileChange(toolInput: [
            "file_path": .string("/Users/someone/Secret Project/Sources/TaskCard.swift"),
            "old_string": .string("a"), "new_string": .string("b"),
        ], workingDirectory: "/Users/someone/Secret Project"))
        XCTAssertEqual(permission(title: "Approve Edit", detail: "{…}", fileChange: change).compactLine,
                       "Edit: TaskCard.swift")
    }

    func testCodexDesktopApprovalsReadTheSameWay() {
        func approval(_ details: CodexNativeApprovalDetails?) -> IslandAttentionItem {
            .codexApproval(CodexNativeApproval(id: "a", requestFingerprint: "f",
                conversationID: "11111111-2222-3333-4444-555555555555", kind: .command,
                binding: binding, isCurrent: true, details: details))
        }
        XCTAssertEqual(approval(.command(command: "swift test --filter Card", cwd: "/p", reason: nil)).compactLine,
                       "Bash: swift test --filter Card")
        XCTAssertEqual(approval(.fileChange(cwd: "/p", reason: nil, grantRoot: nil, changes: [
            CodexNativeFileChange(path: "/p/Sources/App/Card.swift", kind: "update", diff: "", movePath: nil),
        ])).compactLine, "Edit: Card.swift")
        XCTAssertNil(approval(nil).compactLine)
    }

    func testQuestionsAndPlansHaveNoSuchLine() {
        let question = AgentActionRequest(source: "claude-code", sessionId: "s", kind: .question,
                                          title: "Claude asks", message: "Which one?")
        XCTAssertNil(IslandAttentionItem.action(question).compactLine)
    }
}
