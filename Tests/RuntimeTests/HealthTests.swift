import Testing
import Runtime

@Suite("Health")
struct HealthTests {
    @Test func threeFailedPostsInARowStartFailingAndOneSuccessEndsIt() {
        var c = PostFailureCounter()
        #expect(c.record(rc: 1) == nil)
        #expect(c.record(rc: 1) == nil)
        #expect(c.record(rc: 0) == nil)                    // not in a row
        #expect(c.record(rc: 1) == nil)
        #expect(c.record(rc: 1) == nil)
        #expect(c.record(rc: 1) == true)
        #expect(c.record(rc: 1) == nil)                    // reported once
        #expect(c.record(rc: 0) == false)
    }

    @Test func aFailedOpenOrFailingPostsAreUnhealthy() {
        var h = InjectorHealth()
        #expect(h.isHealthy)
        h.openFailed = true
        #expect(!h.isHealthy)
        h.openFailed = false
        h.postsFailing = true
        #expect(!h.isHealthy)
    }

    @Test func reenableStormIsUnstableAndCalmsDownAfterTheWindow() {
        var t = TapHealth()
        let s: UInt64 = 1_000_000_000
        var changed = false
        changed = t.sample(reenableCount: 5, nowNanos: 10 * s); #expect(!changed)
        #expect(!t.isUnstable)                             // five in a minute is tolerated
        changed = t.sample(reenableCount: 6, nowNanos: 20 * s); #expect(changed)
        #expect(t.isUnstable)
        changed = t.sample(reenableCount: 6, nowNanos: 60 * s); #expect(!changed)
        changed = t.sample(reenableCount: 6, nowNanos: 71 * s); #expect(changed)   // the first five aged out
        #expect(!t.isUnstable)
    }

    // MARK: Touch recovery

    private let sec: UInt64 = 1_000_000_000

    @Test func aFailedStartIsRetriedUntilItWorks() {
        var r = TouchRecovery()
        r.restarted(.wake, ok: false, now: 100 * sec, lastFrame: 0)
        #expect(r.failing)
        #expect(r.due(now: 100 * sec + sec / 2, lastFrame: 0, lastScroll: 0, running: true) == nil)
        #expect(r.due(now: 101 * sec, lastFrame: 0, lastScroll: 0, running: true) == .startFailed)
        r.restarted(.startFailed, ok: true, now: 101 * sec, lastFrame: 0)
        #expect(!r.failing)
        #expect(r.due(now: 200 * sec, lastFrame: 0, lastScroll: 0, running: true) == nil)
    }

    @Test func retriesSlowDownAfterTenFailures() {
        var r = TouchRecovery()
        var now = 100 * sec
        for _ in 0..<11 {
            r.restarted(.startFailed, ok: false, now: now, lastFrame: 0)
            now += sec
        }
        #expect(r.due(now: now + 5 * sec, lastFrame: 0, lastScroll: 0, running: true) == nil)
        #expect(r.due(now: now + 9 * sec, lastFrame: 0, lastScroll: 0, running: true) == .startFailed)
    }

    @Test func aQuietTrackpadIsRestartedThreeTimesAfterAWake() {
        var r = TouchRecovery()
        r.restarted(.wake, ok: true, now: 100 * sec, lastFrame: 7)
        r.woke(now: 100 * sec, lastFrame: 7)
        #expect(r.due(now: 102 * sec, lastFrame: 7, lastScroll: 0, running: true) == nil)
        #expect(r.due(now: 103 * sec, lastFrame: 7, lastScroll: 0, running: true) == .quietSinceWake)
        r.restarted(.quietSinceWake, ok: true, now: 103 * sec, lastFrame: 7)
        #expect(r.due(now: 104 * sec, lastFrame: 7, lastScroll: 0, running: true) == nil)
        #expect(r.due(now: 110 * sec, lastFrame: 7, lastScroll: 0, running: true) == .quietSinceWake)
        #expect(r.due(now: 130 * sec, lastFrame: 7, lastScroll: 0, running: true) == .quietSinceWake)
        #expect(r.due(now: 500 * sec, lastFrame: 7, lastScroll: 0, running: true) == nil)
    }

    @Test func framesAfterAWakeEndTheChecks() {
        var r = TouchRecovery()
        r.restarted(.wake, ok: true, now: 100 * sec, lastFrame: 7)
        r.woke(now: 100 * sec, lastFrame: 7)
        #expect(r.due(now: 101 * sec, lastFrame: 101 * sec, lastScroll: 0, running: true) == nil)
        #expect(r.due(now: 103 * sec, lastFrame: 101 * sec, lastScroll: 0, running: true) == nil)
        #expect(r.due(now: 130 * sec, lastFrame: 101 * sec, lastScroll: 0, running: true) == nil)
    }

    @Test func scrollingWithoutFramesRestartsAndBacksOffWhenThatDoesNotHelp() {
        var r = TouchRecovery()
        // Frames flow: scrolling is no reason.
        #expect(r.due(now: 100 * sec, lastFrame: 100 * sec, lastScroll: 100 * sec, running: true) == nil)
        // The last frame is old and macOS still reports scrolling.
        #expect(r.due(now: 200 * sec, lastFrame: 100 * sec, lastScroll: 200 * sec, running: true) == .quietWhileScrolling)
        r.restarted(.quietWhileScrolling, ok: true, now: 200 * sec, lastFrame: 100 * sec)
        // The same old scroll says nothing about the restarted source.
        #expect(r.due(now: 215 * sec, lastFrame: 100 * sec, lastScroll: 200 * sec, running: true) == nil)
        // More scrolling, still no frames: not before the backoff, then again, each time twice as far apart.
        #expect(r.due(now: 205 * sec, lastFrame: 100 * sec, lastScroll: 205 * sec, running: true) == nil)
        #expect(r.due(now: 210 * sec, lastFrame: 100 * sec, lastScroll: 210 * sec, running: true) == .quietWhileScrolling)
        r.restarted(.quietWhileScrolling, ok: true, now: 210 * sec, lastFrame: 100 * sec)
        #expect(r.due(now: 225 * sec, lastFrame: 100 * sec, lastScroll: 225 * sec, running: true) == nil)
        #expect(r.due(now: 230 * sec, lastFrame: 100 * sec, lastScroll: 230 * sec, running: true) == .quietWhileScrolling)
    }

    @Test func framesAfterARestartResetTheBackoff() {
        var r = TouchRecovery()
        for now in [200 * sec, 210 * sec, 230 * sec] {
            #expect(r.due(now: now, lastFrame: 100 * sec, lastScroll: now, running: true) == .quietWhileScrolling)
            r.restarted(.quietWhileScrolling, ok: true, now: now, lastFrame: 100 * sec)
        }
        // It works again for a while, then goes quiet: the next restart waits only the first backoff.
        #expect(r.due(now: 300 * sec, lastFrame: 300 * sec, lastScroll: 300 * sec, running: true) == nil)
        #expect(r.due(now: 400 * sec, lastFrame: 300 * sec, lastScroll: 400 * sec, running: true) == .quietWhileScrolling)
        r.restarted(.quietWhileScrolling, ok: true, now: 400 * sec, lastFrame: 300 * sec)
        #expect(r.due(now: 410 * sec, lastFrame: 300 * sec, lastScroll: 410 * sec, running: true) == .quietWhileScrolling)
    }

    @Test func aTrackpadTheSystemStoppedIsRestarted() {
        var r = TouchRecovery()
        #expect(r.due(now: 100 * sec, lastFrame: 0, lastScroll: 0, running: false) == .notRunning)
        r.restarted(.notRunning, ok: true, now: 100 * sec, lastFrame: 0)
        #expect(r.due(now: 105 * sec, lastFrame: 0, lastScroll: 0, running: false) == nil)
        #expect(r.due(now: 110 * sec, lastFrame: 0, lastScroll: 0, running: false) == .notRunning)
    }
}
