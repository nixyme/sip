import Foundation
import SQLite3

private final class Database {
    private var db: OpaquePointer?

    init(_ url: URL) throws {
        let status = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil)
        guard status == SQLITE_OK else {
            sqlite3_close(db)
            throw SyncError.database("无法读取 " + url.lastPathComponent)
        }
        sqlite3_busy_timeout(db, 3000)
        _ = try rows("BEGIN") { _ in }
    }

    deinit { sqlite3_close(db) }

    func rows<T>(_ query: String, map: (OpaquePointer) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(map(statement))
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    private func failure() -> SyncError {
        .database(String(cString: sqlite3_errmsg(db)))
    }
}

private extension OpaquePointer {
    func text(_ column: Int32) -> String {
        guard let value = sqlite3_column_text(self, column) else { return "" }
        return String(cString: value)
    }
}

struct Snapshot {
    static var dataDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["SIP_DATA_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return URL.applicationSupportDirectory.appending(path: "ai.qiaomu.sip")
    }

    static func read() throws -> Library {
        let base = dataDirectory
        let rss = try Database(base.appending(path: "sip-rss.db"))
        let media = ProcessInfo.processInfo.environment["SUBCAST_DATA_DIR"]
            .map { URL(fileURLWithPath: $0) } ?? base.appending(path: "media-core")
        let podcasts = try Database(media.appending(path: "subcast.db"))
        let sources = try rss.rows("""
            SELECT id, coalesce(nullif(custom_name,''),name), group_name, ''
              FROM qiaomu_sources WHERE subscribed=1 AND enabled=1
            UNION ALL SELECT id,title,group_name,url FROM personal_feeds
            ORDER BY 3,2,1
            """) { Source(id: $0.text(0), title: $0.text(1), group: $0.text(2), feed: $0.text(3).webURL == nil ? "" : $0.text(3)) }
        let ids = Set(sources.map(\.id))
        let articles = try rss.rows("""
            SELECT id,source_id,coalesce(nullif(title_zh,''),title),title,summary,link,
                   coalesce(content_html,''),published,translation_md,rewrite_body,origin
              FROM articles ORDER BY published_ts DESC, fetched_at DESC, id
            """) {
                Article(id: $0.text(0), source: $0.text(1), title: $0.text(2), original: $0.text(3),
                        summary: $0.text(4), link: $0.text(5), body: $0.text(6), published: $0.text(7),
                        translation: $0.text(8), rewrite: $0.text(9), origin: $0.text(10))
            }.filter { ids.contains($0.source) }
        let shows = try podcasts.rows("SELECT id,title,author,feed_url FROM shows ORDER BY title,id") {
            Show(id: $0.text(0), title: $0.text(1), author: $0.text(2), feed: $0.text(3))
        }
        let showIDs = Set(shows.map(\.id))
        let episodes = try podcasts.rows("""
            SELECT e.id,show_id,title,audio_url,notes,duration,progress,transcript_url,t.segments,b.data
              FROM episodes e LEFT JOIN transcripts t ON t.episode_id=e.id
              LEFT JOIN blobs b ON b.episode_id=e.id AND b.kind='zh'
             WHERE audio_url IS NOT NULL ORDER BY published DESC,e.id
            """) {
                Episode(id: $0.text(0), show: $0.text(1), title: $0.text(2), audio: $0.text(3),
                        notes: $0.text(4), duration: sqlite3_column_double($0, 5),
                        progress: sqlite3_column_double($0, 6), transcriptURL: $0.text(7),
                        subtitles: captions($0.text(8), translations: $0.text(9)))
            }.filter { showIDs.contains($0.show) && $0.audio.webURL?.scheme == "https" }
        let settings = try rss.rows("SELECT value FROM kv_settings WHERE key='sip_settings'") { $0.text(0) }
        let playback = try podcasts.rows("SELECT value FROM settings WHERE key='app'") { $0.text(0) }
        let reading = try object(settings.first)
        let audio = try object(playback.first)
        let storage = base.appending(path: "storage.json")
        let ui = FileManager.default.fileExists(atPath: storage.path)
            ? try object(String(contentsOf: storage, encoding: .utf8)) : [:]
        let appearance = try object(ui["sip_appearance"] as? String)
        var preferences = Preferences()
        preferences.fontSize = reading["fontSize"] as? Double ?? preferences.fontSize
        preferences.lineHeight = reading["lineHeight"] as? Double ?? preferences.lineHeight
        preferences.mode = appearance["colorMode"] as? String ?? reading["colorMode"] as? String ?? preferences.mode
        preferences.theme = appearance["themeId"] as? String ?? reading["themeId"] as? String ?? preferences.theme
        preferences.rate = audio["playbackRate"] as? Double ?? preferences.rate
        preferences.articleMode = reading["bilingualDefaultMode"] as? String
        preferences.articleOrder = reading["bilingualOrder"] as? String
        preferences.subtitleMode = reading["subtitleMode"] as? String
        preferences.subtitleOrder = reading["subtitleOrder"] as? String
        preferences.subtitleSize = reading["subtitleFontSize"] as? Double
        preferences.rssOrigin = reading["rssOrigin"] as? String
        let rates = audio["showRates"] as? [String: Double] ?? [:]
        preferences.showRates = rates.merging(reading["showRates"] as? [String: Double] ?? [:]) { _, sip in sip }
            .filter { showIDs.contains($0.key) && (0.5...2.5).contains($0.value) }
        let highlights = try rss.rows("""
            SELECT id,source_id,source_title,quote_orig,timestamp_sec,created_at,note
              FROM highlights WHERE deleted_at IS NULL AND source_kind IN ('article','media')
             ORDER BY created_at DESC,id
            """) {
                Highlight(id: $0.text(0), source: $0.text(1), title: $0.text(2), quote: $0.text(3),
                          time: sqlite3_column_type($0, 4) == SQLITE_NULL ? nil : sqlite3_column_double($0, 4),
                          date: Date(timeIntervalSince1970: sqlite3_column_double($0, 5) / 1000), note: $0.text(6))
            }
        let library = Library(version: 1, updated: Date(), preferences: preferences,
                              sources: sources, articles: articles, shows: shows, episodes: episodes,
                              highlights: highlights)
        try library.validate()
        return library
    }

    private static func captions(_ raw: String, translations: String) -> [Caption]? {
        guard var lines = try? JSONDecoder().decode([Caption].self, from: Data(raw.utf8)) else { return nil }
        if let zh = try? JSONDecoder().decode([String?].self, from: Data(translations.utf8)) {
            for index in lines.indices where index < zh.count { lines[index].translation = zh[index] }
        }
        return lines
    }

    private static func object(_ json: String?) throws -> [String: Any] {
        guard let json else { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw SyncError.invalid
        }
        return object
    }

    static func export(to folder: URL) throws -> Library {
        var snapshot = try read()
        let file = folder.appending(path: Library.filename)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var error: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &error) { url in
            result = Result {
                if FileManager.default.fileExists(atPath: url.path) {
                    let previous = try JSONDecoder().decode(Library.self, from: Data(contentsOf: url))
                    var comparison = snapshot
                    comparison.updated = previous.updated
                    if comparison == previous {
                        snapshot = previous
                        return
                    }
                }
                let data = try encoder.encode(snapshot)
                guard data.count <= 150_000_000 else { throw SyncError.invalid }
                try data.write(to: url, options: .atomic)
            }
        }
        if let error { throw error }
        guard let result else { throw SyncError.folder }
        try result.get()
        return snapshot
    }
}
