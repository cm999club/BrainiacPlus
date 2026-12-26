// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import CryptoKit
import Foundation
import Observation
import os

/// I file dei modelli sul dispositivo. Un file arriva in `<nome>.part`, si
/// controlla (peso e SHA-256) e solo allora prende il suo nome: un nome
/// senza `.part` vuol dire «controllato».
enum TabletModelFiles {
    static func directory(_ model: TabletModel) -> URL {
        URL.applicationSupportDirectory.appending(path: "Models/\(model.id)", directoryHint: .isDirectory)
    }

    static func final(_ model: TabletModel, _ file: TabletModelFile) -> URL {
        directory(model).appending(path: file.name, directoryHint: .notDirectory)
    }

    static func partial(_ model: TabletModel, _ file: TabletModelFile) -> URL {
        directory(model).appending(path: file.name + ".part", directoryHint: .notDirectory)
    }

    /// Quello che serve a iOS per riprendere uno scaricamento interrotto.
    static func resume(_ model: TabletModel, _ file: TabletModelFile) -> URL {
        directory(model).appending(path: file.name + ".resume", directoryHint: .notDirectory)
    }

    static func size(_ url: URL) -> Int? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
    }

    static func missing(_ model: TabletModel) -> [TabletModelFile] {
        model.files.filter { size(final(model, $0)) != $0.bytes }
    }

    /// La cartella, fuori dai backup di iCloud: si riscarica.
    static func prepare(_ model: TabletModel) throws {
        var url = directory(model)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    /// Controlla quello che è arrivato e gli dà il nome vero; uno sbagliato
    /// si butta. Legge gigabyte: mai sul main actor.
    static func settle(_ model: TabletModel) throws {
        for file in missing(model) {
            let part = partial(model, file)
            guard let size = size(part) else { continue }
            guard size == file.bytes, try digest(part) == file.sha256 else {
                try FileManager.default.removeItem(at: part)
                throw TabletModelError.corrupted
            }
            try? FileManager.default.removeItem(at: final(model, file))
            try FileManager.default.moveItem(at: part, to: final(model, file))
        }
    }

    private static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: { () throws -> Bool in
            guard let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty else { return false }
            hash.update(data: chunk)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum TabletModelError: LocalizedError {
    case corrupted
    case refused(Int)

    var errorDescription: String? {
        switch self {
        case .corrupted: return "Il file è arrivato rovinato e l'ho buttato. Riprova."
        case .refused(let status): return "Hugging Face ha risposto \(status). Riprova più tardi."
        }
    }
}

/// Scarica, tiene ed elimina i modelli dell'iPad. Lo scaricamento è di iOS
/// (sessione in background): va avanti con lo schermo spento o l'app chiusa
/// dal sistema, e al ritorno si ritrova qui.
@MainActor
@Observable
final class TabletModelStore {
    static let sessionId = "com.cm999club.brainiacplus.models"

    private(set) var phases: [String: TabletModelPhase] = [:]
    /// La memoria che iPadOS lascia all'app, letta quando non c'è nessun
    /// modello caricato.
    private(set) var memory = Int(os_proc_available_memory())

    @ObservationIgnored private var received: [String: [String: Int]] = [:]
    @ObservationIgnored private var session: URLSession?

    init() {
        for model in TabletModel.all {
            phases[model.id] = TabletModelFiles.missing(model).isEmpty ? .ready : .absent
        }
    }

    /// Riprende gli scaricamenti lasciati in corso. Solo dove la sezione
    /// c'è: altrove la sessione in background non si apre nemmeno.
    func start() async {
        guard session == nil else { return }
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionId)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        // Gigabyte: mai sulla rete del telefono né su un hotspot.
        configuration.allowsExpensiveNetworkAccess = false
        configuration.httpAdditionalHeaders = ["User-Agent": "BrainiacPlus"]
        let relay = TabletDownloadRelay { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        let session = URLSession(configuration: configuration, delegate: relay, delegateQueue: nil)
        self.session = session
        let running = Set(await session.allTasks.compactMap { TabletDownloadRelay.target($0)?.model.id })
        for model in TabletModel.all where phases[model.id] == .absent {
            if running.contains(model.id) {
                phases[model.id] = .downloading(progress(model))
            } else {
                await settle(model)
            }
        }
    }

    func phase(_ model: TabletModel) -> TabletModelPhase { phases[model.id] ?? .absent }

    /// Il primo modello pronto a rispondere, dal più capace.
    var firstReady: TabletModel? { TabletModel.all.first { phase($0) == .ready } }

    func fit(_ model: TabletModel) -> TabletModelFit {
        let volume = try? URL.applicationSupportDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return .of(
            model,
            missing: TabletModelFiles.missing(model).reduce(0) { $0 + $1.bytes },
            memory: memory,
            free: volume?.volumeAvailableCapacityForImportantUsage.map(Int.init))
    }

    /// Da chiamare solo a modello scaricato dalla memoria.
    func readMemory() { memory = Int(os_proc_available_memory()) }

    func download(_ model: TabletModel) {
        guard let session, !phase(model).isBusy, fit(model) == .fits else { return }
        do {
            try TabletModelFiles.prepare(model)
        } catch {
            phases[model.id] = .failed(error.localizedDescription)
            return
        }
        received[model.id] = [:]
        phases[model.id] = .downloading(progress(model))
        for file in TabletModelFiles.missing(model)
        where TabletModelFiles.size(TabletModelFiles.partial(model, file)) == nil {
            let saved = TabletModelFiles.resume(model, file)
            let data = try? Data(contentsOf: saved)
            // Vale una volta: se non funziona, la prossima si riparte da capo.
            try? FileManager.default.removeItem(at: saved)
            let task = data.map(session.downloadTask(withResumeData:))
                ?? session.downloadTask(with: model.url(of: file))
            task.taskDescription = TabletDownloadRelay.label(model, file)
            task.resume()
        }
        // Se era già arrivato tutto, manca solo il controllo.
        Task { await finishIfComplete(model) }
    }

    /// Si ferma tenendo il pezzo già arrivato, per riprendere da lì.
    func stop(_ model: TabletModel) async {
        guard let session, case .downloading = phase(model) else { return }
        phases[model.id] = .absent
        for case let task as URLSessionDownloadTask in await session.allTasks {
            guard let target = TabletDownloadRelay.target(task), target.model.id == model.id else { continue }
            if let data = await task.cancelByProducingResumeData() {
                try? data.write(to: TabletModelFiles.resume(target.model, target.file))
            }
        }
    }

    func delete(_ model: TabletModel) {
        guard !phase(model).isBusy else { return }
        do {
            let directory = TabletModelFiles.directory(model)
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            phases[model.id] = .absent
        } catch {
            phases[model.id] = .failed(error.localizedDescription)
        }
    }

    // MARK: - Dallo scaricamento

    private func handle(_ event: TabletDownloadEvent) {
        let model = event.target.model
        // Un file può arrivare mentre l'app era chiusa: vale sempre.
        if case .arrived = event {
            Task { await finishIfComplete(model) }
            return
        }
        // Fermato o già fallito: gli ultimi eventi non lo riaccendono.
        guard case .downloading = phase(model) else { return }
        switch event {
        case .progress(let target, let bytes):
            received[model.id, default: [:]][target.file.name] = bytes
            phases[model.id] = .downloading(progress(model))
        case .arrived:
            break
        case .failed(_, let reason):
            Task {
                await stop(model)
                phases[model.id] = .failed(reason)
            }
        }
    }

    private func progress(_ model: TabletModel) -> Int {
        let known = received[model.id] ?? [:]
        return model.files.reduce(0) { sum, file in
            let here = TabletModelFiles.size(TabletModelFiles.final(model, file))
                ?? TabletModelFiles.size(TabletModelFiles.partial(model, file))
            return sum + min(here ?? known[file.name] ?? 0, file.bytes)
        }
    }

    private func finishIfComplete(_ model: TabletModel) async {
        guard phase(model) != .checking, phase(model) != .ready else { return }
        let waiting = TabletModelFiles.missing(model).contains {
            TabletModelFiles.size(TabletModelFiles.partial(model, $0)) == nil
        }
        if !waiting { await settle(model) }
    }

    private func settle(_ model: TabletModel) async {
        let arrived = TabletModelFiles.missing(model).contains {
            TabletModelFiles.size(TabletModelFiles.partial(model, $0)) != nil
        }
        if arrived { phases[model.id] = .checking }
        do {
            try await Task.detached(priority: .userInitiated) { try TabletModelFiles.settle(model) }.value
            phases[model.id] = TabletModelFiles.missing(model).isEmpty ? .ready : .absent
        } catch {
            phases[model.id] = .failed(error.localizedDescription)
        }
    }

    #if DEBUG
    /// Per le foto della CI: nel Simulatore nessun modello gira davvero.
    func showDemo(_ phases: [String: TabletModelPhase], memory: Int) {
        self.phases = phases
        self.memory = memory
    }
    #endif
}

struct TabletDownloadTarget: Sendable {
    let model: TabletModel
    let file: TabletModelFile
}

enum TabletDownloadEvent: Sendable {
    case progress(TabletDownloadTarget, Int)
    case arrived(TabletDownloadTarget)
    case failed(TabletDownloadTarget, String)

    var target: TabletDownloadTarget {
        switch self {
        case .progress(let target, _), .arrived(let target), .failed(let target, _): return target
        }
    }
}

/// Le chiamate di iOS durante uno scaricamento, su una coda sua. Il file
/// arrivato va spostato prima di tornare: dopo, iOS lo cancella.
private final class TabletDownloadRelay: NSObject, URLSessionDownloadDelegate {
    private let send: @Sendable (TabletDownloadEvent) -> Void
    /// Quando si è detto l'ultimo avanzamento: quattro volte al secondo
    /// bastano, iOS ne manda molti di più.
    private let lastReport = OSAllocatedUnfairLock(initialState: [Int: Date]())

    init(send: @escaping @Sendable (TabletDownloadEvent) -> Void) {
        self.send = send
    }

    static func label(_ model: TabletModel, _ file: TabletModelFile) -> String { "\(model.id)/\(file.name)" }

    static func target(_ task: URLSessionTask) -> TabletDownloadTarget? {
        for model in TabletModel.all {
            for file in model.files where label(model, file) == task.taskDescription {
                return TabletDownloadTarget(model: model, file: file)
            }
        }
        return nil
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let target = Self.target(downloadTask) else { return }
        let now = Date()
        let due = lastReport.withLock { reports in
            if let last = reports[downloadTask.taskIdentifier], now.timeIntervalSince(last) < 0.25 { return false }
            reports[downloadTask.taskIdentifier] = now
            return true
        }
        if due { send(.progress(target, Int(totalBytesWritten))) }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        guard let target = Self.target(downloadTask) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 206 else {
            send(.failed(target, TabletModelError.refused(status).localizedDescription))
            return
        }
        let part = TabletModelFiles.partial(target.model, target.file)
        do {
            try? FileManager.default.removeItem(at: part)
            try FileManager.default.moveItem(at: location, to: part)
            send(.arrived(target))
        } catch {
            send(.failed(target, error.localizedDescription))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let target = Self.target(task) else { return }
        if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: TabletModelFiles.resume(target.model, target.file))
        }
        send(.failed(target, error.localizedDescription))
    }
}
#endif
