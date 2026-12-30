// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import Compression
import CryptoKit
import Foundation
import Observation

enum CraftFailure: LocalizedError {
    case refused(Int)
    case corrupted

    var errorDescription: String? {
        switch self {
        case .refused(let status): return "Il sito ha risposto \(status). Riprova più tardi."
        case .corrupted: return "Il file è arrivato rovinato e l'ho buttato. Riprova."
        }
    }
}

/// Dove stanno le app creative sull'iPad, e come ci arrivano. Una cartella
/// col nome della versione vuol dire «controllata e intera».
enum CraftFiles {
    static func home(_ app: CraftWebApp) -> URL {
        URL.applicationSupportDirectory.appending(path: "Craft/\(app.id)", directoryHint: .isDirectory)
    }

    /// La cartella che si serve alla pagina.
    static func site(_ app: CraftWebApp) -> URL {
        home(app).appending(path: "\(app.version)/\(app.root)", directoryHint: .isDirectory)
    }

    static func isReady(_ app: CraftWebApp) -> Bool {
        FileManager.default.fileExists(atPath: site(app).appending(path: "index.html").path)
    }

    /// Controlla l'archivio e lo apre. Le versioni di prima si tolgono solo
    /// a cose fatte. Legge decine di MB: mai sul main actor.
    static func install(_ app: CraftWebApp, from archive: URL) throws {
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == app.bytes, digest == app.sha256 else { throw CraftFailure.corrupted }
        let files = FileManager.default
        var home = home(app)
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        // Fuori dai backup di iCloud: si riscarica.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try home.setResourceValues(values)
        let fresh = home.appending(path: "in-arrivo", directoryHint: .isDirectory)
        try? files.removeItem(at: fresh)
        defer { try? files.removeItem(at: fresh) }
        let zip = try ZipArchive(data)
        for entry in zip.entries {
            let target = fresh.appending(path: entry.path)
            if entry.isFolder {
                try files.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let packed = try zip.packed(entry)
            let body = entry.method == 0 ? packed : try inflate(packed, to: entry.size)
            guard body.count == entry.size else { throw CraftFailure.corrupted }
            try body.write(to: target)
        }
        let old = try files.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != fresh.lastPathComponent }
        let final = home.appending(path: app.version, directoryHint: .isDirectory)
        try? files.removeItem(at: final)
        try files.moveItem(at: fresh, to: final)
        for url in old where url.lastPathComponent != app.version { try? files.removeItem(at: url) }
    }

    /// `COMPRESSION_ZLIB` di Apple è proprio il deflate degli zip.
    private static func inflate(_ data: Data, to size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { source in
                compression_decode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, size,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw CraftFailure.corrupted }
        return output
    }
}

/// Scarica, tiene ed elimina le app creative dell'iPad.
@MainActor
@Observable
final class CraftStore {
    enum Phase: Equatable {
        case absent
        /// Da 0 a 1.
        case downloading(Double)
        case checking
        case ready
        case failed(String)
    }

    private(set) var phases: [String: Phase] = [:]
    @ObservationIgnored private var work: [String: Task<Void, Never>] = [:]

    init() {
        for app in CraftWebApp.all { phases[app.id] = CraftFiles.isReady(app) ? .ready : .absent }
    }

    func phase(_ app: CraftWebApp) -> Phase { phases[app.id] ?? .absent }

    func download(_ app: CraftWebApp) {
        guard work[app.id] == nil else { return }
        phases[app.id] = .downloading(0)
        work[app.id] = Task {
            defer { work[app.id] = nil }
            do {
                let archive = try await fetch(app)
                defer { try? FileManager.default.removeItem(at: archive) }
                phases[app.id] = .checking
                try await Task.detached(priority: .userInitiated) {
                    try CraftFiles.install(app, from: archive)
                }.value
                phases[app.id] = .ready
            } catch {
                let stopped = Task.isCancelled || (error as? URLError)?.code == .cancelled
                phases[app.id] = stopped ? .absent : .failed(error.localizedDescription)
            }
        }
    }

    func stop(_ app: CraftWebApp) { work[app.id]?.cancel() }

    func delete(_ app: CraftWebApp) {
        guard work[app.id] == nil else { return }
        do {
            try FileManager.default.removeItem(at: CraftFiles.home(app))
            phases[app.id] = .absent
        } catch {
            phases[app.id] = .failed(error.localizedDescription)
        }
    }

    /// Il file arrivato, in un posto nostro: quello di iOS sparisce.
    private func fetch(_ app: CraftWebApp) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "BrainiacPlus"]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let watcher = CraftProgress { [weak self] value in
            Task { @MainActor [weak self] in
                guard let self, case .downloading = self.phase(app) else { return }
                self.phases[app.id] = .downloading(value)
            }
        }
        let (file, response) = try await session.download(from: app.archive, delegate: watcher)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw CraftFailure.refused(status) }
        let kept = URL.temporaryDirectory.appending(path: "\(app.id)-\(app.version).zip")
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.moveItem(at: file, to: kept)
        return kept
    }
}

/// A che punto è uno scaricamento: con `await` iOS non chiama
/// `didWriteData`, quindi si guarda il `Progress` del lavoro.
private final class CraftProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let tell: @Sendable (Double) -> Void
    /// Scritto una volta sola, dalla coda della sessione.
    private var watching: NSKeyValueObservation?

    init(tell: @escaping @Sendable (Double) -> Void) { self.tell = tell }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watching = task.progress.observe(\.fractionCompleted) { [tell] progress, _ in
            tell(progress.fractionCompleted)
        }
    }
}
#endif
