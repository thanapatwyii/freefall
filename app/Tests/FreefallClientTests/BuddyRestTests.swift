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
}
