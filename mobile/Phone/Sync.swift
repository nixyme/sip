import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Sync: ObservableObject {
    @Published private(set) var library: Library?
    @Published private(set) var busy = false
    @Published var error: String?
    @Published var connected = false
    private let defaults = UserDefaults.standard
    private let cache = URL.applicationSupportDirectory.appending(path: Library.filename)
    private var lastChange: Date?

    init() {
        connected = defaults.data(forKey: "folder") != nil
        if let bytes = try? Data(contentsOf: cache),
           let saved = try? JSONDecoder().decode(Library.self, from: bytes),
           (try? saved.validate()) != nil {
            library = saved
        }
    }

    func choose(_ selection: Result<[URL], Error>) {
        do {
            guard let folder = try selection.get().first else { return }
            guard folder.startAccessingSecurityScopedResource() else { throw SyncError.folder }
            defer { folder.stopAccessingSecurityScopedResource() }
            let bookmark = try folder.bookmarkData(options: .minimalBookmark)
            defaults.set(bookmark, forKey: "folder")
            connected = true
            lastChange = nil
            refresh(manual: true)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func disconnect() {
        defaults.removeObject(forKey: "folder")
        connected = false
        lastChange = nil
    }

    func refresh(manual: Bool = false) {
        guard !busy else { return }
        busy = true
        let bookmark = defaults.data(forKey: "folder")
        let previous = manual ? nil : lastChange
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached {
                    try Self.load(bookmark: bookmark, previous: previous)
                }.value
                guard bookmark == defaults.data(forKey: "folder") else { return }
                if let result {
                    try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try result.data.write(to: cache, options: .atomic)
                    library = result.library
                    lastChange = result.date
                }
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private nonisolated static func load(bookmark: Data?, previous: Date?) throws
        -> (data: Data, library: Library, date: Date?)? {
        var stale = false
        let folder = try bookmark.map {
            try URL(resolvingBookmarkData: $0, bookmarkDataIsStale: &stale)
        } ?? URL.documentsDirectory
        if stale { throw SyncError.folder }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appending(path: Library.filename)
        if bookmark == nil && !FileManager.default.fileExists(atPath: file.path) { return nil }
        var failure: NSError?
        var result: Result<(Data, Date?)?, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &failure) { url in
            result = Result {
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                if let previous, info.contentModificationDate == previous { return nil }
                guard let size = info.fileSize, size <= 150_000_000 else { throw SyncError.invalid }
                return (try Data(contentsOf: url), info.contentModificationDate)
            }
        }
        if let failure { throw failure }
        guard let result else { throw SyncError.folder }
        guard let (data, date) = try result.get() else { return nil }
        let library = try JSONDecoder().decode(Library.self, from: data)
        try library.validate()
        return (data, library, date)
    }
}
