import Foundation

enum Assistant {
    private struct Server: Decodable {
        let url: URL
        let authorization: String
    }

    static func answer(_ question: Question, library: Library) async throws -> String {
        let episode = question.kind == .episode
        let exists = episode ? library.episodes.contains { $0.id == question.source }
                             : library.articles.contains { $0.id == question.source }
        guard exists, question.text.count <= 2000, !question.text.isEmpty || question.kind == .translation,
              abs(question.date.timeIntervalSinceNow) < 180 else { throw SyncError.invalid }
        let config = Snapshot.dataDirectory.appending(path: "mcp-server.json")
        let server = try JSONDecoder().decode(Server.self, from: Data(contentsOf: config))
        guard server.url.scheme == "http", server.url.host == "127.0.0.1",
              server.url.path == "/mcp" else { throw SyncError.invalid }
        let translating = question.kind == .translation
        let arguments: [String: String] = translating
            ? ["target": "art:" + question.source, "target_lang": "zh-CN"]
            : ["kind": question.kind.rawValue, "id": question.source, "question": question.text]
        let payload: [String: Any] = [
            "jsonrpc": "2.0", "id": question.id.uuidString, "method": "tools/call",
            "params": ["name": translating ? "sip_translate" : "sip_ask_content", "arguments": arguments] as [String: Any]
        ]
        var request = URLRequest(url: server.url, timeoutInterval: 100)
        request.httpMethod = "POST"
        request.setValue(server.authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == "127.0.0.1",
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = object["result"] as? [String: Any],
              let content = result["structuredContent"] as? [String: Any],
              let answer = content[translating ? "translation" : "answer"] as? String,
              !answer.isEmpty else {
            throw SyncError.database("桌面 Sip 未返回结果，请检查模型配置和文章内容")
        }
        return answer
    }

    static func process(_ folder: URL) async throws {
        let directory = Companion.directory(folder)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "question" {
            guard !Task.isCancelled else { return }
            guard let question: Question = try? Companion.read(file) else { continue }
            guard file.lastPathComponent == question.request(in: directory).lastPathComponent else { continue }
            let reply = question.reply(in: directory)
            guard !FileManager.default.fileExists(atPath: reply.path) else { continue }
            let result: Answer
            do {
                let library = try Snapshot.read()
                let text = try await answer(question, library: library)
                result = Answer(text: text, error: nil)
            } catch {
                result = Answer(text: "", error: error.localizedDescription)
            }
            try Companion.write(result, to: reply)
        }
    }
}
