import Foundation

struct Question: Codable {
    enum Kind: String, Codable { case article, episode, translation }
    let id: UUID
    let kind: Kind
    let source: String
    let text: String
    let date: Date

    init(kind: Kind, source: String, text: String) {
        self.id = UUID()
        self.kind = kind
        self.source = source
        self.text = text
        self.date = Date()
    }

    func request(in directory: URL) -> URL {
        directory.appending(path: id.uuidString + ".question")
    }

    func reply(in directory: URL) -> URL {
        directory.appending(path: id.uuidString + ".answer")
    }
}

struct Answer: Codable {
    let text: String
    let error: String?
}

enum Companion {
    static func directory(_ folder: URL) -> URL {
        folder.appending(path: "SipMobile-AI", directoryHint: .isDirectory)
    }

    static func write<T: Encodable>(_ value: T, to file: URL) throws {
        var failure: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &failure) { url in
            result = Result { try JSONEncoder().encode(value).write(to: url, options: .atomic) }
        }
        if let failure { throw failure }
        guard let result else { throw SyncError.folder }
        try result.get()
    }

    static func read<T: Decodable>(_ file: URL) throws -> T {
        var failure: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &failure) { url in
            result = Result {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0 && size < 2_000_000 else { throw SyncError.invalid }
                return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
            }
        }
        if let failure { throw failure }
        guard let result else { throw SyncError.folder }
        return try result.get()
    }
}
