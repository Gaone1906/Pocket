import AppKit
import Combine
import CryptoKit
import SwiftUI

struct RollinFeed: Identifiable {
    let id: String
    let name: String
    let detail: String
    let app: String?
    let symbol: String
    let tint: NSColor

    static let all = [
        RollinFeed(id: "whatsapp", name: "WhatsApp", detail: "New messages from WhatsApp in Pocket", app: "whatsapp", symbol: "message.fill",
                   tint: NSColor(srgbRed: 0.36, green: 0.80, blue: 0.53, alpha: 1)),
        RollinFeed(id: "otp", name: "One-time codes", detail: "Codes from Messages and Gmail", app: nil, symbol: "key.fill",
                   tint: NSColor(srgbRed: 0.97, green: 0.73, blue: 0.33, alpha: 1)),
    ]

    static func find(_ id: String) -> RollinFeed? { all.first { $0.id == id } }
}

struct RollinMessage: Identifiable {
    let id = UUID()
    let text: String
    let at: Date
}

struct RollinLine: Identifiable, Equatable {
    let id: String
    let text: String
    let mine: Bool
    let at: Date
    var who = ""

    init(id: String = UUID().uuidString, text: String, mine: Bool, at: Date, who: String = "") {
        self.id = id
        self.text = text
        self.mine = mine
        self.at = at
        self.who = who
    }

    init?(raw: [String: Any]) {
        guard let id = raw["id"] as? String, let text = raw["text"] as? String, let mine = raw["mine"] as? Bool, let at = raw["at"] as? Double else { return nil }
        self.init(id: id, text: text, mine: mine, at: Date(timeIntervalSince1970: at), who: raw["who"] as? String ?? "")
    }
}

struct RollinUnread {
    let chat: String
    let name: String
    let unread: Int
    let at: Date
    let text: String

    init(chat: String, name: String, unread: Int, at: Date, text: String) {
        self.chat = chat
        self.name = name
        self.unread = unread
        self.at = at
        self.text = text
    }

    init?(raw: [String: Any]) {
        guard let chat = raw["chat"] as? String, let name = raw["name"] as? String, let unread = raw["unread"] as? Int, let at = raw["at"] as? Double else { return nil }
        self.init(chat: chat, name: name, unread: unread, at: Date(timeIntervalSince1970: at), text: raw["text"] as? String ?? "")
    }
}

struct RollinThread: Identifiable {
    let id: String
    let feed: RollinFeed
    var name: String
    var messages: [RollinMessage]
    var tag = ""
    var unread = 0
    var recalled: [RollinLine] = []
    var preview = ""
    var at = Date()

    var lines: [RollinLine] {
        if !recalled.isEmpty { return recalled }
        if messages.isEmpty { return [RollinLine(id: "preview", text: preview, mine: false, at: at)] }
        return messages.map { RollinLine(id: $0.id.uuidString, text: $0.text, mine: false, at: $0.at) }
    }

    var named: Bool { name.contains(where: \.isLetter) }
    var group: Bool { RollinThread.chat(in: tag)?.hasSuffix("@g.us") ?? false }

    var short: String {
        let words = name.split(separator: " ").map(String.init)
        guard !group, let first = words.firstIndex(where: { $0.contains(where: \.isLetter) }) else { return name }
        return words[first].hasSuffix(".") && first + 1 < words.count ? "\(words[first]) \(words[first + 1])" : words[first]
    }

    static func chat(in tag: String) -> String? {
        guard let range = tag.range(of: #"(?<=(true|false)_)[^_]+@[^_]+"#, options: .regularExpression) else { return tag.contains("@") ? tag : nil }
        return String(tag[range])
    }

    var latest: String { RollinStore.flatten(messages.last?.text ?? preview, limit: 160) }
    var count: Int { max(messages.count, unread) }
    var countLabel: String { count > 99 ? "99+" : "\(count)" }
    var initial: String? { name.first(where: \.isLetter).map { String($0).uppercased() } }

    var tint: Color {
        let palette: [UInt32] = [0x12793F, 0x2563A8, 0x8A3FA0, 0xB03A5B, 0x0F766E, 0xA8481A]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
        return Color(hex: palette[sum % palette.count])
    }
}

final class RollinStore: ObservableObject {
    static let shared = RollinStore()
    let defaults = UserDefaults.standard
    let bar = RollinBar()
    var recent: [String: Date] = [:]

    @Published private(set) var present = false
    @Published var on: Bool {
        didSet {
            guard on != oldValue else { return }
            defaults.set(on, forKey: "rollin.on")
            note("rollin switched on=\(on)")
            if on { bar.settle(); RollinFeed.all.forEach { sweep($0.id) } } else { bar.clear(reason: "switched off") }
            AppDelegate.shared.syncOtp()
        }
    }
    @Published private(set) var feeds: [String: Bool]

    init() {
        let store = UserDefaults.standard
        on = store.object(forKey: "rollin.on") as? Bool ?? true
        feeds = Dictionary(uniqueKeysWithValues: RollinFeed.all.map { ($0.id, store.object(forKey: "rollin.feed.\($0.id)") as? Bool ?? true) })
    }

    func isOn(_ feed: String) -> Bool { feeds[feed] ?? false }

    func set(_ feed: String, on value: Bool) {
        guard feeds[feed] != value else { return }
        feeds[feed] = value
        defaults.set(value, forKey: "rollin.feed.\(feed)")
        note("rollin feed switched feed=\(feed) on=\(value)")
        if value { bar.settle(); sweep(feed) } else { bar.clear(feed: feed) }
        AppDelegate.shared.syncOtp()
    }

    func wants(_ feed: String) -> Bool { present && on && isOn(feed) }

    func attach() {
        guard !present else { return }
        present = true
        bar.settle()
        note("rollin attached on=\(on) feeds=\(feeds.filter(\.value).keys.sorted().joined(separator: ","))")
    }

    func detach() {
        guard present else { return }
        present = false
        bar.clear(reason: "app disabled")
        note("rollin detached")
    }

    func push(_ feed: String, title: String, body: String, tag: String = "") {
        guard wants(feed), let source = RollinFeed.find(feed) else { return }
        let title = RollinStore.flatten(title, limit: 60)
        let body = String(body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(6000))
        guard !title.isEmpty || !body.isEmpty else { return }
        let key = "\(feed)|\(title)|\(body)"
        let now = Date()
        recent = recent.filter { now.timeIntervalSince($0.value) < 10 }
        if recent[key] != nil { return note("rollin skipped feed=\(feed) cause=repeat within 10s") }
        recent[key] = now
        show(source, title: title, body: body, tag: tag)
    }

    func show(_ feed: RollinFeed, title: String, body: String, tag: String = "") {
        if feed.id == "otp" { bar.add(code: body) } else { bar.add(feed: feed, name: title.isEmpty ? feed.name : title, text: body, tag: tag) }
    }

    func sweep(_ feed: String) {
        guard present else { return }
        (AppDelegate.shared.app(feed) as? WebApp)?.sweepSoon()
    }

    static func seal(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func remember(_ threads: [RollinThread]) {
        var past = (defaults.dictionary(forKey: "rollin.dismissed") as? [String: Double] ?? [:]).filter { Date().timeIntervalSince1970 - $0.value < 180 * 86400 }
        for thread in threads { past[RollinStore.seal(thread.id)] = max(thread.at.timeIntervalSince1970, thread.messages.last?.at.timeIntervalSince1970 ?? 0) }
        defaults.set(past, forKey: "rollin.dismissed")
    }

    static func recent(_ chats: [RollinUnread], now: Date = Date(), days: Double = 5, most: Int = 100) -> [RollinUnread] {
        var total = 0
        return chats.filter { now.timeIntervalSince($0.at) <= days * 86400 }.sorted { $0.at > $1.at }.filter { chat in
            guard total + chat.unread <= most else { return false }
            total += chat.unread
            return true
        }
    }

    func sync(_ feed: String, chats: [RollinUnread], archived: Int) {
        guard wants(feed), let source = RollinFeed.find(feed) else { return }
        let past = defaults.dictionary(forKey: "rollin.dismissed") as? [String: Double] ?? [:]
        let kept = RollinStore.recent(chats)
        let open = kept.filter { chat in past[RollinStore.seal("\(feed)|\(chat.chat)")].map { chat.at.timeIntervalSince1970 > $0 + 1 } ?? true }
        let added = bar.sync(source, chats: open)
        note("rollin unread chats=\(chats.count) kept=\(kept.count) messages=\(kept.reduce(0) { $0 + $1.unread }) added=\(added) dismissedBefore=\(kept.count - open.count) archived=\(archived)")
    }

    func recall(_ thread: RollinThread) {
        guard !thread.tag.isEmpty, let app = AppDelegate.shared.app(thread.feed.id) as? WebApp else { return }
        app.recall(tag: thread.tag, count: min(max(5, thread.messages.count), 30)) { [weak self] lines, unread in
            self?.bar.fill(thread.id, lines: lines, unread: unread)
        }
    }

    func sample() {
        guard present && on else { return }
        let steps: [(Double, String, String, String)] = [
            (0, "whatsapp", "Rohan", "Hey, I booked the show"),
            (1.6, "whatsapp", "Rohan", "It starts at 7:40 and we have two seats in row H. Parking there fills up early, so let's take the metro and walk the last bit. I'll carry the snacks if you bring the tickets on your phone."),
            (3, "otp", "Code", "482913"),
            (3.6, "whatsapp", "Rohan", "Meet you at the gate?"),
            (5, "whatsapp", "Aisha", "Dinner tonight?"),
        ]
        for (wait, id, title, body) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, self.wants(id), let feed = RollinFeed.find(id) else { return }
                self.show(feed, title: title, body: body)
                guard title == "Rohan" else { return }
                let now = Date()
                let news = (self.bar.threads.first { $0.id == "whatsapp|Rohan" }?.messages ?? []).map { RollinLine(id: $0.id.uuidString, text: $0.text, mine: false, at: $0.at) }
                self.bar.fill("whatsapp|Rohan", lines: [RollinLine(id: "a", text: "Movie on Sunday?", mine: false, at: now.addingTimeInterval(-7500)),
                                                       RollinLine(id: "b", text: "Yes! Can you book it?", mine: true, at: now.addingTimeInterval(-7400))] + news, unread: news.count)
            }
        }
        note("rollin sample shown")
    }

    static func flatten(_ text: String, limit: Int) -> String {
        let single = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return single.count > limit ? String(single.prefix(limit - 1)) + "…" : single
    }
}

struct RollinSpot: Equatable {
    enum Kind: Equatable {
        case code
        case live(String)
        case dot(String)
        case inbox([String])
    }
    let kind: Kind
    let x: CGFloat
    let width: CGFloat
}

final class RollinBar: ObservableObject {
    static let widest: CGFloat = 320
    static let gap: CGFloat = 6
    static let slot: CGFloat = 10
    static let faces = 2
    static let nameCap: CGFloat = 110
    static let tightCap: CGFloat = 60

    @Published private(set) var threads: [RollinThread] = []
    @Published private(set) var live: String?
    @Published private(set) var code: String?
    @Published private(set) var copied = false
    @Published private(set) var room: CGFloat = RollinBar.widest

    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    var waiting: [String] = []
    var item: NSStatusItem?
    var card: Panel?
    var cardIds: [String] = []
    var listing = false
    var clicks: [Any] = []
    var liveWork: DispatchWorkItem?
    var fitWork: DispatchWorkItem?

    static func wide(_ text: String, _ weight: NSFont.Weight = .regular, digits: Bool = false) -> CGFloat {
        let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: 13, weight: weight) : NSFont.systemFont(ofSize: 13, weight: weight)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
    }

    static func spaced(_ code: String) -> String {
        code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
    }

    static func nameWidth(_ name: String) -> CGFloat { min(wide(name, .semibold), nameCap) }

    var codeLabel: String { copied ? "Copied" : "Code" }

    var spots: [RollinSpot] {
        var out: [RollinSpot] = []
        var left: CGFloat = 0
        if let code {
            let width = 26 + RollinBar.wide(codeLabel) + 7 + RollinBar.wide(RollinBar.spaced(code), .semibold, digits: true) + RollinBar.slot
            out.append(RollinSpot(kind: .code, x: 0, width: width))
            left = width + 12
        }
        for faces in (0...RollinBar.faces).reversed() {
            for cap in [RollinBar.nameCap, RollinBar.tightCap] {
                if let found = people(faces, cap: cap, from: left) { return out + found }
            }
        }
        return out
    }

    func people(_ faces: Int, cap: CGFloat, from left: CGFloat) -> [RollinSpot]? {
        let current = threads.first { $0.id == live }
        let known = threads.filter { $0.named && $0.id != live }.sorted { $0.at > $1.at }.prefix(max(faces - (current == nil ? 0 : 1), 0))
        let shown = Set(known.map(\.id) + [live].compactMap { $0 })
        let rest = threads.filter { !shown.contains($0.id) }.sorted { $0.at > $1.at }
        var out: [RollinSpot] = []
        var right = room
        if inbox || !rest.isEmpty {
            let width = RollinBar.icon(rest.count)
            right -= width
            out.append(RollinSpot(kind: .inbox(rest.map(\.id)), x: right, width: width))
            right -= RollinBar.gap
        }
        let dots = known.map { ($0, RollinBar.dot($0, cap: cap)) }
        let taken = dots.reduce(0) { $0 + $1.1 + RollinBar.gap }
        if let thread = current {
            let text = thread.latest.isEmpty ? 0 : 7 + RollinBar.wide(thread.latest)
            let least = 26 + RollinBar.nameWidth(thread.short) + RollinBar.slot
            guard faces <= 1 || right - taken - left >= least + 60 else { return nil }
            let width = min(least + text, max(right - taken - left, 60))
            right -= width
            out.append(RollinSpot(kind: .live(thread.id), x: right, width: width))
            right -= RollinBar.gap
        }
        for (thread, width) in dots {
            guard right - width >= left else { return nil }
            right -= width
            out.append(RollinSpot(kind: .dot(thread.id), x: right, width: width))
            right -= RollinBar.gap
        }
        return out
    }

    var inbox: Bool { RollinStore.shared.wants("whatsapp") && Layout.shared.enabled.contains("whatsapp") }

    static func dot(_ thread: RollinThread, cap: CGFloat) -> CGFloat {
        24 + min(nameWidth(thread.short), cap) + tally(thread) + slot
    }

    static func tally(_ thread: RollinThread) -> CGFloat {
        thread.count > 1 ? 6 + wide(thread.countLabel, .semibold, digits: true) : 0
    }

    static func nameRoom(_ thread: RollinThread, in width: CGFloat) -> CGFloat {
        max(min(nameWidth(thread.short), width - 24 - tally(thread) - slot), 0)
    }

    static func icon(_ count: Int) -> CGFloat { 28 + (count > 0 ? 4 + wide("\(count)", .semibold, digits: true) : 0) }

    func add(code value: String) {
        code = value
        copied = false
        settle()
        note("rollin code shown digits=\(value.count)")
    }

    func fill(_ id: String, lines: [RollinLine], unread: Int) {
        guard let index = threads.firstIndex(where: { $0.id == id }) else { return }
        guard threads[index].recalled != lines || threads[index].unread != unread else { return }
        threads[index].recalled = lines
        threads[index].unread = unread
        if cardIds.contains(id) { layoutCard() }
    }

    func sync(_ feed: RollinFeed, chats: [RollinUnread]) -> Int {
        var next = threads
        var added = 0
        for chat in chats {
            let id = "\(feed.id)|\(chat.chat)"
            if let index = next.firstIndex(where: { $0.id == id }) {
                next[index].unread = chat.unread
                if !chat.name.isEmpty { next[index].name = chat.name }
                if !chat.text.isEmpty { next[index].preview = chat.text }
            } else {
                var thread = RollinThread(id: id, feed: feed, name: chat.name, messages: [])
                thread.tag = chat.chat
                thread.unread = chat.unread
                thread.preview = chat.text
                thread.at = chat.at
                next.append(thread)
                added += 1
            }
        }
        threads = next
        settle()
        return added
    }

    func add(feed: RollinFeed, name: String, text: String, tag: String = "") {
        let id = "\(feed.id)|\(RollinThread.chat(in: tag) ?? name)"
        let message = RollinMessage(text: text, at: Date())
        if let index = threads.firstIndex(where: { $0.id == id }) {
            threads[index].messages.append(message)
            if threads[index].messages.count > 200 { threads[index].messages.removeFirst() }
        } else {
            threads.append(RollinThread(id: id, feed: feed, name: name, messages: [message]))
        }
        if let index = threads.firstIndex(where: { $0.id == id }) {
            threads[index].tag = tag
            threads[index].at = message.at
            if !threads[index].recalled.isEmpty { threads[index].recalled.append(RollinLine(id: message.id.uuidString, text: text, mine: false, at: message.at)) }
            RollinStore.shared.recall(threads[index])
        }
        note("rollin message feed=\(feed.id) chars=\(text.count) inThread=\(threads.first { $0.id == id }?.messages.count ?? 0) threads=\(threads.count) waiting=\(waiting.count)")
        if cardIds.contains(id), !listing {
            layoutCard()
        } else if live == id {
            hold()
        } else if !waiting.contains(id), threads.first(where: { $0.id == id })?.named == true {
            waiting.append(id)
            if live == nil { advance() }
        }
        settle()
    }

    func advance() {
        liveWork?.cancel()
        live = waiting.isEmpty ? nil : waiting.removeFirst()
        if live != nil { hold() }
        settle()
    }

    func hold() {
        liveWork?.cancel()
        let letters = threads.first { $0.id == live }?.latest.count ?? 0
        let seconds = waiting.count > 2 ? 2.5 : min(max(Double(letters) * 0.06, 3), 6)
        let work = DispatchWorkItem { [weak self] in self?.advance() }
        liveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func settle() {
        fitWork?.cancel()
        fitWork = nil
        guard code != nil || !threads.isEmpty || inbox else { return remove(reason: "empty") }
        guard let item = ensureItem() else { return }
        let total = threads.reduce(0) { $0 + $1.count }
        item.button?.setAccessibilityLabel("Rollin, messages: \(total)\(code == nil ? "" : ", one code")")
        let target = code != nil ? room : ceil(room - (spots.map(\.x).min() ?? 0))
        if target >= item.length {
            item.length = target
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.item?.length = target }
        fitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func ensureItem() -> NSStatusItem? {
        if let item { return item }
        let item = NSStatusBar.system.statusItem(withLength: 60)
        guard let button = item.button else {
            NSStatusBar.system.removeStatusItem(item)
            note("rollin unavailable cause=no status button")
            return nil
        }
        button.title = ""
        button.image = nil
        button.target = self
        button.action = #selector(clicked)
        (button.cell as? NSButtonCell)?.highlightsBy = []
        button.setAccessibilityLabel("Rollin")
        let host = RollinBarHost(rootView: RollinBarView(bar: self))
        host.sizingOptions = []
        host.frame = button.bounds
        host.autoresizingMask = [.width, .height]
        button.addSubview(host)
        self.item = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.measure() }
        note("rollin shown height=\(Int(button.bounds.height))")
        return item
    }

    func measure() {
        guard let window = item?.button?.window, let screen = window.screen, let area = screen.auxiliaryTopRightArea else { return }
        let space = window.frame.maxX - area.minX - 8
        guard space >= 200 else { return note("rollin room kept space=\(Int(space))") }
        let next = min(RollinBar.widest, space.rounded(.down))
        guard next != room else { return }
        room = next
        settle()
        note("rollin room=\(Int(next))")
    }

    func remove(reason: String) {
        fitWork?.cancel()
        fitWork = nil
        closeCard()
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
        note("rollin hidden reason=\(reason)")
    }

    func clear(reason: String) {
        liveWork?.cancel()
        fitWork?.cancel()
        threads = []
        waiting = []
        live = nil
        code = nil
        remove(reason: reason)
    }

    func clear(feed: String) {
        if feed == "otp" { code = nil }
        drop(threads.filter { $0.feed.id == feed }.map(\.id), reason: "feed off")
    }

    func dismiss(_ ids: [String]) {
        RollinStore.shared.remember(threads.filter { ids.contains($0.id) })
        drop(ids, reason: "dismissed")
    }

    func drop(_ ids: [String], reason: String) {
        let count = threads.filter { ids.contains($0.id) }.reduce(0) { $0 + $1.count }
        threads.removeAll { ids.contains($0.id) }
        waiting.removeAll { ids.contains($0) }
        cardIds.removeAll { ids.contains($0) }
        note("rollin cleared reason=\(reason) messages=\(count) threads=\(threads.count)")
        if cardIds.isEmpty { closeCard() } else { layoutCard() }
        if let live, ids.contains(live) { advance() } else { settle() }
    }

    @objc func clicked() {
        guard let button = item?.button, let window = NSApp.currentEvent?.window ?? button.window else { return }
        let edge = window.frame.maxX - (window.frame.width - button.bounds.width) / 2
        press(at: room - (edge - pointer().x))
    }

    func press(at x: CGFloat) {
        guard let spot = spots.first(where: { x >= $0.x - 3 && x < $0.x + $0.width + 3 }) else { return closeCard() }
        switch spot.kind {
        case .code: copyCode()
        case .live(let id), .dot(let id): toggleCard([id])
        case .inbox(let ids): toggleCard(ids, list: true)
        }
    }

    func copyCode() {
        guard let value = code, !copied else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copied = true
        note("rollin code copied digits=\(value.count)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            guard let self, self.copied else { return }
            self.copied = false
            self.code = nil
            self.settle()
        }
    }

    func toggleCard(_ ids: [String], list: Bool = false) {
        if list ? listing : cardIds == ids && !listing { return closeCard() }
        closeCard()
        cardIds = ids
        listing = list
        if !list {
            waiting.removeAll { ids.contains($0) }
            if let live, ids.contains(live) { advance() }
        }
        layoutCard()
        watchClicks()
        if !list { threads.filter { ids.contains($0.id) }.forEach(RollinStore.shared.recall) }
        note("rollin card opened threads=\(ids.count) list=\(list)")
    }

    func layoutCard() {
        let shown = threads.filter { cardIds.contains($0.id) }.sorted { $0.at > $1.at }
        guard listing || !shown.isEmpty, let button = item?.button, let window = button.window else { return closeCard() }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let bounds = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let theme = BoardThemeStore.shared.theme
        let full = NSHostingView(rootView: RollinCard(threads: shown, theme: theme, scrolls: false, listing: listing)).fittingSize.height
        let most = min(460, bounds.height - 40)
        let size = NSSize(width: RollinCard.width, height: min(full, most))
        let card = self.card ?? makeCard()
        self.card = card
        let host = RollinCardHost(rootView: RollinCard(threads: shown, theme: theme, scrolls: full > most, listing: listing,
                                                       dismiss: { [weak self] ids in self?.dismiss(ids) }, open: { [weak self] id in self?.toggleCard([id]) }))
        host.sizingOptions = []
        host.appearance = theme.appearance
        card.contentView = host
        let x = min(max(anchor.maxX - size.width, bounds.minX + 8), bounds.maxX - size.width - 8)
        card.setFrame(NSRect(x: x, y: anchor.minY - 6 - size.height, width: size.width, height: size.height), display: true)
        card.invalidateShadow()
        card.orderFrontRegardless()
    }

    func makeCard() -> Panel {
        let card = Panel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        card.level = .statusBar
        card.isOpaque = false
        card.backgroundColor = .clear
        card.hasShadow = true
        card.hidesOnDeactivate = false
        card.isReleasedWhenClosed = false
        card.becomesKeyOnlyIfNeeded = true
        card.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        card.onEscape = { [weak self] in self?.closeCard() }
        return card
    }

    func watchClicks() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let far = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.closeCard() }) { clicks.append(far) }
        if let near = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            guard let self else { return event }
            if event.window !== self.card, event.window !== self.item?.button?.window { self.closeCard() }
            return event
        }) { clicks.append(near) }
    }

    func closeCard() {
        clicks.forEach(NSEvent.removeMonitor)
        clicks = []
        cardIds = []
        listing = false
        card?.orderOut(nil)
        card = nil
    }
}

final class RollinBarHost: NSHostingView<RollinBarView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class RollinCardHost: NSHostingView<RollinCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct RollinAvatar: View {
    let letter: String?
    let tint: Color

    var body: some View {
        Circle().fill(tint).frame(width: 16, height: 16).overlay {
            if let letter {
                Text(letter).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill").font(.system(size: 8)).foregroundStyle(.white)
            }
        }
    }
}

struct RollinBarView: View {
    @ObservedObject var bar: RollinBar
    @Environment(\.accessibilityReduceMotion) private var still

    struct Pill: Identifiable {
        let id: String
        let spot: RollinSpot
    }

    var pills: [Pill] {
        bar.spots.map { spot in
            switch spot.kind {
            case .code: Pill(id: "code", spot: spot)
            case .live(let id), .dot(let id): Pill(id: id, spot: spot)
            case .inbox: Pill(id: "inbox", spot: spot)
            }
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(pills) { pill in
                content(pill.spot)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .frame(width: pill.spot.width, height: 22, alignment: .leading)
                    .background(Color.primary.opacity(pill.id == "inbox" ? 0 : 0.13))
                    .clipShape(Capsule())
                    .offset(x: pill.spot.x)
                    .transition(.opacity)
            }
        }
        .frame(width: bar.room, height: 22, alignment: .topLeading)
        .animation(still ? nil : .timingCurve(0.3, 0.9, 0.3, 1, duration: 0.45), value: bar.spots)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .trailing)
    }

    @ViewBuilder func content(_ spot: RollinSpot) -> some View {
        switch spot.kind {
        case .code:
            HStack(spacing: 7) {
                RollinAvatar(letter: "#", tint: Color(hex: 0x8F5608))
                Text(bar.codeLabel).fixedSize()
                Text(RollinBar.spaced(bar.code ?? "")).fontWeight(.semibold).monospacedDigit().fixedSize()
            }
            .padding(.leading, 3)
        case .live(let id), .dot(let id):
            if let thread = bar.threads.first(where: { $0.id == id }) {
                HStack(spacing: spot.kind == .live(id) ? 7 : 6) {
                    RollinAvatar(letter: thread.initial, tint: thread.tint)
                    if spot.kind == .live(id) {
                        Text(thread.short).fontWeight(.semibold).frame(width: RollinBar.nameWidth(thread.short), alignment: .leading)
                        Text(thread.latest).padding(.trailing, RollinBar.slot)
                    } else {
                        Text(thread.short).fontWeight(.medium).frame(width: RollinBar.nameRoom(thread, in: spot.width), alignment: .leading)
                        if thread.count > 1 { Text(thread.countLabel).fontWeight(.semibold).monospacedDigit().fixedSize().opacity(0.7) }
                    }
                }
                .padding(.leading, 3)
            }
        case .inbox(let ids):
            HStack(spacing: 4) {
                Image(systemName: ids.isEmpty ? "message" : "message.fill").font(.system(size: 14))
                if !ids.isEmpty { Text("\(ids.count)").fontWeight(.semibold).monospacedDigit().fixedSize() }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct RollinCard: View {
    static let width: CGFloat = 320
    let threads: [RollinThread]
    let theme: BoardTheme
    let scrolls: Bool
    var listing = false
    var dismiss: ([String]) -> Void = { _ in }
    var open: (String) -> Void = { _ in }

    struct Row: Identifiable {
        let line: RollinLine
        let stamp: String?
        let fresh: Bool
        let opens: Bool
        let closes: Bool
        var id: String { line.id }
    }

    static func stamp(_ date: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInYesterday(date) { return "Yesterday \(time)" }
        return "\(date.formatted(.dateTime.day().month(.abbreviated))), \(time)"
    }

    static func rows(_ thread: RollinThread) -> [Row] {
        let lines = thread.lines
        let theirs = lines.indices.filter { !lines[$0].mine }
        let first = thread.unread > 0 && thread.unread < theirs.count ? theirs[theirs.count - thread.unread] : 0
        func breaks(_ index: Int) -> Bool {
            index == 0 || lines[index].at.timeIntervalSince(lines[index - 1].at) >= 900
        }
        func splits(_ index: Int) -> Bool {
            breaks(index) || index == first || lines[index].mine != lines[index - 1].mine || lines[index].who != lines[index - 1].who
        }
        return lines.indices.map { index in
            Row(line: lines[index], stamp: breaks(index) ? stamp(lines[index].at) : nil, fresh: index == first && index > 0,
                opens: splits(index), closes: index == lines.count - 1 || splits(index + 1))
        }
    }

    var body: some View {
        Group {
            if scrolls {
                ScrollView { list }.defaultScrollAnchor(listing ? .top : .bottom)
            } else {
                list
            }
        }
        .frame(width: RollinCard.width)
        .background(theme.backdrop)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(theme.line, lineWidth: 1))
        .environment(\.colorScheme, theme.colorScheme)
    }

    var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if listing {
                index
            } else {
                ForEach(threads) { section($0) }
            }
        }
        .frame(width: RollinCard.width)
    }

    var index: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(threads.isEmpty ? "No other messages" : threads.count == 1 ? "1 chat" : "\(threads.count) chats").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                if !threads.isEmpty { pill("Dismiss all") { dismiss(threads.map(\.id)) } }
            }
            .padding(.bottom, threads.isEmpty ? 0 : 4)
            ForEach(threads.filter(\.named)) { row($0) }
            if threads.contains(where: { !$0.named }) {
                Text("Unknown numbers").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.muted).padding(.top, 8)
                ForEach(threads.filter { !$0.named }) { row($0) }
            }
        }
        .padding(14)
    }

    func row(_ thread: RollinThread) -> some View {
        Button { open(thread.id) } label: {
            HStack(spacing: 9) {
                RollinAvatar(letter: thread.initial, tint: thread.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(thread.name).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.ink)
                    if !thread.latest.isEmpty { Text(thread.latest).font(.system(size: 12)).foregroundStyle(theme.muted) }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Text(thread.countLabel).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(theme.accentInkStyle)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.accentInkStyle)
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(Capsule().fill(theme.accent.opacity(theme.isDark ? 0.2 : 0.16)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    func section(_ thread: RollinThread) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                RollinAvatar(letter: thread.initial, tint: thread.tint)
                Text(thread.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                pill("Dismiss") { dismiss([thread.id]) }
            }
            ForEach(RollinCard.rows(thread)) { row in bubble(row) }
        }
        .padding(14)
    }

    @ViewBuilder func bubble(_ row: Row) -> some View {
        let mine = row.line.mine
        if row.fresh {
            HStack(spacing: 8) {
                Rectangle().fill(theme.line).frame(height: 1)
                Text("New").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.accentInkStyle)
                Rectangle().fill(theme.line).frame(height: 1)
            }
            .padding(.top, 12)
        }
        if let stamp = row.stamp {
            Text(stamp)
                .font(.system(size: 11))
                .foregroundStyle(theme.muted)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
        }
        VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
            if row.opens, !mine, !row.line.who.isEmpty {
                Text(row.line.who).font(.system(size: 11)).foregroundStyle(theme.muted).lineLimit(1).padding(.leading, 11)
            }
            Text(row.line.text.isEmpty ? "New message" : row.line.text)
                .font(.system(size: 13))
                .foregroundStyle(mine ? (theme.isDark ? theme.backdrop : Color.white) : theme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background {
                    let shape = UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: !mine && row.closes ? 4 : 14,
                                                       bottomTrailingRadius: mine && row.closes ? 4 : 14, topTrailingRadius: 14)
                    if mine { shape.fill(theme.accentInk) } else { shape.fill(theme.pill).overlay(shape.strokeBorder(theme.line, lineWidth: 1)) }
                }
                .accessibilityLabel("\(mine ? "You" : row.line.who.isEmpty ? "Them" : row.line.who): \(row.line.text)")
        }
        .padding(mine ? .leading : .trailing, 48)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(.top, row.opens ? 8 : 3)
    }
}

final class RollinApp: PocketApp {
    override var defaultSize: NSSize { NSSize(width: 340, height: 330) }
    override var resizable: Bool { false }

    override func makeContent() -> NSView {
        ThemedHostingView(rootView: RollinView(store: RollinStore.shared, layout: Layout.shared))
    }

    override func start() { RollinStore.shared.attach() }

    override func stop() {
        RollinStore.shared.detach()
        super.stop()
    }
}

private struct RollinView: View {
    @ObservedObject var store: RollinStore
    @ObservedObject var layout: Layout
    @ObservedObject var themes = BoardThemeStore.shared

    var body: some View {
        let theme = themes.theme
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Rollin")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.ink)
                Text("New notifications wait in the menu bar")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.muted)
            }
            row(title: "Rollin", detail: store.on ? "On" : "Off", icon: nil, tint: nil, enabled: true,
                isOn: Binding(get: { store.on }, set: { store.on = $0 }))
                .background(RoundedRectangle(cornerRadius: 14).fill(theme.card))
                .boardEdge(14)
            VStack(alignment: .leading, spacing: 8) {
                Text("Apps")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.muted)
                    .padding(.leading, 4)
                VStack(spacing: 0) {
                    ForEach(Array(RollinFeed.all.enumerated()), id: \.element.id) { index, feed in
                        if index > 0 { Rectangle().fill(theme.line).frame(height: 1).padding(.leading, 52) }
                        row(title: feed.name, detail: detail(feed), icon: icon(feed), tint: Color(nsColor: feed.tint), enabled: store.on,
                            isOn: Binding(get: { store.isOn(feed.id) }, set: { store.set(feed.id, on: $0) }))
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14).fill(theme.card))
                .boardEdge(14)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button {
                    store.sample()
                } label: {
                    Text("Show a sample")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accentInkStyle)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(theme.accent.opacity(theme.isDark ? 0.2 : 0.16)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!store.on)
                .opacity(store.on ? 1 : 0.5)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 26)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .id(theme.id)
        .background(BoardBackdrop(theme: theme).ignoresSafeArea())
        .environment(\.colorScheme, theme.colorScheme)
        .fontDesign(.rounded)
        .tint(theme.accent)
        .animation(Board.glide, value: store.on)
    }

    func detail(_ feed: RollinFeed) -> String {
        if let app = feed.app, !layout.enabled.contains(app) { return "Turn on \(feed.name) in Pocket to use this" }
        return feed.detail
    }

    func icon(_ feed: RollinFeed) -> NSImage? {
        guard let app = feed.app.flatMap(spec) else { return NSImage(systemSymbolName: feed.symbol, accessibilityDescription: feed.name) }
        return AppIcon.render(app, tint: feed.tint)
    }

    func row(title: String, detail: String, icon: NSImage?, tint: Color?, enabled: Bool, isOn: Binding<Bool>) -> some View {
        let theme = themes.theme
        return HStack(spacing: 12) {
            if let icon {
                Image(nsImage: icon)
                    .renderingMode(icon.isTemplate ? .template : .original)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(tint ?? theme.ink)
                    .frame(width: 16, height: 16)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill((tint ?? theme.accent).opacity(0.16)))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.ink)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.muted)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .tint(theme.accent)
                .disabled(!enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .opacity(enabled ? 1 : 0.5)
    }
}
