#if os(iOS)
import Foundation
import MosMapCore
import Observation

/// Downloads the Austria maps once, in the background and resumable.
@MainActor
@Observable
public final class MapDownloader: NSObject {
    public enum State: Equatable {
        case idle, loading(progress: Double, megabytes: Double), done, failed(String)
    }

    nonisolated public static let files = ["at_base.pmtiles", "contours_at.pmtiles"]
    public private(set) var state = State.idle
    /// Changes when new files are there. Pass it to MosMapView.styleVersion.
    public private(set) var version = 0
    public func refreshImported() { version += 1 }

    @ObservationIgnored private let baseURL: URL?
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private var progress: [String: (done: Int64, total: Int64)] = [:]
    @ObservationIgnored private var resume: [String: Data] = [:]

    public init(baseURL: String?) {
        self.baseURL = baseURL.flatMap { $0.isEmpty ? nil : URL(string: $0) }
        super.init()
        Self.adoptOldFiles()
        if Self.missing.isEmpty { state = .done }
        guard self.baseURL != nil else { return }
        let c = URLSessionConfiguration.background(withIdentifier: "mos.maps")
        c.allowsCellularAccess = false
        c.isDiscretionary = false
        session = URLSession(configuration: c, delegate: Relay(self), delegateQueue: .main)
        // a download that was started before the app was closed goes on
        session?.getAllTasks { [weak self] tasks in
            guard !tasks.isEmpty else { return }
            Task { @MainActor in self?.state = .loading(progress: 0, megabytes: 0) }
        }
    }

    /// Version 1.0 stored finished downloads in a folder that the map never read.
    private static func adoptOldFiles() {
        let fm = FileManager.default
        let old = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("maps", isDirectory: true)
        for name in missing where (try? PMTilesFile(contentsOf: old.appendingPathComponent(name))) != nil {
            try? fm.createDirectory(at: MapStyleLoader.downloads, withIntermediateDirectories: true)
            var target = MapStyleLoader.downloads.appendingPathComponent(name)
            guard (try? MapDownloader.install(old.appendingPathComponent(name), as: target)) != nil else { continue }
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? target.setResourceValues(v)
        }
    }

    /// Swaps the file in one step. If that fails, the old map is still there.
    nonisolated static func install(_ new: URL, as target: URL) throws {
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: new)
        } else {
            try FileManager.default.moveItem(at: new, to: target)
        }
    }

    private static var missing: [String] {
        files.filter { (try? PMTilesFile(contentsOf: MapStyleLoader.downloads.appendingPathComponent($0))) == nil }
    }

    public var sizeOnDisk: Double {
        let total = Self.files.map { name -> Int64 in
            let path = MapStyleLoader.downloads.appendingPathComponent(name).path
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            return attributes?[.size] as? Int64 ?? 0
        }.reduce(0, +)
        return Double(total) / 1e6
    }

    public func start() {
        guard let baseURL else {
            state = .failed("This build has no download address. The maps in the app work without it.")
            return
        }
        if case .loading = state { return }
        progress = [:]
        state = .loading(progress: 0, megabytes: 0)
        for name in Self.missing {
            let task = resume.removeValue(forKey: name).flatMap { session?.downloadTask(withResumeData: $0) }
                ?? session?.downloadTask(with: baseURL.appendingPathComponent(name))
            task?.taskDescription = name
            task?.resume()
        }
    }

    public func delete() {
        for f in Self.files { try? FileManager.default.removeItem(at: MapStyleLoader.downloads.appendingPathComponent(f)) }
        state = .idle
        version += 1
    }

    fileprivate func update(_ name: String, done: Int64, total: Int64) {
        progress[name] = (done, total)
        let d = progress.values.map(\.done).reduce(0, +)
        let t = progress.values.map { max($0.total, $0.done) }.reduce(0, +)
        state = .loading(progress: t > 0 ? Double(d) / Double(t) : 0, megabytes: Double(t) / 1e6)
    }

    fileprivate func finished(_ name: String, error: String?, resumeData: Data?) {
        if let error {
            resume[name] = resumeData
            state = .failed(error)
            return
        }
        version += 1
        if Self.missing.isEmpty { state = .done }
    }
}

/// URLSession delegate. The delegate queue is the main queue.
private final class Relay: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private weak var owner: MapDownloader?
    private var failure: [Int: String] = [:]
    init(_ owner: MapDownloader) { self.owner = owner }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let name = downloadTask.taskDescription else { return }
        let owner = owner
        Task { @MainActor in owner?.update(name, done: totalBytesWritten, total: totalBytesExpectedToWrite) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let name = downloadTask.taskDescription, MapDownloader.files.contains(name) else { return }
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 || code == 206 else {
            failure[downloadTask.taskIdentifier] = "The server answered with \(code)."
            return
        }
        do { _ = try PMTilesFile(contentsOf: location) } catch {
            failure[downloadTask.taskIdentifier] = error as? PMTilesFile.Problem == .cutOff
                ? "The downloaded map is incomplete. The old map stays in place." : "The downloaded file is not a map. The old map stays in place."
            return
        }
        // the temporary file disappears after this method returns
        let folder = MapStyleLoader.downloads
        var target = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try MapDownloader.install(location, as: target)
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try target.setResourceValues(v)
        } catch {
            failure[downloadTask.taskIdentifier] = error.localizedDescription
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let name = task.taskDescription else { return }
        let text = error?.localizedDescription ?? failure.removeValue(forKey: task.taskIdentifier)
        let data = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        let owner = owner
        Task { @MainActor in owner?.finished(name, error: text, resumeData: data) }
    }
}
#endif
