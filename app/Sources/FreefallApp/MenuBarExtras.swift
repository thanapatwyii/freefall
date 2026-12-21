import AppKit
import FreefallClient
import FreefallCore

// Small extras on the menu bar drop: the green done flash, the thinking
// shimmer, the short tooltip and the Option-click that stops a task.

// MARK: done flash

/// A task that finished successfully turns the drop green for one second.
enum MenuBarDoneFlash {
    static let duration: TimeInterval = 1
    /// A finished task counts as "just now" when it ended this recently; older
    /// ones are history loaded at launch.
    static let freshWindow: TimeInterval = 3

    /// True when `new` holds a task that finished with success since `old`.
    static func finished(old: [TaskRecord], new: [TaskRecord], now: Date = Date()) -> Bool {
        let before = Dictionary(old.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        return new.contains { t in
            guard t.landed else { return false }
            if let was = before[t.id] { return was != "done" }
            return t.ended.map { now.timeIntervalSince($0) <= freshWindow } ?? false
        }
    }

    /// The look to draw: green while the flash shows, else the state's own look.
    static func look(for activity: MenuBarActivity, flashing: Bool) -> MenuBarLook {
        flashing ? .done : activity.look
    }
}

/// Owns the one-second green flash. Its single timer exists only during the flash.
final class MenuBarDoneFlashDriver {
    private(set) var timer: Timer?
    private var until: TimeInterval?
    private let clock: () -> TimeInterval
    private let onChange: () -> Void

    init(clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }, onChange: @escaping () -> Void) {
        self.clock = clock
        self.onChange = onChange
    }

    deinit { timer?.invalidate() }

    var isShowing: Bool { until.map { clock() < $0 } ?? false }

    func flash() {
        until = clock() + MenuBarDoneFlash.duration
        timer?.invalidate()
        let t = Timer(timeInterval: MenuBarDoneFlash.duration, repeats: false) { [weak self] _ in self?.end() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        onChange()
    }

    private func end() {
        timer = nil
        until = nil
        onChange()
    }
}

// MARK: thinking shimmer

/// While Freefall thinks (not listening, not working) a soft band of light
/// sweeps across the drop about every 2 s, at a low frame rate. Working stays solid.
enum MenuBarShimmer {
    static let period: TimeInterval = 2
    static let framesPerSecond = 10
    /// The sweep takes this long; the rest of the period the drop rests.
    static let sweepDuration: TimeInterval = 1.2

    /// Where the band centre is along the drop (0 = upper left, 1 = lower right), nil while resting.
    static func position(at time: TimeInterval) -> CGFloat? {
        let t = time.truncatingRemainder(dividingBy: period)
        guard t < sweepDuration else { return nil }
        let f = CGFloat(t / sweepDuration)
        return -0.25 + 1.5 * f
    }

    static func shouldRun(_ activity: MenuBarActivity, reduceMotion: Bool) -> Bool {
        activity.shimmers && !reduceMotion
    }
}

extension MenuBarActivity {
    /// Only the thinking state shimmers.
    var shimmers: Bool { displayLabel == .thinking }
}

/// Owns the shimmer timer: it exists only while `MenuBarShimmer.shouldRun` says so.
final class MenuBarShimmerDriver {
    private(set) var timer: Timer?
    var isRunning: Bool { timer != nil }
    private let reduceMotion: () -> Bool
    private let clock: () -> TimeInterval
    private let onFrame: () -> Void

    init(reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
         onFrame: @escaping () -> Void) {
        self.reduceMotion = reduceMotion
        self.clock = clock
        self.onFrame = onFrame
    }

    deinit { timer?.invalidate() }

    func update(_ activity: MenuBarActivity) {
        if MenuBarShimmer.shouldRun(activity, reduceMotion: reduceMotion()) {
            guard timer == nil else { return }
            let t = Timer(timeInterval: 1 / Double(MenuBarShimmer.framesPerSecond), repeats: true) { [weak self] _ in
                self?.onFrame()
            }
            t.tolerance = 0.03
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// The band position to draw now (nil when not shimmering or resting).
    var position: CGFloat? { isRunning ? MenuBarShimmer.position(at: clock()) : nil }
}

// MARK: tooltip

/// The drop's tooltip: one line under 60 characters. The accessibility label keeps the full sentence.
enum MenuBarTooltip {
    static let limit = 60

    static func text(connected: Bool, activity: MenuBarActivity, sharing: Bool, capture: CaptureMode,
                     targetApp: String?, recipients: [String], talk: String) -> String {
        guard connected else { return fit("Freefall: not connected") }
        let word = activity.displayLabel.word.lowercased()
        let state = word.isEmpty ? "ready" : word
        var line = "Freefall: \(state)"
        if sharing, !recipients.isEmpty {
            let what = capture == .app ? (targetApp ?? "app") : "screen"
            for who in [recipients.joined(separator: ", "), recipients.count == 1 ? recipients[0] : "\(recipients.count) companies"] {
                let candidate = "\(line) · \(what) to \(who)"
                if candidate.count < limit { return candidate }
            }
            return fit("\(line) · sharing")
        }
        if word.isEmpty, "\(line) · hold \(talk) to talk".count < limit { line += " · hold \(talk) to talk" }
        return fit(line)
    }

    private static func fit(_ s: String) -> String {
        s.count < limit ? s : String(s.prefix(limit - 2)) + "…"
    }
}

// MARK: click routing

/// What a click on the menu bar drop does.
enum StatusClick: Equatable {
    case menu, stop, toggle

    /// Right-click and Control-click open the menu; Option-click stops a running
    /// task; anything else opens or closes the command box.
    static func route(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags, taskRunning: Bool) -> StatusClick {
        if StatusMenu.isMenuClick(type, modifiers: modifiers) { return .menu }
        if modifiers.contains(.option), taskRunning { return .stop }
        return .toggle
    }
}

extension AppState {
    /// A task is running now: the brain has an active one, or it is thinking or working.
    var taskRunning: Bool {
        status == .connected && (current != nil || [BuddyState.thinking, .working].contains(menuBarActivity.displayLabel))
    }
}
