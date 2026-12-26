import XCTest
@testable import FreefallApp

final class PrivacyPageTests: XCTestCase {
    private func opened(before: Set<Int>, after: Set<Int>) -> [String] {
        var out: [String] = []
        let done = expectation(description: "decided")
        PrivacyPage.openUnlessAsked("Privacy_Accessibility", before: before, after: 0, boxes: { after }, open: { out.append($0) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { done.fulfill() }
        wait(for: [done], timeout: 2)
        return out
    }

    func testMacOSBoxIsTheOnlyWayInWhileItShows() { XCTAssertEqual(opened(before: [], after: [7]), []) }
    func testNoBoxOpensThePageOnce() { XCTAssertEqual(opened(before: [], after: []), ["Privacy_Accessibility"]) }
    func testAnOldBoxLeftOpenNeverBlocksThePage() { XCTAssertEqual(opened(before: [7], after: [7]), ["Privacy_Accessibility"]) }
}
