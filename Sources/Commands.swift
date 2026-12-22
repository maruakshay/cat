import Foundation

/// Things Maitry does herself, without asking a model, so that times and timers are always exact.
enum Command: Equatable {
    case startPomodoro(work: Int, rest: Int), stopPomodoro, pomodoroStatus
    case remind(String), listReminders
    case note(String)
    case teach(String), endLesson
    case treat(Treat?), play(laser: Bool), stopPlaying
    case snowball, shakeTree, winter(Bool)

    static func parse(_ message: String) -> Command? {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacing(#"^((hey|hi|ok|okay|please|pls|plz|maitry|can you|could you)[ ,!]+)+"#, with: "")
        func has(_ pattern: String) -> Bool { text.matches(pattern) != nil }

        if has(#"^(stop|end|cancel|quit) (the |my |this )?(pomodoro|focus( timer| session)?|timer)\W*$"#) { return .stopPomodoro }
        if has(#"^(how (much|many) (time|minutes?)( is| are)? left|time left|pomodoro status)\W*$"#) { return .pomodoroStatus }
        if has(#"^((start|begin|set|run|do|new) )?((a|an|the|my|another) )?(\d+[ -]?(min\w*|m)? )?(pomo|pomodoro|pomodoro timer|focus (timer|session))\b[^?]*$"#),
           !has(#"\b(is|was|works?|technique|method|means?)\b"#) {
            let numbers = text.allMatches(#"\d+"#).compactMap { Int($0) }.map { min(max($0, 1), 180) }
            return .startPomodoro(work: numbers.first ?? 25, rest: numbers.count > 1 ? numbers[1] : 5)
        }

        if has(#"^(show|list|see|what are|what're|whats|what's|what)( me)?( all)?( my| the)? reminders?( do i have)?\W*$"#) { return .listReminders }
        if let found = text.matches(#"^(re?mi?n?i?n?d(er)?|remined) me\b[ ,:]*(to |about |that )?"#)
            ?? text.matches(#"^(set|add|create|make|new)( me)?( a| an)? (reminder|alarm)\b[ ,:]*(to |about |that |for )?"#) {
            return .remind(String(text[found.upperBound...]))
        }

        if let found = text.matches(#"^((add|make|create|new|write|take|put|save)( me)?( a| an| this)? )?(sticky ?note|sticky|note)( down)?( that| saying| to| for)?\s*[:,-]\s*"#)
            ?? text.matches(#"^(add|make|create|new|write|take|put|save)( me)?( a| an)? (sticky ?note|sticky|note)\b( that| saying| to)?\s*"#)
            ?? text.matches(#"^note down( that)?\s+"#) {
            return .note(String(text[found.upperBound...]))
        }

        // A bare "milk" can be an answer in a lesson, so a food needs a verb in front.
        let give = #"(here['’]?s|here is|have|take|eat|give (you|her|maitry)|get|want|wanna|do you want|feed (you|her|maitry))"#
        let article = #"( (a|an|some|another|the|your|more|one more))?"#, end = #"( (for (you|her|maitry)|now|please|pls|girl|maitry))*\W*$"#
        if let food = text.groups("^\(give)\(article) (little |yummy )?(treats?|snacks?|food|fish|tuna|chicken|milk)\(end)")?.compactMap({ $0?.lowercased() }).first(where: { $0.matches(#"^(treats?|snacks?|food|fish|tuna|chicken|milk)$"#) != nil }) {
            return .treat(food == "tuna" ? .fish : Treat(rawValue: food))
        }
        if has("^((a |another |more )?(treats?|snacks?)( time)?|feed (her|maitry|you))\(end)") { return .treat(nil) }
        if has(#"^(stop|end|quit) (the )?(playing|game|laser( pointer)?|ball|yarn)\W*$"#) { return .stopPlaying }
        let lets = #"^(let['’]?s |wanna |want to |do you want to |play |play with |chase |catch |fetch |throw |get |use |start )*"#
        if has(lets + #"(the |a |your |my )?laser( pointer)?"# + end) { return .play(laser: true) }
        if has(#"^(let['’]?s |wanna |want to |do you want to )?(play( time| with (me|you))?( a game)?|playtime)"# + end)
            || has(lets + #"(with )?(the |a |your )?(yarn( ball)?|ball( of yarn)?|toy)"# + end) { return .play(laser: false) }

        if has(lets + #"(with )?(the |a |some |your )?(snow ?balls?( fight)?|snow fight)"# + end)
            || has(#"^(let['’]?s |wanna |want to |do you want to |go )*play( with me)? (in|with) (the )?snow"# + end) { return .snowball }
        if has(#"^(shake|hit|bat|attack|climb|jump (at|on)|go to|play with) (the |your |my )?((christmas|xmas) )?tree"# + end) { return .shakeTree }
        let decorations = #"( (the|a|some|your))?( (snow|snowing|snowfall|((christmas|xmas) )?(tree|decorations?)|christmas|xmas))( and (the |a )?(snow|tree))?"#
        if has("^(turn off|stop|hide|remove|take down|no more)" + decorations + end) { return .winter(false) }
        if has("^let it snow" + end) || has("^(turn on|start|show|add|put up|bring back)" + decorations + end) { return .winter(true) }

        if has(#"^(stop|end|finish|quit) (the |this )?(lesson|teaching|class)\W*$"#) { return .endLesson }
        if let found = text.matches(#"^((i want to|i wanna|i need to|help me|make me|help me to) (understand|learn)|teach me)( about| more about)?\s+"#) {
            let topic = String(text[found.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
            return topic.isEmpty ? nil : .teach(topic)
        }
        return nil
    }
}

extension String {
    func matches(_ pattern: String) -> Range<String.Index>? { range(of: pattern, options: [.regularExpression, .caseInsensitive]) }
    func replacing(_ pattern: String, with text: String) -> String {
        replacingOccurrences(of: pattern, with: text, options: [.regularExpression, .caseInsensitive])
    }
    func allMatches(_ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap { Range($0.range, in: self).map { String(self[$0]) } }
    }
    /// The groups of the first match. A group that took no part is nil.
    func groups(_ pattern: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: self).map { String(self[$0]) } }
    }
}

/// Finds a time such as "in 20 minutes", "tomorrow at 5pm" or "every day at 9" in a sentence.
struct When: Equatable {
    var date: Date
    var daily = false
    var rest: String          // the sentence without the time

    static func parse(_ sentence: String, now: Date = Date(), calendar: Calendar = .current) -> When? {
        var rest = " " + sentence + " "
        func take(_ pattern: String) -> [String?]? {
            guard let groups = rest.groups(pattern), let whole = groups[0], let range = rest.range(of: whole) else { return nil }
            rest.replaceSubrange(range, with: " ")
            return groups
        }
        func cleaned() -> String {
            rest.replacing(#"\s+"#, with: " ").replacing(#"^[ ,.:-]*(to|about|that|for)\s+"#, with: "")
                .replacing(#"[ ,]+(at|on|by|in)?[ ,.!?]*$"#, with: "").trimmingCharacters(in: .whitespaces)
        }

        // "in 1 hour 30 minutes", "after half an hour"
        let amount = #"(\d+(?:\.\d+)?|an?|half an?|one|two|three|five|ten)"#, unit = #"(seconds?|secs?|s|minutes?|mins?|m|hours?|hrs?|h|days?|weeks?)"#
        if let g = take(#"\b(?:in|after) "# + amount + " ?" + unit + #"\b(?: (?:and )?(\d+) ?(minutes?|mins?|m)\b)?"#) {
            let words: [String: Double] = ["a": 1, "an": 1, "half a": 0.5, "half an": 0.5, "one": 1, "two": 2, "three": 3, "five": 5, "ten": 10]
            func seconds(_ unit: String) -> Double {
                switch unit.lowercased().first { case "s": return 1; case "m": return 60; case "h": return 3600; case "d": return 86400; default: return 604800 }
            }
            let count = g[1].flatMap { Double($0) ?? words[$0.lowercased()] } ?? 1
            var total = count * seconds(g[2] ?? "m")
            if let extra = g[3].flatMap(Double.init) { total += extra * 60 }
            return When(date: now.addingTimeInterval(total), rest: cleaned())
        }

        let daily = take(#"\b(every ?day|daily|each day)\b"#) != nil
        var day: Date?   // midnight of the day that was named
        let today = calendar.startOfDay(for: now)
        var part = ""
        if take(#"\btonight\b"#) != nil { day = today; part = "night" }
        else if take(#"\btoday\b"#) != nil { day = today }
        else if take(#"\b(tom+or+ow|tmrw|tmr|tomo)\b"#) != nil { day = calendar.date(byAdding: .day, value: 1, to: today) }
        else if let g = take(#"\b(?:on |next |this )?(sun|mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?)(?:day)?\b"#), let name = g[1]?.lowercased().prefix(3) {
            let index = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex(of: String(name))! + 1
            let ahead = (index - calendar.component(.weekday, from: now) + 7) % 7
            day = calendar.date(byAdding: .day, value: ahead == 0 ? 7 : ahead, to: today)
        }
        if let g = take(#"\b(?:in the |this )?(morning|afternoon|evening|night)\b"#) {
            part = g[1]!.lowercased()
        }

        var hour: Int?, minute = 0, exact = true   // exact: morning or evening is certain
        if take(#"\b(?:at )?(noon|midday)\b"#) != nil { hour = 12 }
        else if take(#"\b(?:at )?midnight\b"#) != nil {
            hour = 0
            if part.isEmpty, let named = day, named == today { day = calendar.date(byAdding: .day, value: 1, to: today) }
        } else if let g = take(#"\b(?:at |by |@ ?)?(\d{1,2})(?:[:.](\d{2}))? ?(am|pm|a\.m\.?|p\.m\.?)(?![a-z])"#), let h = Int(g[1]!), (1...12).contains(h) {
            hour = h % 12 + (g[3]!.lowercased().hasPrefix("p") ? 12 : 0)
            minute = g[2].flatMap(Int.init) ?? 0
        } else if let g = take(#"(?:\b(?:at|by) |@ ?)(\d{1,2})(?:[:.](\d{2}))?\b|\b(\d{1,2}):(\d{2})\b"#), let h = Int(g[1] ?? g[3]!), h < 24 {
            minute = (g[2] ?? g[4]).flatMap(Int.init) ?? 0
            hour = h
            if (1...12).contains(h) {
                if part == "morning" { hour = h % 12 }
                else if !part.isEmpty { hour = h == 12 && part != "afternoon" ? 0 : h % 12 + 12 }
                else { exact = false }
            }
        }
        guard minute < 60 else { return nil }
        if hour == nil {
            if let usual = ["morning": 9, "afternoon": 15, "evening": 18, "night": 21][part] { hour = usual }
            else if day != nil && day != today || daily { hour = 9 }
        }

        guard var h = hour else {
            // Calendar dates such as "5 January at 3pm" are left to macOS.
            let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
            guard let match = detector?.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)),
                  let date = match.date, date > now, let range = Range(match.range, in: sentence) else { return nil }
            rest = " " + sentence.replacingCharacters(in: range, with: " ") + " "
            return When(date: date, rest: cleaned())
        }
        func at(_ hour: Int, on day: Date) -> Date { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day }
        if !exact {
            if (day == nil && !daily) || day == today {   // "at 6" means the next 6 o'clock
                let options = [at(h % 12, on: today), at(h % 12 + 12, on: today)].filter { $0 > now }
                h = options.first.map { calendar.component(.hour, from: $0) } ?? h % 12
            } else { h = h == 12 ? 12 : h < 7 ? h + 12 : h }   // "tomorrow at 6" is evening, "at 9" is morning
        }
        var date = at(h, on: day ?? today)
        if date <= now {
            guard day == nil else { return nil }   // "today at 5pm" when it is already six
            date = at(h, on: calendar.date(byAdding: .day, value: 1, to: today)!)
        }
        return When(date: date, daily: daily, rest: cleaned())
    }

    static func describe(_ date: Date, now: Date = Date()) -> String {
        if date.timeIntervalSince(now) < 60 { return "in \(max(1, Int(date.timeIntervalSince(now).rounded()))) seconds" }
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now), Calendar.current.isDate(date, inSameDayAs: tomorrow) { return "tomorrow at \(time)" }
        return "\(date.formatted(.dateTime.weekday(.wide).day().month(.wide))) at \(time)"
    }
}
