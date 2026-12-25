import AppKit
import Combine

enum WarpState: Equatable {
    case unknown, off, connecting, disconnecting, on, missing, failed

    var label: String {
        switch self {
        case .unknown: return "WARP"
        case .off: return "WARP off"
        case .connecting: return "Connecting"
        case .disconnecting: return "Turning off"
        case .on: return "WARP on"
        case .missing: return "Not installed"
        case .failed: return "WARP error"
        }
    }

    var changing: Bool { self == .connecting || self == .disconnecting }

    static func parse(_ data: Data) -> WarpState? {
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let status = reply["status"] as? String else { return nil }
        switch status {
        case "Connected": return .on
        case "Connecting": return .connecting
        case "Disconnecting": return .disconnecting
        case "Disconnected": return .off
        default: return .failed
        }
    }
}

final class WarpStore: ObservableObject {
    static let shared = WarpStore()

    @Published private(set) var state: WarpState = .unknown
    @Published private(set) var problem: String?
    var onChange: (() -> Void)?
    private let queue = DispatchQueue(label: "pocket.warp")
    private var turn = 0
    private var switching = false

    var help: String {
        if let problem { return problem }
        switch state {
        case .on, .connecting: return "Cloudflare WARP: click to turn off"
        case .missing: return "Install Cloudflare WARP to use this"
        default: return "Cloudflare WARP: click to turn on"
        }
    }

    func refresh() {
        guard !switching else { return }
        turn += 1
        read(turn: turn, left: 20)
    }

    func toggle(source: String) {
        guard !switching else { return }
        let wanted = !(state == .on || state == .connecting)
        turn += 1
        let turn = turn
        switching = true
        problem = nil
        set(wanted ? .connecting : .disconnecting)
        note("pocket warp switching on=\(wanted) source=\(source)")
        run([wanted ? "connect" : "disconnect"]) { [weak self] reply in
            guard let self else { return }
            switching = false
            guard let reply else { return set(.missing) }
            guard reply.ok else { return fail(reply.text) }
            read(turn: turn, left: 20, wanted: wanted)
        }
    }

    private func read(turn: Int, left: Int, wanted: Bool? = nil) {
        run(["--json", "status"]) { [weak self] reply in
            guard let self, turn == self.turn else { return }
            guard let reply else { return set(.missing) }
            guard reply.ok, let found = WarpState.parse(reply.data) else { return fail(reply.text) }
            let settled = wanted.map { found == ($0 ? .on : .off) } ?? !found.changing
            if settled || left == 0 {
                if wanted != nil, !settled { return fail("WARP did not finish switching (\(found.label))") }
                problem = found == .failed ? "Cloudflare WARP reports a problem" : nil
                return set(found)
            }
            if wanted == nil { set(found) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, turn == self.turn else { return }
                read(turn: turn, left: left - 1, wanted: wanted)
            }
        }
    }

    private func fail(_ detail: String) {
        let line = detail.split(separator: "\n").first.map(String.init) ?? "No answer from Cloudflare WARP"
        problem = line
        note("pocket warp failed detail=\(line)")
        set(.failed)
    }

    private func set(_ next: WarpState) {
        guard next != state else { return }
        state = next
        note("pocket warp state=\(next)")
        onChange?()
        if next == .missing { Layout.shared.syncAvailability() }
    }

    private func run(_ arguments: [String], done: @escaping ((ok: Bool, data: Data, text: String)?) -> Void) {
        queue.async {
            let tool = WarpTool.command
            guard WarpTool.installed else { return DispatchQueue.main.async { done(nil) } }
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = output
            process.standardInput = FileHandle.nullDevice
            var reply: (ok: Bool, data: Data, text: String)
            do {
                try process.run()
                let limit = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: limit)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                limit.cancel()
                reply = (process.terminationStatus == 0, data, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            } catch {
                reply = (false, Data(), error.localizedDescription)
            }
            DispatchQueue.main.async { done(reply) }
        }
    }
}

final class WarpApp: PocketApp {
    private var timer: Timer?

    override var keepsDropdownOpen: Bool { true }

    override func start() {
        WarpStore.shared.onChange = { [weak self] in self?.changed() }
        WarpStore.shared.refresh()
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            guard let self, Layout.shared.inBar(spec.id) else { return }
            WarpStore.shared.refresh()
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func stop() {
        timer?.invalidate()
        timer = nil
        WarpStore.shared.onChange = nil
        super.stop()
    }

    override func toggle(anchor: NSStatusItem?, source: String) {
        WarpStore.shared.toggle(source: source)
    }

    override func show(anchor: NSStatusItem?, source: String) {}

    override func barImage() -> NSImage? {
        let symbol = WarpStore.shared.state == .on ? "cloud.fill" : "cloud"
        return AppIcon.render(AppSpec(id: spec.id, name: spec.name, summary: spec.summary, symbol: symbol, glyph: nil, hotKey: nil, web: nil))
    }
}
