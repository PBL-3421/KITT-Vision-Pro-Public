import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    static let compactID = "compact"
    static let hologramID = "kitt-hologram"
    var didHandleLaunchPresentation = false
    var showsCommandCenter = ProcessInfo.processInfo.arguments.contains("--command-center")
    var isTransitioning = false
    var isDemoRunning = ProcessInfo.processInfo.arguments.contains("--demo")
    var message: String?
    let voice = VoiceSession()
    let gateway = OpenClawGateway()
    let speech = KITTVoicePlayer()
    var connection = ConnectionProfile.load()
    var conversation: [ConversationTurn] = []
    private(set) var webFindings: WebFindings?
    var assistantDraft = ""
    var isResponding = false
    var conversationMode = false
    var replyStatus = ""
    private var turnTask: Task<Void, Never>?
    private var turnGeneration = UUID()

    var voiceActivity: Bool { voice.state != .idle || isResponding }
    // The KITT display responds to the assistant’s output, never the microphone.
    var audioLevel: Double { speech.isPlaying ? speech.level : 0 }
    var voiceStatus: String {
        if isResponding { return replyStatus }
        return voice.status
    }

    init() {
        voice.onTurn = { [weak self] words in self?.submit(words) }
        gateway.onDelta = { [weak self] text in self?.assistantDraft = text }
    }

    func beginListening() {
        guard !isResponding, voice.state == .idle else { return }
        isDemoRunning = false
        replyStatus = ""
        Task { await voice.start() }
    }

    private func submit(_ words: String) {
        conversation.append(ConversationTurn(speaker: .user, text: words))
        guard !connection.gatewayURL.isEmpty else {
            voice.status = "Words captured. Connect OpenClaw for KITT’s reply."
            return
        }
        let token = UUID()
        turnGeneration = token
        isResponding = true
        replyStatus = "Connecting to KITT…"
        turnTask = Task { @MainActor in
            defer {
                if turnGeneration == token {
                    isResponding = false
                    assistantDraft = ""
                    turnTask = nil
                }
            }
            do {
                try await gateway.connect(connection)
                try Task.checkCancellation()
                replyStatus = "KITT is thinking…"
                let request = words + "\n\nIf you use the browser for this answer, summarize the findings in your reply and include the source pages as Markdown links with descriptive labels and full HTTPS URLs."
                let reply = try await gateway.reply(to: request, sessionKey: connection.sessionKey)
                try Task.checkCancellation()
                guard turnGeneration == token else { return }
                assistantDraft = ""
                conversation.append(ConversationTurn(speaker: .kitt, text: reply))
                let findings = WebFindings(reply: reply)
                if let findings { webFindings = findings }
                if !connection.speechURL.isEmpty {
                    replyStatus = "KITT is speaking…"
                    try await speech.speak(findings?.spokenText ?? reply, profile: connection)
                }
                guard turnGeneration == token else { return }
                voice.status = connection.speechURL.isEmpty ? "Reply received · Voice server not configured" : "Ready to listen"
                if conversationMode {
                    isResponding = false
                    beginListening()
                }
            } catch is CancellationError {
                // Stop and background transitions intentionally discard late results.
            } catch {
                guard turnGeneration == token else { return }
                speech.stop()
                voice.errorMessage = error.localizedDescription
                voice.status = "Connection needs attention"
            }
        }
    }

    func cancelVoiceTurn() {
        turnGeneration = UUID()
        turnTask?.cancel(); turnTask = nil
        gateway.cancelReply()
        voice.cancel()
        speech.stop()
        assistantDraft = ""
        isResponding = false
    }

    func suspendVoice() {
        cancelVoiceTurn()
        gateway.disconnect()
    }

    // Retained for the explicitly selected synthetic demo.
    func level(for bar: Int, at time: TimeInterval) -> Double {
        guard isDemoRunning else { return 0.12 }
        return 0.15 + 0.85 * abs(sin(time * 3 + Double(bar) * 0.7))
    }
}

struct ConversationTurn: Identifiable {
    enum Speaker: String {
        case user = "YOU"
        case kitt = "KITT"
    }

    let id = UUID()
    let speaker: Speaker
    let text: String
}

struct WebFindings: Identifiable {
    struct Source: Identifiable {
        let url: URL
        let title: String
        var id: URL { url }
    }

    let id = UUID()
    let text: AttributedString
    let sources: [Source]
    let spokenText: String

    init?(reply: String) {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        var text = (try? AttributedString(markdown: reply, options: options)) ?? AttributedString(reply)
        var sources: [Source] = []
        var seen: Set<URL> = []
        for run in Array(text.runs) {
            guard let url = run.link else { continue }
            guard Self.isWebURL(url) else {
                text[run.range].link = nil
                continue
            }
            if seen.insert(url).inserted {
                sources.append(Source(url: url, title: String(text[run.range].characters)))
            }
        }

        let plain = String(text.characters)
        let matches = (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?
            .matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) ?? []
        var speech = plain
        for match in matches {
            guard let url = match.url, let scheme = url.scheme?.lowercased(), Self.isWebURL(url),
                  let range = Range(match.range, in: plain),
                  plain[range].lowercased().hasPrefix(scheme + "://") else { continue }
            if seen.insert(url).inserted {
                sources.append(Source(url: url, title: url.host ?? url.absoluteString))
            }
        }
        guard !sources.isEmpty else { return nil }
        for match in matches.reversed() {
            guard let url = match.url, seen.contains(url), let range = Range(match.range, in: speech),
                  speech[range].contains("://") else { continue }
            speech.removeSubrange(range)
        }
        self.text = text
        self.sources = sources
        let spokenText = speech.trimmingCharacters(in: .whitespacesAndNewlines)
        self.spokenText = spokenText.isEmpty ? "I’ve put the sources in the workspace." : spokenText
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty else { return false }
        return url.user == nil && url.password == nil
    }
}
