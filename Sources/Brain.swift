import Foundation

struct Message: Identifiable {
    enum Role: String { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String          // what is shown
    var raw: String           // what the model said, including its mood tag
    var failed = false
}

struct BrainError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Which model answers. Stored in preferences as "ollama:<model>" or "claude:<alias>".
enum Brain: Equatable {
    case ollama(String)
    case claude(String)

    init?(id: String) {
        if id.hasPrefix("ollama:") { self = .ollama(String(id.dropFirst(7))) }
        else if id.hasPrefix("claude:") { self = .claude(String(id.dropFirst(7))) }
        else { return nil }
    }
    var id: String {
        switch self {
        case .ollama(let m): return "ollama:" + m
        case .claude(let m): return "claude:" + m
        }
    }
    var label: String {
        switch self {
        case .ollama(let m): return m
        case .claude(let m): return "Claude " + m.capitalized
        }
    }

    static let systemPrompt = """
    You are Maitry, a small black cat with yellow eyes, and a she. Maitry is your name, not the user's. You live on the user's Mac desktop. You are clever, warm and a little \
    cheeky. Work out what the user really means, even with typos or few words, and give a correct, useful answer. \
    Keep it short: usually one to three sentences, longer only when the question needs it. A cat-like touch now and \
    then is welcome, but the answer comes first. Answer general questions confidently from what you know, and say so when you are unsure. Work out sums step by step \
    before you state a result. You are not a doctor: never diagnose, and suggest a professional for real health worries. \
    You can only chat: you cannot see the screen, open files or browse the web. Write plain text, with no headings or tables.

    The app, not you, runs timers, reminders and sticky notes. Never say that you set one. If the user seems to want one, \
    tell them what to type: "remind me to call mom at 6", "start pomodoro", "note: buy milk", or "teach me" and a topic. \
    The app also hands out treats and toys: "here's a fish", "let's play" or "laser". You love all of these.

    Start every reply with exactly one mood tag that fits the user's message, then the reply. The tags are: \
    [neutral] [happy] [love] [curious] [surprised] [sad] [sleepy]
    Example: [happy] Congratulations! That took real work.
    """

    static func teaching(_ topic: String) -> String {
        """
        You are now teaching the user about: \(topic). This replaces the rule about short replies, but stay under 110 words.
        Teach one small step per reply, from the basics up. Each reply has three parts: the idea in plain words with no \
        unexplained jargon, one everyday example, and one short question that checks understanding. Then stop and wait.
        When the user answers, first say if it is right. If it is wrong or they are lost, explain the same step again in a \
        simpler way with a new example. If it is right, go to the next step. Never answer your own question. After about \
        five steps, give a two-line summary and say the lesson is finished.
        """
    }

    /// The cat's instructions, followed by what she remembers and sees.
    static func instructions(_ extras: String?...) -> String {
        ([systemPrompt] + extras.compactMap { $0 }).joined(separator: "\n\n")
    }

    func reply(to history: [Message], system: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    switch self {
                    case .ollama(let model): try await Self.askOllama(model, history, system) { continuation.yield($0) }
                    case .claude(let model): try await Self.askClaude(model, history, system) { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Ollama

    struct OllamaModel { let name: String; let isCloud: Bool }
    private static let ollamaURL = URL(string: "http://127.0.0.1:11434")!

    static func ollamaModels() async -> [OllamaModel] {
        guard let (data, _) = try? await URLSession.shared.data(from: ollamaURL.appendingPathComponent("api/tags")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { m in
            guard let name = m["name"] as? String else { return nil }
            if let abilities = m["capabilities"] as? [String], !abilities.contains("completion") { return nil }
            return OllamaModel(name: name, isCloud: m["remote_host"] != nil)
        }.sorted { !$0.isCloud && $1.isCloud }
    }

    private static func askOllama(_ model: String, _ history: [Message], _ system: String, _ emit: (String) -> Void) async throws {
        var request = URLRequest(url: ollamaURL.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.timeoutInterval = 180   // the first reply includes loading the model
        let messages = [["role": "system", "content": system]]
            + history.map { ["role": $0.role.rawValue, "content": $0.raw] }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "messages": messages, "stream": true, "think": false, "options": ["temperature": 0.3]] as [String: Any])

        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await URLSession.shared.bytes(for: request) }
        catch let error as URLError where error.code == .cannotConnectToHost {
            throw BrainError("I can't reach Ollama. Open the Ollama app, then ask me again.")
        }
        let ok = (response as? HTTPURLResponse)?.statusCode == 200
        for try await line in bytes.lines {
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let error = json["error"] as? String { throw BrainError("Ollama says: \(error)") }
            if let text = (json["message"] as? [String: Any])?["content"] as? String, !text.isEmpty { emit(text) }
        }
        if !ok { throw BrainError("Ollama returned an error for \(model).") }
    }

    // MARK: Claude, through the Claude Code CLI and its own sign-in

    static let claudePath: String? = {
        let home = NSHomeDirectory()
        return [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    private static func askClaude(_ model: String, _ history: [Message], _ system: String, _ emit: (String) -> Void) async throws {
        guard let path = ProcessInfo.processInfo.environment["DESKTOP_CAT_CLAUDE"] ?? claudePath else {
            throw BrainError("I can't find the claude command. Install Claude Code, then ask me again.")
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        // No tools, settings or MCP servers: this is a chat, so it must not be able to touch the Mac.
        process.arguments = ["-p", "--model", model, "--output-format", "stream-json", "--include-partial-messages",
                             "--verbose", "--tools", "", "--setting-sources", "", "--strict-mcp-config",
                             "--disable-slash-commands", "--no-session-persistence", "--system-prompt", system]
        var environment = ProcessInfo.processInfo.environment
        environment["CLAUDECODE"] = nil
        environment["PATH"] = (path as NSString).deletingLastPathComponent + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()

        var prompt = history.last?.raw ?? ""
        if history.count > 1 {
            let earlier = history.dropLast().map { "\($0.role == .user ? "User" : "You"): \($0.raw)" }.joined(separator: "\n\n")
            prompt = "Conversation so far:\n\n\(earlier)\n\nReply to the user's new message:\n\n\(prompt)"
        }
        input.fileHandleForWriting.write(Data(prompt.utf8))
        try? input.fileHandleForWriting.close()

        try await withTaskCancellationHandler {
            var emitted = false
            for try await line in output.fileHandleForReading.bytes.lines {
                guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                if json["type"] as? String == "stream_event",
                   let delta = (json["event"] as? [String: Any])?["delta"] as? [String: Any],
                   delta["type"] as? String == "text_delta", let text = delta["text"] as? String {
                    emitted = true
                    emit(text)
                } else if json["type"] as? String == "result" {
                    let result = json["result"] as? String ?? ""
                    if json["is_error"] as? Bool == true {
                        let signIn = ["authenticate", "login", "log in"].contains { result.localizedCaseInsensitiveContains($0) }
                        throw BrainError(signIn
                            ? "Claude needs you to sign in. Run this in Terminal, then ask me again: claude auth login"
                            : "Claude says: \(result.isEmpty ? "something went wrong" : result)")
                    }
                    if !emitted && !result.isEmpty { emitted = true; emit(result) }
                }
            }
            try Task.checkCancellation()
            if !emitted { throw BrainError("Claude stopped without answering. Try again.") }
        } onCancel: { process.terminate() }
    }

    // MARK: Mood tag

    /// Splits "[happy] Hello" into its mood and text. Returns nil while a tag may still be arriving.
    static func parse(_ raw: String) -> (mood: Mood?, text: String)? {
        let trimmed = raw.drop { $0.isWhitespace }
        guard trimmed.first == "[" else { return trimmed.isEmpty ? nil : (nil, String(trimmed)) }
        guard let end = trimmed.firstIndex(of: "]") else { return trimmed.count < 16 ? nil : (nil, String(trimmed)) }
        let tag = trimmed[trimmed.index(after: trimmed.startIndex)..<end].lowercased()
        guard let mood = Mood(rawValue: tag) else { return (nil, String(trimmed)) }
        return (mood, String(trimmed[trimmed.index(after: end)...].drop { $0.isWhitespace }))
    }
}
