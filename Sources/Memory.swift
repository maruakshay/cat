import Foundation

/// What the cat has learned about the user, kept as a plain Markdown list that the user can read and edit.
/// The file is read again on every use, so edits count at once. Only lines that start with "- " are facts.
final class Memory {
    static let limit = 80
    let file: URL
    var isOn: Bool

    static var defaultFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Maitry/memory.md")
    }

    init(file: URL = Memory.defaultFile, isOn: Bool = true) {
        self.file = file
        self.isOn = isOn
    }

    private static let header = """
    # What Maitry remembers

    She adds to this list as you chat. Change or delete any line you like. Each fact starts with "- ".


    """

    private var lines: [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? Self.header).components(separatedBy: "\n")
    }
    var facts: [String] {
        lines.filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func createIfMissing() throws {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try write(Self.header)
    }
    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private static var today: String { Date().formatted(.iso8601.year().month().day()) }

    /// Added to the system prompt of every chat.
    var notes: String? {
        guard isOn else { return nil }
        let facts = facts
        guard !facts.isEmpty else { return "Today is \(Self.today)." }
        return """
        Today is \(Self.today). You remember these facts about the user from earlier chats. Follow any that say how \
        they like to be answered. Use the others when they help, and do not recite them unprompted:
        \(facts.map { "- " + $0 }.joined(separator: "\n"))
        """
    }

    // MARK: Learning

    private static let learnPrompt = """
    You keep the long-term memory of Maitry, a desktop cat. Maitry is the cat's name, never the user's. You get its numbered notes about the user and the user's newest \
    messages. Decide what to change. Save only lasting facts the user states about themselves: name, people and pets, \
    work, projects, likes, dislikes, habits, goals, upcoming events such as exams, trips and birthdays, and how they want the cat to answer. Do not save \
    questions, small talk, passing moods, general knowledge or guesses. Never save passwords, keys, or card, bank or ID numbers.

    Answer only with lines in these forms, with a separate ADD line for every fact:
    ADD: one short fact in the third person, such as "The user's sister is called Mina". Turn words like "tomorrow" into a date.
    REMOVE: the number of a note that is now wrong, or that the user asks to forget
    NONE
    If a new fact replaces a note, REMOVE the old one and ADD the new one. Do not add what the notes already say. \
    If the user asks to forget something that is not in the notes, answer NONE. Most messages need only NONE.

    Examples, if today is 2030-03-04 and note 1 is "The user lives in Rome":
    "i moved to oslo" ->
    REMOVE: 1
    ADD: The user lives in Oslo
    "my flight is tomorrow, so stressed" -> ADD: The user has a flight on 2030-03-05
    "im ana, i have a cat called momo" ->
    ADD: The user's name is Ana
    ADD: The user has a cat named Momo
    "forget where i live" -> REMOVE: 1
    "forget my shoe size" -> NONE
    "how tall is everest" -> NONE
    """

    /// Reads the user's own words only: not the cat's replies, and not the camera notes.
    func learn(from messages: [String], with brain: Brain) async throws {
        guard isOn, !messages.isEmpty else { return }
        let known = facts
        let prompt = """
        Today is \(Self.today).

        Notes:
        \(known.isEmpty ? "(none)" : known.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))

        The user's newest messages:
        \(messages.map { "<message>\($0)</message>" }.joined(separator: "\n"))
        """
        var answer = ""
        for try await chunk in brain.reply(to: [Message(role: .user, text: prompt, raw: prompt)], system: Self.learnPrompt) { answer += chunk }
        try Task.checkCancellation()
        try apply(answer, to: known, said: messages)
    }

    /// The words that carry meaning, for comparing a note with what the user said.
    private static func keywords(_ text: String) -> Set<String> {
        let common: Set<String> = ["the", "user", "users", "has", "have", "and", "for", "that", "this", "with", "about", "forget", "not", "are", "was", "is", "my"]
        return Set(text.lowercased().replacingOccurrences(of: "'s", with: "").components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 && !common.contains($0) }.map { $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 })
    }

    /// A small model sometimes names the wrong note, so a note is removed only if it clearly concerns what was said.
    private static func concerns(_ note: String, spoken: Set<String>, added: [String]) -> Bool {
        let words = keywords(note), shared = words.intersection(spoken)
        // "name" alone proves little: "my dog's name is Biscuit" must not remove the user's own name.
        if !shared.subtracting(["name"]).isEmpty { return true }
        if added.isEmpty { return !shared.isEmpty }
        return added.contains { fact in
            let new = keywords(fact)
            return !new.isEmpty && Double(words.intersection(new).count) / Double(new.count) >= 0.5
        }
    }

    /// `said` is what the user wrote.
    func apply(_ answer: String, to known: [String], said: [String]) throws {
        var removed: [String] = [], added: [String] = []
        // Small models sometimes put several changes on one line.
        let separate = answer.replacingOccurrences(of: #"(?i)[ ,;]*\b(and )?(ADD|REMOVE):"#, with: "\n$2:", options: .regularExpression)
        for line in separate.components(separatedBy: .newlines) {
            let line = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t-*`"))
            if line.uppercased().hasPrefix("REMOVE:") {
                let digits = line.dropFirst(7).drop { !$0.isNumber }.prefix { $0.isNumber }
                if let number = Int(digits), known.indices.contains(number - 1) { removed.append(known[number - 1]) }
            } else if line.uppercased().hasPrefix("ADD:") {
                let fact = line.dropFirst(4).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                if !fact.isEmpty, fact.count <= 240, fact.uppercased() != "NONE", !Self.looksSecret(fact) { added.append(fact) }
            }
        }
        let spoken = Self.keywords(said.joined(separator: " "))
        if !spoken.contains("everything") { removed = removed.filter { Self.concerns($0, spoken: spoken, added: added) } }
        guard !removed.isEmpty || !added.isEmpty else { return }

        var lines = self.lines   // read again, in case the user edited the file meanwhile
        func isFact(_ line: String, _ fact: String) -> Bool {
            line.hasPrefix("- ") && line.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased() == fact.lowercased()
        }
        for fact in removed { lines.removeAll { isFact($0, fact) } }
        while lines.last?.isEmpty == true { lines.removeLast() }
        for fact in added where !lines.contains(where: { isFact($0, fact) }) {
            if lines.last?.hasPrefix("- ") == false { lines.append("") }
            lines.append("- " + fact)
        }
        // Drop the oldest facts when the list is full, so it always fits in a prompt.
        while lines.filter({ $0.hasPrefix("- ") }).count > Self.limit, let oldest = lines.firstIndex(where: { $0.hasPrefix("- ") }) {
            lines.remove(at: oldest)
        }
        try write(lines.joined(separator: "\n") + "\n")
    }

    /// A backstop for the rule in the prompt: secret words, key-like strings and long numbers are never written down.
    static func looksSecret(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(pass(word|code|phrase)|pin (code|number|is)|api key|secret key|cvv|ssn|aadhaar)\b|\bsk-|(\d[ -]?){9,}|\b(?=\w*\d)(?=\w*[a-z])\w{20,}\b"#,
                   options: .regularExpression) != nil
    }
}
