import XCTest
@testable import IslandAppLib

/// A decision card the user did not put where it is takes no click and
/// binds no key for a moment: a movement already under way must not answer
/// a request nobody has read.
final class RequestArrivalHoldTests: XCTestCase {
    private typealias Item = RequestArrivalHold.Item
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let a = RequestArrivalHold.ID.action(UUID())
    private let b = RequestArrivalHold.ID.action(UUID())
    private let c = RequestArrivalHold.ID.codexApproval("thread-1:approval-1")

    private func after(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func testACardThatJustArrivedIsHeldAndThenLetGo() {
        var hold = RequestArrivalHold()
        hold.observe([Item(id: a, arrivedAt: t0)], now: after(0.01))
        XCTAssertTrue(hold.isHolding(a))
        XCTAssertEqual(hold.nextRelease, after(RequestArrivalHold.seconds))

        hold.release(upTo: after(RequestArrivalHold.seconds - 0.05))
        XCTAssertTrue(hold.isHolding(a), "not before its time")
        hold.release(upTo: after(RequestArrivalHold.seconds))
        XCTAssertFalse(hold.isHolding(a))
        XCTAssertNil(hold.nextRelease)
    }

    func testTheHoldCoversAMovementAlreadyBegun() {
        // Seeing a change takes about a quarter of a second, and a click
        // already on its way lands within a few tenths more.
        XCTAssertGreaterThanOrEqual(RequestArrivalHold.seconds, 0.6)
        // But it is not long enough to be felt as a card that will not answer.
        XCTAssertLessThanOrEqual(RequestArrivalHold.seconds, 1.0)
    }

    func testARequestThatHasBeenWaitingIsNotHeldWhenThePanelFirstSeesIt() {
        // The user opened the panel themselves; the request arrived a
        // minute ago.
        var hold = RequestArrivalHold()
        hold.observe([Item(id: a, arrivedAt: t0)], now: after(60))
        XCTAssertFalse(hold.isHolding(a))
    }

    func testACardWithNoKnownArrivalIsCountedFromWhenItIsFirstSeen() {
        var hold = RequestArrivalHold()
        hold.observe([Item(id: c, arrivedAt: nil)], now: after(60))
        XCTAssertTrue(hold.isHolding(c))
        XCTAssertEqual(hold.nextRelease, after(60 + RequestArrivalHold.seconds))
    }

    func testAClockThatRunsAheadDoesNotStretchTheHold() {
        var hold = RequestArrivalHold()
        hold.observe([Item(id: a, arrivedAt: after(3_600))], now: t0)
        XCTAssertEqual(hold.nextRelease, after(RequestArrivalHold.seconds))
    }

    func testANewCardDoesNotHoldTheOnesAlreadyThere() {
        var hold = RequestArrivalHold()
        hold.observe([Item(id: a, arrivedAt: t0)], now: after(10))
        hold.observe([Item(id: a, arrivedAt: t0), Item(id: b, arrivedAt: after(20))], now: after(20))
        XCTAssertFalse(hold.isHolding(a), "it has not moved: new cards queue behind it")
        XCTAssertTrue(hold.isHolding(b))
    }

    func testWhenACardLeavesOnItsOwnTheOnesBehindItAreHeld() {
        var hold = RequestArrivalHold()
        let both = [Item(id: a, arrivedAt: t0), Item(id: b, arrivedAt: t0)]
        hold.observe(both, now: after(30))
        XCTAssertFalse(hold.isHolding(b))

        // `a` expired, or was answered in the Agent: `b` slides up into
        // its place, under wherever the pointer was heading.
        hold.observe([Item(id: b, arrivedAt: t0)], now: after(40))
        XCTAssertTrue(hold.isHolding(b))
        XCTAssertFalse(hold.isHolding(a), "nothing is kept for a card that is gone")
        XCTAssertEqual(hold.nextRelease, after(40 + RequestArrivalHold.seconds))
    }

    func testAnsweringOneHereLeavesTheNextFreeAtOnce() {
        var hold = RequestArrivalHold()
        let both = [Item(id: a, arrivedAt: t0), Item(id: b, arrivedAt: t0)]
        hold.observe(both, now: after(30))

        hold.noteAnsweredHere(a)
        hold.observe([Item(id: b, arrivedAt: t0)], now: after(40))
        XCTAssertFalse(hold.isHolding(b), "answering several in a row stays quick")
    }

    func testAnAnswerThatWasRefusedDoesNotExcuseTheDeparture() {
        var hold = RequestArrivalHold()
        let both = [Item(id: a, arrivedAt: t0), Item(id: b, arrivedAt: t0)]
        hold.observe(both, now: after(30))

        hold.noteAnsweredHere(a)
        hold.forgetAnswer(a)
        hold.observe([Item(id: b, arrivedAt: t0)], now: after(40))
        XCTAssertTrue(hold.isHolding(b))
    }

    func testALaterHoldIsNeverShortenedByAnEarlierOne() {
        var hold = RequestArrivalHold()
        let three = [Item(id: a, arrivedAt: t0), Item(id: b, arrivedAt: t0), Item(id: c, arrivedAt: nil)]
        hold.observe(three, now: after(30))
        // `c` was first seen at 30 and is held to 30.75. `a` leaves at 30.5:
        // `b` and `c` are both held to 31.25.
        hold.observe([Item(id: b, arrivedAt: t0), Item(id: c, arrivedAt: nil)], now: after(30.5))
        hold.release(upTo: after(30 + RequestArrivalHold.seconds))
        XCTAssertTrue(hold.isHolding(b))
        XCTAssertTrue(hold.isHolding(c))
        hold.release(upTo: after(30.5 + RequestArrivalHold.seconds))
        XCTAssertFalse(hold.isHolding(b))
        XCTAssertFalse(hold.isHolding(c))
    }

    func testNothingToHoldMeansNoClockToKeep() {
        var hold = RequestArrivalHold()
        hold.observe([], now: t0)
        XCTAssertNil(hold.nextRelease)
        XCTAssertFalse(hold.isHolding(a))
    }
}
