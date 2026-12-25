import SwiftUI

extension Sync {
    func ask(_ question: Question) async throws -> String {
        guard let bookmark = UserDefaults.standard.data(forKey: "folder") else {
            throw SyncError.database("请先在设置中选择与 Mac 相同的同步文件夹")
        }
        let answer = try await Task.detached {
            var stale = false
            let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
            guard !stale, folder.startAccessingSecurityScopedResource() else { throw SyncError.folder }
            defer { folder.stopAccessingSecurityScopedResource() }
            let directory = Companion.directory(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let request = question.request(in: directory)
            let reply = question.reply(in: directory)
            try Companion.write(question, to: request)
            defer {
                try? FileManager.default.removeItem(at: request)
                try? FileManager.default.removeItem(at: reply)
            }
            for _ in 0..<75 {
                try await Task.sleep(for: .seconds(2))
                if FileManager.default.fileExists(atPath: reply.path) {
                    let result: Answer = try Companion.read(reply)
                    if let error = result.error { throw SyncError.database(error) }
                    return result.text
                }
            }
            throw SyncError.database("等待超时，请确认 Mac 上的 Sip 和细品同步正在运行，且已开启 AI 伴读")
        }.value
        return answer
    }
}

struct AssistantView: View {
    let kind: Question.Kind
    let source: String
    @EnvironmentObject private var sync: Sync
    @State private var input = ""
    @State private var turns: [(String, String)] = []
    @State private var error: String?
    @State private var waiting = false

    var body: some View {
        VStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if turns.isEmpty {
                        Text("使用 Mac 上的 Sip 模型回答。请在细品同步菜单中开启 AI 伴读。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(turns.indices, id: \.self) { index in
                        Text(turns[index].0).font(.headline).foregroundStyle(.tint)
                        Text(turns[index].1).textSelection(.enabled)
                    }
                    if waiting { ProgressView("等待电脑回复") }
                    if let error { Text(error).foregroundStyle(.red) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            HStack {
                TextField("问问这篇内容", text: $input, axis: .vertical)
                    .lineLimit(1...4).textFieldStyle(.roundedBorder)
                Button("发送", systemImage: "arrow.up.circle.fill") { submit() }
                    .labelStyle(.iconOnly).font(.title)
                    .disabled(waiting || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding()
        }
        .navigationTitle("AI 伴读").navigationBarTitleDisplayMode(.inline)
    }

    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = turns.last.map { "上次问答：\($0.0)\n\($0.1.prefix(800))\n追问：" } ?? ""
        let question = Question(kind: kind, source: source, text: context + text)
        waiting = true
        error = nil
        Task {
            defer { waiting = false }
            do {
                let answer = try await sync.ask(question)
                turns.append((text, answer))
                input = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}
