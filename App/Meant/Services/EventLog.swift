import Foundation

/// A log of dictation events without the user's text: stages and times. For diagnostics and measurements.
nonisolated enum EventLog {
    static let url = URL.applicationSupportDirectory.appending(path: "Meant/Logs/events.log")
    private static let queue = DispatchQueue(label: "app.meant.eventlog")

    static func write(_ message: String) {
        let line = "\(Date.now.ISO8601Format(.iso8601.time(includingFractionalSeconds: true))) \(message)\n"
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
