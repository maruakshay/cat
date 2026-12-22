import AppKit
import SwiftUI

final class Chat: ObservableObject {
    @Published var messages: [Message] = []
    @Published var draft = ""
    @Published var busy = false
    @Published var brain: Brain? { didSet { UserDefaults.standard.set(brain?.id, forKey: "brain") } }
    @Published var focusRequests = 0
    @Published var bubbleHeight: CGFloat = 0

    var onActivity: ((Activity) -> Void)?
    var onMood: ((Mood) -> Void)?
    var onDismiss: (() -> Void)?
    var sight: (() -> String?)?
    var onFailure: (() -> Void)?
    /// Answers timers, reminders and notes on the spot. Returns nil when the message is for the model.
    var respond: ((String) -> (text: String, mood: Mood)?)?
    @Published var lesson: String?   // the topic being taught
    var memory = Memory()
    private var task: Task<Void, Never>?
    private var learning: Task<Void, Never>?
    private var unlearned: [String] = []   // the user's messages that memory has not seen yet

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        draft = ""
        messages.append(Message(role: .user, text: text, raw: text))
        if let answer = respond?(text) {
            say(answer.text, answer.mood)
            return
        }
        guard let brain else {
            messages.append(Message(role: .assistant, text: "I have no model to think with. Open Ollama or install Claude Code, then right-click me and pick a brain.", raw: "", failed: true))
            return
        }
        // Failed turns are left out, together with the question that caused them.
        var history: [Message] = []
        for message in messages {
            if message.failed { if history.last?.role == .user { history.removeLast() } }
            else { history.append(message) }
        }
        history = Array(history.suffix(21))
        while history.first?.role == .assistant { history.removeFirst() }

        busy = true
        learning?.cancel()   // answering comes first; these messages are picked up again later
        onActivity?(.thinking)
        // The camera notes come from `sight` only when the model runs on this Mac.
        let system = Brain.instructions(memory.notes, sight?(), lesson.map(Brain.teaching))
        task = Task { @MainActor in
            var raw = "", index: Int?, moodSent = false
            do {
                for try await chunk in brain.reply(to: history, system: system) {
                    raw += chunk
                    guard let parsed = Brain.parse(raw) else { continue }
                    if !moodSent { moodSent = true; onMood?(parsed.mood ?? .neutral) }
                    if parsed.text.isEmpty { continue }
                    if let index {
                        messages[index].text = parsed.text
                        messages[index].raw = raw
                    } else {
                        onActivity?(.talking)
                        messages.append(Message(role: .assistant, text: parsed.text, raw: raw))
                        index = messages.count - 1
                    }
                }
                if index == nil && !Task.isCancelled { throw BrainError("I got an empty answer. Ask me again?") }
                if !Task.isCancelled, memory.isOn { unlearned.append(text) }
            } catch where !Task.isCancelled {
                onMood?(.sad)
                onFailure?()
                messages.append(Message(role: .assistant, text: error.localizedDescription, raw: "", failed: true))
            } catch {}
            // After a reset, a newer request may already own this state.
            guard !Task.isCancelled else { return }
            busy = false
            onActivity?(.listening)
            learn(with: brain)
        }
    }

    private func learn(with brain: Brain) {
        let batch = unlearned
        guard !batch.isEmpty else { return }
        learning = Task { @MainActor in
            do {
                try await memory.learn(from: batch, with: brain)
                unlearned.removeFirst(min(batch.count, unlearned.count))
            } catch {
                unlearned = Array(unlearned.suffix(20))   // try again after the next answer
            }
        }
    }
    /// Waits for learning to finish. Used by the tests.
    func finishLearning() async { await learning?.value }

    /// Adds something Maitry says by herself.
    func say(_ text: String, _ mood: Mood) {
        onMood?(mood)
        messages.append(Message(role: .assistant, text: text, raw: "[\(mood.rawValue)] \(text)"))
    }

    func stop() {
        task?.cancel()
        busy = false
        if let last = messages.last, last.role == .user {
            messages.append(Message(role: .assistant, text: "Okay, I stopped.", raw: "", failed: true))
        }
        onActivity?(.listening)
    }

    func reset() {
        task?.cancel()
        busy = false
        messages = []
        lesson = nil
        onMood?(.neutral)
        onActivity?(.listening)
    }
}

/// Takes keyboard input without pulling focus away from the app in front.
final class ChatPanel: TypingPanel {
    static let size = NSSize(width: 350, height: 430)

    init(chat: Chat) {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        contentView = NSHostingView(rootView: ChatBubble(chat: chat))
    }
}

private let yellow = Color(red: 1, green: 0.82, blue: 0.12)
private let ink = Color(red: 0.085, green: 0.085, blue: 0.105)

struct ChatBubble: View {
    @ObservedObject var chat: Chat
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                if chat.messages.isEmpty {
                    Text("Mrrp? Maitry here, wide awake. Ask me anything.")
                        .font(.system(size: 14, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
                    shortcuts
                } else {
                    transcript
                }
                if let topic = chat.lesson { lessonBar(topic) }
                inputRow
            }
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(ink))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.16)))
            Tail().fill(ink).frame(width: 24, height: 12).offset(y: -1)
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .padding(14)
        .environment(\.colorScheme, .dark)
        .onChange(of: chat.focusRequests) { focused = true }
        .onAppear { focused = true }
        .onExitCommand { chat.onDismiss?() }
    }

    /// Starting points that also show what she can do.
    private var shortcuts: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                shortcut("Focus", "timer") { chat.draft = "start pomodoro"; chat.send() }
                shortcut("Remind", "bell.fill") { chat.draft = "remind me to " }
                shortcut("Note", "note.text") { chat.draft = "note: " }
            }
            HStack(spacing: 6) {
                shortcut("Teach", "graduationcap.fill") { chat.draft = "teach me " }
                shortcut("Treat", "fish.fill") { chat.draft = "here's a treat"; chat.send() }
                shortcut("Play", "tennisball.fill") { chat.draft = "let's play"; chat.send() }
            }
        }
        .padding(.horizontal, 12)
    }
    private func shortcut(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button { action(); focused = true } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(yellow)
                .lineLimit(1).fixedSize()
                .frame(maxWidth: .infinity).frame(height: 26)
                .background(yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
    private func lessonBar(_ topic: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "graduationcap.fill")
            Text("Learning \(topic)").lineLimit(1)
            Spacer(minLength: 4)
            Button("End lesson") { chat.lesson = nil }.buttonStyle(.plain).underline().fixedSize()
        }
        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
        .foregroundStyle(yellow)
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(chat.messages) { row($0) }
                    if chat.busy && chat.messages.last?.role == .user {
                        Text("Thinking…").font(.system(size: 13, design: .rounded)).foregroundStyle(yellow.opacity(0.85))
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16).padding(.top, 14)
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { chat.bubbleHeight = geo.size.height }
                        .onChange(of: geo.size.height) { _, height in
                            chat.bubbleHeight = height
                            proxy.scrollTo("end", anchor: .bottom)
                        }
                })
            }
            .scrollIndicators(.never)
            .frame(height: min(max(chat.bubbleHeight, 40), 300))
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    @ViewBuilder private func row(_ message: Message) -> some View {
        if message.role == .user {
            Text(message.text)
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(.black)
                .textSelection(.enabled)
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(yellow, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
        } else {
            Text(markdown(message.text))
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(message.failed ? Color(red: 1, green: 0.68, blue: 0.6) : .white.opacity(0.94))
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            TextField("", text: $chat.draft, prompt: Text("Ask Maitry…").foregroundColor(.white.opacity(0.55)), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(.white)
                .tint(yellow)
                .focused($focused)
                .onSubmit { chat.send(); focused = true }
            Button { chat.busy ? chat.stop() : chat.send() } label: {
                Image(systemName: chat.busy ? "stop.fill" : "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 26, height: 26)
                    .background(yellow.opacity(chat.busy || !chat.draft.isEmpty ? 1 : 0.4), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chat.busy ? "Stop" : "Send")
        }
        .padding(.leading, 13).padding(.trailing, 6).padding(.vertical, 6)
        .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(10)
    }
}

/// A short remark above the cat while the chat is closed. Clicking it opens the chat.
final class SpeechPanel: NSPanel {
    static let size = NSSize(width: 290, height: 150)
    var onClick: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
    }

    func show(_ text: String, staysUntilClicked: Bool = false) {
        contentView = NSHostingView(rootView: AnyView(VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.system(size: 14, design: .rounded)).foregroundStyle(.white.opacity(0.94)).lineLimit(4)
                if staysUntilClicked { Text("Click to dismiss").font(.system(size: 11, design: .rounded)).foregroundStyle(yellow) }
            }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background(ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.16)))
            Tail().fill(ink).frame(width: 24, height: 12).offset(y: -1)
        }
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .padding(12)
        .onTapGesture { [weak self] in self?.onClick?() }))
        (contentView as? NSHostingView<AnyView>)?.sizingOptions = []
        setContentSize(Self.size)
        orderFrontRegardless()
    }
}

private struct Tail: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.midX, y: r.maxY), control: CGPoint(x: r.midX - 3, y: r.minY + 3))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX + 3, y: r.minY + 3))
        }
    }
}
