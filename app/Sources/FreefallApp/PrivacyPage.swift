import AppKit

/// Opens a Privacy & Security page once per click. macOS's own permission box
/// has an Open System Settings button: opening the page behind that box as well
/// loads the list twice, and it jumps back while the user is scrolling it.
enum PrivacyPage {
    /// The processes that draw macOS's permission boxes.
    static let boxOwners: Set<String> = ["com.apple.accessibility.universalAccessAuthWarn", "com.apple.UserNotificationCenter"]

    static func open(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }

    /// Call right after asking macOS: its box leads to the page. No new box (already answered once): open the page here.
    /// `before` is the boxes up before asking, so an old box left open never keeps the page away.
    static func openUnlessAsked(_ pane: String, before: Set<Int>, after delay: TimeInterval = 1, boxes: @escaping () -> Set<Int> = { PrivacyPage.boxes() },
                                open: @escaping (String) -> Void = { PrivacyPage.open($0) }) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if boxes().isSubset(of: before) { open(pane) } }
    }

    /// The permission boxes on screen now, by window number.
    static func boxes() -> Set<Int> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(list.compactMap { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, boxOwners.contains(id) else { return nil }
            return w[kCGWindowNumber as String] as? Int
        })
    }
}
