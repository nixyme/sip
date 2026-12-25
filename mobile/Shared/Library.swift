import Foundation

struct Library: Codable, Equatable {
    static let filename = "SipMobile.json"
    let version: Int
    var updated: Date
    let preferences: Preferences
    let sources: [Source]
    let articles: [Article]
    let shows: [Show]
    let episodes: [Episode]
    var highlights: [Highlight]?

    var summary: String {
        "\(sources.count) 个来源 · \(articles.count) 篇文章 · \(shows.count) 个节目 · \(episodes.count) 集"
    }

    func validate() throws {
        guard version == 1, (10...40).contains(preferences.fontSize),
              (1...3).contains(preferences.lineHeight), (0.5...2.5).contains(preferences.rate),
              (preferences.showRates ?? [:]).values.allSatisfy({ (0.5...2.5).contains($0) }),
              (10...40).contains(preferences.subtitleSize ?? 15),
              episodes.allSatisfy({ ($0.subtitles ?? []).allSatisfy { (0...31536000).contains($0.start) } }),
              episodes.allSatisfy({ (0...31536000).contains($0.duration) && (0...31536000).contains($0.progress) }),
              Set(sources.map(\.id)).count == sources.count,
              Set(articles.map(\.id)).count == articles.count,
              Set(shows.map(\.id)).count == shows.count,
              Set(episodes.map(\.id)).count == episodes.count else {
            throw SyncError.invalid
        }
    }
}

enum SyncError: LocalizedError {
    case invalid, database(String), folder
    var errorDescription: String? {
        switch self {
        case .invalid: return "同步文件版本或数据无效"
        case .database(let detail): return detail
        case .folder: return "请重新选择同步文件夹"
        }
    }
}

struct Preferences: Codable, Equatable {
    var fontSize = 17.0
    var lineHeight = 1.85
    var theme = "frost-amber"
    var mode = "system"
    var rate = 1.0
    var showRates: [String: Double]?
    var articleMode: String?
    var articleOrder: String?
    var subtitleMode: String?
    var subtitleOrder: String?
    var subtitleSize: Double?
    var rssOrigin: String?
}

struct Source: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let group: String
    let feed: String
}

struct Article: Codable, Identifiable, Equatable {
    let id: String
    let source: String
    let title: String
    let original: String
    let summary: String
    let link: String
    let body: String
    let published: String
    var translation: String?
    var rewrite: String?
    var origin: String?
}

struct Show: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let author: String
    let feed: String
}

struct Episode: Codable, Identifiable, Equatable {
    let id: String
    let show: String
    let title: String
    let audio: String
    let notes: String
    let duration: Double
    let progress: Double
    var transcriptURL: String?
    var subtitles: [Caption]?
}

struct Caption: Codable, Equatable {
    let start: Double
    let end: Double
    let text: String
    var translation: String?
}

struct Highlight: Codable, Equatable, Identifiable {
    let id: String
    let source: String
    let title: String
    let quote: String
    let time: Double?
    let date: Date
    let note: String
}

extension String {
    var webURL: URL? {
        guard let url = URL(string: self), let host = url.host, !host.isEmpty,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}
