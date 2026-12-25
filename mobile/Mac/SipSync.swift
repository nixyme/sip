import SwiftUI
import AppKit

@main
enum Entry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--serve-once" {
            Task.detached {
                do {
                    let folder = URL(fileURLWithPath: args[2]).standardizedFileURL
                    try await Assistant.process(folder)
                    print("已检查 " + folder.path)
                    exit(0)
                } catch {
                    fputs(error.localizedDescription + "\n", stderr)
                    exit(1)
                }
            }
            dispatchMain()
        }
        if args.count == 3 && args[1] == "--export" {
            do {
                let snapshot = try Snapshot.export(to: URL(fileURLWithPath: args[2]))
                print(snapshot.summary)
                exit(0)
            } catch {
                fputs(error.localizedDescription + "\n", stderr)
                exit(1)
            }
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    let worker = Worker()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: Menu(worker: worker))
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "细品同步")
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.toolTip = "细品同步"
    }

    @objc func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { popover.close() }
        else { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }
}

private struct Menu: View {
    @ObservedObject var worker: Worker
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("细品 · iPhone 同步").font(.headline)
            Text(worker.message).foregroundStyle(.secondary)
            if !worker.folder.isEmpty {
                Text(worker.folder).lineLimit(2)
                Toggle("AI 伴读与翻译", isOn: $worker.ai)
                if worker.ai {
                    Text("仅限私人文件夹。使用桌面 Sip 的模型处理手机请求。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("立即更新") { worker.refresh() }.disabled(worker.busy)
                Button("暂停同步") { worker.stop() }.disabled(worker.busy)
            }
            Button("选择同步文件夹…") { worker.choose() }.disabled(worker.busy)
            Button("退出") { NSApp.terminate(nil) }
        }
        .padding().frame(width: 310)
    }
}

@MainActor
private final class Worker: ObservableObject {
    @Published var folder = UserDefaults.standard.string(forKey: "folder") ?? ""
    @Published var message = "选择 iCloud Drive 中的专用文件夹"
    @Published var busy = false
    @Published var ai = UserDefaults.standard.bool(forKey: "ai") {
        didSet { UserDefaults.standard.set(ai, forKey: "ai") }
    }
    private var timer: Task<Void, Never>?
    private var listener: Task<Void, Never>?

    init() {
        if !folder.isEmpty { start() }
    }

    func stop() {
        timer?.cancel()
        listener?.cancel()
        ai = false
        folder = ""
        UserDefaults.standard.removeObject(forKey: "folder")
        message = "已暂停"
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "请选择专用文件夹。订阅、文章和节目将写入 SipMobile.json。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ai = false
        folder = url.path
        UserDefaults.standard.set(folder, forKey: "folder")
        start()
    }

    private func start() {
        timer?.cancel()
        listener?.cancel()
        listener = Task {
            while !Task.isCancelled {
                if ai {
                    do { try await Assistant.process(URL(fileURLWithPath: folder)) }
                    catch { message = error.localizedDescription }
                }
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
            }
        }
        timer = Task {
            while !Task.isCancelled {
                refresh()
                do { try await Task.sleep(for: .seconds(300)) }
                catch { return }
            }
        }
    }

    func refresh() {
        guard !busy, !folder.isEmpty else { return }
        busy = true
        let url = URL(fileURLWithPath: folder)
        Task {
            defer { busy = false }
            do {
                let library = try await Task.detached { try Snapshot.export(to: url) }.value
                message = library.updated.formatted(date: .omitted, time: .shortened) + " 已更新\n" + library.summary
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
