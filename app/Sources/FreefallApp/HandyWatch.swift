import AppKit
import FreefallClient
import Foundation
import SQLite3
import SwiftUI

/// Watches Handy (the push-to-talk dictation app, com.pais.handy) for new
/// transcripts. A short spoken command ("open Calculator") becomes an offer:
/// a small card asks "Send to Freefall?" and runs it only on a click. Long
/// dictations (a message, a prompt) are never offered (`HandyCommand`).
///
/// Read only: Handy's history database is opened read-only and nothing in
/// Handy's folder is written. Only transcripts newer than the moment the
/// watch started are offered, so old history never pops up.
final class HandyWatch {
    static let defaultDatabase = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.pais.handy/history.db")

    let database: URL
    /// A transcript that reads as a command: (row id, the request to run).
    var offer: (Int64, String) -> Void = { _, _ in }
    private var lastID: Int64 = 0
    private var lastStamp: Date?
    private var timer: Timer?

    init(database: URL = HandyWatch.defaultDatabase) { self.database = database }

    var available: Bool { FileManager.default.fileExists(atPath: database.path) }

    func start() {
        guard timer == nil else { return }
        lastID = latest()?.id ?? 0
        lastStamp = stamp()
        let t = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Cheap: the database is read only when Handy's files changed.
    func poll() {
        let now = stamp()
        guard now != lastStamp else { return }
        lastStamp = now
        guard let row = latest(), row.id > lastID else { return }
        lastID = row.id
        if let request = HandyCommand.request(from: row.text) { offer(row.id, request) }
    }

    /// Newest change time of the database and its write-ahead log.
    private func stamp() -> Date? {
        [database.path, database.path + "-wal"]
            .compactMap { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }
            .max()
    }

    /// The newest transcript: Handy's cleaned text when it post-processed it.
    func latest() -> (id: Int64, text: String)? {
        var db: OpaquePointer?
        let uri = "file:\(database.path)?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        var stmt: OpaquePointer?
        let sql = "SELECT id, COALESCE(NULLIF(post_processed_text, ''), transcription_text) FROM transcription_history ORDER BY id DESC LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 1) else { return nil }
        return (sqlite3_column_int64(stmt, 0), String(cString: c))
    }
}

/// The "Send to Freefall?" card: a small floating panel at the top right
/// that never takes focus from the app the user dictated into. It closes by
/// itself after `HandyOfferPanel.lifetime` seconds, on Esc-free Dismiss, or
/// once sent.
final class HandyOfferPanel {
    static let lifetime: TimeInterval = 10
    private var panel: NSPanel?
    private var closeWork: DispatchWorkItem?

    func show(request: String, send: @escaping () -> Void) {
        close()
        let view = HandyOfferCard(request: request,
                                  send: { [weak self] in send(); self?.close() },
                                  dismiss: { [weak self] in self?.close() })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        let p = NSPanel(contentViewController: host)
        p.styleMask = [.nonactivatingPanel, .borderless]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.setAccessibilityLabel("Send to Freefall")
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let v = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: v.maxX - p.frame.width - 12, y: v.maxY - p.frame.height - 10))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = Theme.Motion.reduce ? 0 : 0.18; p.animator().alphaValue = 1 }
        panel = p
        let work = DispatchWorkItem { [weak self] in self?.close() }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lifetime, execute: work)
    }

    func close() {
        closeWork?.cancel()
        closeWork = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

struct HandyOfferCard: View {
    let request: String
    let send: () -> Void
    let dismiss: () -> Void
    @State private var hoverClose = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                DropMark(size: 14)
                Text("Send to Freefall?").font(T.headline).foregroundStyle(P.ink)
                Spacer(minLength: 8)
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(P.ink2)
                        .frame(width: 24, height: 24).contentShape(Circle())
                        .background(Circle().fill(hoverClose ? P.ink.opacity(0.08) : .clear))
                }
                .buttonStyle(PressFade())
                .onHover { hoverClose = $0 }
                .accessibilityLabel("Dismiss")
            }
            Text(request).font(T.body).foregroundStyle(P.ink).lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Text(AutoMode.pick(for: request) == .guide ? "Shows you how" : "Runs in the background")
                    .font(T.caption).foregroundStyle(P.ink2)
                Spacer()
                Button("Not now", action: dismiss).buttonStyle(SecondaryButton())
                Button("Send", action: send).buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous).fill(P.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous).stroke(P.hairline, lineWidth: 0.5))
        .padding(1)
    }
}
