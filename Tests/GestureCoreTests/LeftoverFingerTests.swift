import Testing
import GestureCore
import TestSupport

/// When a gesture ends because a finger lifted, the fingers still down are left over: they must not start
/// another gesture. Nothing else on the pad is affected, and they stop mattering the moment they lift.
@Suite("Fingers left over from an ended gesture")
struct LeftoverFingerTests {
    /// Two fingers land, turn, and lift one after the other, as hands do.
    func turn(_ b: inout FrameBuilder, _ x: Int32, _ y: Int32) {
        b.land(x, at: (60, 50)); b.land(y, at: (80, 50))
        b.frames(2)
        b.move([x, y], by: (0.3, 0), frames: 6)
        b.lift(x); b.frames(2); b.lift(y); b.frames(3)
    }

    @Test func aRestingPalmDoesNotBlockTheNextTurn() {
        var b = FrameBuilder()
        b.land(9, at: (100, 40), size: 3.0)
        b.frames(5)
        turn(&b, 1, 2)
        turn(&b, 3, 4)
        let r = b.run()
        #expect(r.buttonEvents == ["+right", "-right", "+right", "-right"])
        #expect(r.engine.role(of: 9) == .palm)
        #expect(r.phases.last == .idle)
    }

    @Test func aRestingThumbDoesNotBlockTheNextTurn() {
        var b = FrameBuilder()
        b.land(5, at: (60, 8))                           // resting on the bottom edge the whole time
        b.frames(30)                                     // long enough not to count as landing with the fingers
        turn(&b, 1, 2)
        turn(&b, 3, 4)
        let r = b.run()
        #expect(r.buttonEvents == ["+right", "-right", "+right", "-right"])
        #expect(r.engine.role(of: 5) == .thumbCandidate)
    }

    /// The pad is never empty: one finger of the first turn stays down while two new ones turn.
    @Test func freshFingersTurnWhileALeftoverStillRests() {
        var b = FrameBuilder()
        b.land(1, at: (60, 50)); b.land(2, at: (80, 50))
        b.frames(2)
        b.move([1, 2], by: (0.3, 0), frames: 6)
        b.lift(2); b.frames(5)                           // 1 is left over
        b.land(3, at: (40, 30)); b.land(4, at: (60, 30))
        b.frames(2)
        b.move([3, 4], by: (0.3, 0), frames: 6)
        let r = b.run()
        #expect(r.buttonEvents == ["+right", "-right", "+right"])
        #expect(r.phases.last == .dragging(.right, members: 2))   // the leftover is not a third finger
    }

    /// Lifting one finger of a turn and putting it back does not restart the turn: the finger that stayed is
    /// left over until it lifts too.
    @Test func aLeftoverAndOneFreshFingerDoNotStartATurn() {
        var b = FrameBuilder()
        b.land(1, at: (60, 50)); b.land(2, at: (80, 50))
        b.frames(2)
        b.move([1, 2], by: (0.3, 0), frames: 6)
        b.lift(2); b.frames(3)
        b.land(3, at: (80, 50)); b.frames(2)
        b.move([1, 3], by: (0.3, 0), frames: 10)
        b.mark("regrip")
        b.lift(1); b.frames(3)                           // now the leftover is gone
        b.land(4, at: (60, 50)); b.frames(2)
        b.move([3, 4], by: (0.3, 0), frames: 6)
        let r = b.run()
        #expect(r.outputs[..<b.marks["regrip"]!].compactMap(\.press) == [.right])
        #expect(r.phases[b.marks["regrip"]! - 1] == .suspended)
        #expect(r.buttonEvents == ["+right", "-right", "+right"])
    }

    @Test func theRestOfAnOrbitCannotTurn() {
        var b = FrameBuilder()
        b.land(1, at: (50, 50)); b.land(2, at: (70, 50)); b.land(3, at: (90, 50))
        b.frames(2)
        b.moveAll(by: (0.3, 0), frames: 6)
        b.lift(3); b.frames(2)
        b.move([1, 2], by: (0.3, 0), frames: 20)
        let r = b.run()
        #expect(r.buttonEvents == ["+left", "-left"])
        #expect(r.phases.last == .suspended)
    }

    /// A finger that lands during a turn never joined it, but it was down when the turn ended.
    @Test func aFingerThatLandedDuringATurnIsLeftOverToo() {
        var b = FrameBuilder()
        b.land(1, at: (60, 50)); b.land(2, at: (80, 50))
        b.frames(2)
        b.move([1, 2], by: (0.3, 0), frames: 6)
        b.land(3, at: (100, 50)); b.frames(3)
        b.lift(2); b.frames(2)
        b.move([1, 3], by: (0.3, 0), frames: 20)
        #expect(b.run().buttonEvents == ["+right", "-right"])
    }

    @Test func leftoversDoNotZoom() {
        var b = FrameBuilder()
        b.land(1, at: (50, 50)); b.land(2, at: (70, 50)); b.land(3, at: (90, 50))
        b.frames(2)
        b.moveAll(by: (0.3, 0), frames: 6)
        b.lift(3); b.frames(2)
        b.mark("two left")
        b.moveEach([1: (-0.3, 0), 2: (0.3, 0)], frames: 30)
        let r = b.run()
        #expect(r.totalScroll(from: b.marks["two left"]!) == 0)
    }

    @Test func freshFingersTurnAfterAnAbortWhileTheOldOnesRest() {
        var b = FrameBuilder()
        b.land(1, at: (60, 50)); b.land(2, at: (80, 50))
        b.frames(3)
        b.moveAll(by: (0.5, 0), frames: 3)
        b.abort()
        b.frames(3)
        b.land(3, at: (40, 30)); b.land(4, at: (60, 30))
        b.frames(2)
        b.move([3, 4], by: (0.3, 0), frames: 6)
        #expect(b.run().buttonEvents == ["+right", "-right", "+right"])
    }

    /// "Suspended" is shown exactly while a leftover is down.
    @Test func suspendedLastsOnlyWhileALeftoverIsDown() {
        var b = FrameBuilder()
        b.land(1, at: (60, 50)); b.land(2, at: (80, 50))
        b.frames(2)
        b.move([1, 2], by: (0.3, 0), frames: 6)
        b.lift(2); b.frames(4)
        b.lift(1); b.frames(2)
        let transitions = b.run().outputs.compactMap(\.transition).map(\.to)
        #expect(transitions == [.armed(count: 2), .dragging(.right, members: 2), .suspended, .idle])
    }
}
