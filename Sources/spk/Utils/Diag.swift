import Foundation

/// Temporary on-disk diagnostics: unified logging is not readable from the
/// development sandbox, so failures are appended here instead.
enum Diag {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/spk/diag.log")
    private static let lock = NSLock()

    static func log(_ message: String) {
        lock.lock()
        defer { lock.unlock() }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let line = "\(formatter.string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }

        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
            size > 256 * 1024
        {
            try? FileManager.default.removeItem(at: url)
        }

        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
