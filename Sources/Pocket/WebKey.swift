import Foundation

final class WebKey {
    static let shared = WebKey()
    static let path = NSHomeDirectory() + "/Library/Application Support/Pocket/Helpers/PocketKey"

    private(set) var data: Data?
    private var settled = false
    private var asking = false
    private var waiting: [() -> Void] = []

    static func decode(_ raw: Data) -> Data? {
        guard let key = Data(base64Encoded: raw), key.count == 16 else { return nil }
        return key
    }

    func prepare(_ next: @escaping () -> Void) {
        if settled { return next() }
        waiting.append(next)
        guard !asking else { return }
        asking = true
        guard FileManager.default.isExecutableFile(atPath: WebKey.path) else { return finish(nil, cause: "no helper") }
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            let out = Pipe()
            task.executableURL = URL(fileURLWithPath: WebKey.path)
            task.arguments = [Bundle.main.bundleIdentifier ?? "com.pranav.pocket"]
            task.standardOutput = out
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return DispatchQueue.main.async { self.finish(nil, cause: "helper did not start") } }
            let raw = out.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let key = task.terminationStatus == 0 ? WebKey.decode(raw) : nil
            DispatchQueue.main.async { self.finish(key, cause: "exit=\(task.terminationStatus) bytes=\(raw.count)") }
        }
    }

    private func finish(_ key: Data?, cause: String) {
        data = key
        settled = true
        asking = false
        note(key == nil ? "pocket web key left to WebKit cause=\(cause)" : "pocket web key ready from helper")
        let ready = waiting
        waiting = []
        ready.forEach { $0() }
    }
}
