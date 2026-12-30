import Foundation

/// Search over the settings, forgiving about typos and word forms, with "did you mean" when nothing matches and
/// related settings next to the best match. It ranks the way the web app's search.ts does, so both find the same.
enum SettingsSearch {
    typealias Setting = SettingsCatalog.Setting

    struct Hit {
        let setting: Setting
        let score: Double
    }

    /// What the search box shows for what was typed.
    struct Answer {
        var hits: [Setting] = []
        var related: [Setting] = []
        var fix: String?                         // a corrected spelling worth offering
        var usedFix = false                      // nothing matched as typed: `hits` are for the corrected spelling
    }

    static func answer(_ typed: String, owner: Bool, show: Int = 6) -> Answer {
        let q = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        var a = Answer()
        guard !q.isEmpty else { return a }
        var hits = search(q, owner: owner, limit: show)
        if (hits.first?.score ?? 0) < 2.5 { a.fix = didYouMean(q, owner: owner) }     // only near misses
        if hits.isEmpty, let fix = a.fix {
            a.usedFix = true
            hits = search(fix, owner: owner, limit: show)
        }
        a.hits = hits.map(\.setting)
        if let best = a.hits.first { a.related = related(best, except: Set(a.hits.map(\.id)), owner: owner, limit: 3) }
        return a
    }

    /// Where a setting lives, for a search result: "Your nights › Sleep data".
    static func crumb(_ s: Setting) -> String {
        let section = SettingsCatalog.section(s.section)
        let group = SettingsCatalog.groups.first { $0.id == section?.group }
        let own = section.flatMap { $0.title == s.title ? nil : $0.title }
        return [group?.title, own].compactMap { $0 }.joined(separator: " › ")
    }

    // MARK: Words

    /// Small letters without accents or apostrophes, and only single spaces between words.
    static func norm(_ text: String) -> String {
        var out = ""
        var gap = false
        for u in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            if (0x300...0x36f).contains(u.value) || u == "'" || u == "’" { continue }
            if ("a"..."z").contains(u) || ("0"..."9").contains(u) || u == "°" {
                if gap && !out.isEmpty { out.append(" ") }
                gap = false
                out.unicodeScalars.append(u)
            } else {
                gap = true
            }
        }
        return out
    }
    private static func split(_ text: String) -> [String] { norm(text).split(separator: " ").map(String.init) }

    /// Words people use for the same thing. Each word typed also matches its partners.
    private static let synonyms: [String: [String]] = {
        let sets: [[String]] = [
            ["notification", "notifications", "notify", "alert", "alerts", "message", "messages", "push"],
            ["cold", "cool", "cooler", "chilly", "freezing"],
            ["hot", "warm", "warmer", "heat", "sweating", "sweats"],
            ["dark", "theme", "appearance"],
            ["colour", "color"],
            ["dog", "cat", "pet", "pets", "animal"],
            ["partner", "wife", "husband", "spouse", "girlfriend", "boyfriend"],
            ["watch", "ring", "wearable", "tracker", "fitbit", "oura", "garmin", "whoop"],
            ["wake", "alarm", "morning"],
            ["bedtime", "asleep"],
            ["away", "vacation", "holiday", "travel", "trip"],
            ["delete", "remove", "export", "backup"],
            ["password", "login", "sign"],
            ["units", "fahrenheit", "celsius", "°f", "°c", "degrees"],
            ["schedule", "rhythm", "plan", "timetable"],
            ["guest", "visitor"],
            ["update", "upgrade", "version"],
            ["reset", "recalibrate", "restart", "again"],
            ["night", "nite", "nighttime", "overnight"],
            ["light", "lite"],
            ["temperature", "temp", "temps"],
        ]
        var all: [String: [String]] = [:]
        for set in sets {
            for word in set {
                for other in set where other != word && !(all[word] ?? []).contains(other) { all[word, default: []].append(other) }
            }
        }
        return all
    }()

    /// Edit distance where swapping two neighbours counts once ("notifcations", "aalrm"); past `limit` it stops.
    static func editDistance(_ first: String, _ second: String, limit: Int) -> Int {
        let a = Array(first.utf16), b = Array(second.utf16)
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var before: [Int] = []
        var last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                let same = a[i - 1] == b[j - 1] ? 0 : 1
                var d = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + same)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d = min(d, before[j - 2] + 1) }
                row[j] = d
            }
            if (row.dropFirst().min() ?? 0) > limit { return limit + 1 }
            before = last
            last = row
        }
        return last[b.count]
    }
    private static func allowed(_ word: String) -> Int { word.count >= 8 ? 2 : word.count >= 5 ? 1 : 0 }

    // MARK: Ranking

    private struct Entry {
        let setting: Setting
        let title: [String]
        let rest: [String]
    }

    private static let index: [Entry] = {
        let own = Set(SettingsCatalog.settings.map(\.id))
        func group(_ id: String?) -> String { SettingsCatalog.groups.first { $0.id == id }?.title ?? "" }
        // whole pages are results too ("Notifications: What to tell you"), named with their group
        let pages = SettingsCatalog.sections.filter { !own.contains($0.id) }.map { x -> Setting in
            let g = group(x.group)
            return Setting(id: x.id, section: x.id, title: x.title, label: g != x.title ? "\(g): \(x.title)" : x.title,
                           route: x.id == "rhythm" ? "/rhythm" : nil, owner: x.owner,
                           keywords: "\(g) \(x.keywords ?? "") \(x.intro ?? "")")
        }
        return (SettingsCatalog.settings + pages).map { s in
            let section = SettingsCatalog.section(s.section)
            // a page's label names its group only to show it: its own name is what counts as its title
            let title = own.contains(s.id) ? s.label ?? s.title : s.title
            let rest = [s.keywords, section?.title, group(section?.group), s.help].compactMap { $0 }.joined(separator: " ")
            return Entry(setting: s, title: split(title), rest: split(rest))
        }
    }()

    /// How well one typed word matches a list of words: the same 3, the start of one 2, inside one 1, a near miss 0.8.
    /// Not `loose` (for synonyms): only whole words and starts of words, so "cat" doesn't find "notifications".
    private static func score(_ q: String, _ words: [String], loose: Bool = true) -> Double {
        var best = 0.0
        let may = allowed(q)
        for w in words {
            if w == q { return 3 }
            if q.count >= 2, w.hasPrefix(q), loose || q.count >= 4 || w.count - q.count <= 1 {
                best = max(best, 2)
            } else if loose, q.count >= 4, w.contains(q) {
                best = max(best, 1)
            } else if loose, may > 0, abs(w.count - q.count) <= may, editDistance(q, w, limit: may) <= may {
                best = max(best, 0.8)
            }
        }
        return best
    }

    private static func score(_ q: String, _ e: Entry) -> Double {
        var best = max(score(q, e.title) * 2, score(q, e.rest))
        for other in synonyms[q] ?? [] {         // a synonym counts a little less than the word itself
            best = max(best, 0.7 * max(score(other, e.title, loose: false) * 2, score(other, e.rest, loose: false)))
        }
        return best
    }

    /// Best first; equal ones stay in the order they came.
    private static func ranked<T>(_ items: [(item: T, score: Double)], _ limit: Int) -> [(item: T, score: Double)] {
        let order = items.enumerated().sorted { a, b in
            a.element.score == b.element.score ? a.offset < b.offset : a.element.score > b.element.score
        }
        return order.prefix(limit).map(\.element)
    }

    /// Settings that match every word typed, best first.
    static func search(_ query: String, owner: Bool, limit: Int) -> [Hit] {
        let whole = norm(query)
        let words = whole.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        var found: [(item: Setting, score: Double)] = []
        for e in index where SettingsCatalog.visible(e.setting, owner: owner) {
            var total = 0.0
            var all = true
            for w in words {
                let s = score(w, e)
                if s == 0 { all = false; break }
                total += s
            }
            guard all else { continue }
            let title = e.title.joined(separator: " ")
            total += title == whole ? 8 : title.contains(whole) ? 4 : 0        // the whole name, or its words in order
            found.append((e.setting, total))
        }
        return ranked(found, limit).map { Hit(setting: $0.item, score: $0.score) }
    }

    private static let vocabulary: [String] = {
        var seen = Set<String>()
        let all = index.flatMap { $0.title + $0.rest } + SettingsCatalog.sections.flatMap { split($0.title) } + synonyms.keys.sorted()
        return all.filter { $0.count >= 3 && seen.insert($0).inserted }
    }()

    /// Whether `q` is `w` with letters left out ("colr" of "color").
    private static func shortened(_ q: String, _ w: String) -> Bool {
        var rest = Substring(q)
        for c in w where c == rest.first { rest = rest.dropFirst() }
        return rest.isEmpty
    }

    /// A spelling that finds something ("notifcation" → "notification").
    static func didYouMean(_ query: String, owner: Bool) -> String? {
        let words = split(query)
        guard !words.isEmpty else { return nil }
        // for each word that isn't a known one: the closest known words
        let options: [[String]] = words.map { q in
            if q.count < 3 || vocabulary.contains(q) { return [q] }
            let limit = q.count >= 8 ? 3 : 2
            let near = vocabulary.map { (word: $0, off: editDistance(q, $0, limit: limit)) }.filter { $0.off <= limit }
            let sorted = near.enumerated().sorted { x, y in
                let a = x.element, b = y.element
                if a.off != b.off { return a.off < b.off }
                let sa = shortened(q, a.word), sb = shortened(q, b.word)
                if sa != sb { return sa }
                let la = abs(a.word.count - q.count), lb = abs(b.word.count - q.count)
                return la == lb ? x.offset < y.offset : la < lb
            }
            let best = sorted.prefix(4).map { $0.element.word }
            return best.isEmpty ? [q] : best
        }
        if zip(options, words).allSatisfy({ $0.count == 1 && $0[0] == $1 }) { return nil }
        // the combinations, closest first: the first one that finds something
        var combinations: [[String]] = [[]]
        for option in options {
            combinations = Array(combinations.flatMap { c in option.map { c + [$0] } }.prefix(32))
        }
        for c in combinations {
            let q = c.joined(separator: " ")
            if c != words, !search(q, owner: owner, limit: 1).isEmpty { return q }
        }
        return nil
    }

    /// Settings near the best match: the rest of its page first, then ones that share words with it.
    private static func related(_ best: Setting, except: Set<String>, owner: Bool, limit: Int) -> [Setting] {
        let keys = Set(split(best.keywords ?? "").filter { $0.count >= 4 })
        var near: [(item: Setting, score: Double)] = []
        for e in index where e.setting.id != best.id && !except.contains(e.setting.id) && SettingsCatalog.visible(e.setting, owner: owner) {
            let same = e.setting.section == best.section
            let shared = e.rest.filter { keys.contains($0) }.count
            // one shared word, like "phone", says nothing
            if same || shared >= 2 { near.append((e.setting, (same ? 2 : 0) + Double(shared))) }
        }
        return ranked(near, limit).map(\.item)
    }
}
