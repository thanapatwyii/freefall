import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// A small window, shown when Freefall opens with Screen Recording, Accessibility
/// or Microphone missing (after an update macOS often drops them). It lists
/// each missing one with a button to its System Settings pane, ticks it off
/// live once granted, and closes itself when all are granted. The first-run
/// onboarding's permission page is a step of a three-page flow and cannot be
/// opened on its own, so this card reuses its wording, `PermissionsModel.open`
/// and `MicrophonePermission` instead of a second set.
enum PermissionCard {
    struct Item: Equatable, Identifiable {
        let id: String
        let icon: String
        let name: String
        let why: String
        let pane: String
    }

    /// The three permissions, in the order the card lists them.
    static var all: [Item] {
        let info = OnboardingView.permissionInfo  // accessibility, screen recording, microphone
        return [Item(id: "screen", icon: info[1].icon, name: info[1].name, why: info[1].why, pane: info[1].pane),
                Item(id: "accessibility", icon: info[0].icon, name: info[0].name, why: info[0].why, pane: info[0].pane),
                Item(id: "microphone", icon: info[2].icon, name: info[2].name, why: info[2].why, pane: info[2].pane)]
    }

    static func isGranted(_ item: Item, _ p: InputReadiness.Permissions) -> Bool {
        switch item.id {
        case "screen": return p.screenRecordingWorks
        case "accessibility": return p.accessibility
        default: return p.microphone == .allowed
        }
    }

    /// What is missing now, most basic first.
    static func missing(_ p: InputReadiness.Permissions) -> [Item] { all.filter { !isGranted($0, p) } }

    /// Only for a set-up app at launch (first run has its own onboarding), never for quiet test sessions.
    static func shouldShow(onboarded: Bool, quiet: Bool, permissions: InputReadiness.Permissions) -> Bool {
        onboarded && !quiet && !missing(permissions).isEmpty
    }

    static let size = CGSize(width: 440, height: 120)
}

struct PermissionCardView: View {
    /// The ones missing when the card opened; they stay listed and get ticked.
    let items: [PermissionCard.Item]
    let permissions: () -> InputReadiness.Permissions
    var done: () -> Void
    @StateObject private var mic = MicrophonePermission()
    @State private var granted: InputReadiness.Permissions
    @State private var closing = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(items: [PermissionCard.Item], permissions: @escaping () -> InputReadiness.Permissions = { PermissionsModel.current },
         done: @escaping () -> Void) {
        self.items = items
        self.permissions = permissions
        self.done = done
        _granted = State(initialValue: permissions())
    }

    private var allGranted: Bool { items.allSatisfy { PermissionCard.isGranted($0, granted) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(allGranted ? "All set" : "Freefall needs a few permissions").font(.headline)
                Text(allGranted ? "Freefall can see your screen and act again."
                     : "An update can reset what macOS allows. Turn Freefall back on for:")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                ForEach(items) { row($0) }
            }
        }
        .padding(20)
        .frame(width: PermissionCard.size.width)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(tick) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onChange(of: allGranted) { _, ok in closeSoon(ok) }
        .onAppear { closeSoon(allGranted) }
    }

    private func row(_ item: PermissionCard.Item) -> some View {
        let ok = PermissionCard.isGranted(item, granted)
        let isMic = item.id == "microphone"
        let button = isMic && mic.status == .notDetermined ? "Allow" : "Open Settings"
        return HStack(spacing: 12) {
            Image(systemName: item.icon).font(.system(size: 15, weight: .semibold)).frame(width: 28, height: 28)
                .foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(.body, weight: .semibold))
                Text(item.why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if ok {
                Label("Allowed", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
                    .accessibilityLabel("\(item.name): allowed")
            } else {
                Button(button) {
                    if isMic {
                        Task { await mic.resolve { PermissionsModel.open(item.pane) } }
                    } else {
                        PermissionsModel.open(item.pane)
                    }
                }
                .disabled(isMic && mic.requesting)
                .accessibilityLabel(button == "Allow" ? "Allow \(item.name)" : "Open System Settings for \(item.name)")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func refresh() {
        mic.refresh()
        let now = permissions()
        if now != granted { granted = now }
    }

    private func closeSoon(_ ok: Bool) {
        guard ok, !closing else { return }
        closing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { done() }  // long enough to see the ticks
    }
}
