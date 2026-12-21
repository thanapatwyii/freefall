import AppKit
import Carbon
import Combine
import FreefallClient
import FreefallCore
import SwiftUI

// Freefall: menu-bar app. The Drop lives on screen; this shell is the quiet
// utility around it (popover, onboarding, settings, history).
//
//   Freefall.app                      normal launch
//   FreefallApp --shot popover|onboarding|settings|history [--theme light|dark] [--frame-file PATH]
//                                     render one window with sample data for screenshots
//                                     (no brain connection, no microphone, no prompts)
//   Freefall --self-test DIR          onboarding to the Demo model and a dry run with the
//                                     app's own brain, settings isolated (see SelfTest.swift)
//   FreefallApp --render-onboarding DIR
//                                     every onboarding screen to PNG (ImageRenderer, light
//                                     and dark); needs no visible screen

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let state = AppState.shared
    var statusItem: NSStatusItem?
    let popover = NSPopover()
    var windows: [String: NSWindow] = [:]
    var hotkey: Hotkey?
    var stopHotkey: Hotkey?
    var openHotkey: Hotkey?
    /// The command box as a floating window, when the menu-bar icon cannot hold the popover.
    var commandPanel: NSPanel?
    /// Handy dictations that read as commands become a "Send to Freefall?" card.
    let handyWatch = HandyWatch()
    let handyPanel = HandyOfferPanel()
    private var indicatorObserver: AnyCancellable?
    /// The listening pulse on the menu bar drop (a timer that exists only while listening).
    private lazy var pulse = MenuBarPulseDriver(onFrame: { [weak self] in self?.refreshIcon() })
    /// The thinking shimmer (a timer that exists only while thinking).
    private lazy var shimmer = MenuBarShimmerDriver(onFrame: { [weak self] in self?.refreshIcon() })
    /// The one-second green flash when a task finishes.
    private lazy var doneFlash = MenuBarDoneFlashDriver(onChange: { [weak self] in self?.refreshIcon() })
    private var lastTasks: [TaskRecord] = []
    private var tasksObserver: AnyCancellable?
    private var reduceMotionObserver: NSObjectProtocol?
    /// Built-in updates (design: src/freefall/update.py): nothing is asked until the user clicks
    /// "Check for Updates…" or turns on the daily check.
    var updates: UpdateController?
    let updateItem = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")

    /// An accessory app shows no menu bar, but AppKit still finds the editing shortcuts
    /// (Cmd+V, Cmd+C, Cmd+A, Cmd+Z) through the main menu's key equivalents. Without one,
    /// nothing sends them to the focused field, so a key could not be pasted.
    func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        updateItem.target = updates
        updateItem.action = #selector(UpdateController.menuAction)
        appMenu.addItem(updateItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Freefall", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Apps a crashed or killed run asked for their accessibility tree go back first.
        try? FileManager.default.createDirectory(at: UpdateController.profile, withIntermediateDirectories: true)
        SecureFieldMask.manualStateFile = UpdateController.profile.appendingPathComponent("manual-accessibility.json")
        SecureFieldMask.restoreAfterCrash()
        let u = UpdateController(state: state)
        u.changed = { [weak self] in self?.refreshUpdateItem() }
        state.openUpdate = { [weak self, weak u] in
            self?.popover.performClose(nil)
            u?.menuAction()
        }
        updates = u
        installMenu()
        u.start()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.image(look: .hollow, connected: false)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.setAccessibilityLabel("Freefall")
        statusItem = item
        reduceMotionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshIndicator()
        }

        popover.behavior = .transient
        popover.delegate = self

        state.overlay.model.visible = state.showBuddy
        state.overlay.model.followPointer = false
        state.overlay.show()
        indicatorObserver = state.$status.combineLatest(state.$live, state.$captureMode, state.$privateApp)
            .combineLatest(state.$label, state.$listening)
            .sink { [weak self] _ in
                // Published emits before the properties are set.
                DispatchQueue.main.async { self?.refreshIndicator() }
            }
        lastTasks = state.tasks
        tasksObserver = state.$tasks.sink { [weak self] new in
            guard let self else { return }
            if MenuBarDoneFlash.finished(old: self.lastTasks, new: new) { self.doneFlash.flash() }
            self.lastTasks = new
        }
        state.showDisclosure = { [weak self] in
            guard let self, self.windows["onboarding"]?.isVisible != true else { return }
            self.show("disclosure")
        }

        state.runOnboarding = { [weak self] in self?.rerunOnboarding() }
        handyWatch.offer = { [weak self] _, request in
            guard let self, self.state.handyOffers, self.state.onboarded else { return }
            self.handyPanel.show(request: request) { [weak self] in self?.state.ask(request) }
        }
        state.handyOffersChanged = { [weak self] in self?.refreshHandyWatch() }
        refreshHandyWatch()
        state.shortcutsChanged = { [weak self] in self?.registerShortcuts() }
        registerShortcuts()
        state.recordStatus()  // what `freefall-client doctor` reports for this app, not for a terminal
        // Look for a signed-in Codex CLI up front, so a user on the Demo model
        // or without a key is offered the ChatGPT plan without opening Settings.
        // A provider the user never chose is the first model that works here
        // (ModelChoice.firstWorking); the slow checks finish before connecting.
        if !state.onboarded {
            state.pickFirstModel {}
            show("onboarding")
        } else {
            if PermissionCard.shouldShow(onboarded: true, quiet: state.quietSessions, permissions: PermissionsModel.current) {
                show("permissions")
            }
            state.pickFirstModel { [weak self] in
                guard let self else { return }
                if self.state.modelOffer != nil, self.state.chatgptSignIn == .unchecked { self.state.checkChatGPTPlan() }
                self.state.connect()
            }
        }
    }

    /// Settings > General > Run onboarding again: a fresh flow from the welcome.
    /// The consent already given stays; the disclosure page asks again only for a new company.
    func rerunOnboarding() {
        windows["settings"]?.close()
        windows["onboarding"]?.close()
        windows["onboarding"] = nil
        show("onboarding")
    }

    /// Opening Freefall again (Dock, Finder, Spotlight) opens the command box,
    /// so it is reachable even when the menu-bar icon hides behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !state.onboarded { show("onboarding") } else { openCommandBox() }
        return false
    }

    /// The command box: the popover under the menu-bar icon when the icon is
    /// on screen and clear of the notch, else a floating window (CommandBox).
    func openCommandBox() {
        NSApp.activate(ignoringOtherApps: true)
        showCommandBox()
    }

    /// The menu-bar click and the open shortcut both come here. The popover
    /// is sized for the screen of the icon before it is shown, and checked
    /// once shown: if any of it is outside that screen's visible frame
    /// (under the menu bar, behind the notch, past an edge), the floating
    /// window opens on that screen instead (public #1007, #854).
    func showCommandBox() {
        guard !popover.isShown else { return }
        if let p = commandPanel, p.isVisible {  // already open, maybe because the popover did not fit
            p.makeKeyAndOrderFront(nil)
            return
        }
        guard commandBoxPresentation == .popover, let b = statusItem?.button, let screen = b.window?.screen else {
            showCommandPanel()
            return
        }
        commandPanel?.close()
        popover.contentViewController = commandView(on: screen).makeController()
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        PopoverBackdrop.install(in: popover)
    }

    func commandView(on screen: NSScreen) -> PopoverView {
        PopoverView(state: state, openSettings: { [weak self] in self?.show("settings") },
                    openHistory: { [weak self] in self?.show("history") },
                    maximumHeight: CommandBox.maxHeight(visibleFrame: screen.visibleFrame))
    }

    /// Watches the shown popover's window; AppKit can move or grow it after
    /// it opens (the opening animation, content that grows).
    private var popoverWatch: [NSObjectProtocol] = []

    func refreshHandyWatch() {
        if state.handyOffers && handyWatch.available { handyWatch.start() } else { handyWatch.stop(); handyPanel.close() }
    }

    func popoverDidShow(_ notification: Notification) {
        guard let w = popover.contentViewController?.view.window else { return }
        let check: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.keepPopoverOnScreen() }
        }
        popoverWatch = [NSWindow.didResizeNotification, NSWindow.didMoveNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: w, queue: .main, using: check)
        }
        keepPopoverOnScreen()
    }

    func popoverDidClose(_ notification: Notification) {
        popoverWatch.forEach(NotificationCenter.default.removeObserver)
        popoverWatch = []
    }

    /// The popover's content (the box under its arrow) must lie inside the
    /// visible frame of its screen; otherwise it gives way to the floating
    /// window there, which is always placed inside it.
    func keepPopoverOnScreen() {
        guard popover.isShown, let v = popover.contentViewController?.view, let w = v.window,
              let screen = w.screen ?? statusItem?.button?.window?.screen else { return }
        let content = w.convertToScreen(v.convert(v.bounds, to: nil))
        if CommandBox.fits(content, in: screen.visibleFrame) { return }
        popover.performClose(nil)
        showCommandPanel(on: screen)
    }

    /// macOS acts on this shortcut itself: an input-source shortcut
    /// (symbolic hotkeys 60 and 61) with more than one keyboard input source.
    func systemHolds(_ s: Shortcut) -> Bool {
        SystemShortcuts.holds(s, symbolicHotKeys: AppState.symbolicHotKeys, keyboardSources: AppState.keyboardSources)
    }

    var commandBoxPresentation: CommandBox.Presentation {
        guard let b = statusItem?.button, let w = b.window else { return .floating }
        let frame = w.convertToScreen(b.convert(b.bounds, to: nil))
        let screen = w.screen
        let notch = screen.flatMap { CommandBox.notch(leftArea: $0.auxiliaryTopLeftArea, rightArea: $0.auxiliaryTopRightArea) }
        return CommandBox.presentation(button: frame, visible: w.occlusionState.contains(.visible),
                                       screen: screen?.frame, notch: notch)
    }

    /// Keeps the floating window inside its screen's visible frame as its
    /// content grows (an NSWindow grows up from its bottom edge); removed
    /// when the window closes.
    private var panelWatch: [NSObjectProtocol] = []

    /// The floating command box, on `screen` or else the screen the pointer
    /// is on, sized for it and placed inside its visible frame. Freefall is
    /// made the active app first, so typing and Esc go to the box even when
    /// it opens from a menu-bar click (or the popover fallback) while
    /// another app is in front.
    func showCommandPanel(on screen: NSScreen? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        popover.performClose(nil)
        if let p = commandPanel, p.isVisible, screen == nil || p.screen == screen {
            p.makeKeyAndOrderFront(nil)
            return
        }
        commandPanel?.close()
        let screens = NSScreen.screens
        let pointer = CommandBox.visibleFrame(at: NSEvent.mouseLocation, screens: screens.map { ($0.frame, $0.visibleFrame) })
        guard let screen = screen ?? screens.first(where: { $0.visibleFrame == pointer }) ?? NSScreen.main else { return }
        let host = NSHostingController(rootView: commandView(on: screen).background(P.surface))
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)  // placed from its real size, as the popover
        let p = NSPanel(contentViewController: host)
        p.styleMask = [.titled, .closable, .fullSizeContentView]
        p.title = "Freefall"
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.setAccessibilityLabel("Freefall command box")
        p.setFrameOrigin(CommandBox.floatingOrigin(size: p.frame.size, visibleFrame: screen.visibleFrame))
        stopPanelWatch()
        let center = NotificationCenter.default
        panelWatch = [
            center.addObserver(forName: NSWindow.didResizeNotification, object: p, queue: .main) { [weak p] _ in
                MainActor.assumeIsolated {
                    guard let p else { return }
                    let inside = CommandBox.clamped(p.frame, to: (p.screen ?? screen).visibleFrame)
                    if inside != p.frame { p.setFrame(inside, display: true) }
                }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    // Only this window's close: a replaced window's close must not drop the new one's watch.
                    guard let self, (note.object as? NSWindow) === self.commandPanel else { return }
                    self.stopPanelWatch()
                }
            },
        ]
        commandPanel = p
        p.makeKeyAndOrderFront(nil)
    }

    func stopPanelWatch() {
        panelWatch.forEach(NotificationCenter.default.removeObserver)
        panelWatch = []
    }

    /// Talk (hold), open the command box, and the optional extra stop
    /// shortcut, from Settings. Esc twice is separate (the input tap) and always on.
    func registerShortcuts() {
        hotkey = nil
        stopHotkey = nil
        openHotkey = nil
        var taken: [String] = []
        let talk = state.companion.talk
        refreshIndicator()  // the tooltip names the chosen talk shortcut
        let h = Hotkey(id: 1, keyCode: UInt32(talk.keyCode), modifiers: talk.carbonModifiers,
                       down: { [weak self] in self?.state.startListening() },
                       up: { [weak self] in self?.state.stopListening() })
        if h.registered { hotkey = h } else { taken.append(talk.display) }
        if let stop = state.companion.stop {
            let s = Hotkey(id: 2, keyCode: UInt32(stop.keyCode), modifiers: stop.carbonModifiers,
                           down: { [weak self] in self?.state.stop() }, up: {})
            if s.registered { stopHotkey = s } else { taken.append(stop.display) }
        }
        // The open shortcut: refused when it is the talk or stop shortcut, or
        // one macOS holds itself; said so in Settings and onboarding.
        let c = state.companion
        var openProblem = CommandBox.openShortcutProblem(open: c.open, talk: c.talk, stop: c.stop,
                                                         systemHeld: c.open.map(systemHolds) ?? false)
        if let open = c.open, openProblem == nil {
            let o = Hotkey(id: 3, keyCode: UInt32(open.keyCode), modifiers: open.carbonModifiers,
                           down: { [weak self] in self?.openCommandBox() }, up: {})
            if o.registered {
                openHotkey = o
            } else {
                openProblem = CommandBox.openShortcutProblem(open: open, talk: c.talk, stop: c.stop,
                                                             systemHeld: false, registered: false)
            }
        }
        state.openShortcutNote = openProblem
        let held = systemHolds(talk)
        state.shortcutNote = !taken.isEmpty
            ? "\(taken.joined(separator: " and ")) is already used by another app. Pick another shortcut."
            : (held ? SystemShortcuts.note(talk) : nil)
    }

    func applicationWillTerminate(_ n: Notification) {
        state.session?.close()
        state.cancelChatGPTSignIn?()  // a `codex login` still waiting stops with the app
        state.brain.stop()  // only stops a brain this app started
        SecureFieldMask.restoreManualAccessibility()  // Electron apps and browsers go back as they were
    }

    /// Icon only: hollow at rest, an orange drop while listening or working,
    /// an amber one while paused or waiting. The tooltip and accessibility label
    /// say what is sent and to whom.
    func refreshIndicator() {
        guard let item = statusItem, let b = item.button else { return }
        let activity = state.menuBarActivity
        let connected = state.status == .connected
        item.length = NSStatusItem.squareLength
        b.title = ""
        b.imagePosition = .imageOnly
        pulse.update(activity)
        shimmer.update(activity)
        refreshIcon()
        let label = activity.displayLabel
        let word = label == .idle ? "" : ", \(label.word)"
        b.toolTip = MenuBarTooltip.text(connected: connected, activity: activity, sharing: state.isSharing,
                                        capture: state.captureMode, targetApp: state.sharedApp,
                                        recipients: state.recipients(includeLive: state.live),
                                        talk: state.companion.talk.display)
        if connected {
            b.setAccessibilityLabel("Freefall\(word). \(state.sendingText)")
        } else {
            b.setAccessibilityLabel("Freefall\(word)")
        }
    }

    /// Draws the drop for the current state: its look, the listening pulse, and the
    /// sharing dot while the screen is being sent. Called on every pulse frame.
    func refreshIcon() {
        guard let b = statusItem?.button else { return }
        let look = MenuBarDoneFlash.look(for: state.menuBarActivity, flashing: doneFlash.isShowing)
        b.image = StatusIcon.image(look: look, connected: state.status == .connected,
                                   sharing: state.isSharing, pulse: pulse.opacity, shimmer: shimmer.position)
    }

    @objc func togglePopover() {
        guard let b = statusItem?.button else { return }
        if let e = NSApp.currentEvent {
            switch StatusClick.route(e.type, modifiers: e.modifierFlags, taskRunning: state.taskRunning) {
            case .menu:
                popover.performClose(nil)
                statusMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
                return
            case .stop:
                state.stop()  // the same Stop as the popover's button
                return
            case .toggle: break
            }
        }
        if popover.isShown {
            popover.performClose(nil)
        } else if let p = commandPanel, p.isVisible {
            p.close()
        } else {
            showCommandBox()
        }
    }

    /// Right-click (or Control-click) on the menu-bar icon.
    func statusMenu() -> NSMenu {
        StatusMenu.make(target: self, settings: #selector(openSettingsWindow), history: #selector(openHistoryWindow), updates: updates)
    }

    @objc func openSettingsWindow() { show("settings") }
    @objc func openHistoryWindow() { show("history") }

    /// The app menu's update item follows the update phase (title, progress, enabled).
    func refreshUpdateItem() {
        guard let u = updates else { return }
        updateItem.title = u.menuTitle
        updateItem.isEnabled = u.menuEnabled
    }

    func show(_ name: String) {
        popover.performClose(nil)
        if let w = windows[name] {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = AppWindows.make(name, state: state) { [weak self] in
            self?.windows[name]?.close()
            if name != "disclosure", name != "permissions" { self?.state.connect() }  // accepting connects by itself
        }
        w.isReleasedWhenClosed = false
        if name == "permissions" {  // its live check stops with the window
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                self?.windows["permissions"] = nil
                if let token { NotificationCenter.default.removeObserver(token) }
            }
        }
        w.center()
        windows[name] = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum AppWindows {
    static func make(_ name: String, state: AppState, onboardingDone: @escaping () -> Void = {}) -> NSWindow {
        let view: AnyView
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        var title = "Freefall"
        switch name {
        case "onboarding":
            // A first run picks up where it left off (a relaunch for Screen
            // Recording); Run onboarding again starts from the agent page.
            let flow = state.onboarded ? OnboardingFlow()
                : OnboardingFlow.resume(saved: state.onboardingResumeStep,
                                        .init(consentCovered: state.disclosureAccepted,
                                              permissionsGranted: PermissionsModel.allGranted))
            view = AnyView(OnboardingView(state: state, flow: flow, finish: onboardingDone))
            style.insert(.fullSizeContentView)
        case "settings":
            view = AnyView(SettingsView(state: state))
            title = "Settings"
            style.insert(.fullSizeContentView)
        case "history":
            view = AnyView(HistoryView(state: state))
            title = "History"
            style.insert(.fullSizeContentView)
        case "permissions":
            view = AnyView(PermissionCardView(items: PermissionCard.missing(PermissionsModel.current), done: onboardingDone))
            style = [.titled, .closable]
            title = "Freefall permissions"
        case "disclosure":
            view = AnyView(DisclosureView(state: state, done: onboardingDone))
            title = "What Freefall sends"
        default:
            view = AnyView(PopoverView(state: state).background(.regularMaterial))
        }
        let host = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: host)
        w.styleMask = style
        w.title = title
        if name == "onboarding" {
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
        }
        if name == "settings" || name == "history" {
            // Quiet chrome like the mock: no visible title, content runs under the bar.
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
        }
        return w
    }
}

/// Menu-bar icon: a template outline at rest, a shaded orange drop while
/// listening or working, a shaded amber one while paused or waiting, and a
/// shaded green one for a second when a task finishes.
enum StatusIcon {
    /// `pulse` is the opacity of the drop while it breathes (1 = full); only the
    /// active look uses it. `sharing` adds the dot on the upper right corner.
    static func image(look: MenuBarLook, connected: Bool = true, sharing: Bool = false, pulse: CGFloat = 1,
                      shimmer: CGFloat? = nil) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: true) { _ in
            let k: CGFloat = 14 / 28
            let p = NSBezierPath()
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: 2 + x * k, y: 2 + y * k) }
            p.move(to: pt(3, 3))
            p.line(to: pt(18.43, 7.34))
            p.appendArc(withCenter: pt(16, 16), radius: 9 * k, startAngle: atan2(7.34 - 16, 18.43 - 16) * 180 / .pi,
                        endAngle: atan2(18.43 - 16, 7.34 - 16) * 180 / .pi, clockwise: false)
            p.close()
            // The sharing dot: the system's screen-recording purple on the coloured drops, plain
            // template black on the hollow one (the menu bar tints it).
            func drawDot() {
                guard sharing else { return }
                let r: CGFloat = 2.6
                let dot = NSBezierPath(ovalIn: NSRect(x: 14.6 - r, y: 3.4 - r, width: 2 * r, height: 2 * r))
                if look == .hollow {
                    NSColor.black.setFill()
                    dot.fill()
                } else {
                    NSColor(hex: 0xAF52DE).setFill()
                    dot.fill()
                    NSColor.black.withAlphaComponent(0.35).setStroke()
                    dot.lineWidth = 0.8
                    dot.stroke()
                }
            }
            if look == .hollow {
                p.lineWidth = 1.4
                NSColor.black.withAlphaComponent(connected ? 1 : 0.45).setStroke()
                p.stroke()
                drawDot()
                return true
            }
            // Brand gradient, light at the top left to deep at the bottom right.
            let colors: [UInt32] = switch look {
            case .active: [0xFF8F61, 0xFF6233, 0xE34A1C]
            case .done: [0x7DE08F, 0x34C759, 0x1E9E48]
            default: [0xFFE566, 0xFFCC00, 0xE0A800]
            }
            let deep = NSColor(hex: colors[2])
            NSGraphicsContext.saveGraphicsState()
            if look == .active { NSGraphicsContext.current?.cgContext.setAlpha(min(max(pulse, 0), 1)) }
            p.addClip()
            NSGradient(colors: colors.map { NSColor(hex: $0) })?.draw(in: p.bounds, angle: 45)
            // A soft highlight on the upper left of the round body.
            NSGradient(colors: [NSColor.white.withAlphaComponent(0.30), NSColor.white.withAlphaComponent(0)])?
                .draw(fromCenter: pt(12.5, 12.5), radius: 0, toCenter: pt(12.5, 12.5), radius: 7 * k, options: [])
            // Thinking: a soft band of light sweeps from the upper left to the lower right.
            if let s = shimmer {
                let b = p.bounds, half: CGFloat = 0.22
                func along(_ u: CGFloat) -> NSPoint { NSPoint(x: b.minX + u * b.width, y: b.minY + u * b.height) }
                NSGradient(colorsAndLocations: (NSColor.white.withAlphaComponent(0), 0), (NSColor.white.withAlphaComponent(0.6), 0.5),
                           (NSColor.white.withAlphaComponent(0), 1))?
                    .draw(from: along(s - half), to: along(s + half), options: [])
            }
            // Inner rim in the deep colour (half of the stroke is clipped away).
            p.lineWidth = 1.4
            deep.withAlphaComponent(0.55).setStroke()
            p.stroke()
            NSGraphicsContext.restoreGraphicsState()
            drawDot()
            return true
        }
        img.isTemplate = look == .hollow
        return img
    }
}

/// Global hotkey with press and release (push to talk), via Carbon.
final class Hotkey {
    var ref: EventHotKeyRef?
    var handler: EventHandlerRef?
    let id: UInt32
    let down: () -> Void
    let up: () -> Void
    /// False when another app already registered the same shortcut.
    private(set) var registered = false

    init(id: UInt32, keyCode: UInt32, modifiers: UInt32, down: @escaping () -> Void, up: @escaping () -> Void) {
        self.id = id
        self.down = down
        self.up = up
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data, let event else { return OSStatus(eventNotHandledErr) }
            let hk = Unmanaged<Hotkey>.fromOpaque(data).takeUnretainedValue()
            var hid = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hid)
            // Each shortcut has its own handler: pass the others' events on.
            guard hid.id == hk.id else { return OSStatus(eventNotHandledErr) }
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { hk.down() } else { hk.up() }
            return noErr
        }, 2, &types, me, &handler)
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: OSType(0x4646_4C4C), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        registered = status == noErr
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

// MARK: - Entry

let argv = CommandLine.arguments
let app = NSApplication.shared
if let i = argv.firstIndex(of: "--render-onboarding"), i + 1 < argv.count {
    exit(MainActor.assumeIsolated { OnboardingRender.run(to: argv[i + 1]) } ? 0 : 1)
} else if let i = argv.firstIndex(of: "--render-popover"), i + 1 < argv.count {
    exit(MainActor.assumeIsolated { Shots.renderPopover(to: argv[i + 1]) } ? 0 : 1)
} else if let i = argv.firstIndex(of: "--shot"), i + 1 < argv.count {
    Shots.run(name: argv[i + 1], argv: argv)
} else if let i = argv.firstIndex(of: "--self-test"), i + 1 < argv.count {
    SelfTest.run(outDir: argv[i + 1])
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}

/// Paints the popover's own frame (the arrow included) in the solid surface
/// colour, so the box reads white instead of the grey menu material.
final class PopoverBackdrop: NSView {
    static func install(in popover: NSPopover) {
        guard let frame = popover.contentViewController?.view.window?.contentView?.superview,
              !frame.subviews.contains(where: { $0 is PopoverBackdrop }) else { return }
        let v = PopoverBackdrop(frame: frame.bounds)
        v.autoresizingMask = [.width, .height]
        frame.addSubview(v, positioned: .below, relativeTo: nil)
    }

    static let surface = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            ? NSColor(srgbRed: 0x1D / 255, green: 0x1F / 255, blue: 0x26 / 255, alpha: 1) : .white
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Self.surface.cgColor }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}
