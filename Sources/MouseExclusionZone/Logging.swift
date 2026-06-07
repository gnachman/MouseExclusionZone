import Foundation

/// Logs to both NSLog and a plain text file. The file is the reliable channel:
/// when the app is launched via LaunchServices (`open`) so it gets its own TCC
/// identity, NSLog output does not appear in any terminal, but the file can be
/// tailed from anywhere. Path: ~/Library/Logs/MouseExclusionZone.log
/// All calls happen on the main thread (status item + the event-tap run-loop
/// source are both on the main run loop), so no locking is needed.
enum MEZLog {
    static let url: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MouseExclusionZone.log")

    private static let handle: FileHandle? = {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        let h = try? FileHandle(forWritingTo: url)
        h?.seekToEndOfFile()
        return h
    }()

    static func log(_ format: String, _ args: CVarArg...) {
        let message = String(format: format, arguments: args)
        NSLog("[MEZ] %@", message)
        let line = timestamp() + " " + message + "\n"
        if let data = line.data(using: .utf8) {
            handle?.write(data)
        }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static func timestamp() -> String {
        formatter.string(from: Date())
    }
}
