import SwiftUI
import Translation

struct Subtitles: View {
    let episode: Episode
    let preferences: Preferences
    let elapsed: Double
    let seek: (Double) -> Void
    @EnvironmentObject private var marks: Marks
    @State private var lines: [Caption] = []
    @State private var loading = true
    @State private var mode = "en"
    @State private var expanded = false
    @State private var failure: String?
    @State private var retry = 0

    private var current: Int? {
        lines.lastIndex { $0.start <= elapsed && elapsed < $0.end }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if loading {
                ProgressView("正在获取字幕")
            } else if let failure {
                Text(failure).font(.caption).foregroundStyle(.secondary)
                Button("重新获取字幕") { retry += 1 }
            } else if lines.isEmpty {
                Text("这一集暂无带时间戳的字幕").foregroundStyle(.secondary).font(.callout)
            } else {
                HStack {
                    Text("字幕 · \(lines.count) 句").font(.headline)
                    Spacer()
                    Button(expanded ? "收起" : "展开全文") { expanded.toggle() }
                }
                if lines.contains(where: { $0.translation != nil }) {
                    Picker("字幕语言", selection: $mode) {
                        Text("原文").tag("en")
                        Text("中文").tag("zh")
                        Text("双语").tag("bilingual")
                    }.pickerStyle(.segmented)
                } else if #available(iOS 18, *) {
                    TranslateCaptions(lines: $lines, mode: $mode)
                }
                if expanded {
                    LazyVStack {
                        ForEach(lines.indices, id: \.self) { index in line(index) }
                    }
                } else {
                    line(current ?? 0)
                }
            }
        }
        .task(id: retry) {
            loading = true
            failure = nil
            defer { loading = false }
            do { lines = try await Content.captions(episode) }
            catch let error as URLError where error.code == .badServerResponse { lines = [] }
            catch { failure = "字幕获取失败，请检查网络" }
            if lines.contains(where: { $0.translation != nil }) {
                mode = preferences.subtitleMode ?? "bilingual"
            }
        }
    }

    private func line(_ index: Int) -> some View {
        let item = lines[index]
        let translated = item.translation ?? ""
        let parts = mode == "zh" && !translated.isEmpty ? [translated] :
                    mode == "bilingual" && !translated.isEmpty
                    ? (preferences.subtitleOrder == "orig-first" ? [item.text, translated] : [translated, item.text])
                    : [item.text]
        return HStack(alignment: .top, spacing: 12) {
            Button { seek(item.start) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(String(format: "%d:%02d", Int(item.start) / 60, Int(item.start) % 60))
                        .font(.caption.monospacedDigit()).foregroundStyle(.tint)
                    ForEach(parts.indices, id: \.self) { i in
                        Text(parts[i]).font(.system(size: preferences.subtitleSize ?? 15))
                            .foregroundStyle(i == 0 ? .primary : .secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            Button("保存这句", systemImage: "highlighter") {
                marks.save(source: episode.id, title: episode.title, quote: item.text, time: item.start)
            }.labelStyle(.iconOnly).accessibilityLabel("保存这句")
        }
        .padding(12)
        .background(index == current ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 12))
    }
}

@available(iOS 18, *)
private struct TranslateCaptions: View {
    @Binding var lines: [Caption]
    @Binding var mode: String
    @State private var configuration: TranslationSession.Configuration?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading) {
            Button("翻译字幕", systemImage: "character.bubble") {
                configuration = .init(target: Locale.Language(identifier: "zh-Hans"))
                error = nil
            }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
        .translationTask(configuration) { session in
            do {
                var translated = lines
                for start in stride(from: 0, to: translated.count, by: 40) {
                    let range = start..<min(start + 40, translated.count)
                    let requests = range.map {
                        TranslationSession.Request(sourceText: translated[$0].text, clientIdentifier: String($0))
                    }
                    let responses = try await session.translations(from: requests)
                    for response in responses {
                        if let id = response.clientIdentifier, let index = Int(id), range.contains(index) {
                            translated[index].translation = response.targetText
                        }
                    }
                }
                lines = translated
                mode = "bilingual"
            } catch {
                self.error = error.localizedDescription
                configuration = nil
            }
        }
    }
}
