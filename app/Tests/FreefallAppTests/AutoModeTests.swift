import FreefallCore
import Foundation
import Testing
@testable import FreefallApp

@Test func autoModePicksGuideForHowToAndBackgroundForTheRest() {
    #expect(AutoMode.pick(for: "how do I turn on dark mode?") == .guide)
    #expect(AutoMode.pick(for: "Freefall, where is the export button") == .guide)
    #expect(AutoMode.pick(for: "show me how to split the screen") == .guide)
    #expect(AutoMode.pick(for: "open Calculator") == .background)
    #expect(AutoMode.pick(for: "show the Downloads folder") == .background)
    #expect(AutoMode.pick(for: "") == .background)
}

@Test func handyOffersOnlyShortCommands() {
    #expect(HandyCommand.request(from: "Open Calculator.") == "Open Calculator")
    #expect(HandyCommand.request(from: "hey Freefall, mute Slack") == "mute Slack")
    #expect(HandyCommand.request(from: "how do I add a printer") == "how do I add a printer")
    #expect(HandyCommand.request(from: "freefall") == nil)
    // A dictated message or prompt is never offered.
    #expect(HandyCommand.request(from: "the UI is too grey, make it modern and white") == nil)
    #expect(HandyCommand.request(from: "Hi Sam, thanks for the call today, let's catch up next week") == nil)
    let long = "open " + Array(repeating: "word", count: 30).joined(separator: " ")
    #expect(HandyCommand.request(from: long) == nil)
}

@Test func handyWatchOffersOnlyNewRows() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("handy-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = dir.appendingPathComponent("history.db")
    func sql(_ q: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        p.arguments = [db.path, q]
        try p.run()
        p.waitUntilExit()
    }
    try sql("CREATE TABLE transcription_history (id INTEGER PRIMARY KEY AUTOINCREMENT, transcription_text TEXT NOT NULL, post_processed_text TEXT); INSERT INTO transcription_history (transcription_text) VALUES ('open Notes');")
    let watch = HandyWatch(database: db)
    var offered: [String] = []
    watch.offer = { _, r in offered.append(r) }
    watch.start()
    defer { watch.stop() }
    watch.poll()
    #expect(offered.isEmpty, "history from before the watch started is never offered")
    Thread.sleep(forTimeInterval: 1.1)  // a new modification time
    try sql("INSERT INTO transcription_history (transcription_text) VALUES ('open Calculator');")
    watch.poll()
    #expect(offered == ["open Calculator"])
    Thread.sleep(forTimeInterval: 1.1)
    try sql("INSERT INTO transcription_history (transcription_text) VALUES ('dear team, here is the weekly update on the launch');")
    watch.poll()
    #expect(offered == ["open Calculator"], "a dictated message is not a command")
}

@MainActor
@Test func automaticNeverStartsInAPracticeRunAndComesBackAfterGuide() async throws {
    let suite = "ai.freefall.automode-tests-\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set("dry-run", forKey: "mode")
    let s = AppState(store: store)
    #expect(s.autoMode)
    #expect(s.mode == .background)
    #expect(store.string(forKey: "mode") == "background", "tools reading the setting see Background")
    s.mode = .guide
    s.returnToAutoDefault(after: TaskUpdated(taskID: "1", state: "done", title: "how do I add a printer"))
    for _ in 0..<50 where s.mode != .background { try await Task.sleep(for: .milliseconds(10)) }
    #expect(s.mode == .background, "the next request, an agent's included, acts again")
    s.autoMode = false
    s.mode = .dryRun
    s.returnToAutoDefault(after: TaskUpdated(taskID: "2", state: "done", title: "x"))
    try await Task.sleep(for: .milliseconds(50))
    #expect(s.mode == .dryRun, "a mode picked by hand stays")
}
