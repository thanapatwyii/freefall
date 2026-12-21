import AppKit
import FreefallClient
import FreefallCore
import Foundation
import Testing
@testable import FreefallApp

@Test func connectedRestingLabelWithClosedMicShowsIdleTemplate() {
    let activity = MenuBarActivity(label: BuddyState(label: "Listening"), microphoneOpen: false)
    #expect(activity.displayLabel == .idle)
    #expect(!activity.isActive)
    #expect(activity.look == .hollow)
    #expect(StatusIcon.image(look: activity.look).isTemplate)
}

@Test(arguments: [BuddyState.idle, .listening])
func openMicShowsListeningEvenBeforeBrainUpdatesLabel(label: BuddyState) {
    let activity = MenuBarActivity(label: label, microphoneOpen: true)
    #expect(activity.displayLabel == .listening)
    #expect(activity.isActive)
}

@Test(arguments: [BuddyState.thinking, .working, .waiting])
func tasksKeepTheirStatusWithTheMicClosed(label: BuddyState) {
    let activity = MenuBarActivity(label: label, microphoneOpen: false)
    #expect(activity.displayLabel == label)
    #expect(activity.isActive)
}

@Test func pausedTaskKeepsItsLabelAndReflectsWhetherTheMicIsOpen() {
    let closed = MenuBarActivity(label: .paused, microphoneOpen: false)
    let open = MenuBarActivity(label: .paused, microphoneOpen: true)
    #expect(closed.displayLabel == .paused)
    #expect(!closed.isActive)
    #expect(open.isActive)
}

@Test(arguments: [BuddyState.idle, .done, .error])
func restingAndFinishedStatesDrawTheHollowLook(label: BuddyState) {
    #expect(MenuBarActivity(label: label, microphoneOpen: false).look == .hollow)
}

@Test func listeningThinkingAndWorkingDrawTheActiveLook() {
    #expect(MenuBarActivity(label: .listening, microphoneOpen: true).look == .active)
    #expect(MenuBarActivity(label: .idle, microphoneOpen: true).look == .active)
    #expect(MenuBarActivity(label: .thinking, microphoneOpen: false).look == .active)
    #expect(MenuBarActivity(label: .working, microphoneOpen: false).look == .active)
}

@Test(arguments: [BuddyState.paused, .waiting])
func pausedAndWaitingDrawTheStandbyLook(label: BuddyState) {
    #expect(MenuBarActivity(label: label, microphoneOpen: false).look == .standby)
}

@Test func onlyTheHollowLookIsATemplateImage() {
    #expect(StatusIcon.image(look: .hollow).isTemplate)
    #expect(!StatusIcon.image(look: .active).isTemplate)
    #expect(!StatusIcon.image(look: .standby).isTemplate)
}

/// Renders a look into a 72x72 bitmap (4x of the 18 pt icon).
private func render(_ look: MenuBarLook, sharing: Bool = false, pulse: CGFloat = 1) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    StatusIcon.image(look: look, sharing: sharing, pulse: pulse).draw(in: NSRect(x: 0, y: 0, width: 72, height: 72))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

private func pixel(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
    let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
}

private func luma(_ p: (r: Double, g: Double, b: Double, a: Double)) -> Double { 0.299 * p.r + 0.587 * p.g + 0.114 * p.b }

@Test func eachLookRendersItsOwnPixels() throws {
    let hollow = render(.hollow), active = render(.active), standby = render(.standby)
    // Bitmap rows run top to bottom. The round body of the drop sits at the
    // lower right of the icon, its point at the upper left.
    #expect(pixel(hollow, 36, 36).a < 0.05, "hollow is stroke only")
    let o = pixel(active, 36, 36)
    #expect(o.r > 0.8 && o.r > o.g && o.g > o.b, "active is orange")
    let a = pixel(standby, 36, 36)
    #expect(a.r > 0.9 && a.g > 0.72 && a.b < 0.4, "standby is yellow")
    for rep in [active, standby] {
        #expect(luma(pixel(rep, 30, 30)) > luma(pixel(rep, 44, 44)), "shaded, not a flat fill")
    }
    if let dir = ProcessInfo.processInfo.environment["FREEFALL_ICON_DUMP"] {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let low = MenuBarPulse.lowOpacity
        let states: [(String, MenuBarLook, CGFloat)] = [("hollow", .hollow, 1), ("active", .active, 1),
                                                        ("active-pulse-low", .active, low), ("standby", .standby, 1)]
        for (name, look, pulse) in states {
            for sharing in [false, true] {
                let rep = render(look, sharing: sharing, pulse: pulse)
                let data = try #require(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("icon-\(name)\(sharing ? "-dot" : "").png"))
            }
        }
    }
}

// MARK: pulse

@Test func onlyListeningPulses() {
    #expect(MenuBarActivity(label: .idle, microphoneOpen: true).pulses)
    #expect(MenuBarActivity(label: .listening, microphoneOpen: true).pulses)
    for label in [BuddyState.idle, .listening, .done, .error, .thinking, .working, .waiting, .paused] {
        #expect(!MenuBarActivity(label: label, microphoneOpen: false).pulses, "\(label) with the mic closed")
    }
    for label in [BuddyState.thinking, .working, .waiting, .paused] {
        #expect(!MenuBarActivity(label: label, microphoneOpen: true).pulses, "\(label) is not the listening state")
    }
}

@Test func pulseIsOffUnderReduceMotion() {
    let listening = MenuBarActivity(label: .listening, microphoneOpen: true)
    #expect(MenuBarPulse.shouldRun(listening, reduceMotion: false))
    #expect(!MenuBarPulse.shouldRun(listening, reduceMotion: true))
    #expect(!MenuBarPulse.shouldRun(MenuBarActivity(label: .working, microphoneOpen: false), reduceMotion: false))
}

@Test func pulseCycleIsSlowAndSoft() {
    #expect(MenuBarPulse.period == 1.6)
    #expect(MenuBarPulse.framesPerSecond <= 12)
    #expect(MenuBarPulse.opacity(at: 0) == 1)
    #expect(abs(MenuBarPulse.opacity(at: 0.8) - MenuBarPulse.lowOpacity) < 0.001)
    #expect(abs(MenuBarPulse.opacity(at: 1.6) - 1) < 0.001, "one cycle is 1.6 s")
    for i in 0..<160 {
        let o = MenuBarPulse.opacity(at: Double(i) / 100)
        #expect(o >= MenuBarPulse.lowOpacity - 0.001 && o <= 1.001)
    }
}

@MainActor @Test func pulseTimerRunsOnlyWhileListeningAndNotUnderReduceMotion() {
    var reduce = false
    let driver = MenuBarPulseDriver(reduceMotion: { reduce }, clock: { 0.8 }, onFrame: {})
    let listening = MenuBarActivity(label: .listening, microphoneOpen: true)
    let working = MenuBarActivity(label: .working, microphoneOpen: false)
    #expect(!driver.isRunning, "idle at start")
    #expect(driver.opacity == 1)
    driver.update(working)
    #expect(!driver.isRunning, "working does not pulse")
    driver.update(listening)
    #expect(driver.isRunning, "listening pulses")
    #expect(abs(driver.opacity - MenuBarPulse.lowOpacity) < 0.001)
    #expect(driver.timer.map { $0.timeInterval >= 1.0 / 12 } == true, "at most 12 frames a second")
    driver.update(working)
    #expect(!driver.isRunning, "timer stopped when listening ends")
    #expect(driver.timer == nil)
    reduce = true
    driver.update(listening)
    #expect(!driver.isRunning, "Reduce motion keeps it still")
    #expect(driver.opacity == 1)
    reduce = false
    driver.update(listening)
    #expect(driver.isRunning)
    driver.update(MenuBarActivity(label: .idle, microphoneOpen: false))
    #expect(!driver.isRunning)
}

@Test func theActiveDropIsFainterAtTheLowFrameThanTheHighFrame() {
    let high = pixel(render(.active, pulse: 1), 36, 36)
    let low = pixel(render(.active, pulse: MenuBarPulse.lowOpacity), 36, 36)
    #expect(high.a > 0.95)
    #expect(low.a < 0.7 && low.a > 0.4)
    // Hollow and standby ignore the pulse.
    #expect(pixel(render(.standby, pulse: 0.3), 36, 36).a > 0.95)
}

// MARK: sharing dot

private let dotSpot = (x: 58, y: 14)  // the corner dot, in the 72x72 bitmap

@Test(arguments: [MenuBarLook.hollow, .active, .standby])
func theSharingDotShowsOnlyWhileSharing(look: MenuBarLook) {
    #expect(pixel(render(look), dotSpot.x, dotSpot.y).a < 0.05, "no dot when nothing is sent")
    let dot = pixel(render(look, sharing: true), dotSpot.x, dotSpot.y)
    #expect(dot.a > 0.9, "dot when sharing")
    if look != .hollow { #expect(dot.b > dot.g && dot.r > dot.g, "purple dot on the coloured drops") }
    // The drop itself is where it was.
    let centre = pixel(render(look, sharing: true), 36, 36), before = pixel(render(look), 36, 36)
    #expect(abs(centre.a - before.a) < 0.05)
}

@Test func theDotKeepsWhenTheDropPulses() {
    let dot = pixel(render(.active, sharing: true, pulse: MenuBarPulse.lowOpacity), dotSpot.x, dotSpot.y)
    #expect(dot.a > 0.9)
}

@Test func sharingMeansConnectedActiveAndSomeoneReceives() {
    let working = MenuBarActivity(label: .working, microphoneOpen: false)
    let idle = MenuBarActivity(label: .idle, microphoneOpen: false)
    func sending(_ a: MenuBarActivity, connected: Bool = true, capture: CaptureMode = .screen, app: String? = nil,
                 to: [String] = ["OpenAI"]) -> Bool {
        MenuBarSharing.isSending(connected: connected, activity: a, capture: capture, targetApp: app, recipients: to)
    }
    #expect(sending(working))
    #expect(sending(MenuBarActivity(label: .listening, microphoneOpen: true)))
    #expect(!sending(idle), "idle: shared only when you ask")
    #expect(!sending(working, connected: false))
    #expect(!sending(working, to: []), "everything stays on this Mac")
    #expect(!sending(working, capture: .app, app: nil), "Private mode with no app picked")
    #expect(sending(working, capture: .app, app: "Safari"))
}

@Test func theDotsStateMatchesTheTooltipWording() {
    // Sharing is exactly when the indicator sentence says "Sending".
    let working = MenuBarActivity(label: .working, microphoneOpen: false)
    for (capture, app, to, active) in [(CaptureMode.screen, nil as String?, ["OpenAI"], true), (.screen, nil, ["OpenAI"], false),
                                        (.screen, nil, [], true), (.app, "Safari", ["OpenAI"], true), (.app, nil, ["OpenAI"], true)] {
        let text = Disclosure.indicator(capture: capture, targetApp: app, recipients: to, active: active)
        let activity = active ? working : MenuBarActivity(label: .idle, microphoneOpen: false)
        let sharing = MenuBarSharing.isSending(connected: true, activity: activity, capture: capture, targetApp: app, recipients: to)
        #expect(sharing == (text.contains("Sending") || text.contains("sending")), "\(text)")
    }
}

// MARK: right-click menu

@Test func rightClickAndControlClickOpenTheMenuButLeftClickDoesNot() {
    #expect(StatusMenu.isMenuClick(.rightMouseUp, modifiers: []))
    #expect(StatusMenu.isMenuClick(.leftMouseUp, modifiers: .control))
    #expect(!StatusMenu.isMenuClick(.leftMouseUp, modifiers: []))
    #expect(!StatusMenu.isMenuClick(.leftMouseUp, modifiers: .command))
}

private final class MenuTarget: NSObject {
    @objc func settings() {}
    @objc func history() {}
}

@MainActor @Test func theRightClickMenuHasSettingsHistoryAndQuit() throws {
    let target = MenuTarget()
    let menu = StatusMenu.make(target: target, settings: #selector(MenuTarget.settings), history: #selector(MenuTarget.history),
                               updates: nil)
    let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
    #expect(titles == ["Settings…", "History", "Quit Freefall"])
    let history = try #require(menu.items.first { $0.title == "History" })
    #expect(history.action == #selector(MenuTarget.history) && history.target === target)
    let settings = try #require(menu.items.first { $0.title == "Settings…" })
    #expect(settings.action == #selector(MenuTarget.settings) && settings.target === target)
    #expect(menu.items.last?.action == #selector(NSApplication.terminate(_:)))
}
