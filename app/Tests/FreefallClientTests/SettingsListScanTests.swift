import ApplicationServices
import XCTest
@testable import FreefallClient

/// Reading rows out of view in System Settings makes its list jump.
final class SettingsListScanTests: XCTestCase {
    func testSettingsListsAreReadOnScreenOnly() {
        for role in ["AXOutline", "AXTable", "AXList"] {
            XCTAssertEqual(SecureFieldMask.childrenAttribute(role: role, inSettings: true), kAXVisibleRowsAttribute)
            XCTAssertEqual(SecureFieldMask.childrenAttribute(role: role, inSettings: false), kAXChildrenAttribute)
        }
    }

    func testEverythingElseInSettingsIsStillWalked() {
        for role in ["AXWindow", "AXGroup", "AXScrollArea", "AXSheet", "AXRow", ""] {
            XCTAssertEqual(SecureFieldMask.childrenAttribute(role: role, inSettings: true), kAXChildrenAttribute)
        }
    }
}
