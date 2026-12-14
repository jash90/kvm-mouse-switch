import Foundation

/// Thread-safe logger: keeps recent lines in memory, appends to a file and optionally echoes to stdout.
final class AppLog {
    static let shared = AppLog()

    let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/mx-kvm-switch.log")
    var echoToStdout = false
    var writesFile = true
    var verbose = false

    private let lock = NSLock()
    private var fileHandle: FileHandle?
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()
    private let maxFileBytes: UInt64 = 1_000_000

    func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)"
        lock.lock()
        defer { lock.unlock() }
        if echoToStdout {
            print(line)
            fflush(stdout)
        }
        if writesFile, let data = (line + "\n").data(using: .utf8) {
            openFileIfNeeded()?.write(data)
        }
    }

    private func openFileIfNeeded() -> FileHandle? {
        if let fileHandle { return fileHandle }
        let manager = FileManager.default
        try? manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Keep the file small: start over when it grows past the limit.
        if let size = try? manager.attributesOfItem(atPath: fileURL.path)[.size] as? UInt64, size > maxFileBytes {
            try? manager.removeItem(at: fileURL)
        }
        if !manager.fileExists(atPath: fileURL.path) {
            manager.createFile(atPath: fileURL.path, contents: nil)
        }
        fileHandle = try? FileHandle(forWritingTo: fileURL)
        _ = try? fileHandle?.seekToEnd()
        return fileHandle
    }
}

func log(_ message: String) {
    AppLog.shared.write(message)
}

func debugLog(_ message: String) {
    if AppLog.shared.verbose { AppLog.shared.write("[debug] \(message)") }
}

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
}
