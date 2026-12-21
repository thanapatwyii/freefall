import AppKit
import FreefallClient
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
private func render(_ look: MenuBarLook) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    StatusIcon.image(look: look).draw(in: NSRect(x: 0, y: 0, width: 72, height: 72))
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
    #expect(a.r > 0.8 && a.g > 0.5 && a.b < 0.35, "standby is amber")
    for rep in [active, standby] {
        #expect(luma(pixel(rep, 30, 30)) > luma(pixel(rep, 44, 44)), "shaded, not a flat fill")
    }
    if let dir = ProcessInfo.processInfo.environment["FREEFALL_ICON_DUMP"] {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (name, rep) in [("hollow", hollow), ("active", active), ("standby", standby)] {
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("icon-\(name).png"))
        }
    }
}
