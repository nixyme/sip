import Foundation
import CryptoKit

struct ArticleContent: Codable {
    let body: String
    let translation: String
    let rewrite: String

    static func file(_ id: String) -> URL {
        let name = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL.cachesDirectory.appending(path: "Articles").appending(path: name)
    }

    func save(_ id: String) throws {
        let url = Self.file(id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

enum Content {
    private struct Detail: Decodable {
        struct Entry: Decodable {
            let content: String?
            let rewrite: Rewrite?
        }
        struct Rewrite: Decodable {
            let body: String?
            let bodyHtml: String?
        }
        let entry: Entry
        let rewrite: Rewrite?
    }

    private struct Translation: Decodable {
        struct Block: Decodable {
            let targetHtml: String?
            let target: String?
        }
        struct Document: Decodable { let content: [Block]? }
        let translation: Document?
    }

    private struct Timed: Decodable {
        struct Line: Decodable {
            let caption: Caption
            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                caption = Caption(start: try values.decode(Double.self), end: try values.decode(Double.self),
                                  text: try values.decode(String.self))
            }
        }
        let segments: [Line]
    }

    private struct Podscribe: Decodable {
        struct Segment: Decodable {
            let start_seconds: Double?
            let text: String?
        }
        struct Transcript: Decodable { let segments: [Segment] }
        struct Payload: Decodable { let transcript: Transcript }
        let data: Payload
    }

    private static func fetch<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              bytes.count <= 15_000_000 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    static func article(_ article: Article, preferences: Preferences) async throws -> ArticleContent {
        let cached = try? JSONDecoder().decode(ArticleContent.self, from: Data(contentsOf: ArticleContent.file(article.id)))
        func prefer(_ current: String?, _ saved: String?) -> String {
            if let current, !current.isEmpty { return current }
            return saved ?? ""
        }
        let local = ArticleContent(body: prefer(article.body, cached?.body),
                                   translation: prefer(article.translation, cached?.translation),
                                   rewrite: prefer(article.rewrite, cached?.rewrite))
        if !local.body.isEmpty && !local.translation.isEmpty { return local }
        guard article.origin == "qiaomu", let origin = (preferences.rssOrigin ?? "https://rss.qiaomu.ai").webURL,
              origin.scheme == "https", !article.id.contains("/") else { return local }
        let url = origin.appending(path: "api/entry").appending(path: article.id)
        async let translated: Translation? = try? fetch(url.appending(path: "translation"))
        let detail: Detail
        do { detail = try await fetch(url) }
        catch {
            if !local.body.isEmpty || !local.rewrite.isEmpty { return local }
            throw error
        }
        let rewrite = detail.rewrite ?? detail.entry.rewrite
        let blocks = await translated?.translation?.content ?? []
        let translation = blocks.compactMap { $0.targetHtml ?? $0.target }.joined(separator: "\n")
        let result = ArticleContent(body: detail.entry.content ?? local.body,
                                    translation: translation.isEmpty ? local.translation : translation,
                                    rewrite: rewrite?.bodyHtml ?? rewrite?.body ?? local.rewrite)
        try? result.save(article.id)
        return result
    }

    static func captions(_ episode: Episode) async throws -> [Caption] {
        if let local = episode.subtitles, !local.isEmpty { return local }
        if let url = episode.transcriptURL?.webURL, url.scheme == "https", url.host == "api.qiaomu.ai" {
            let response: Podscribe = try await fetch(url)
            let segments = response.data.transcript.segments.compactMap { line -> (start: Double, text: String)? in
                guard let start = line.start_seconds, (0...31536000).contains(start),
                      let text = line.text, !text.isEmpty else { return nil }
                return (start, text)
            }
            return segments.enumerated().map { index, item in
                let end = index + 1 < segments.count ? segments[index + 1].start : item.start + 8
                return Caption(start: item.start, end: end, text: item.text)
            }
        }
        let digest = SHA256.hash(data: Data(episode.audio.trimmingCharacters(in: .whitespaces).utf8))
        let key = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        let url = URL(string: "https://subcast.qiaomu.ai/tools/timed/\(key).json")!
        let result: Timed = try await fetch(url)
        return result.segments.map(\.caption).filter {
            (0...31536000).contains($0.start) && $0.end >= $0.start && !$0.text.isEmpty
        }
    }
}
