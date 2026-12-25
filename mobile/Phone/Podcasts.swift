import SwiftUI
import AVFoundation
import MediaPlayer

@MainActor
final class Player: ObservableObject {
    @Published private(set) var episode: Episode?
    @Published private(set) var active = false
    @Published private(set) var elapsed = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var rate = 1.0
    @Published private(set) var error: String?
    private let player = AVPlayer()
    private var observer: Any?
    private var status: NSKeyValueObservation?
    private let defaults = UserDefaults.standard

    init() {
        let remote = MPRemoteCommandCenter.shared()
        remote.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        remote.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        remote.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(position.positionTime) }
            return .success
        }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1),
                                                  queue: .main) { [weak self] time in
            Task { @MainActor in self?.tick(time.seconds) }
        }
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                               object: nil, queue: .main) { [weak self] notification in
            Task { @MainActor in
                guard let self, notification.object as? AVPlayerItem === self.player.currentItem else { return }
                self.pause()
                self.seek(0)
            }
        }
    }

    func position(_ item: Episode) -> Double {
        defaults.object(forKey: "position." + item.id) as? Double ?? item.progress
    }

    func save() {
        if let episode { defaults.set(elapsed, forKey: "position." + episode.id) }
    }

    func start(_ item: Episode, speed: Double) {
        guard let url = item.audio.webURL, url.scheme == "https" else { return }
        if episode?.id == item.id && error == nil {
            toggle()
            return
        }
        pause()
        episode = item
        error = nil
        duration = item.duration
        rate = speed
        let audio = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: audio)
        status = audio.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, item.status == .failed else { return }
                self.pause()
                self.error = item.error?.localizedDescription ?? "音频无法播放"
            }
        }
        seek(position(item))
        play()
    }

    func toggle() {
        if active { pause() } else { play() }
    }

    func play() {
        guard episode != nil, error == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            player.playImmediately(atRate: Float(rate))
            active = true
            publish()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func pause() {
        player.pause()
        active = false
        save()
        publish()
    }

    func seek(_ seconds: Double) {
        elapsed = max(0, duration > 0 ? min(duration, seconds) : seconds)
        player.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600))
        save()
        publish()
    }

    func changeRate(_ value: Double) {
        rate = value
        if active { player.rate = Float(value) }
        publish()
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, episode != nil else { return }
        elapsed = seconds
        if let total = player.currentItem?.duration.seconds, total.isFinite, total > 0 { duration = total }
        if Int(seconds) % 10 == 0 { save() }
    }

    private func publish() {
        guard let episode else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: active ? rate : 0
        ]
    }
}

private func time(_ seconds: Double) -> String {
    let value = Int(max(0, seconds))
    return String(format: "%d:%02d", value / 60, value % 60)
}

struct Podcasts: View {
    let library: Library
    @EnvironmentObject private var sync: Sync
    @State private var show: Show?
    @State private var query = ""

    var body: some View {
        let titles = Dictionary(uniqueKeysWithValues: library.shows.map { ($0.id, $0.title) })
        let episodes = library.episodes.filter {
            (show == nil || $0.show == show?.id) &&
            (query.isEmpty || $0.title.localizedStandardContains(query))
        }
        List {
            Menu {
                Button("全部节目") { show = nil }
                ForEach(library.shows) { item in Button(item.title) { show = item } }
            } label: {
                Label(show?.title ?? "全部节目 · \(library.shows.count)", systemImage: "line.3.horizontal.decrease.circle")
            }
            if episodes.isEmpty {
                ContentUnavailableView("暂无可播放的音频", systemImage: "waveform")
            }
            ForEach(episodes) { item in
                NavigationLink {
                    EpisodeView(episode: item, preferences: library.preferences)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(titles[item.show] ?? "").font(.caption).foregroundStyle(.tint)
                        Text(item.title).font(.headline)
                        if item.duration > 0 {
                            Text(time(item.duration)).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 6)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("播客")
        .searchable(text: $query, prompt: "搜索单集")
        .refreshable { sync.refresh(manual: true) }
        .onChange(of: library.updated) {
            if let show { self.show = library.shows.first { $0.id == show.id } }
        }
    }
}

struct EpisodeView: View {
    let episode: Episode
    let preferences: Preferences
    @EnvironmentObject private var player: Player
    @State private var drag: Double?
    private var current: Bool { player.episode?.id == episode.id }
    private var elapsed: Double { current ? player.elapsed : player.position(episode) }
    private var duration: Double { current ? player.duration : episode.duration }
    private var speed: Double { preferences.showRates?[episode.show] ?? preferences.rate }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(episode.title).font(.title2.bold())
                if duration > 0 {
                    Slider(value: Binding(get: { min(duration, drag ?? elapsed) }, set: { drag = $0 }),
                           in: 0...duration) { editing in
                        if !editing, let drag {
                            player.seek(drag)
                            self.drag = nil
                        }
                    }.disabled(!current)
                }
                HStack {
                    Text(time(drag ?? elapsed))
                    Spacer()
                    if duration > 0 { Text(time(duration)) }
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 30) {
                    Button { player.seek(elapsed - 15) } label: { Image(systemName: "gobackward.15") }
                        .disabled(!current)
                    Button { player.start(episode, speed: speed) } label: {
                        Image(systemName: current && player.active ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 56))
                    }
                    Button { player.seek(elapsed + 30) } label: { Image(systemName: "goforward.30") }
                        .disabled(!current)
                    Menu {
                        ForEach([0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { speed in
                            Button(speed.formatted() + "×") { player.changeRate(speed) }
                        }
                    } label: { Text((current ? player.rate : speed).formatted() + "×").font(.body) }
                    .disabled(!current)
                }.font(.title2).frame(maxWidth: .infinity)
                if current, let error = player.error { Text(error).foregroundStyle(.red) }
                Subtitles(episode: episode, preferences: preferences, elapsed: elapsed) { position in
                    if !current { player.start(episode, speed: speed) }
                    player.seek(position)
                }
                Divider()
                Text(episode.notes.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
                    .readingStyle(preferences)
            }.padding(22)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AssistantView(kind: .episode, source: episode.id)
                } label: { Label("AI 伴读", systemImage: "sparkles") }
            }
        }
    }
}
