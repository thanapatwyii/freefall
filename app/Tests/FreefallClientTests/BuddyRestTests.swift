import Foundation
import Testing

@testable import FreefallClient

/// The buddy no longer trails the pointer: at rest it is hidden, and it
/// shows again as soon as there is work, a flight or something to say.
@MainActor @Suite struct BuddyRestTests {
    @Test func idleBuddyIsHiddenAndWorkShowsIt() {
        let m = BuddyModel()
        #expect(m.followPointer == false)
        #expect(m.bodyShown == false)
        m.set(state: .working)
        #expect(m.bodyShown)
        m.set(state: .idle)
        #expect(m.bodyShown == false)
        m.followPointer = true
        #expect(m.bodyShown)
        m.visible = false
        #expect(m.bodyShown == false)
    }

    @Test func hiddenBuddyFadesInWhenWorkStarts() {
        let m = BuddyModel()
        m.advance(pointer: .zero, now: 10)
        m.set(state: .working)
        m.fly(to: CGPoint(x: 400, y: 300))
        #expect(m.bodyShown)
        m.advance(pointer: .zero, now: 10.02)
        if !Theme.Motion.reduce { #expect(m.pose.fade < 0.5) }
        m.advance(pointer: .zero, now: 10.2)
        #expect(m.pose.fade == 1)
    }
}
