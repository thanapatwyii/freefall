import CoreGraphics
import Foundation
import Testing

@testable import FreefallClient

/// While Freefall is at work the buddy stays near the pointer on a loose
/// leash; at rest it stays hidden and never moves.
@MainActor @Suite struct BuddyFollowTests {
    func rest(_ p: CGPoint) -> CGPoint { BuddyModel.rest(for: p) }
    func gap(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// Steps the model at 60 Hz for `seconds` with the pointer at `pointer`.
    func run(_ m: BuddyModel, pointer: CGPoint, from t0: Double, seconds: Double) -> Double {
        var t = t0
        for _ in 0..<Int(seconds * 60) {
            t += 1.0 / 60
            m.advance(pointer: pointer, now: t)
        }
        return t
    }

    @Test func appearsBesideThePointerWhenWorkStarts() {
        let m = BuddyModel()
        let start = CGPoint(x: 400, y: 300)
        var t = run(m, pointer: start, from: 1, seconds: 0.1)  // idle: hidden
        let far = CGPoint(x: 1500, y: 900)
        m.set(state: .thinking)
        t = run(m, pointer: far, from: t, seconds: 1.0 / 60)
        #expect(gap(m.pose.tip, rest(far)) < 1)
        _ = t
    }

    @Test func followsOnceThePointerLeavesTheLeash() {
        let m = BuddyModel()
        m.set(state: .listening)
        let a = CGPoint(x: 400, y: 300)
        var t = run(m, pointer: a, from: 1, seconds: 0.1)
        // A small move (inside the leash) leaves the buddy where it is.
        let near = CGPoint(x: a.x + 60, y: a.y + 50)
        t = run(m, pointer: near, from: t, seconds: 1)
        #expect(gap(m.pose.tip, rest(a)) < 1)
        // A long move: it catches up and settles beside the pointer.
        let far = CGPoint(x: 1200, y: 700)
        t = run(m, pointer: far, from: t, seconds: 2)
        #expect(gap(m.pose.tip, rest(far)) < 3)
    }

    @Test func holdsStillWhileThePointerIsOnThePill() {
        let m = BuddyModel()
        m.set(state: .working, text: "Opening Mail")
        let a = CGPoint(x: 400, y: 300)
        var t = run(m, pointer: a, from: 1, seconds: 0.1)
        let tip = m.pose.tip
        m.pillRect = CGRect(x: 380, y: 350, width: 600, height: 40)  // a wide pill
        let onPill = CGPoint(x: 900, y: 370)  // beyond the leash, but on the pill
        t = run(m, pointer: onPill, from: t, seconds: 1)
        #expect(gap(m.pose.tip, tip) < 0.5)
        _ = t
    }

    @Test func neverFollowsWhileAConfirmationWaits() {
        let m = BuddyModel()
        m.requestConfirm(id: "c1", summary: "Send", countdown: 10)
        let a = CGPoint(x: 400, y: 300)
        var t = run(m, pointer: a, from: BuddyModel.now, seconds: 0.1)
        let tip = m.pose.tip
        t = run(m, pointer: CGPoint(x: 1400, y: 900), from: t, seconds: 1)
        #expect(gap(m.pose.tip, tip) < 0.5)
        m.answerConfirm(false)
        _ = t
    }

    @Test func idleBuddyStaysHiddenAndStill() {
        let m = BuddyModel()
        var t = run(m, pointer: CGPoint(x: 400, y: 300), from: 1, seconds: 0.1)
        let tip = m.pose.tip
        t = run(m, pointer: CGPoint(x: 1400, y: 900), from: t, seconds: 1)
        #expect(m.bodyShown == false)
        #expect(m.pose.tip == tip)
        _ = t
    }

    @Test func turnedOffItStaysPut() {
        let m = BuddyModel()
        m.followWhileActive = false
        m.set(state: .thinking)
        var t = run(m, pointer: CGPoint(x: 400, y: 300), from: 1, seconds: 0.1)
        let tip = m.pose.tip
        t = run(m, pointer: CGPoint(x: 1400, y: 900), from: t, seconds: 1)
        #expect(gap(m.pose.tip, tip) < 0.5)
        _ = t
    }

    /// After a stop the brain says Paused once and then nothing: the buddy
    /// shows it, then hides, and no longer follows the pointer.
    @Test(arguments: ["Stopped", "Paused"]) func aStopIsShownThenTheBuddyRests(word: String) {
        let m = BuddyModel()
        m.followPointer = false
        m.set(state: .paused, text: word)
        var t = run(m, pointer: CGPoint(x: 400, y: 300), from: BuddyModel.now, seconds: 2)
        #expect(m.bodyShown && m.labelText == word)
        t = run(m, pointer: CGPoint(x: 400, y: 300), from: t, seconds: 3)
        #expect(m.state == .idle && !m.bodyShown && m.labelText.isEmpty)
        let tip = m.pose.tip
        _ = run(m, pointer: CGPoint(x: 1500, y: 900), from: t, seconds: 1)
        #expect(gap(m.pose.tip, tip) < 0.5)
    }

    /// Work that starts right after a stop is not cut short by its reset.
    @Test func workAfterAStopKeepsTheBuddy() {
        let m = BuddyModel()
        m.setLabel("Paused")
        m.setLabel("Working", detail: "Opening Mail")
        _ = run(m, pointer: CGPoint(x: 400, y: 300), from: BuddyModel.now, seconds: 6)
        #expect(m.state == .working && m.bodyShown)
    }

    /// The user's own words fade a few seconds after they last changed, so
    /// they cannot keep the buddy on the pointer.
    @Test func wordsHeardDoNotKeepTheBuddy() {
        let m = BuddyModel()
        m.transcript("open Mail")
        var t = run(m, pointer: CGPoint(x: 400, y: 300), from: BuddyModel.now, seconds: 5)
        #expect(m.bodyShown && m.bubble?.opacity(at: t) == 1)
        t = run(m, pointer: CGPoint(x: 400, y: 300), from: t, seconds: 3)
        #expect(m.bubble == nil && !m.bodyShown)
    }

    /// Talking with no answer from the brain ends; a brain at work does not.
    @Test func thinkingEndsWhenTheBrainStaysSilent() {
        let m = BuddyModel()
        m.awaitAnswer()
        let t = run(m, pointer: CGPoint(x: 400, y: 300), from: BuddyModel.now, seconds: 8)
        #expect(m.state == .thinking)
        _ = run(m, pointer: CGPoint(x: 400, y: 300), from: t, seconds: 4)
        #expect(m.state == .idle && !m.bodyShown)
        m.awaitAnswer()
        m.setLabel("Thinking")
        _ = run(m, pointer: CGPoint(x: 400, y: 300), from: BuddyModel.now, seconds: 15)
        #expect(m.state == .thinking)
    }

    /// A lost brain ends its work, never a notice.
    @Test func aLostBrainEndsItsWork() {
        let m = BuddyModel()
        m.setLabel("Working", detail: "Opening Mail")
        #expect(m.endWork() && m.state == .idle && !m.bodyShown)
        #expect(!m.endWork())
        m.showError("Microphone unavailable")
        #expect(!m.endWork() && m.state == .error)
    }

    /// Every stop shows Stopped, also when the brain is already paused.
    @Test func aSecondStopAlsoEndsThinking() {
        let o = OverlayController()
        let s = ClientSession(config: SessionConfig(), overlay: o)
        for _ in 0..<2 {
            o.model.set(state: .thinking)
            s.userStop()
            #expect(o.model.state == .paused)
        }
    }
}
