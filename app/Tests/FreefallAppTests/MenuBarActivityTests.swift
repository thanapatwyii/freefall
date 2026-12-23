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
private func render(_ look: MenuBarLook, sharing: Bool = false, pulse: CGFloat = 1, shimmer: CGFloat? = nil) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    StatusIcon.image(look: look, sharing: sharing, pulse: pulse, shimmer: shimmer).draw(in: NSRect(x: 0, y: 0, width: 72, height: 72))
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
        for (i, pos) in [0.0, 0.25, 0.5, 0.75, 1.0].enumerated() {
            let data = try #require(render(.active, shimmer: CGFloat(pos)).representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("icon-thinking-shimmer-\(i + 1).png"))
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let low = MenuBarPulse.lowOpacity
        let states: [(String, MenuBarLook, CGFloat)] = [("hollow", .hollow, 1), ("active", .active, 1),
                                                        ("active-pulse-low", .active, low), ("standby", .standby, 1),
                                                        ("done", .done, 1)]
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
    #expect(MenuBarPulse.lowOpacity == 0.70)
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
    #expect(low.a < 0.75 && low.a > 0.65, "the faintest frame is 70%")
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

// MARK: done flash

@Test func aFinishedTaskFlashesGreenButHistoryAndFailuresDoNot() {
    let now = Date()
    func task(_ id: String, _ state: String, ended: Date? = nil) -> TaskRecord {
        TaskRecord(id: id, run: "s/\(id)", title: "t", state: state, started: now.addingTimeInterval(-9), ended: ended, mode: "dry")
    }
    let running = task("a", "active")
    #expect(MenuBarDoneFlash.finished(old: [running], new: [task("a", "done", ended: now)], now: now), "active to done")
    #expect(MenuBarDoneFlash.finished(old: [], new: [task("b", "done", ended: now)], now: now), "first seen already done")
    #expect(!MenuBarDoneFlash.finished(old: [running], new: [task("a", "stopped", ended: now)], now: now), "stopped is not success")
    #expect(!MenuBarDoneFlash.finished(old: [running], new: [running], now: now))
    let old = task("c", "done", ended: now.addingTimeInterval(-3600))
    #expect(!MenuBarDoneFlash.finished(old: [], new: [old], now: now), "history loaded at launch")
    #expect(!MenuBarDoneFlash.finished(old: [old], new: [old], now: now), "already done stays quiet")
}

@Test func theFlashReplacesTheLookOnlyWhileItShows() {
    for label in [BuddyState.idle, .listening, .thinking, .working, .paused] {
        let a = MenuBarActivity(label: label, microphoneOpen: false)
        #expect(MenuBarDoneFlash.look(for: a, flashing: true) == .done)
        #expect(MenuBarDoneFlash.look(for: a, flashing: false) == a.look)
    }
}

@MainActor @Test func theFlashLastsOneSecondThenGoesBack() {
    var now = 100.0
    var changes = 0
    let flash = MenuBarDoneFlashDriver(clock: { now }, onChange: { changes += 1 })
    #expect(!flash.isShowing)
    flash.flash()
    #expect(flash.isShowing && flash.timer != nil && changes == 1)
    now = 100.9
    #expect(flash.isShowing)
    now = 101.0
    #expect(!flash.isShowing, "back to the normal look after 1 s")
    #expect(MenuBarDoneFlash.duration == 1)
}

@Test func theGreenDropIsShadedLikeOrange() {
    let green = render(.done)
    let g = pixel(green, 36, 36)
    #expect(g.g > 0.6 && g.g > g.r && g.g > g.b, "green")
    #expect(g.a > 0.95)
    #expect(luma(pixel(green, 30, 30)) > luma(pixel(green, 44, 44)), "gradient, not a flat fill")
    #expect(!StatusIcon.image(look: .done).isTemplate)
    // The highlight: the upper left of the round body is lighter than the plain gradient at the same spot would be.
    #expect(pixel(green, 36, 36).g > pixel(green, 44, 44).g - 0.5)
    #expect(pixel(render(.done, sharing: true), dotSpot.x, dotSpot.y).a > 0.9, "the sharing dot still shows")
}

// MARK: thinking shimmer

@Test func onlyThinkingShimmers() {
    #expect(MenuBarActivity(label: .thinking, microphoneOpen: false).shimmers)
    for label in [BuddyState.idle, .listening, .working, .waiting, .paused, .done, .error] {
        #expect(!MenuBarActivity(label: label, microphoneOpen: false).shimmers, "\(label)")
    }
    #expect(!MenuBarActivity(label: .idle, microphoneOpen: true).shimmers, "listening does not shimmer")
}

@Test func theShimmerSweepsEveryTwoSecondsAtALowFrameRate() throws {
    #expect(MenuBarShimmer.period == 2)
    #expect(MenuBarShimmer.framesPerSecond <= 12)
    let start = try #require(MenuBarShimmer.position(at: 0))
    let mid = try #require(MenuBarShimmer.position(at: 0.6))
    let end = try #require(MenuBarShimmer.position(at: 1.19))
    #expect(start < 0 && mid > 0.3 && mid < 0.7 && end > 1, "enters at the upper left, leaves at the lower right")
    #expect(MenuBarShimmer.position(at: 1.5) == nil, "rests between sweeps")
    #expect(MenuBarShimmer.position(at: 2.0) == start, "repeats every 2 s")
}

@MainActor @Test func shimmerTimerRunsOnlyWhileThinkingAndNotUnderReduceMotion() {
    var reduce = false
    let driver = MenuBarShimmerDriver(reduceMotion: { reduce }, clock: { 0.6 }, onFrame: {})
    let thinking = MenuBarActivity(label: .thinking, microphoneOpen: false)
    let working = MenuBarActivity(label: .working, microphoneOpen: false)
    #expect(!driver.isRunning && driver.position == nil)
    driver.update(working)
    #expect(!driver.isRunning, "working stays solid")
    driver.update(MenuBarActivity(label: .listening, microphoneOpen: true))
    #expect(!driver.isRunning)
    driver.update(thinking)
    #expect(driver.isRunning && driver.position != nil)
    #expect(driver.timer.map { $0.timeInterval >= 1.0 / 12 } == true, "at most 12 frames a second")
    driver.update(working)
    #expect(driver.timer == nil, "timer stopped when thinking ends")
    reduce = true
    driver.update(thinking)
    #expect(!driver.isRunning && driver.position == nil, "Reduce motion keeps it still")
    #expect(!MenuBarShimmer.shouldRun(thinking, reduceMotion: true))
    #expect(MenuBarShimmer.shouldRun(thinking, reduceMotion: false))
}

@Test func theShimmerBandLightensTheDropWhereItPassesAndNowhereElse() {
    let plain = pixel(render(.active), 36, 36)
    let lit = pixel(render(.active, shimmer: 0.5), 36, 36)
    #expect(luma(lit) > luma(plain) + 0.05, "light on the drop under the band")
    let away = pixel(render(.active, shimmer: -0.25), 36, 36)
    #expect(abs(luma(away) - luma(plain)) < 0.01, "band off the drop changes nothing")
    #expect(pixel(render(.active, shimmer: 0.5), 36, 36).a > 0.95, "stays solid, only lighter")
    #expect(pixel(render(.active, shimmer: 0.5), 4, 4).a < 0.05, "nothing outside the drop")
}

// MARK: tooltip

@Test func theTooltipIsOneShortLine() {
    func tip(_ label: BuddyState, mic: Bool = false, connected: Bool = true, sharing: Bool = false, capture: CaptureMode = .screen,
             app: String? = nil, to: [String] = ["OpenAI"], talk: String = "⌃Space") -> String {
        MenuBarTooltip.text(connected: connected, activity: MenuBarActivity(label: label, microphoneOpen: mic), sharing: sharing,
                            capture: capture, targetApp: app, recipients: to, talk: talk)
    }
    #expect(tip(.idle) == "Freefall: ready · hold ⌃Space to talk")
    #expect(tip(.idle, connected: false) == "Freefall: not connected")
    #expect(tip(.working, sharing: true) == "Freefall: working · screen to OpenAI")
    #expect(tip(.listening, mic: true, sharing: true, capture: .app, app: "Safari") == "Freefall: listening · Safari to OpenAI")
    #expect(tip(.thinking) == "Freefall: thinking")
    var all: [String] = []
    for label in BuddyState.allCases {
        for connected in [true, false] {
            for sharing in [true, false] {
                for to in [[], ["OpenAI"], ["Anthropic", "OpenAI", "Google", "Deepgram"],
                           ["A very long company name Incorporated", "Another quite long company name"]] {
                    all.append(tip(label, mic: label == .listening, connected: connected, sharing: sharing, to: to,
                                   talk: "⌘⌥⇧⌃Space"))
                }
            }
        }
    }
    for line in all {
        #expect(line.count < 60 && !line.contains("\n"), "\(line)")
    }
    #expect(tip(.working, sharing: true, to: ["Anthropic", "OpenAI", "Google", "Deepgram"]) == "Freefall: working · screen to 4 companies")
}

@Test func theTooltipNamesRecipientsOnlyWhileSharing() {
    let off = MenuBarTooltip.text(connected: true, activity: MenuBarActivity(label: .working, microphoneOpen: false), sharing: false,
                                  capture: .screen, targetApp: nil, recipients: ["OpenAI"], talk: "⌃Space")
    #expect(!off.contains("OpenAI"))
}

// MARK: Option-click

@Test func optionClickStopsARunningTaskAndOtherwiseActsLikeAClick() {
    #expect(StatusClick.route(.leftMouseUp, modifiers: .option, taskRunning: true) == .stop)
    #expect(StatusClick.route(.leftMouseUp, modifiers: .option, taskRunning: false) == .toggle, "no task: a normal click")
    #expect(StatusClick.route(.leftMouseUp, modifiers: [], taskRunning: true) == .toggle, "plain click still opens the box")
    #expect(StatusClick.route(.rightMouseUp, modifiers: [], taskRunning: true) == .menu)
    #expect(StatusClick.route(.rightMouseUp, modifiers: .option, taskRunning: true) == .menu, "right-click keeps its menu")
    #expect(StatusClick.route(.leftMouseUp, modifiers: .control, taskRunning: true) == .menu)
    #expect(StatusClick.route(.leftMouseUp, modifiers: .command, taskRunning: true) == .toggle)
}

// MARK: permission card

private func permissions(screen: Bool = true, ax: Bool = true, mic: InputReadiness.Microphone = .allowed,
                         frames: Bool = false) -> InputReadiness.Permissions {
    InputReadiness.Permissions(screenRecording: screen, accessibility: ax, microphone: mic, screenFramesSeen: frames)
}

@Test func theCardListsExactlyWhatIsMissing() {
    #expect(PermissionCard.missing(permissions()).isEmpty)
    #expect(PermissionCard.missing(permissions(screen: false)).map(\.id) == ["screen"])
    #expect(PermissionCard.missing(permissions(screen: false, ax: false, mic: .denied)).map(\.id) == ["screen", "accessibility", "microphone"])
    #expect(PermissionCard.missing(permissions(mic: .notAsked)).map(\.id) == ["microphone"])
    #expect(PermissionCard.missing(permissions(screen: false, frames: true)).isEmpty, "a real frame proves Screen Recording")
}

@Test func eachCardRowOpensItsOwnSettingsPane() {
    let panes = Dictionary(uniqueKeysWithValues: PermissionCard.all.map { ($0.id, $0.pane) })
    #expect(panes == ["screen": "Privacy_ScreenCapture", "accessibility": "Privacy_Accessibility", "microphone": "Privacy_Microphone"])
}

@Test func theCardAppearsAtLaunchOnlyForASetUpAppWithSomethingMissing() {
    let bad = permissions(screen: false)
    #expect(PermissionCard.shouldShow(onboarded: true, quiet: false, permissions: bad))
    #expect(!PermissionCard.shouldShow(onboarded: true, quiet: false, permissions: permissions()), "all granted: no card")
    #expect(!PermissionCard.shouldShow(onboarded: false, quiet: false, permissions: bad), "first run has its onboarding")
    #expect(!PermissionCard.shouldShow(onboarded: true, quiet: true, permissions: bad), "self-test sessions ask for nothing")
}

@Test func aRowTicksOffWhenItsPermissionIsGranted() throws {
    let screen = try #require(PermissionCard.all.first { $0.id == "screen" })
    #expect(!PermissionCard.isGranted(screen, permissions(screen: false)))
    #expect(PermissionCard.isGranted(screen, permissions(screen: true)))
    let missingNow = PermissionCard.missing(permissions(screen: false, ax: false))
    #expect(missingNow.allSatisfy { PermissionCard.isGranted($0, permissions()) }, "all granted: every row ticked, the card closes")
}

/// A stop is shown, then the menu bar rests; work that starts meanwhile stays.
@MainActor @Test func pausedRestsByItselfButNeverOverNewWork() async throws {
    let store = UserDefaults(suiteName: "freefall-paused-rest-\(UUID().uuidString)")!
    let state = AppState(store: store)
    state.brainLabel(.paused, rest: 0.05)
    #expect(state.label == .paused)
    for _ in 0..<100 where state.label == .paused { try await Task.sleep(for: .milliseconds(20)) }
    #expect(state.label == .idle)
    state.brainLabel(.paused, rest: 0.05)
    state.brainLabel(.working)
    try await Task.sleep(for: .milliseconds(200))
    #expect(state.label == .working)
}
