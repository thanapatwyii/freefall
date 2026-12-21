import FreefallClient
import FreefallCore
import Foundation

/// Automatic mode (the default): Freefall picks the mode for each request,
/// so nobody toggles Dry-run, Background, Drive or Guide by hand.
///
/// - A how-to question ("how do I…", "show me where…") runs in Guide: it
///   explains and points, never clicks.
/// - Everything else runs in Background: it acts in the app while the real
///   pointer and keyboard stay with the user.
/// - Drive (the real mouse) is never picked by itself; it stays a manual
///   choice in Settings behind its own consent.
/// - The Demo model still forces a dry run (`BrainLaunch.effectiveMode`).
enum AutoMode {
    /// The mode a request should run in. Pure, so tests pin every case.
    static func pick(for request: String) -> InputMode {
        isHowToQuestion(request) ? .guide : .background
    }

    static func isHowToQuestion(_ request: String) -> Bool {
        let t = normalized(request)
        guard t.count > 1 else { return false }
        return guideOpeners.contains { t.hasPrefix($0) }
    }

    /// Words that open a request asking to be shown, not served.
    static let guideOpeners = [
        "how do i ", "how can i ", "how to ", "how would i ", "how should i ",
        "where do i ", "where can i ", "where is ", "where's ", "wheres ",
        "show me how ", "show me where ", "teach me ", "walk me through ",
        "guide me ", "explain how ", "what does this ", "what is this ",
    ]

    /// Lowercased, trimmed, a leading "hey freefall," / "freefall" dropped.
    static func normalized(_ s: String) -> String {
        var t = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for prefix in ["hey freefall", "ok freefall", "okay freefall", "freefall"] where t.hasPrefix(prefix) {
            t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            break
        }
        return t + " "
    }

    /// The words for the popover: what Automatic will do right now.
    static func summary(provider: String, mode: InputMode, automatic: Bool) -> String {
        if BrainLaunch.provider(named: provider).scripted { return "Demo model, practice only" }
        let prefix = automatic ? "Auto: " : ""
        switch mode {
        case .guide: return prefix + "shows you how, clicks nothing"
        case .dryRun: return prefix + "practice run, clicks nothing"
        case .drive: return prefix + "uses your mouse and keyboard"
        case .background: return prefix + "works in the background"
        }
    }
}

/// Which Handy dictations Freefall offers to run: short spoken commands for
/// the computer ("open Calculator", "freefall, mute Slack"), never a long
/// dictated message or prompt that Handy pasted for the user to send.
enum HandyCommand {
    static let maxWords = 25

    /// The request to run, or nil when the dictation is not for Freefall.
    static func request(from dictation: String) -> String? {
        let raw = dictation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let lower = raw.lowercased()
        let words = lower.split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty, words.count <= maxWords else { return nil }
        // Addressed by name: always an offer, with the name dropped.
        for name in ["hey freefall", "ok freefall", "okay freefall", "freefall"] where lower.hasPrefix(name) {
            let rest = raw.dropFirst(name.count).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            return rest.isEmpty ? nil : rest
        }
        let first = String(words[0]).trimmingCharacters(in: .punctuationCharacters)
        if commandVerbs.contains(first) || AutoMode.isHowToQuestion(raw) {
            return raw.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        }
        return nil
    }

    /// First words that make a dictation a command for the computer.
    static let commandVerbs: Set<String> = [
        "open", "close", "quit", "launch", "start", "click", "press", "tap", "type",
        "scroll", "go", "play", "pause", "resume", "mute", "unmute", "skip", "turn",
        "switch", "toggle", "enable", "disable", "find", "search", "look", "show",
        "hide", "minimize", "minimise", "maximize", "maximise", "move", "resize",
        "select", "copy", "paste", "save", "download", "upload", "reload", "refresh",
        "zoom", "set", "change", "increase", "decrease", "lower", "raise", "navigate",
        "visit", "check", "fill", "join", "book", "add", "create", "new", "bookmark",
    ]
}
