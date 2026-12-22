import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let cat = CatView(frame: NSRect(origin: .zero, size: CatView.size))
    private let chat = Chat()
    private var catWindow: NSPanel!
    private var chatPanel: ChatPanel!
    private var statusItem: NSStatusItem!
    private var ollamaModels: [Brain.OllamaModel] = []
    private var hotKey: EventHotKeyRef?
    private var hotKeyFailed = false
    private var lastUsed = Date()
    private var roamer: Roamer!
    private var toys: ToyBox!
    private var winter: Winter!
    private let watcher = Watcher()
    private let speech = SpeechPanel()
    private let sounds = SoundBox()
    private var speechTimer: Timer?
    private var greeted = false
    private var reminders = Reminders()
    private var notes = Notes()
    private let pomodoro = Pomodoro()
    private var waitingForTime: String?                       // a reminder that still needs a time
    private var announcements: [(text: String, mood: Mood)] = []   // must be seen, so they wait their turn
    private var stickySpeech: String?                         // an announcement that stays until it is clicked

    func applicationDidFinishLaunching(_ notification: Notification) {
        catWindow = NSPanel(contentRect: NSRect(origin: .zero, size: CatView.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        catWindow.isOpaque = false
        catWindow.backgroundColor = .clear
        catWindow.hasShadow = false
        catWindow.level = .statusBar   // in front of the Dock
        catWindow.hidesOnDeactivate = false
        catWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        catWindow.contentView = cat
        roamer = Roamer(cat: cat, window: catWindow)
        roamer.placeAtStart()
        roamer.wake()
        catWindow.orderFrontRegardless()
        cat.setAccessibilityElement(true)
        cat.setAccessibilityRole(.button)
        cat.setAccessibilityLabel("Maitry the cat")

        chatPanel = ChatPanel(chat: chat)
        cat.onClick = { [weak self] in self?.toggleChat() }
        cat.onMoved = { [weak self] in self?.placePanels() }
        roamer.onMoved = { [weak self] in self?.placePanels() }
        roamer.isHeld = { [weak self] in
            guard let self else { return true }
            return self.chatPanel.isVisible || self.chat.busy || self.speech.isVisible
        }
        toys = ToyBox(cat: cat, roamer: roamer)
        toys.takesMouse = driveFolder == nil
        roamer.play = { [weak self] in self?.toys.direct($0) ?? false }
        winter = Winter(cat: cat, area: { [weak self] in self?.roamer.area ?? .zero })
        winter.takesMouse = driveFolder == nil
        winter.onTreeClicked = { [weak self] in self?.shakeTree() }
        toys.winter = winter
        roamer.outing = { [weak self] in
            guard let self, self.winter.isShown, Int.random(in: 0..<7) == 0 else { return false }
            self.toys.visitTree()
            return true
        }
        cat.onStep = { [weak self] in
            guard let self else { return }
            self.toys.step($0)
            self.roamer.step($0)
            self.winter.step($0, balls: [self.toys.toy].compactMap { $0 }.filter { $0.kind.isBall && !$0.isHeld }.map(\.spot))
        }
        if driveFolder == nil { decorate() }
        cat.onPetted = { [weak self] in self?.petted() }
        cat.onSound = { [weak self] in self?.sounds.play($0) }
        chat.onFailure = { [weak self] in self?.sounds.play(.sadMeow) }
        speech.onClick = { [weak self] in
            guard let self else { return }
            if self.stickySpeech == nil { self.showChat() } else { self.stickySpeech = nil; self.hideSpeech(); self.roamer.resume() }
        }
        chat.respond = { [weak self] in self?.respond(to: $0) }
        pomodoro.onChange = { [weak self] in self?.announcements.append(($0, $1)) }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        cat.menuProvider = { [weak self] in self?.makeMenu() ?? NSMenu() }
        chat.onActivity = { [weak self] in
            guard let self else { return }
            self.lastUsed = Date()
            // An answer can finish after the bubble was closed.
            if $0 == .listening && !self.chatPanel.isVisible { self.roamer.resume() } else { self.cat.activity = $0 }
        }
        chat.onMood = { [weak self] in self?.cat.mood = $0 }
        // Camera notes go only to a model that runs on this Mac.
        chat.sight = { [weak self] in self.flatMap { $0.brainIsLocal ? $0.watcher.summary : nil } }
        chat.memory.isOn = UserDefaults.standard.object(forKey: "memory") as? Bool ?? true
        chat.onDismiss = { [weak self] in self?.hideChat() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        statusItem.button?.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "Maitry the cat")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        if driveFolder == nil { registerHotKey() }
        chat.brain = UserDefaults.standard.string(forKey: "brain").flatMap(Brain.init(id:))
        refreshModels()
        cat.start()
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.closeChatIfUnused() }
        watcher.onEvent = { [weak self] in self?.noticed($0) }
        watcher.onDenied = { [weak self] in
            self?.say("I can't see you. To let me, turn on Maitry in System Settings, Privacy & Security, Camera.", .curious)
        }
        if driveFolder == nil { notes.showAll() }
        if let folder = driveFolder { Task { @MainActor in await drive(folder) }; return }
        if UserDefaults.standard.object(forKey: "watch") as? Bool ?? true { watcher.start() }
    }

    // MARK: Waking, sleeping, chatting

    /// Shift-Option-A: wake up and listen, or close the chat if it is already open.
    func hotKeyPressed() {
        if chatPanel.isVisible { hideChat() } else { cat.bounce(); showChat() }
    }

    private func toggleChat() {
        if chatPanel.isVisible { hideChat() } else { showChat() }
    }

    private func showChat() {
        lastUsed = Date()
        if let text = stickySpeech { chat.say(text, .curious); stickySpeech = nil }
        hideSpeech()
        roamer.wake()
        cat.activity = chat.busy ? .thinking : .listening
        placePanels()
        chatPanel.makeKeyAndOrderFront(nil)
        chat.focusRequests += 1
        refreshModels()
    }

    private func hideChat() {
        lastUsed = Date()
        chatPanel.orderOut(nil)
        if !chat.busy { roamer.resume() }
    }

    @objc private func sleep() {
        toys.stop()
        chatPanel.orderOut(nil)
        hideSpeech()
        roamer.sleep()
    }

    private func closeChatIfUnused() {
        guard chatPanel.isVisible, !chat.busy, chat.draft.isEmpty else { return }
        if Date().timeIntervalSince(lastUsed) > 300 { hideChat() }
    }

    // MARK: Noticing the user

    private func noticed(_ event: Wellness.Event) {
        switch event {
        case .left: if stickySpeech == nil && !chatPanel.isVisible && !chat.busy { hideSpeech(); roamer.sleep() }
        case .arrived:
            if !chatPanel.isVisible && !chat.busy { roamer.wake() }
            say(greeted ? "You're back! I kept your spot warm." : "I'm Maitry, and I see you! Sit comfortably for a moment while I learn your posture.", .happy)
            greeted = true
        case .slouching: say("You're sinking into your chair. Sit up tall with me?", .curious)
        case .tooClose: say("Your nose is almost on the screen. Lean back a little, your eyes will thank you.", .surprised)
        case .tired: say("Your eyes look tired. Look far away for 20 seconds, or take a cat nap.", .sleepy)
        case .needsBreak where pomodoro.phase != nil: break   // the Pomodoro already plans the breaks
        case .needsBreak: say("You've been here a long while. Stand up, stretch and drink some water.", .love)
        }
    }

    private func say(_ text: String, _ mood: Mood, sticky: Bool = false) {
        if chat.busy || stickySpeech != nil { return }
        cat.mood = mood
        sounds.play(.meow)
        if chatPanel.isVisible { chat.say(text, mood); return }
        stickySpeech = sticky ? text : nil
        roamer.wake()
        cat.activity = .listening
        speech.show(text, staysUntilClicked: sticky)
        placePanels()
        speechTimer?.invalidate()
        if sticky { return }
        speechTimer = Timer.scheduledTimer(withTimeInterval: 9, repeats: false) { [weak self] _ in
            guard let self, self.speech.isVisible else { return }
            self.hideSpeech()
            self.cat.mood = .neutral
            self.roamer.resume()
        }
    }

    private func hideSpeech() {
        speechTimer?.invalidate()
        speech.orderOut(nil)
    }

    @objc private func toggleWatching() {
        if watcher.isOn { watcher.stop() } else { watcher.start() }
        UserDefaults.standard.set(watcher.isOn, forKey: "watch")
    }
    @objc private func toggleMemory() {
        chat.memory.isOn.toggle()
        UserDefaults.standard.set(chat.memory.isOn, forKey: "memory")
    }
    @objc private func openMemory() {
        do {
            try chat.memory.createIfMissing()
            // TextEdit is on every Mac, while .md files often have no default app.
            NSWorkspace.shared.open([chat.memory.file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        } catch { say("I couldn't open my memory: \(error.localizedDescription)", .sad) }
    }
    @objc private func toggleSound() {
        sounds.isOn.toggle()
        sounds.play(.meow)
    }
    @objc private func relearnPosture() {
        watcher.relearn()
        say("Sit the way you like best. I'm learning it now.", .curious)
    }

    // MARK: Pomodoro, reminders, notes and lessons

    /// Handles what Maitry does herself. Returns nil when the message is for the model.
    private func respond(to text: String) -> (text: String, mood: Mood)? {
        let command = Command.parse(text)
        if let task = waitingForTime {
            waitingForTime = nil
            if command == nil, let when = When.parse(text) ?? When.parse("at " + text) { return remind(task, when) }
            if text.matches(#"^(never ?mind|cancel|no|forget it)\b"#) != nil { return ("Okay, no reminder.", .neutral) }
        }
        switch command {
        case .startPomodoro(let work, let rest):
            pomodoro.start(focus: Double(work) * 60, rest: Double(rest) * 60)
            showClock()
            return ("Focus time! \(work) minutes of work, then \(rest) of rest. The clock is in your menu bar, and I'll tell you when to stop.", .happy)
        case .stopPomodoro:
            let wasRunning = pomodoro.phase != nil
            pomodoro.stop()
            showClock()
            return (wasRunning ? "Pomodoro stopped." : "No Pomodoro is running.", .neutral)
        case .pomodoroStatus: return (pomodoro.status, .neutral)
        case .remind(let sentence):
            guard let when = When.parse(sentence) else {
                let task = sentence.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
                if task.isEmpty { return ("Tell me what and when, like \"remind me to call mom at 6\".", .curious) }
                waitingForTime = task
                return ("When should I remind you? For example \"in 20 minutes\" or \"tomorrow at 5pm\".", .curious)
            }
            return remind(when.rest, when)
        case .listReminders:
            if reminders.items.isEmpty { return ("You have no reminders.", .neutral) }
            return (reminders.items.map { "• \($0.text), \(When.describe($0.date))\($0.daily ? ", every day" : "")" }.joined(separator: "\n")
                    + "\nTo delete one, right-click me and open Reminders.", .neutral)
        case .note(let body):
            notes.add(body, takingKeyboard: driveFolder == nil)
            return (body.isEmpty ? "Here's a blank note. Write away." : "Stuck it on your desktop.", .happy)
        case .teach(let topic):
            chat.lesson = topic
            return nil
        case .treat(let treat):
            give(treat ?? Treat.allCases.randomElement()!)
            closeChatSoon()
            return (["Ooh! Mine!", "Nom time!", "You're my favorite human."].randomElement()!, .love)
        case .play(let laser):
            startPlaying(laser ? .laser : .yarn)
            closeChatSoon()
            return (laser ? "The red dot! Move your mouse along, I'll get it this time." : "Yarn! You can grab it and throw it for me.", .happy)
        case .snowball:
            startPlaying(.snowball)
            closeChatSoon()
            return ("Snowball! Throw it, I'll smash it to bits.", .happy)
        case .shakeTree:
            if !winter.isShown { setWinter(true) }
            makeRoomToPlay()
            toys.visitTree()
            closeChatSoon()
            return ("Hehe. One of those shiny balls is mine.", .happy)
        case .winter(let on):
            setWinter(on)
            return on ? ("Snow! And a tree! For me?", .love) : ("Okay, I packed up the tree and swept the snow.", .neutral)
        case .stopPlaying:
            let wasPlaying = toys.isPlaying
            toys.stop()
            return (wasPlaying ? "Phew. Good game." : "We're not playing yet. Say \"let's play\"!", .happy)
        case .endLesson:
            guard let topic = chat.lesson else { return ("We're not in a lesson. Say \"teach me\" and a topic to start one.", .curious) }
            chat.lesson = nil
            return ("Lesson over. Nice work on \(topic)!", .happy)
        case nil: return nil
        }
    }

    private func give(_ treat: Treat) { makeRoomToPlay(); toys.give(treat) }
    private func startPlaying(_ kind: ToyPanel.Kind) { makeRoomToPlay(); toys.play(kind) }

    private func makeRoomToPlay() {
        guard !chatPanel.isVisible, stickySpeech == nil, !chat.busy else { return }
        hideSpeech()
        if !toys.isBusy || cat.activity == .asleep { roamer.wake() }
    }
    /// She stays put while the chat is open, so it closes once her answer has been read.
    private func closeChatSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.chatPanel.isVisible, !self.chat.busy, self.chat.draft.isEmpty else { return }
            self.hideChat()
        }
    }

    private func petted() {
        guard !chat.busy, !toys.isBusy, !roamer.isInAir else { return }
        if cat.activity != .asleep && !chatPanel.isVisible && !speech.isVisible { roamer.resume() }
        cat.mood = .love
        cat.clearMood(after: 4)
    }

    @objc private func giveTreat(_ sender: NSMenuItem) {
        guard let treat = (sender.representedObject as? String).flatMap(Treat.init(rawValue:)) else { return }
        if chatPanel.isVisible && !chat.busy { hideChat() }
        give(treat)
    }
    @objc private func playYarn() { if chatPanel.isVisible && !chat.busy { hideChat() }; startPlaying(.yarn) }
    @objc private func playLaser() { if chatPanel.isVisible && !chat.busy { hideChat() }; startPlaying(.laser) }
    @objc private func playSnowball() { if chatPanel.isVisible && !chat.busy { hideChat() }; startPlaying(.snowball) }
    private func shakeTree() { makeRoomToPlay(); toys.shakeTree() }
    @objc private func toggleWinter() { setWinter(!winter.isShown) }

    /// Your own choice counts. Without one, the tree and the snow come and go with the season.
    private func setWinter(_ on: Bool) {
        if driveFolder == nil { UserDefaults.standard.set(on, forKey: "winter") }
        if on { winter.show() } else { winter.hide() }
    }
    private func decorate() {
        let on = UserDefaults.standard.object(forKey: "winter") as? Bool ?? Winter.isSeason()
        guard on != winter.isShown else { return }
        if on { winter.show() } else { winter.hide() }
    }
    @objc private func stopPlaying() { toys.stop() }

    private func remind(_ task: String, _ when: When) -> (text: String, mood: Mood) {
        let task = task.isEmpty ? "Time's up" : String(task.prefix(200))
        reminders.add(Reminder(text: task, date: when.date, daily: when.daily))
        return ("Got it: \"\(task)\", \(When.describe(when.date))\(when.daily ? " and every day after" : "").", .happy)
    }

    private func tick() {
        pomodoro.tick()
        showClock()
        if driveFolder == nil { decorate() }
        for item in reminders.takeDue() {
            let late = Date().timeIntervalSince(item.date) > 120
            announcements.append(("Reminder: \(item.text)" + (late ? " (this was for \(item.date.formatted(date: .abbreviated, time: .shortened)))" : ""), .surprised))
        }
        guard !chat.busy, stickySpeech == nil, let next = announcements.first else { return }
        announcements.removeFirst()
        say(next.text, next.mood, sticky: true)
    }

    private func showClock() {
        let title = pomodoro.clock().map { " " + $0 } ?? ""
        if statusItem.button?.title != title { statusItem.button?.title = title }
    }

    @objc private func togglePomodoro() {
        if let answer = respond(to: pomodoro.phase == nil ? "start pomodoro" : "stop pomodoro") { say(answer.text, answer.mood) }
    }
    @objc private func newNote() { notes.add("") }
    @objc private func bringNotesForward() { notes.bringForward() }
    @objc private func startDraft(_ sender: NSMenuItem) {
        chat.draft = sender.representedObject as? String ?? ""
        showChat()
    }
    @objc private func deleteReminder(_ sender: NSMenuItem) {
        if let id = (sender.representedObject as? String).flatMap(UUID.init(uuidString:)) { reminders.remove(id) }
    }

    func applicationWillTerminate(_ notification: Notification) { notes.save() }

    // MARK: Placement

    private func placePanels() {
        if chatPanel.isVisible || !speech.isVisible { placeChat() }
        guard speech.isVisible, let area = (catWindow.screen ?? NSScreen.main)?.visibleFrame else { return }
        let x = catWindow.frame.midX - SpeechPanel.size.width / 2
        speech.setFrameOrigin(NSPoint(x: min(max(x, area.minX), area.maxX - SpeechPanel.size.width), y: catWindow.frame.maxY - 13 * CatView.pixel))
    }

    private func placeChat() {
        let frame = catWindow.frame, size = ChatPanel.size
        guard let screen = catWindow.screen ?? NSScreen.main else { return }
        let area = NSRect(x: screen.visibleFrame.minX, y: screen.frame.minY, width: screen.visibleFrame.width,
                          height: screen.visibleFrame.maxY - screen.frame.minY)
        var origin = NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - 15 * CatView.pixel)
        if origin.y + size.height > area.maxY {   // no room above, so sit beside the cat
            origin.y = min(frame.minY + 30, area.maxY - size.height)
            origin.x = frame.midX > area.midX ? frame.minX - size.width + 30 : frame.maxX - 30
        }
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = max(origin.y, area.minY)
        chatPanel.setFrameOrigin(origin)
    }

    // MARK: Models and menu

    private var brainIsLocal: Bool {
        guard case .ollama(let name)? = chat.brain else { return false }
        return ollamaModels.contains { $0.name == name && !$0.isCloud }
    }

    private func refreshModels() {
        Task { @MainActor in
            ollamaModels = await Brain.ollamaModels()
            guard chat.brain == nil else { return }
            // First run: prefer a model that runs on this Mac.
            if let local = ollamaModels.first(where: { !$0.isCloud }) { chat.brain = .ollama(local.name) }
            else if Brain.claudePath != nil { chat.brain = .claude("haiku") }
            else if let any = ollamaModels.first { chat.brain = .ollama(any.name) }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        fill(menu)
        return menu
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector?, _ value: String? = nil, to target: NSMenu? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = action != nil
            item.representedObject = value
            item.state = value != nil && value == chat.brain?.id ? .on : .off
            (target ?? menu).addItem(item)
        }
        add(hotKeyFailed ? "Wake up (⇧⌥A is used by another app)" : "Wake up (⇧⌥A)", #selector(wakeFromMenu))
        add("Go to sleep", #selector(sleep))
        add("New conversation", #selector(newConversation))
        menu.addItem(.separator())

        for (title, items) in [("Give a treat", Treat.allCases.map { ($0.rawValue.capitalized, #selector(giveTreat), $0.rawValue as String?) }),
                               ("Play", [("Yarn ball", #selector(playYarn), nil), ("Laser pointer", #selector(playLaser), nil), ("Snowball", #selector(playSnowball), nil)]
                                + (toys.isPlaying ? [("Stop playing", #selector(stopPlaying), nil)] : []))] {
            let list = NSMenu()
            list.autoenablesItems = false
            for item in items { add(item.0, item.1, item.2, to: list) }
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = list
            menu.addItem(item)
        }
        menu.addItem(.separator())

        add(pomodoro.phase == nil ? "Start Pomodoro (25 min)" : "Stop Pomodoro (\(pomodoro.clock() ?? "") left)", #selector(togglePomodoro))
        let list = NSMenu()
        list.autoenablesItems = false
        add("New reminder…", #selector(startDraft), "remind me to ", to: list)
        if !reminders.items.isEmpty { list.addItem(.separator()); add("Click one to delete it", nil, to: list) }
        for item in reminders.items {
            add("\(item.text.prefix(50)), \(When.describe(item.date))\(item.daily ? ", daily" : "")", #selector(deleteReminder), item.id.uuidString, to: list)
        }
        let reminderItem = NSMenuItem(title: "Reminders", action: nil, keyEquivalent: "")
        reminderItem.submenu = list
        menu.addItem(reminderItem)
        add("New sticky note", #selector(newNote))
        if !notes.items.isEmpty { add("Bring notes to front", #selector(bringNotesForward)) }
        add("Teach me something…", #selector(startDraft), "teach me ")
        menu.addItem(.separator())
        add("Learn from our chats", #selector(toggleMemory))
        menu.items.last?.state = chat.memory.isOn ? .on : .off
        add("Open memory.md", #selector(openMemory))
        menu.addItem(.separator())
        add("Christmas tree and snow", #selector(toggleWinter))
        menu.items.last?.state = winter.isShown ? .on : .off
        add("Sound effects", #selector(toggleSound))
        menu.items.last?.state = sounds.isOn ? .on : .off
        add("Watch over me (camera)", #selector(toggleWatching))
        menu.items.last?.state = watcher.isOn ? .on : .off
        if watcher.isOn { add("Learn my posture again", #selector(relearnPosture)) }
        menu.addItem(.separator())

        let brains = NSMenu()
        brains.autoenablesItems = false
        add("Ollama", nil, to: brains)
        if ollamaModels.isEmpty { add("Not running", nil, to: brains) }
        for model in ollamaModels {
            add(model.name + (model.isCloud ? "  (runs online)" : "  (on this Mac)"), #selector(pickBrain), "ollama:" + model.name, to: brains)
        }
        brains.addItem(.separator())
        add("Claude", nil, to: brains)
        if Brain.claudePath == nil { add("Claude Code is not installed", nil, to: brains) }
        else { for alias in ["haiku", "sonnet", "opus"] { add("Claude " + alias.capitalized, #selector(pickBrain), "claude:" + alias, to: brains) } }
        let item = NSMenuItem(title: "Brain: \(chat.brain?.label ?? "none")", action: nil, keyEquivalent: "")
        item.submenu = brains
        menu.addItem(item)
        menu.addItem(.separator())
        add("Quit Maitry", #selector(quit))
        refreshModels()
    }

    @objc private func wakeFromMenu() { showChat() }
    @objc private func newConversation() { chat.reset(); showChat() }
    @objc private func pickBrain(_ sender: NSMenuItem) {
        chat.brain = (sender.representedObject as? String).flatMap(Brain.init(id:))
    }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Global shortcut (needs no Accessibility permission)

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let app = Unmanaged<AppDelegate>.fromOpaque(context!).takeUnretainedValue()
            DispatchQueue.main.async { app.hotKeyPressed() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: 0x43415421, id: 1)   // "CAT!"
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_A), UInt32(shiftKey | optionKey), id,
                                         GetApplicationEventTarget(), 0, &hotKey)
        hotKeyFailed = status != noErr
        if hotKeyFailed { NSLog("Could not register Shift-Option-A (error %d)", status) }
    }
}

// MARK: Developer checks, run from the command line

/// --drive <folder>: runs the real app through its main actions, without the camera, and saves pictures.
var driveFolder: String?
var drivePart = "main"

extension AppDelegate {
    @MainActor fileprivate func drive(_ folder: String) async {
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        func check(_ name: String, _ passed: Bool, _ detail: String = "") { print("\(passed ? "ok  " : "FAIL") \(name) \(detail)") }
        func save(_ window: NSWindow, _ name: String) {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        setvbuf(stdout, nil, _IONBF, 0)
        // Keep out of the way of whoever is using the Mac.
        sounds.isMuted = true
        let place = URL(fileURLWithPath: folder + "/drive-\(drivePart)")   // never the real files
        try? FileManager.default.removeItem(at: place)
        reminders = Reminders(folder: place)
        notes = Notes(folder: place)
        chat.memory = Memory(file: URL(fileURLWithPath: place.path + "/memory.md"))
        chatPanel.takesKeyboard = false
        for window in [catWindow, chatPanel, speech] as [NSWindow] { window.ignoresMouseEvents = true }
        cat.isUserTyping = { false }
        await wait(1.5)
        if drivePart == "play" {
            /// Her window and the toys around it, on a plain wall.
            func scene(_ name: String) {
                let frame = catWindow.frame.insetBy(dx: -110, dy: 0)
                let image = NSImage(size: NSSize(width: frame.width, height: frame.height + 40))
                image.lockFocus()
                NSColor(red: 0.45, green: 0.6, blue: 0.62, alpha: 1).setFill()
                NSRect(origin: .zero, size: image.size).fill()
                for window in [catWindow as NSWindow] + toys.treats + [toys.toy].compactMap({ $0 }) {
                    guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    rep.draw(in: window.frame.offsetBy(dx: -frame.minX, dy: -frame.minY), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                }
                image.unlockFocus()
                if let data = image.tiffRepresentation { try? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/play-\(name).png")) }
            }
            /// Waits until `done`, and saves a picture the first time each activity shows up.
            var pictured: Set<String> = []
            func until(_ seconds: Double, _ label: String, _ done: () -> Bool) async -> Bool {
                for _ in 0..<Int(seconds * 20) {
                    if done() { return true }
                    await wait(0.05)
                    let name = "\(label)-\(roamer.isInAir ? "leap" : "\(cat.activity)")"
                    if [.eating, .stalking, .running].contains(cat.activity), pictured.insert(name).inserted { await wait(cat.activity == .eating ? 1.4 : 0.2); scene(name) }
                }
                return done()
            }
            let home = catWindow.frame.minY
            for treat in Treat.allCases { chat.draft = ""; give(treat) }
            let ate = await until(24, "treat", { toys.eaten == 3 })
            check("runs to three treats and eats them", ate && toys.treats.isEmpty, "\(toys.eaten)")
            check("loves it", cat.mood == .love)
            await wait(0.6)
            scene("love")
            check("still on the bottom edge", catWindow.frame.minY == home)

            showChat()
            await wait(0.4)
            save(chatPanel, "play-buttons")
            chat.draft = "here's a fish"
            chat.send()
            check("typing gives a treat", toys.treats.count == 1, chat.messages.last?.text ?? "")
            let finished = await until(12, "typed", { toys.eaten == 4 })
            check("chat closes and she eats it", finished && !chatPanel.isVisible)

            startPlaying(.yarn)
            let batted = await until(14, "yarn", { toys.catches >= 3 })
            check("bats the yarn ball around", batted, "\(toys.catches)")
            sleep()
            await wait(1)
            check("sleeping ends the game", !toys.isPlaying && cat.activity == .asleep)
            give(.milk)
            let woke = await until(10, "wake", { toys.eaten == 5 })
            check("a treat wakes her", woke)

            var dot = catWindow.frame.midX
            let area = roamer.area
            toys.pointer = { NSPoint(x: dot, y: area.midY) }
            dot = dot > area.midX ? dot - 400 : dot + 400
            startPlaying(.laser)
            let caught = await until(9, "laser", { toys.catches >= 5 })
            check("pounces on the laser dot", caught, "\(toys.catches)")
            toys.stop()
            let calm = await until(5, "calm", { !toys.isBusy && ![.running, .stalking].contains(cat.activity) && !roamer.isInAir })
            check("settles down afterwards", calm && catWindow.frame.minY == home, "\(cat.activity)")
            roamer.resume()
            cat.mood = .neutral
            for i in 0..<6 { cat.stroke(x: i % 2 == 0 ? 90 : 40, at: Double(i) * 0.2) }
            check("petting makes her purr", cat.mood == .love)
            NSApp.terminate(nil)
            return
        }
        if drivePart == "winter" {
            /// Everything in the snow around `x`, on a plain wall.
            func scene(_ name: String, around x: CGFloat) {
                let frame = NSRect(x: x - 260, y: roamer.area.minY, width: 520, height: 300)
                let image = NSImage(size: frame.size)
                image.lockFocus()
                NSColor(red: 0.45, green: 0.6, blue: 0.62, alpha: 1).setFill()
                NSRect(origin: .zero, size: image.size).fill()
                if let g = NSGraphicsContext.current?.cgContext, let sky = winter.sky {
                    g.saveGState()
                    g.translateBy(x: sky.frame.minX - frame.minX, y: 0)
                    sky.contentView?.layer?.render(in: g)
                    g.restoreGState()
                }
                for window in [winter.tree, catWindow, toys.toy, winter.ground].compactMap({ $0 as NSWindow? }) {
                    guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    rep.draw(in: window.frame.offsetBy(dx: -frame.minX, dy: -frame.minY), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                }
                image.unlockFocus()
                if let data = image.tiffRepresentation { try? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/winter-\(name).png")) }
            }
            func until(_ seconds: Double, _ done: () -> Bool) async -> Bool {
                for _ in 0..<Int(seconds * 50) { if done() { return true }; await wait(0.02) }
                return done()
            }
            check("no decorations at first", !winter.isShown)
            _ = respond(to: "let it snow")
            check("puts up the tree and the snow", winter.isShown)
            await wait(1.5)
            scene("tree", around: winter.treeX!)
            let start = catWindow.frame.midX
            check("sits in the snow", winter.snowDepth(at: start) < 3, "\(winter.snowDepth(at: start))")
            _ = respond(to: "shake the tree")
            check("runs through the snow", await until(3, { cat.activity == .running && abs(catWindow.frame.midX - start) > 150 }))
            scene("running", around: catWindow.frame.midX)
            check("leaves paw prints", (0..<60).contains { winter.snowDepth(at: catWindow.frame.midX + 40 + CGFloat($0) * 2) < 3 })
            check("leaps at the tree", await until(12, { roamer.isInAir }))
            check("knocks a bauble down", await until(3, { toys.toy?.kind == .bauble }))
            await wait(0.12)
            scene("bauble", around: winter.treeX!)
            check("bats the bauble", await until(14, { toys.catches > 0 }), "\(toys.catches)")
            startPlaying(.snowball)
            let first = toys.toy
            check("smashes a snowball, and a new one drops", await until(40, { toys.toy !== first && toys.toy?.kind == .snowball }))
            await wait(0.15)
            scene("snowball", around: catWindow.frame.midX)
            _ = respond(to: "stop the snow")
            check("clears everything away", !winter.isShown && winter.ground == nil)
            NSApp.terminate(nil)
            return
        }
        if drivePart == "tools" {
            func tell(_ text: String) async -> String {
                chat.draft = text
                chat.send()
                for _ in 0..<300 where chat.busy { await wait(0.1) }
                return chat.messages.last?.text ?? ""
            }
            showChat()
            await wait(0.5)
            save(chatPanel, "empty-chat")
            var answer = await tell("remind me to stretch in 3 seconds")
            check("sets a reminder", reminders.items.first?.text == "stretch", answer)
            hideChat()
            await wait(5)
            check("reminder appears and stays", speech.isVisible && stickySpeech == "Reminder: stretch" && reminders.items.isEmpty)
            save(speech, "reminder")
            noticed(.left)
            check("reminder waits while you are away", speech.isVisible)
            speech.onClick?()
            check("click dismisses it", !speech.isVisible && !chatPanel.isVisible)
            showChat()
            answer = await tell("remind me to call mom")
            check("asks for a missing time", waitingForTime == "call mom" && reminders.items.isEmpty, answer)
            answer = await tell("tmrw at 5pm")
            check("then sets it", reminders.items.first?.text == "call mom", answer)
            check("reminders survive a restart", Reminders(folder: place).items == reminders.items && !reminders.items.isEmpty)

            answer = await tell("note: buy milk and cat food")
            check("adds a sticky note", notes.items.first?.text == "buy milk and cat food" && notes.visibleCount == 1, answer)
            if let id = notes.items.first?.id, let panel = notes.panel(id) {
                panel.ignoresMouseEvents = true
                await wait(0.4)
                save(panel, "note")
                panel.setFrameOrigin(NSPoint(x: 300, y: 400))
                await wait(0.8)
                let saved = Notes(folder: place).items.first
                check("note keeps its text and place", saved?.x == 300 && saved?.y == 400 && saved?.text == "buy milk and cat food")
                notes.delete(id)
                check("note can be deleted", Notes(folder: place).items.isEmpty && notes.visibleCount == 0)
            }

            answer = await tell("start pomodoro")
            check("starts a Pomodoro", pomodoro.phase == .focus && statusItem.button?.title.contains(":") == true, answer)
            pomodoro.start(focus: 2, rest: 2)
            await wait(4)
            check("focus ends in a break", pomodoro.phase != .focus || pomodoro.round > 1, chat.messages.last?.text ?? "")
            answer = await tell("stop pomodoro")
            check("stops the Pomodoro", pomodoro.phase == nil && statusItem.button?.title == "", answer)

            answer = await tell("teach me how rainbows form")
            check("starts a lesson and asks a question", chat.lesson == "how rainbows form" && answer.contains("?"), answer)
            answer = await tell("umm because the rain bends the light?")
            check("follows up on the answer", answer.contains("?"), answer)
            await wait(0.3)
            save(chatPanel, "lesson")
            answer = await tell("stop lesson")
            check("ends the lesson", chat.lesson == nil, answer)
            NSApp.terminate(nil)
            return
        }
        roamer.sleep()
        await wait(1)

        hotKeyPressed()
        await wait(1.2)
        check("shortcut wakes the cat and opens the chat", chatPanel.isVisible && cat.activity == .listening)
        chat.draft = "im vegetarian btw. wat do cats dreem about"
        chat.send()
        var seen: Set<String> = []
        for _ in 0..<300 where chat.busy { seen.insert("\(cat.activity)"); await wait(0.1) }
        check("thinks, then talks", seen.isSuperset(of: ["thinking", "talking"]), seen.sorted().joined(separator: ","))
        check("answers", chat.messages.count == 2 && chat.messages[1].failed == false, chat.messages.last?.text ?? "")
        await wait(0.5)
        save(chatPanel, "chat")
        await chat.finishLearning()
        check("learns from the chat", chat.memory.facts.contains { $0.localizedCaseInsensitiveContains("vegetarian") }, chat.memory.facts.joined(separator: " | "))
        let still = catWindow.frame.origin
        await wait(3)
        check("stays put while chatting", catWindow.frame.origin == still)
        hotKeyPressed()
        check("shortcut closes the chat", !chatPanel.isVisible)

        noticed(.slouching)
        await wait(0.5)
        check("speaks up about posture", speech.isVisible && speech.frame.size == SpeechPanel.size, "\(speech.frame.size)")
        save(speech, "speech")
        speech.onClick?()
        check("clicking the remark opens the chat", chatPanel.isVisible && !speech.isVisible)
        hideChat()

        check("stands on the bottom edge", catWindow.frame.minY == (catWindow.screen?.frame.minY ?? 0) - 2 * CatView.pixel)
        catWindow.setFrameOrigin(NSPoint(x: still.x, y: still.y + 300))
        await wait(1.5)
        check("falls to the floor", catWindow.frame.minY == still.y)
        var xs: Set<CGFloat> = [], doing: Set<String> = []
        for _ in 0..<100 { xs.insert(catWindow.frame.minX); doing.insert("\(cat.activity)"); await wait(0.25) }
        check("roams by itself", xs.count > 5, "\(Int(xs.min()!))...\(Int(xs.max()!)) \(doing.sorted().joined(separator: ","))")
        NSApp.terminate(nil)
    }
}

/// --snapshot <folder>: draws each pose to a PNG on a light and a dark background.
func snapshot(to folder: String) {
    let poses: [(String, Activity, Mood, CGFloat)] = [
        ("asleep", .asleep, .neutral, 3), ("waking", .idle, .neutral, 0.17), ("yawn", .idle, .neutral, 1.35),
        ("listening", .listening, .neutral, 3), ("thinking", .thinking, .neutral, 3), ("talking", .talking, .neutral, 3),
        ("happy", .listening, .happy, 1.5), ("love", .listening, .love, 3.5), ("curious", .listening, .curious, 3),
        ("surprised", .listening, .surprised, 3), ("sad", .listening, .sad, 3), ("sleepy", .listening, .sleepy, 3),
        ("walking", .walking, .neutral, 2), ("walking2", .walking, .neutral, 2.3), ("chasing", .chasing, .neutral, 2.1), ("grooming", .grooming, .neutral, 2),
        ("roll1", .listening, .neutral, 2), ("roll2", .listening, .neutral, 2.24), ("roll3", .listening, .neutral, 2.48), ("roll4", .listening, .neutral, 2.72)]
    let size = CatView.size, columns = 4, rows = 5
    let sheet = NSImage(size: NSSize(width: size.width * CGFloat(columns), height: size.height * CGFloat(rows)))
    sheet.lockFocus()
    for (i, pose) in poses.enumerated() {
        let view = CatView(frame: NSRect(origin: .zero, size: size))
        for _ in 0..<60 { view.step(1 / 30) }
        view.isUserTyping = { pose.0.hasPrefix("roll") }
        view.activity = pose.1
        view.facesRight = pose.0 == "walking2"
        view.mood = pose.2
        for _ in 0..<Int(pose.3 * 30) { view.step(1 / 30) }
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let rect = NSRect(x: CGFloat(i % columns) * size.width, y: CGFloat(rows - 1 - i / columns) * size.height,
                          width: size.width, height: size.height)
        (i % 2 == 0 ? NSColor(white: 0.82, alpha: 1) : NSColor(red: 0.1, green: 0.12, blue: 0.2, alpha: 1)).setFill()
        rect.fill()
        rep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
    }
    let rep = NSBitmapImageRep(focusedViewRect: NSRect(origin: .zero, size: sheet.size))!
    sheet.unlockFocus()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder + "/poses.png"))
}

/// --ask <brain id> <question>...: asks each question in one conversation and prints the replies.
func ask(_ brain: Brain, _ questions: [String]) async {
    var history: [Message] = []
    for question in questions {
        history.append(Message(role: .user, text: question, raw: question))
        var raw = "", chunks = 0
        do { for try await chunk in brain.reply(to: history, system: Brain.instructions()) { raw += chunk; chunks += 1 } }
        catch { print("ERROR: \(error.localizedDescription)"); return }
        let parsed = Brain.parse(raw)
        print("Q: \(question)\n   mood=\(parsed?.mood?.rawValue ?? "none") chunks=\(chunks)\n   \(parsed?.text ?? "")")
        history.append(Message(role: .assistant, text: parsed?.text ?? "", raw: raw))
    }
}

/// Checks commands, times and the Pomodoro rounds. "Now" is Wednesday 1 January 2031, 14:30.
func toolChecks() -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let now = calendar.date(from: DateComponents(year: 2031, month: 1, day: 1, hour: 14, minute: 30))!
    var failures = 0, count = 0
    func expect(_ name: String, _ got: String, _ want: String) {
        count += 1
        if got != want { failures += 1; print("FAIL \(name): got \(got), want \(want)") }
    }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "d HH:mm"
    let times: [(String, String)] = [
        ("call mom at 6", "1 18:00 call mom"), ("call mom at 2", "2 02:00 call mom"), ("in 20 minutes to stretch", "1 14:50 stretch"),
        ("drink water in half an hour", "1 15:00 drink water"), ("leave in 1 hour 30 min", "1 16:00 leave"), ("check oven after 5 mins", "1 14:35 check oven"),
        ("pay rent tomorrow", "2 09:00 pay rent"), ("gym tomorow at 6", "2 18:00 gym"), ("standup tmrw at 9", "2 09:00 standup"),
        ("tomorrow at 7:30 pm to call Ravi", "2 19:30 call Ravi"), ("submit report by 5pm", "1 17:00 submit report"), ("lunch at 1pm", "2 13:00 lunch"),
        ("sleep at 11 tonight", "1 23:00 sleep"), ("meds every day at 9", "2 09:00 meds daily"), ("water plants daily at 18:15", "1 18:15 water plants daily"),
        ("dentist on friday at 4", "3 16:00 dentist"), ("yoga saturday morning", "4 09:00 yoga"), ("class on wednesday at 10am", "8 10:00 class"),
        ("read at 9 in the evening", "1 21:00 read"), ("buy 2 eggs at 5", "1 17:00 buy 2 eggs"), ("lunch at noon tomorrow", "2 12:00 lunch"),
        ("today at 1pm eat", "none"), ("call mom", "none"), ("buy 3 apples", "none")]
    for (text, want) in times {
        let when = When.parse(text, now: now, calendar: calendar)
        expect(text, when.map { "\(format.string(from: $0.date)) \($0.rest)\($0.daily ? " daily" : "")" } ?? "none", want)
    }
    let commands: [(String, Command?)] = [
        ("start pomodoro", .startPomodoro(work: 25, rest: 5)), ("Pomodoro 50/10", .startPomodoro(work: 50, rest: 10)),
        ("hey maitry, start a 45 min focus session", .startPomodoro(work: 45, rest: 5)), ("what is the pomodoro technique?", nil),
        ("pomodoro technique is cool", nil), ("stop pomodoro", .stopPomodoro), ("how much time left?", .pomodoroStatus),
        ("remind me to call mom at 6", .remind("call mom at 6")), ("pls remnd me in 5 min", .remind("in 5 min")),
        ("set a reminder for gym at 7", .remind("gym at 7")), ("you remind me of my old cat", nil), ("remind me?", .remind("?")),
        ("what reminders do i have?", .listReminders), ("show my reminders", .listReminders),
        ("note: buy milk", .note("buy milk")), ("add a sticky note saying hello", .note("hello")), ("make a note", .note("")),
        ("note that cats are great", nil), ("teach me recursion", .teach("recursion")), ("help me understand black holes?", .teach("black holes")),
        ("make me understand how loans work", .teach("how loans work")), ("i want to learn about jazz", .teach("jazz")),
        ("here's a treat", .treat(nil)), ("heres a fish for you", .treat(.fish)), ("hey maitry want some milk?", .treat(.milk)), ("treat", .treat(nil)),
        ("give her chicken pls", .treat(.chicken)), ("have some tuna", .treat(.fish)), ("milk", nil), ("fish", nil), ("i want to eat chicken tonight", nil),
        ("how do i treat a burn?", nil), ("do you like fish?", nil), ("let's play", .play(laser: false)), ("lets play!", .play(laser: false)),
        ("wanna play with me?", .play(laser: false)), ("throw the ball", .play(laser: false)), ("play with yarn", .play(laser: false)),
        ("laser", .play(laser: true)), ("chase the laser pointer", .play(laser: true)), ("stop playing", .stopPlaying),
        ("play some music", nil), ("how do lasers work", nil), ("i play cricket", nil), ("explain this joke", nil), ("stop lesson", .endLesson),
        ("snowball", .snowball), ("throw a snowball!", .snowball), ("let's play in the snow", .snowball), ("shake the tree", .shakeTree), ("let it snow", .winter(true)),
        ("stop the snow", .winter(false)), ("take down the christmas tree", .winter(false)), ("why is snow white?", nil), ("snow", nil), ("when is christmas", nil), ("im so tired", nil)]
    for (text, want) in commands { expect(text, String(describing: Command.parse(text)), String(describing: want)) }

    let timer = Pomodoro()
    var said: [String] = [], phases: [String] = [], clock = now
    timer.onChange = { text, _ in said.append(text) }
    timer.start(focus: 1500, rest: 300, now: now)
    while timer.phase != nil && said.count < 20 { clock += 60; let before = said.count; timer.tick(now: clock); if said.count > before { phases.append(timer.phase.map { "\($0)" } ?? "end") } }
    expect("four Pomodoro rounds", phases.joined(separator: ","), "rest,focus,rest,focus,rest,focus,longRest,end")
    expect("Pomodoro total minutes", "\(Int(clock.timeIntervalSince(now) / 60))", "130")
    print("\(failures == 0 ? "ok  " : "FAIL") \(count - failures) of \(count) command, time and Pomodoro checks")
    return failures == 0
}

/// --selftest: feeds made-up camera samples to the wellness rules.
func selfTest() -> Bool {
    let normal = FaceSample(centerY: 0.6, height: 0.35, eyeOpen: 0.4, mouthOpen: 0.05)
    func run(_ parts: [(seconds: Double, sample: FaceSample?)]) -> [Wellness.Event] {
        let wellness = Wellness()
        var time = 1000.0, events: [Wellness.Event] = []
        for part in parts {
            let end = time + part.seconds
            while time < end { events += wellness.add(part.sample, at: time); time += 0.5 }
        }
        return events
    }
    func with(_ change: (inout FaceSample) -> Void) -> FaceSample { var s = normal; change(&s); return s }
    let low = with { $0.centerY = 0.42 }, near = with { $0.height = 0.55 }
    let shut = with { $0.eyeOpen = 0.1 }, yawn = with { $0.mouthOpen = 0.9 }
    let checks: [(String, [Wellness.Event], [Wellness.Event])] = [
        ("sitting normally", run([(600, normal)]), [.arrived]),
        ("slouching", run([(30, normal), (60, low)]), [.arrived, .slouching]),
        ("brief lean is ignored", run([(30, normal), (10, low), (60, normal), (10, near), (60, normal)]), [.arrived]),
        ("too close", run([(30, normal), (60, near)]), [.arrived, .tooClose]),
        ("eyes mostly closed", run([(100, normal), (60, shut)]), [.arrived, .tired]),
        ("blinks are ignored", run((0..<60).flatMap { _ in [(3, normal), (0.3, shut)] }), [.arrived]),
        ("three yawns", run([(30, normal)] + (0..<3).flatMap { _ in [(3, yawn), (10, normal)] }), [.arrived, .tired]),
        ("break after 45 minutes", run([(46 * 60, normal)]), [.arrived, .needsBreak]),
        ("a pause resets the break timer", run([(30 * 60, normal), (240, nil), (30 * 60, normal)]), [.arrived, .left, .arrived]),
        ("a glance away is not leaving", run([(30, normal), (40, nil), (30, normal)]), [.arrived]),
        ("moved camera stops nagging", run([(30, normal), (60 * 40, low)]), [.arrived, .slouching, .slouching])]
    let toolsWork = toolChecks()

    // Memory: hand edits survive, facts can be replaced, and secrets are refused.
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("cat-memory-\(UUID().uuidString).md")
    defer { try? FileManager.default.removeItem(at: file) }
    let memory = Memory(file: file)
    try? memory.apply("ADD: The user likes tea\nADD: The user has a dog", to: [], said: [])
    try? (String(contentsOf: file, encoding: .utf8) + "\nMy own note\n").write(to: file, atomically: true, encoding: .utf8)
    try? memory.apply("REMOVE: 1\nADD: The user likes coffee\nadd: the user has a dog\nREMOVE: 99", to: memory.facts, said: ["i like coffee now"])
    try? memory.apply("REMOVE: 1", to: memory.facts, said: ["forget about my exam"])   // wrong note: must be ignored
    try? memory.apply("ADD: The user's password is hunter2\nADD: The user's card is 4111 1111 1111 1111\nNONE", to: memory.facts, said: [])
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    /// What is left of `notes` after the model answers `answer` to `said`.
    func after(_ notes: [String], _ said: String, _ answer: String) -> [String] {
        let scratch = Memory(file: file.appendingPathExtension("case"))
        defer { try? FileManager.default.removeItem(at: scratch.file) }
        try? scratch.apply(notes.map { "ADD: " + $0 }.joined(separator: "\n"), to: [], said: [])
        try? scratch.apply(answer, to: scratch.facts, said: [said])
        return scratch.facts
    }
    let me = "The user's name is Sam", bruno = "The user has a dog named Bruno"
    let removals: [(String, Bool)] = [
        ("pet's name keeps the user's name", after([me], "my dogs name is Biscuit not bruno", "REMOVE: 1\nADD: The user's dog's name is Biscuit").contains(me)),
        ("pet's name replaces the old one", after([me, bruno], "my dogs name is Biscuit not bruno", "REMOVE: 2\nADD: The user has a dog named Biscuit") == [me, "The user has a dog named Biscuit"]),
        ("user can change their name", after([me], "call me Akki", "REMOVE: 1\nADD: The user's name is Akki") == ["The user's name is Akki"]),
        ("user can move house", after(["The user lives in Pune"], "i shifted to delhi", "REMOVE: 1\nADD: The user lives in Delhi") == ["The user lives in Delhi"]),
        ("changes on one line are split", after([], "im sam, my dog is bruno", "ADD: \(me) and ADD: \(bruno)") == [me, bruno]),
        ("forget my name works", after([me, bruno], "forget my name", "REMOVE: 1") == [bruno]),
        ("forget everything works", after([me, bruno], "forget everything", "REMOVE: 1\nREMOVE: 2").isEmpty)]
    for (name, passed) in removals { print("\(passed ? "ok  " : "FAIL") \(name)") }
    let memoryWorks = memory.facts == ["The user has a dog", "The user likes coffee"] && text.contains("My own note")
    for i in 0..<100 { try? memory.apply("ADD: Fact number \(i)", to: [], said: []) }
    let staysSmall = memory.facts.count == Memory.limit && memory.facts.last == "Fact number 99"
    print(memoryWorks ? "ok   memory edits" : "FAIL memory edits: \(memory.facts)")
    print(staysSmall ? "ok   memory stays small" : "FAIL memory stays small")
    for (name, got, want) in checks { print(got == want ? "ok   \(name)" : "FAIL \(name): got \(got), want \(want)") }
    return toolsWork && memoryWorks && staysSmall && removals.allSatisfy { $0.1 } && checks.allSatisfy { $0.1 == $0.2 }
}

/// --learn <brain id> <file> <message>...: learns from each message in turn, then prints the file.
/// A message that starts with "?" is asked in a new conversation instead, to show what she remembers.
func learn(_ brain: Brain, _ memory: Memory, _ messages: [String]) async throws {
    for message in messages {
        if message.hasPrefix("?") {
            let question = String(message.dropFirst()), start = Date()
            var raw = ""
            for try await chunk in brain.reply(to: [Message(role: .user, text: question, raw: question)],
                                               system: Brain.instructions(memory.notes)) { raw += chunk }
            print("Q: \(question)\n   \(raw)  (\(Int(-start.timeIntervalSinceNow))s)")
        } else {
            let before = memory.facts
            try await memory.learn(from: [message], with: brain)
            let after = memory.facts
            print("> \(message)\n   +\(after.filter { !before.contains($0) }) -\(before.filter { !after.contains($0) })")
        }
    }
}

let app = NSApplication.shared
let arguments = CommandLine.arguments
if arguments.count > 2, arguments[1] == "--snapshot" {
    snapshot(to: arguments[2])
} else if arguments.count > 2, arguments[1] == "--sounds" {   // writes every effect as a WAV file
    for sound in Sound.allCases { try sound.wav().write(to: URL(fileURLWithPath: arguments[2] + "/\(sound.rawValue).wav")) }
} else if arguments.contains("--selftest") {
    exit(selfTest() ? 0 : 1)
} else if arguments.count > 4, arguments[1] == "--learn", let brain = Brain(id: arguments[2]) {
    try await learn(brain, Memory(file: URL(fileURLWithPath: arguments[3])), Array(arguments[4...]))
} else if arguments.count > 3, arguments[1] == "--ask", let brain = Brain(id: arguments[2]) {
    await ask(brain, Array(arguments[3...]))
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    if arguments.count > 2, arguments[1] == "--drive" { driveFolder = arguments[2]; drivePart = arguments.count > 3 ? arguments[3] : "main" }
    app.run()
}
