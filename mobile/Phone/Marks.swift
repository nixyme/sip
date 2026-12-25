import SwiftUI

@MainActor
final class Marks: ObservableObject {
    @Published private(set) var local: [Highlight] = []
    private let file = URL.applicationSupportDirectory.appending(path: "Highlights.json")
    @Published var error: String?

    init() {
        if let data = try? Data(contentsOf: file) {
            do { local = try JSONDecoder().decode([Highlight].self, from: data) }
            catch { self.error = error.localizedDescription }
        }
    }

    func save(source: String, title: String, quote: String, time: Double? = nil) {
        let quote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty, !local.contains(where: { $0.source == source && $0.quote == quote && $0.time == time }) else { return }
        let mark = Highlight(id: UUID().uuidString, source: source, title: title, quote: quote,
                             time: time, date: Date(), note: "")
        update([mark] + local)
    }

    func remove(_ mark: Highlight) {
        update(local.filter { $0.id != mark.id })
    }

    private func update(_ items: [Highlight]) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: file, options: .atomic)
            local = items
        } catch { self.error = error.localizedDescription }
    }
}

struct MarkList: View {
    let library: Library
    @EnvironmentObject private var marks: Marks
    @State private var query = ""

    var body: some View {
        let desktop = library.highlights ?? []
        let items = (marks.local + desktop).filter {
            query.isEmpty || $0.title.localizedStandardContains(query) || $0.quote.localizedStandardContains(query)
        }
        List {
            if let error = marks.error { Text(error).foregroundStyle(.red) }
            if items.isEmpty { ContentUnavailableView("尚无划线", systemImage: "highlighter") }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 9) {
                    Text(item.title).font(.caption).foregroundStyle(.secondary)
                    Text(item.quote).readingStyle(library.preferences)
                    if !item.note.isEmpty { Text(item.note).foregroundStyle(.secondary) }
                    HStack {
                        Text(marks.local.contains(item) ? "iPhone" : "电脑")
                        Spacer()
                        Text(item.date, style: .date)
                    }.font(.caption).foregroundStyle(.tint)
                }
                .padding(.vertical, 8)
                .swipeActions {
                    if marks.local.contains(item) {
                        Button("删除", role: .destructive) { marks.remove(item) }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索划线")
        .navigationTitle("划线")
    }
}
