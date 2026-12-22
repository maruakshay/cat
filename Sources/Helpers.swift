import AppKit
import SwiftUI

/// A list saved as a small JSON file next to memory.md.
struct Store<Item: Codable> {
    static var folder: URL { Memory.defaultFile.deletingLastPathComponent() }
    let file: URL

    func load() -> [Item] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        if let items = try? JSONDecoder().decode([Item].self, from: data) { return items }
        // Keep a file that cannot be read, so that saving does not overwrite it.
        try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        return []
    }
    func save(_ items: [Item]) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { NSLog("Could not save %@: %@", file.lastPathComponent, error.localizedDescription) }
    }
}

struct Reminder: Codable, Equatable {
    var id = UUID()
    var text: String
    var date: Date
    var daily = false
}

final class Reminders {
    private let store: Store<Reminder>
    private(set) var items: [Reminder] { didSet { store.save(items) } }

    init(folder: URL = Store<Reminder>.folder) {
        store = Store(file: folder.appendingPathComponent("reminders.json"))
        items = store.load()
    }
    func add(_ reminder: Reminder) { items = (items + [reminder]).sorted { $0.date < $1.date } }
    func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    /// Takes out what is due. Daily reminders move to their next day.
    func takeDue(now: Date = Date()) -> [Reminder] {
        let due = items.filter { $0.date <= now }
        guard !due.isEmpty else { return [] }
        items = items.compactMap { item in
            guard item.date <= now else { return item }
            guard item.daily else { return nil }
            var next = item
            while next.date <= now { next.date = Calendar.current.date(byAdding: .day, value: 1, to: next.date) ?? .distantFuture }
            return next
        }.sorted { $0.date < $1.date }
        return due
    }
}

/// Focus and break rounds: four focus rounds with short breaks, then a long break.
final class Pomodoro {
    enum Phase { case focus, rest, longRest }
    private(set) var phase: Phase?
    private(set) var ends = Date()
    private(set) var round = 1
    private var focus: TimeInterval = 0, rest: TimeInterval = 0
    var onChange: ((String, Mood) -> Void)?

    func start(focus: TimeInterval, rest: TimeInterval, now: Date = Date()) {
        self.focus = focus
        self.rest = rest
        round = 1
        phase = .focus
        ends = now.addingTimeInterval(focus)
    }
    func stop() { phase = nil }

    private func length(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes <= 1 ? "a minute" : "\(minutes) minutes"
    }

    func tick(now: Date = Date()) {
        guard let phase, now >= ends else { return }
        if now.timeIntervalSince(ends) > 300 {   // the Mac was asleep
            stop()
            onChange?("Your Pomodoro ran out while the Mac was asleep, so I stopped it.", .sleepy)
            return
        }
        switch phase {
        case .focus:
            let long = round == 4
            self.phase = long ? .longRest : .rest
            let time = long ? rest * 3 : rest
            ends = now.addingTimeInterval(time)
            onChange?(long ? "Four rounds done! You earned a long break: \(length(time))." : "Round \(round) done! Take a break for \(length(time)). Stand up, look far away.", .happy)
        case .rest:
            round += 1
            self.phase = .focus
            ends = now.addingTimeInterval(focus)
            onChange?("Break's over. Round \(round) of 4, let's focus.", .curious)
        case .longRest:
            stop()
            onChange?("Long break's over. Tell me \"start pomodoro\" when you want to go again.", .curious)
        }
    }

    func clock(now: Date = Date()) -> String? {
        guard phase != nil else { return nil }
        let left = max(0, Int(ends.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", left / 60, left % 60)
    }
    var status: String {
        guard let phase, let clock = clock() else { return "No Pomodoro is running. Say \"start pomodoro\" to begin." }
        return phase == .focus ? "\(clock) left in focus round \(round) of 4." : "\(clock) left in your break."
    }
}

// MARK: Sticky notes

struct Note: Codable {
    var id = UUID()
    var text: String
    var color = 0
    var x: Double, y: Double
    var width = 200.0, height = 170.0
}

final class Notes {
    private let store: Store<Note>
    private var panels: [UUID: NotePanel] = [:]
    private(set) var items: [Note]
    private var saveTimer: Timer?

    init(folder: URL = Store<Note>.folder) {
        store = Store(file: folder.appendingPathComponent("notes.json"))
        items = store.load()
    }
    var visibleCount: Int { panels.values.filter(\.isVisible).count }
    func panel(_ id: UUID) -> NSWindow? { panels[id] }

    func showAll() { items.forEach { show($0) } }

    @discardableResult func add(_ text: String, takingKeyboard: Bool = true) -> UUID {
        let area = NSScreen.main?.visibleFrame ?? .zero
        let step = Double(items.count % 6) * 28
        let note = Note(text: text, color: items.count % NotePanel.colors.count, x: area.maxX - 240 - step, y: area.maxY - 210 - step)
        items.append(note)
        save()
        show(note)
        if text.isEmpty && takingKeyboard { panels[note.id]?.makeKeyAndOrderFront(nil) }
        return note.id
    }

    func bringForward() { panels.values.forEach { $0.orderFrontRegardless() } }

    private func show(_ note: Note) {
        var frame = NSRect(x: note.x, y: note.y, width: note.width, height: note.height)
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame.insetBy(dx: 30, dy: 30)) }), let area = NSScreen.main?.visibleFrame {
            frame.origin = NSPoint(x: area.maxX - frame.width - 40, y: area.maxY - frame.height - 40)   // its display is gone
        }
        let panel = NotePanel(note: note, frame: frame)
        panel.onEdit = { [weak self] in self?.change(note.id, $0) }
        panel.onDelete = { [weak self] in self?.delete(note.id) }
        panels[note.id] = panel
        panel.orderFrontRegardless()
    }

    private func change(_ id: UUID, _ edit: (inout Note) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        edit(&items[index])
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in self?.save() }
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        panels.removeValue(forKey: id)?.orderOut(nil)
        save()
    }

    func save() {
        saveTimer?.invalidate()
        store.save(items)
    }
}

/// Handles the editing shortcuts itself, because the app has no menu bar.
class TypingPanel: NSPanel {
    var takesKeyboard = true
    override var canBecomeKey: Bool { takesKeyboard }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let action: Selector?
        switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "x"): action = #selector(NSText.cut(_:))
        case (.command, "c"): action = #selector(NSText.copy(_:))
        case (.command, "v"): action = #selector(NSText.paste(_:))
        case (.command, "a"): action = #selector(NSText.selectAll(_:))
        case (.command, "z"): action = Selector(("undo:"))
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

final class NotePanel: TypingPanel, NSWindowDelegate {
    static let colors: [Color] = [Color(red: 1, green: 0.88, blue: 0.36), Color(red: 1, green: 0.71, blue: 0.76),
                                  Color(red: 0.64, green: 0.9, blue: 0.68), Color(red: 0.62, green: 0.84, blue: 1)]
    var onEdit: (((inout Note) -> Void) -> Void)?
    var onDelete: (() -> Void)?

    init(note: Note, frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .normal
        collectionBehavior = [.canJoinAllSpaces]
        minSize = NSSize(width: 130, height: 100)
        let view = NSHostingView(rootView: NoteView(content: NoteContent(text: note.text, color: note.color),
            onText: { [weak self] text in self?.onEdit? { $0.text = text } },
            onColor: { [weak self] color in self?.onEdit? { $0.color = color } },
            onClose: { [weak self] in self?.askToDelete($0) }))
        view.sizingOptions = []
        contentView = view
        setFrame(frame, display: false)
        delegate = self
    }

    private func askToDelete(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { onDelete?(); return }
        let alert = NSAlert()
        alert.messageText = "Delete this note?"
        alert.informativeText = "You can't undo this."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Keep")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { onDelete?() }
    }

    private func saveFrame() {
        let frame = frame
        onEdit? { $0.x = frame.minX; $0.y = frame.minY; $0.width = frame.width; $0.height = frame.height }
    }
    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidResize(_ notification: Notification) { saveFrame() }
}

private final class NoteContent: ObservableObject {
    @Published var text: String
    @Published var color: Int
    init(text: String, color: Int) { self.text = text; self.color = color }
}

private struct NoteView: View {
    @ObservedObject var content: NoteContent
    let onText: (String) -> Void, onColor: (Int) -> Void, onClose: (String) -> Void
    private let ink = Color(red: 0.1, green: 0.1, blue: 0.14)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { onClose(content.text) } label: { Image(systemName: "xmark").frame(width: 20, height: 20).contentShape(Rectangle()) }
                    .accessibilityLabel("Delete note")
                DragHandle()
                Button { content.color = (content.color + 1) % NotePanel.colors.count; onColor(content.color) } label: {
                    Image(systemName: "paintpalette.fill").frame(width: 20, height: 20).contentShape(Rectangle())
                }.accessibilityLabel("Change color")
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(ink.opacity(0.75))
            .padding(.horizontal, 7).frame(height: 24)
            .background(ink.opacity(0.1))
            TextEditor(text: $content.text)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(ink)
                .tint(ink)
                .scrollContentBackground(.hidden)
                .padding(6)
                .onChange(of: content.text) { onText(content.text) }
        }
        .background(NotePanel.colors[content.color % NotePanel.colors.count])
        .clipShape(PixelCorners())
        .overlay(PixelCorners().stroke(ink, lineWidth: 3))
        .padding(2)
        .environment(\.colorScheme, .light)
    }
}

/// Corners cut in small steps, to match the cat.
private struct PixelCorners: Shape {
    func path(in r: CGRect) -> Path {
        let s: CGFloat = 4
        let corner = [CGPoint(x: 0, y: 2 * s), CGPoint(x: s, y: 2 * s), CGPoint(x: s, y: s), CGPoint(x: 2 * s, y: s), CGPoint(x: 2 * s, y: 0)]
        var points = corner.map { CGPoint(x: r.minX + $0.x, y: r.minY + $0.y) }
        points += corner.reversed().map { CGPoint(x: r.maxX - $0.x, y: r.minY + $0.y) }
        points += corner.map { CGPoint(x: r.maxX - $0.x, y: r.maxY - $0.y) }
        points += corner.reversed().map { CGPoint(x: r.minX + $0.x, y: r.maxY - $0.y) }
        return Path { $0.addLines(points); $0.closeSubpath() }
    }
}

private struct DragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}
