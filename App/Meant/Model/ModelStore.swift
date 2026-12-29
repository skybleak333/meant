import Foundation
import MeantCore
import Observation

/// Where the models are and how to get them: download, verify, delete.
@Observable
final class ModelStore {
    enum Status: Equatable {
        case ready
        case missing
        case downloading(Double)
        case failed(String)
    }

    static let shared = ModelStore()

    let directory: URL
    private(set) var statuses: [String: Status] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    private init() {
        directory = URL.applicationSupportDirectory.appending(path: "Meant/Models", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        refresh()
    }

    func url(for spec: ModelSpec) -> URL { directory.appending(path: spec.fileName) }

    func status(_ spec: ModelSpec) -> Status { statuses[spec.id] ?? .missing }

    func isReady(_ spec: ModelSpec) -> Bool { status(spec) == .ready }

    func refresh() {
        for spec in ModelCatalog.all {
            if case .downloading = statuses[spec.id] { continue }
            let exists = (try? url(for: spec).resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) == spec.bytes } ?? false
            statuses[spec.id] = exists ? .ready : .missing
        }
    }

    var freeBytes: Int64 {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    func removeObsolete() {
        for path in ModelCatalog.obsolete { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent().appending(path: path)) }
    }

    /// The file of a model, downloaded first if it is not here yet.
    func obtain(_ spec: ModelSpec) async throws -> URL {
        if !isReady(spec) {
            download(spec)
            await tasks[spec.id]?.value
        }
        switch status(spec) {
        case .ready: return url(for: spec)
        case .failed(let message): throw NSError(domain: "Meant", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        case .missing, .downloading: throw CancellationError()
        }
    }

    func download(_ spec: ModelSpec) {
        guard tasks[spec.id] == nil else { return }
        guard freeBytes > spec.bytes + 300_000_000 else {
            statuses[spec.id] = .failed(String(localized: "Not enough disk space: \(Self.format(spec.bytes + 300_000_000)) needed, \(Self.format(freeBytes)) free"))
            return
        }
        statuses[spec.id] = .downloading(0)
        tasks[spec.id] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.fetch(spec)
                self.statuses[spec.id] = .ready
            } catch is CancellationError {
                self.statuses[spec.id] = .missing
            } catch {
                self.statuses[spec.id] = .failed(error.localizedDescription)
            }
            self.tasks[spec.id] = nil
        }
    }

    func cancel(_ spec: ModelSpec) {
        tasks[spec.id]?.cancel()
    }

    func delete(_ spec: ModelSpec) {
        try? FileManager.default.removeItem(at: url(for: spec))
        try? FileManager.default.removeItem(at: partialURL(for: spec))
        refresh()
    }

    private func fetch(_ spec: ModelSpec) async throws {
        let partial = partialURL(for: spec)
        let id = spec.id
        try await ResumableDownload(url: spec.url, partial: partial, expected: spec.bytes) { [weak self] value in
            Task { @MainActor in
                guard let self, case .downloading = self.statuses[id] else { return }
                self.statuses[id] = .downloading(value)
            }
        }.run()
        if let expected = spec.sha256, try await ResumableDownload.sha256(of: partial) != expected {
            try? FileManager.default.removeItem(at: partial)
            throw NSError(domain: "Meant", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "The file arrived damaged. Download it again.")])
        }
        try? FileManager.default.removeItem(at: url(for: spec))
        try FileManager.default.moveItem(at: partial, to: url(for: spec))
    }

    /// The unfinished part: it survives a cancel or a broken connection, and the next download continues from it.
    private func partialURL(for spec: ModelSpec) -> URL { url(for: spec).appendingPathExtension("part") }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
