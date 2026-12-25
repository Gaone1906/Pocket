import AppKit
import Combine

enum WarpTool {
    static var app = "/Applications/Cloudflare WARP.app"
    static var command: String { app + "/Contents/Resources/warp-cli" }
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: command) }
}

enum WarpInstallPhase: Equatable {
    case idle, downloading(Double), checking, installing, done, failed(String)

    var busy: Bool {
        switch self {
        case .downloading, .checking, .installing: return true
        case .idle, .done, .failed: return false
        }
    }

    var label: String {
        switch self {
        case .idle: return "Needs the free Cloudflare WARP app (about 180 MB)"
        case .downloading(let part): return "Downloading from Cloudflare… \(Int(part * 100))%"
        case .checking: return "Checking Cloudflare's signature…"
        case .installing: return "Installing… macOS asks for your password"
        case .done: return "Installed"
        case .failed(let reason): return reason
        }
    }
}

final class WarpInstaller: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = WarpInstaller()
    static let source = URL(string: "https://downloads.cloudflareclient.com/v1/download/macos/ga")!
    static let signer = "origin=Developer ID Installer: Cloudflare Inc. (68WVV388M8)"

    @Published private(set) var phase: WarpInstallPhase = .idle
    private var session: URLSession?

    func install() {
        guard !phase.busy else { return }
        guard !WarpTool.installed else { return finish() }
        phase = .downloading(0)
        note("pocket warp install downloading url=\(WarpInstaller.source.absoluteString)")
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
        self.session = session
        session.downloadTask(with: WarpInstaller.source).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64, totalBytesWritten total: Int64, totalBytesExpectedToWrite expected: Int64) {
        guard expected > 0 else { return }
        let part = Double(total) / Double(expected)
        if case .downloading(let shown) = phase, part - shown < 0.01 { return }
        phase = .downloading(part)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { return fail("Cloudflare's download didn't work (\(status))", detail: "status=\(status)") }
        let package = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-warp-\(UUID().uuidString).pkg")
        do {
            try FileManager.default.moveItem(at: location, to: package)
        } catch {
            return fail("The download couldn't be saved", detail: error.localizedDescription)
        }
        phase = .checking
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { try? FileManager.default.removeItem(at: package) }
            guard WarpInstaller.trusted(package) else {
                DispatchQueue.main.async { self?.fail("The download isn't signed by Cloudflare, so it wasn't installed", detail: "signature") }
                return
            }
            DispatchQueue.main.async { self?.phase = .installing }
            let result = WarpInstaller.run("/usr/bin/osascript", ["-e", WarpInstaller.script, package.path])
            DispatchQueue.main.async { self?.installed(result) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        self.session = nil
        if let error { fail("Couldn't download it. Check your connection and try again", detail: error.localizedDescription) }
    }

    static func trusted(_ package: URL) -> Bool {
        let result = run("/usr/sbin/spctl", ["--assess", "--type", "install", "-vv", package.path])
        return result.ok && result.text.split(separator: "\n").contains { $0 == signer }
    }

    static let script = """
    on run argv
        set package to quoted form of item 1 of argv
        do shell script "set -e; dir=$(/usr/bin/mktemp -d); trap '/bin/rm -rf \\"$dir\\"' EXIT; /bin/cp " & package & " \\"$dir/warp.pkg\\"; verdict=$(/usr/sbin/spctl --assess --type install -vv \\"$dir/warp.pkg\\" 2>&1); echo \\"$verdict\\" | /usr/bin/grep -qxF '\(signer)'; /usr/sbin/installer -pkg \\"$dir/warp.pkg\\" -target /" with prompt "Pocket wants to install Cloudflare WARP." with administrator privileges
    end run
    """

    static func run(_ tool: String, _ arguments: [String]) -> (ok: Bool, text: String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (false, error.localizedDescription)
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }

    private func installed(_ result: (ok: Bool, text: String)) {
        if !result.ok, result.text.contains("(-128)") {
            note("pocket warp install cancelled at password")
            phase = .idle
            return
        }
        guard result.ok, WarpTool.installed else { return fail("Cloudflare WARP didn't install", detail: result.text) }
        finish()
        let opened = NSWorkspace.shared.open(URL(fileURLWithPath: WarpTool.app))
        note("pocket warp install opened cloudflare ok=\(opened)")
    }

    private func finish() {
        phase = .done
        note("pocket warp install done")
        Layout.shared.syncAvailability(placing: true)
        WarpStore.shared.refresh()
    }

    private func fail(_ message: String, detail: String) {
        note("pocket warp install failed message=\(message) detail=\(detail.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " | "))")
        phase = .failed(message)
    }
}
