import AppKit
import FreefallCore

/// The menu bar drop breathes while Freefall listens (the microphone is open):
/// a soft fade between full and 70% opacity, one cycle per 1.6 s. It
/// only runs while listening, never under System Settings "Reduce motion", and
/// at a low frame rate so it costs next to nothing.
enum MenuBarPulse {
    static let period: TimeInterval = 1.6
    static let framesPerSecond = 10
    /// 70%: at 55% the orange read as brown on a dark menu bar.
    static let lowOpacity: CGFloat = 0.70

    /// 1 at the start of a cycle (full), `lowOpacity` half a cycle later.
    static func opacity(at time: TimeInterval) -> CGFloat {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        let wave = 0.5 + 0.5 * cos(2 * .pi * phase)
        return lowOpacity + (1 - lowOpacity) * CGFloat(wave)
    }

    static func shouldRun(_ activity: MenuBarActivity, reduceMotion: Bool) -> Bool {
        activity.pulses && !reduceMotion
    }
}

extension MenuBarActivity {
    /// Only the listening state pulses: not thinking, working, paused or waiting.
    var pulses: Bool { displayLabel == .listening }
}

/// Owns the pulse timer: it exists only while `MenuBarPulse.shouldRun` says so.
final class MenuBarPulseDriver {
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

    /// Starts or stops the timer for what the menu bar shows now.
    func update(_ activity: MenuBarActivity) {
        if MenuBarPulse.shouldRun(activity, reduceMotion: reduceMotion()) {
            guard timer == nil else { return }
            let t = Timer(timeInterval: 1 / Double(MenuBarPulse.framesPerSecond), repeats: true) { [weak self] _ in
                self?.onFrame()
            }
            t.tolerance = 0.03
            RunLoop.main.add(t, forMode: .common)  // keeps ticking while a menu is open
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// The opacity to draw the drop with right now (1 when it is not pulsing).
    var opacity: CGFloat { isRunning ? MenuBarPulse.opacity(at: clock()) : 1 }
}

/// Whether the screen is being sent somewhere right now: the "Sending ..."
/// branch of `Disclosure.indicator` (connected, working or listening, someone
/// receives it, and Private mode has its app).
enum MenuBarSharing {
    static func isSending(connected: Bool, activity: MenuBarActivity, capture: CaptureMode,
                          targetApp: String?, recipients: [String]) -> Bool {
        guard connected, activity.isActive, !recipients.isEmpty else { return false }
        if capture == .app { return !(targetApp ?? "").isEmpty }
        return true
    }
}

extension AppState {
    /// True while what the tooltip says is "Sending ...", not "Shared ... when you ask".
    var isSharing: Bool {
        MenuBarSharing.isSending(connected: status == .connected, activity: menuBarActivity, capture: captureMode,
                                 targetApp: sharedApp, recipients: recipients(includeLive: live))
    }
}

/// The menu a right-click (or Control-click) on the menu bar drop opens.
enum StatusMenu {
    static func isMenuClick(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags) -> Bool {
        type == .rightMouseUp || modifiers.contains(.control)
    }

    /// Settings and History call what the popover's gear menu calls; Quit is the app's own.
    static func make(target: AnyObject, settings: Selector, history: Selector, updates: UpdateController?) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        if let u = updates {
            let check = NSMenuItem(title: u.menuTitle, action: #selector(UpdateController.menuAction), keyEquivalent: "")
            check.target = u
            check.isEnabled = u.menuEnabled
            m.addItem(check)
            if let old = u.installer.rollbackVersion {
                let back = NSMenuItem(title: "Go back to Freefall \(old)…", action: #selector(UpdateController.rollbackAction),
                                      keyEquivalent: "")
                back.target = u
                m.addItem(back)
            }
            m.addItem(.separator())
        }
        let s = NSMenuItem(title: "Settings…", action: settings, keyEquivalent: ",")
        s.target = target
        m.addItem(s)
        let h = NSMenuItem(title: "History", action: history, keyEquivalent: "")
        h.target = target
        m.addItem(h)
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Freefall", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return m
    }
}
