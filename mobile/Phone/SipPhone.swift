import SwiftUI
import SafariServices
import WebKit

@main
struct SipPhone: App {
    @StateObject private var sync = Sync()
    @StateObject private var player = Player()
    @StateObject private var marks = Marks()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if let library = sync.library {
                    Shelf(library: library)
                        .tint(library.preferences.accent)
                        .preferredColorScheme(library.preferences.scheme)
                } else {
                    NavigationStack { Connection() }
                        .tint(.orange)
                }
            }
            .environmentObject(sync)
            .environmentObject(player)
            .environmentObject(marks)
            .onChange(of: phase, initial: true) {
                if phase == .active { sync.refresh() }
                else { player.save() }
            }
        }
    }
}

extension Preferences {
    var scheme: ColorScheme? {
        switch mode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var accent: Color {
        switch theme {
        case "pure-ink": return .primary
        case "cloud-indigo": return .indigo
        case "bone-seal": return .pink
        case "celadon-rain": return .teal
        default: return Color(red: 0.84, green: 0.33, blue: 0.05)
        }
    }
}

private struct Shelf: View {
    let library: Library
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var sync: Sync
    @State private var playing = false

    var body: some View {
        TabView {
            NavigationStack { Reading(library: library) }
                .tabItem { Label("订阅", systemImage: "newspaper") }
            NavigationStack { Podcasts(library: library) }
                .tabItem { Label("播客", systemImage: "waveform") }
            NavigationStack { MarkList(library: library) }
                .tabItem { Label("划线", systemImage: "highlighter") }
            NavigationStack { Connection() }
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let episode = player.episode {
                HStack {
                    Button { playing = true } label: {
                        Label(episode.title, systemImage: "waveform")
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button { player.toggle() } label: {
                        Image(systemName: player.active ? "pause.fill" : "play.fill")
                            .frame(width: 42, height: 42)
                    }
                }
                .padding(.horizontal).background(.regularMaterial)
            }
        }
        .sheet(isPresented: $playing) {
            if let episode = player.episode {
                NavigationStack { EpisodeView(episode: episode, preferences: library.preferences) }
                    .presentationDetents([.medium, .large])
            }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(120)) }
                catch { return }
                sync.refresh()
            }
        }
    }
}

private struct Connection: View {
    @EnvironmentObject private var sync: Sync
    @State private var picking = false

    var body: some View {
        List {
            Section("电脑同步") {
                if let library = sync.library {
                    Text(library.summary)
                    LabeledContent("电脑更新", value: library.updated.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("在 Mac 上打开细品同步，选择 iCloud Drive 文件夹。再在这里选择同一文件夹。")
                }
                if sync.busy { ProgressView("正在读取") }
                if let error = sync.error { Text(error).foregroundStyle(.red) }
                Button(sync.connected ? "更换同步文件夹" : "选择同步文件夹") { picking = true }
                if sync.connected {
                    Button("立即同步") { sync.refresh(manual: true) }
                    Button("断开同步", role: .destructive) { sync.disconnect() }
                }
            }
            .disabled(sync.busy)
            if let prefs = sync.library?.preferences {
                Section("来自电脑的设置") {
                    LabeledContent("字号", value: prefs.fontSize.formatted())
                    LabeledContent("行高", value: prefs.lineHeight.formatted())
                    LabeledContent("播放速度", value: prefs.rate.formatted() + "×")
                    LabeledContent("外观", value: ["dark":"深色", "light":"浅色"][prefs.mode] ?? "跟随系统")
                    LabeledContent("主题", value: [
                        "frost-amber":"霜银琥珀", "pure-ink":"素纸纯墨", "cloud-indigo":"云石深靛",
                        "bone-seal":"骨瓷朱印", "celadon-rain":"雨霁天青"
                    ][prefs.theme] ?? prefs.theme)
                }
            }
        }
        .navigationTitle(sync.library == nil ? "细品" : "设置")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
            sync.choose($0)
        }
    }
}

private struct Reading: View {
    let library: Library
    @EnvironmentObject private var sync: Sync
    @State private var query = ""
    @State private var source: Source?
    @AppStorage("read") private var read = ""

    var body: some View {
        let names = Dictionary(uniqueKeysWithValues: library.sources.map { ($0.id, $0.title) })
        let seen = Set(read.components(separatedBy: "\n"))
        let articles = library.articles.filter {
            (source == nil || $0.source == source?.id) &&
            (query.isEmpty || $0.title.localizedStandardContains(query) ||
             $0.original.localizedStandardContains(query) || $0.summary.localizedStandardContains(query))
        }
        List {
            Section {
                Menu {
                    Button("全部订阅") { source = nil }
                    ForEach(library.sources) { item in
                        Button(item.group.isEmpty ? item.title : item.group + " · " + item.title) { source = item }
                    }
                } label: {
                    Label(source?.title ?? "全部订阅 · \(library.sources.count)", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
            if articles.isEmpty {
                ContentUnavailableView(query.isEmpty ? "暂无缓存文章" : "没有匹配的文章", systemImage: "newspaper")
                if let url = source?.feed.webURL { Link("打开订阅源", destination: url) }
            }
            ForEach(articles) { article in
                NavigationLink {
                    ArticleView(article: article, source: names[article.source] ?? "", preferences: library.preferences)
                        .onAppear {
                            if !seen.contains(article.id) { read += article.id + "\n" }
                        }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(names[article.source] ?? "").foregroundStyle(.tint)
                            Spacer()
                            Text(article.published.prefix(10)).foregroundStyle(.secondary)
                        }.font(.caption)
                        Text(article.title).font(.headline).foregroundStyle(seen.contains(article.id) ? .secondary : .primary)
                        Text(article.summary).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 7)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("订阅")
        .searchable(text: $query, prompt: "搜索标题和摘要")
        .refreshable { sync.refresh(manual: true) }
        .onChange(of: library.updated) {
            if let source { self.source = library.sources.first { $0.id == source.id } }
        }
    }
}

private struct ArticleView: View {
    let article: Article
    let source: String
    let preferences: Preferences
    @State private var open = false
    @EnvironmentObject private var marks: Marks
    @EnvironmentObject private var sync: Sync
    @State private var content: ArticleContent?
    @State private var selected = ""
    @State private var mode = "orig"
    @State private var translating = false
    @State private var loading = false
    @State private var reload = 0
    @State private var error: String?

    private var original: String { content?.body ?? article.body }
    private var translation: String { content?.translation ?? article.translation ?? "" }
    private var rewrite: String { content?.rewrite ?? article.rewrite ?? "" }

    private var blocks: [String] {
        switch mode {
        case "zh": return [translation]
        case "rewrite": return [rewrite]
        case "bilingual": return preferences.articleOrder == "zh-first" ? [translation, original] : [original, translation]
        default: return [original]
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(source).font(.subheadline).foregroundStyle(.tint)
                Text(article.title).font(.title.bold())
                if article.original != article.title {
                    Text(article.original).foregroundStyle(.secondary)
                }
                if article.link.webURL != nil {
                    Button("阅读原文", systemImage: "safari") { open = true }.buttonStyle(.borderedProminent)
                }
                if loading { ProgressView("正在获取正文") }
                if let error {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                    Button("重新加载") { reload += 1 }.disabled(loading)
                }
                if original.isEmpty && rewrite.isEmpty {
                    Text("摘要").font(.caption).foregroundStyle(.secondary)
                    Text(article.summary).readingStyle(preferences)
                } else {
                    Picker("阅读方式", selection: $mode) {
                        if !original.isEmpty { Text("原文").tag("orig") }
                        if !translation.isEmpty {
                            Text("中文").tag("zh")
                            Text("双语").tag("bilingual")
                        }
                        if !rewrite.isEmpty { Text("精读").tag("rewrite") }
                    }.pickerStyle(.segmented)
                    if translation.isEmpty && !original.isEmpty {
                        Button(translating ? "等待电脑翻译" : "翻译为中文", systemImage: "character.bubble") {
                            translate()
                        }.disabled(translating)
                    }
                    if mode == "bilingual" {
                        Text("原文和译文").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(blocks.indices, id: \.self) { index in
                        HTML(text: blocks[index], preferences: preferences, selected: $selected)
                    }
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AssistantView(kind: .article, source: article.id)
                } label: { Label("AI 伴读", systemImage: "sparkles") }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selected.isEmpty {
                Button("保存划线", systemImage: "highlighter") {
                    marks.save(source: article.id, title: article.title, quote: selected)
                    selected = ""
                }
                .buttonStyle(.borderedProminent).padding(8).background(.regularMaterial)
            }
        }
        .task(id: reload) {
            loading = true
            error = nil
            defer { loading = false }
            do { content = try await Content.article(article, preferences: preferences) }
            catch { self.error = "正文获取失败，可打开原文网页" }
            if original.isEmpty && !rewrite.isEmpty { mode = "rewrite" }
            else if !translation.isEmpty { mode = preferences.articleMode ?? "bilingual" }
            if original.isEmpty && !translation.isEmpty { mode = "zh" }
        }
        .sheet(isPresented: $open) {
            if let url = article.link.webURL { Browser(url: url).ignoresSafeArea() }
        }
    }

    private func translate() {
        translating = true
        error = nil
        Task {
            defer { translating = false }
            do {
                let translated = try await sync.ask(Question(kind: .translation, source: article.id, text: ""))
                let result = ArticleContent(body: original, translation: translated, rewrite: rewrite)
                content = result
                try result.save(article.id)
                mode = "bilingual"
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct Browser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

extension Text {
    func readingStyle(_ preferences: Preferences) -> some View {
        font(.system(size: preferences.fontSize))
            .lineSpacing(preferences.fontSize * (preferences.lineHeight - 1))
    }
}

private struct HTML: View {
    let text: String
    let preferences: Preferences
    @Binding var selected: String
    @State private var height = 1.0
    var body: some View {
        ArticleWebView(text: text, preferences: preferences, height: $height, selected: $selected)
            .frame(height: height)
    }
}

private struct ArticleWebView: UIViewRepresentable {
    let text: String
    let preferences: Preferences
    @Binding var height: Double
    @Binding var selected: String

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var observation: NSKeyValueObservation?
        var html = ""
        var selected: Binding<String>?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let text = message.body as? String else { return }
            selected?.wrappedValue = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let controller = config.userContentController
        context.coordinator.selected = $selected
        controller.add(context.coordinator, contentWorld: .defaultClient, name: "selection")
        controller.addUserScript(WKUserScript(source: """
            document.addEventListener('selectionchange', () => {
                window.webkit.messageHandlers.selection.postMessage(window.getSelection().toString());
            });
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = context.coordinator
        let binding = $height
        context.coordinator.observation = view.scrollView.observe(\.contentSize) { scroll, _ in
            let size = scroll.contentSize.height
            if size > 1 { DispatchQueue.main.async { binding.wrappedValue = size } }
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let html = """
            <meta name="viewport" content="width=device-width">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
            <style>body{margin:0;color:CanvasText;color-scheme:light dark;font:-apple-system-body;
            font-size:\(preferences.fontSize)px;line-height:\(preferences.lineHeight);overflow-wrap:anywhere}</style>
            \(text)
            """
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        view.loadHTMLString(html, baseURL: nil)
    }
}

extension ArticleWebView.Coordinator: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == "about" ? .allow : .cancel)
    }
}
