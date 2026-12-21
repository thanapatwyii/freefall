import FreefallClient
import FreefallCore
import SwiftUI

/// Menu-bar popover: what Freefall is doing and what it did. Width 360.
/// Requests come from agents (the tool server) and voice (Handy offers,
/// the talk shortcut), so there is no text field; the mode is picked per
/// request (`AutoMode`), so there is no mode switch.
struct PopoverView: View {
    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    /// The tallest the box may be on the screen it opens on
    /// (`CommandBox.maxHeight`); nil for previews and `--shot` renders.
    var maximumHeight: CGFloat?
    /// `--render-popover`: ImageRenderer cannot draw an AppKit menu, so the ⋯ button is a lookalike.
    var lookalikeMenu = false
    @ViewState private var activityHeight: CGFloat = 0
    @State private var hoveredRecent: String?

    /// The controller for the popover or the floating window. AppKit places
    /// the popover from the view's size when the controller is attached, so
    /// the measured size is set first: a size that changed after placing
    /// pushed the box past the screen edge or under the menu bar (#854, #1007).
    func makeController() -> NSHostingController<PopoverView> {
        let host = NSHostingController(rootView: self)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        return host
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
            if state.live {
                liveRow.padding(.horizontal, 16).padding(.bottom, 12)
            }
            if let note = state.brainNote, state.status != .connected {
                brainProblem(note).padding(.horizontal, 16).padding(.bottom, 12)
            }
            if let offer = state.modelOffer {
                modelOffer(offer).padding(.horizontal, 16).padding(.bottom, 12)
            }
            if let note = state.talkMovedNote ?? state.shortcutNote {
                shortcutNotice(note, dismissable: state.talkMovedNote != nil).padding(.horizontal, 16).padding(.bottom, 12)
            }
            if let note = state.updateNote {
                updateNotice(note).padding(.horizontal, 16).padding(.bottom, 12)
            }
            if maximumHeight != nil {
                // Its natural height until the screen runs out; then only the
                // answer, the steps and Recent scroll, and the controls stay.
                ScrollView {
                    activity.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { activityHeight = $0 }
                }
                .frame(idealHeight: activityHeight, maxHeight: activityHeight)
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                activity
            }
        }
        .frame(width: 360)
        .frame(maxHeight: maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .focusEffectDisabled()  // focus shows as the buttons' own fill, never the system ring
        .background(P.surface)
    }

    private var activity: some View {
        VStack(spacing: 0) {
            if let a = state.answer {
                answerCard(a).padding(.horizontal, 16).padding(.bottom, 12)
            }
            if let t = state.current {
                now(t).padding(.horizontal, 16).padding(.bottom, 12)
            }
            Rectangle().fill(P.hairline).frame(height: 0.5).padding(.horizontal, 16)
            recent.padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 8)
        }
    }

    var statusText: (String, Color) {
        switch state.status {
        case .off: return ("Not connected", P.ink3)
        case .connecting: return ("Connecting", P.hold)
        case .unreachable: return ("Not reachable", P.cutaway)
        case .connected:
            let s = state.menuBarActivity.displayLabel
            return s == .idle ? ("Ready", P.landed) : (s.word, s.dot)
        }
    }

    /// Why the brain is not there, in plain words, with a retry.
    func brainProblem(_ note: String) -> some View {
        let failed: Bool = { if case .unreachable = state.status { return true }; return false }()
        return HStack(alignment: .top, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.cutaway)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if failed { Button("Retry") { state.connect() }.buttonStyle(LinkButton()) }
        }
        .accessibilityElement(children: .combine)
    }

    /// The selected model cannot do real work (the Demo model, or no key):
    /// say so plainly and offer one click to a model that can.
    func modelOffer(_ offer: ModelChoice.Offer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.hold)
                Text(BrainLaunch.provider(named: state.provider).scripted ? "Pick a real model to get work done." : offer.note).font(T.callout).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                Button(offer.title) { if !state.acceptModelOffer() { openSettings() } }.buttonStyle(PrimaryButton())
                if offer.provider != nil {
                    Button("Other models") { openSettings() }.buttonStyle(LinkButton())
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.hold.opacity(0.08)))
        .onAppear { if state.chatgptSignIn == .unchecked { state.checkChatGPTPlan() } }
    }

    var header: some View {
        HStack(alignment: .top, spacing: 10) {
            DropMark(size: 22).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Freefall").font(T.title).foregroundStyle(P.ink)
                    Spacer(minLength: 8)
                    statusPill
                }
                Text(AutoMode.summary(provider: state.provider, mode: state.effectiveMode, automatic: state.autoMode))
                    .font(T.callout).foregroundStyle(P.ink2).lineLimit(1)
                    .help(state.effectiveMode.note)
            }
            if lookalikeMenu {
                ellipsisLabel
            } else {
            Menu {
                Button("Settings…", action: openSettings)
                Button("History", action: openHistory)
                Divider()
                Toggle("Live", isOn: Binding(get: { state.live }, set: { state.setLive($0) }))
                Toggle("Offer Handy dictations", isOn: $state.handyOffers)
                Divider()
                Button("Quit Freefall") { NSApp.terminate(nil) }
            } label: {
                ellipsisLabel
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Settings and more")
            }
        }
    }

    private var ellipsisLabel: some View {
        Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.ink2)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
    }

    /// Ready / Working / Not connected, as a tinted pill.
    var statusPill: some View {
        HStack(spacing: 5) {
            Circle().fill(statusText.1).frame(width: 6, height: 6)
            Text(statusText.0).font(T.caption).foregroundStyle(P.ink)
        }
        .padding(.horizontal, 8).frame(height: 22)
        .background(Capsule().fill(statusText.1.opacity(0.12)))
        .help(state.status == .connected ? state.sendingText : "")
        .accessibilityElement(children: .combine)
        .accessibilityValue(state.status == .connected ? state.sendingText : "")
    }

    /// Shown only while Live (always-on voice and screen) is on, with its off switch.
    var liveRow: some View {
        HStack(spacing: 8) {
            Circle().fill(P.canopy).frame(width: 7, height: 7)
            Text("Live").font(T.label).foregroundStyle(P.ink)
            Text(state.liveDetail ?? "Listening and watching").font(T.callout).foregroundStyle(P.ink2).lineLimit(1)
            Spacer()
            Button("Turn off") { state.setLive(false) }.buttonStyle(LinkButton(color: P.ink))
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.canopySoft))
        .accessibilityElement(children: .contain)
    }

    /// The talk shortcut was changed for this Mac, or the
    /// chosen one is held by macOS or another app (also in Settings > Shortcuts).
    func shortcutNotice(_ note: String, dismissable: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "keyboard").font(.system(size: 10)).foregroundStyle(P.hold)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if dismissable {
                Button("OK") { state.talkMovedNote = nil }.buttonStyle(LinkButton())
            } else {
                Button("Change") { openSettings() }.buttonStyle(LinkButton())
            }
        }
    }

    /// The opt-in daily check found a newer release: it only tells, the user downloads.
    func updateNotice(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "arrow.down.circle").font(.system(size: 10)).foregroundStyle(P.sky)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Download…") { state.openUpdate() }.buttonStyle(LinkButton())
            Button("Later") { state.updateNote = nil }.buttonStyle(LinkButton())
        }
        .accessibilityElement(children: .contain)
    }

    /// The latest answer in words: copy it, or type it into the field you were in.
    func answerCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(text: state.answerIsProblem ? "What happened" : "Answer",
                          trailing: AnyView(Button("Dismiss") { state.answer = nil }.buttonStyle(LinkButton())))
            Text(text).font(T.body).foregroundStyle(P.ink).lineLimit(6).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button("Copy") { state.copyAnswer() }.buttonStyle(SecondaryButton())
                if !state.answerIsProblem {  // an error is for reading, never for typing into an app
                    Button("Insert") { state.insertAnswer() }.buttonStyle(SecondaryButton())
                        .help("Types the answer into the field you were in, through the safety checks, in the current mode.")
                } else {
                    Button("Copy a report") { state.copyReport() }.buttonStyle(SecondaryButton())
                        .help(DiagnosticReport.contents)
                }
                Spacer()
                if let note = state.answerNote { Text(note).font(T.caption).foregroundStyle(P.ink2) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 0.5))
    }

    func now(_ t: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Now")
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(t.title).font(T.headline).foregroundStyle(P.ink).lineLimit(1)
                        Spacer()
                        Text(elapsed(t.duration)).font(T.callout.monospacedDigit()).foregroundStyle(P.ink2)
                        Button { state.stop() } label: {
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 1.5).fill(P.cutaway).frame(width: 7, height: 7)
                                Text("Stop").font(T.label).foregroundStyle(P.ink)
                            }
                            .padding(.horizontal, 8).frame(height: 24).contentShape(Capsule())
                            .background(Capsule().fill(P.surface))
                            .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 0.5))
                            .frame(minHeight: 24)  // the click area is 24 pt tall, the pill stays 22
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFade())
                        .accessibilityLabel("Stop task")
                    }
                    .padding(.bottom, 8)
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(P.hairlineStrong).frame(width: 1).padding(.leading, 7.5).padding(.vertical, 8)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(t.steps) { s in
                                stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surface))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 0.5))
                .animation(Theme.Motion.soft, value: t.steps)
            }
        }
    }

    func stepRow(_ s: Step, time: Double) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: s.status, time: time).background(Circle().fill(P.surface))
            Text(s.text).font(s.status == .active || s.status == .waiting ? T.headline : T.body)
                .foregroundStyle(s.status == .todo ? P.ink2 : P.ink).lineLimit(1)
            Spacer()
            if s.status == .waiting {
                Text("in \(state.countdown) s").font(T.callout.monospacedDigit().weight(.semibold)).foregroundStyle(P.ink)
            } else if s.totalMs > 0 {
                Text(String(format: "%.1f s", s.totalMs / 1000)).font(T.callout.monospacedDigit()).foregroundStyle(P.ink2)
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    var recent: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Recent").font(T.caption).foregroundStyle(P.ink2)
                Spacer()
                Button("See all", action: openHistory).buttonStyle(LinkButton(color: P.ink2))
            }
            .padding(.horizontal, 8).padding(.bottom, 4)
            if state.recent.isEmpty {
                Text("Nothing yet. Requests from your agents and Handy show up here.")
                    .font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8).padding(.vertical, 6)
            }
            ForEach(state.recent) { t in
                HStack(spacing: 10) {
                    StepGlyph(status: t.landed ? .done : .failed)
                    Text(t.title).font(T.body).foregroundStyle(P.ink).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(formatDuration(t.duration)).font(T.callout.monospacedDigit()).foregroundStyle(P.ink2)
                    Text(ago(t.started)).font(T.callout.monospacedDigit()).foregroundStyle(P.ink2).frame(width: 34, alignment: .trailing)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hoveredRecent == t.id ? P.ink.opacity(0.05) : .clear))
                .contentShape(Rectangle())
                .onHover { hoveredRecent = $0 ? t.id : (hoveredRecent == t.id ? nil : hoveredRecent) }
                .onTapGesture(perform: openHistory)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return "\(max(1, Int(s / 60))) m" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: d)
    }
}

/// Plain button that dims while pressed, for custom-drawn buttons.
struct PressFade: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverTint(pressed: configuration.isPressed, shape: Capsule(), tint: P.ink) { configuration.label }
    }
}
