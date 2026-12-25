import AVFoundation
import AVKit
import SwiftUI
import UIKit

// MARK: - AVPlayer System Playback Controller

@MainActor
final class CinemaPlayerController: ObservableObject {
    let player: AVPlayer = AVPlayer()

    @Published var session: ActivePlaybackSession
    @Published var currentLineId: String
    @Published var playbackRate: Float = 1.0
    @Published var isUsingHLS: Bool
    @Published var statusBanner: String?
    @Published var activeSubtitleText: String?

    @Published var embeddedAudioOptions: [AVMediaSelectionOption] = []
    @Published var embeddedSubtitleOptions: [AVMediaSelectionOption] = []
    @Published var selectedEmbeddedAudioOption: AVMediaSelectionOption?
    @Published var selectedEmbeddedSubtitleOption: AVMediaSelectionOption?
    @Published var selectedExternalSubtitleId: String?

    @Published var showLinePickerSheet: Bool = false
    @Published var showTrackPickerSheet: Bool = false
    @Published var menuRevision: Int = 0

    private weak var store: AppStore?
    private var externalCues: [SubtitleCue] = []
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var lastProgressReportDate: Date = .distantPast
    private var hasAttemptedHLSFallback: Bool = false
    private var bannerTask: Task<Void, Never>?
    private var pendingSeekSeconds: Double = 0
    private var isCleanedUp: Bool = false

    let availableRates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    init(session: ActivePlaybackSession, activeLineId: String) {
        self.session = session
        self.currentLineId = activeLineId
        self.isUsingHLS = session.preferHLS
    }

    func attachAndStart(store: AppStore) {
        self.store = store
        self.currentLineId = store.activeLine?.id ?? currentLineId
        configureAudioSession()
        installTimeObserver()

        let startURL: URL
        if let line = store.activeLine,
           let remapped = store.resolveRemappedStreamURL(
               for: session.resolution,
               targetLine: line,
               preferHLS: isUsingHLS
           ) {
            startURL = remapped
        } else {
            startURL = isUsingHLS ? session.resolution.hlsURL : session.resolution.directURL
        }
        loadStream(url: startURL, startAtSeconds: session.resolution.resumeSeconds)
        autoSelectPreferredChineseSubtitleIfNeeded()
    }

    func cleanup(reportStop: Bool = true) {
        guard !isCleanedUp else { return }
        isCleanedUp = true

        if reportStop {
            let finalSeconds = currentSeconds()
            store?.reportPlaybackProgress(
                resolution: session.resolution,
                positionSeconds: finalSeconds,
                isPaused: true,
                kind: .stop
            )
        }

        bannerTask?.cancel()
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil

        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func buildHandoffSession() -> ActivePlaybackSession {
        var copy = session
        copy.resolution = session.resolution.withResumeSeconds(currentSeconds())
        copy.preferHLS = false
        return copy
    }

    // MARK: - Core Stream Loading

    private func configureAudioSession() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .moviePlayback, options: [])
            try audioSession.setActive(true)
        } catch {
            // Non-fatal on simulator
        }
    }

    private func loadStream(url: URL, startAtSeconds: Double) {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }

        let headers = store?.client.buildEmbyHeaders(accessToken: store?.activeProfile?.accessToken) ?? [:]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 12
        pendingSeekSeconds = max(0, startAtSeconds)

        itemStatusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor [weak self] in
                self?.handleItemStatusChange(status: status, item: item)
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePlaybackEnded()
            }
        }

        player.replaceCurrentItem(with: playerItem)
        player.defaultRate = playbackRate
        player.playImmediately(atRate: playbackRate)

        store?.reportPlaybackProgress(
            resolution: session.resolution,
            positionSeconds: pendingSeekSeconds,
            isPaused: false,
            kind: .start
        )
        menuRevision += 1
    }

    private func handleItemStatusChange(status: AVPlayerItem.Status, item: AVPlayerItem) {
        switch status {
        case .readyToPlay:
            if pendingSeekSeconds > 1 {
                let target = CMTime(seconds: pendingSeekSeconds, preferredTimescale: 600)
                pendingSeekSeconds = 0
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.player.playImmediately(atRate: self.playbackRate)
                    }
                }
            }
            Task {
                await refreshEmbeddedTrackOptions(for: item)
            }
        case .failed:
            if !isUsingHLS && !hasAttemptedHLSFallback && store?.preferredPlayMode != .direct {
                hasAttemptedHLSFallback = true
                isUsingHLS = true
                showTransientBanner("当前原画封装不兼容系统内核，已自动切换流畅模式（也可切至全格式原生内核 VLCKit）")
                if let activeLine = store?.activeLine,
                   let hlsURL = store?.resolveRemappedStreamURL(for: session.resolution, targetLine: activeLine, preferHLS: true) {
                    loadStream(url: hlsURL, startAtSeconds: max(pendingSeekSeconds, currentSeconds()))
                } else {
                    loadStream(url: session.resolution.hlsURL, startAtSeconds: max(pendingSeekSeconds, currentSeconds()))
                }
            } else {
                showTransientBanner("当前线路播放受阻，建议切至「全格式原生内核 (VLCKit)」或更换线路")
            }
        default:
            break
        }
    }

    private func handlePlaybackEnded() {
        let endPos = currentSeconds()
        store?.reportPlaybackProgress(
            resolution: session.resolution,
            positionSeconds: endPos,
            isPaused: true,
            kind: .stop
        )
        if session.nextEpisode != nil {
            showTransientBanner("本集播放完毕，正在为您续播下一集…")
            playNextEpisode()
        }
    }

    // MARK: - Periodic Time Observer (Subtitles + Progress Sync)

    private func installTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                self?.handleTimeTick(seconds: seconds)
            }
        }
    }

    private func handleTimeTick(seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }

        if !externalCues.isEmpty, selectedExternalSubtitleId != nil {
            let active = externalCues.first { seconds >= $0.startTime && seconds <= $0.endTime }?.text
            if active != activeSubtitleText {
                activeSubtitleText = active
            }
        } else if activeSubtitleText != nil {
            activeSubtitleText = nil
        }

        let now = Date()
        if now.timeIntervalSince(lastProgressReportDate) >= 15 {
            lastProgressReportDate = now
            let paused = (player.timeControlStatus == .paused)
            store?.reportPlaybackProgress(
                resolution: session.resolution,
                positionSeconds: seconds,
                isPaused: paused,
                kind: .progress
            )
        }
    }

    func currentSeconds() -> Double {
        let sec = player.currentTime().seconds
        return (sec.isFinite && sec >= 0) ? sec : 0
    }

    // MARK: - Live Multi-Edge Line Switching (Preserves Exact Position)

    func switchEdgeLine(_ targetLine: EdgeLine) {
        guard let store else { return }
        let savedPosition = currentSeconds()
        store.switchActiveLine(targetLine.id, silent: true)
        currentLineId = targetLine.id
        hasAttemptedHLSFallback = false

        guard let nextURL = store.resolveRemappedStreamURL(
            for: session.resolution,
            targetLine: targetLine,
            preferHLS: isUsingHLS
        ) else {
            showTransientBanner("切换线路地址无效，请检查该线路配置")
            return
        }

        showTransientBanner("已切至「\(targetLine.name)」，正在从原进度无缝续播…")
        loadStream(url: nextURL, startAtSeconds: savedPosition)

        if let activeExtId = selectedExternalSubtitleId {
            let updatedTracks = store.remappedExternalSubtitles(for: session.resolution, targetLine: targetLine)
            if let matched = updatedTracks.first(where: { $0.id == activeExtId }) {
                selectExternalSubtitle(matched)
            }
        }
    }

    func toggleTransportMode(useHLS: Bool) {
        guard isUsingHLS != useHLS else { return }
        let savedPosition = currentSeconds()
        isUsingHLS = useHLS
        let targetURL: URL
        if let activeLine = store?.activeLine,
           let remapped = store?.resolveRemappedStreamURL(for: session.resolution, targetLine: activeLine, preferHLS: useHLS) {
            targetURL = remapped
        } else {
            targetURL = useHLS ? session.resolution.hlsURL : session.resolution.directURL
        }
        showTransientBanner(useHLS ? "已切换为兼容流畅模式" : "已切换为原画直连模式")
        loadStream(url: targetURL, startAtSeconds: savedPosition)
    }

    // MARK: - Playback Speed

    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        player.defaultRate = rate
        if player.timeControlStatus != .paused {
            player.rate = rate
        }
        menuRevision += 1
        showTransientBanner(rate == 1.0 ? "已恢复正常倍速" : String(format: "播放倍速：%.2gx", rate))
    }

    // MARK: - Previous / Next Episode

    func playPreviousEpisode() {
        guard let prev = session.previousEpisode, let idx = session.currentEpisodeIndex else { return }
        switchEpisode(to: prev, newIndex: idx - 1)
    }

    func playNextEpisode() {
        guard let next = session.nextEpisode, let idx = session.currentEpisodeIndex else { return }
        switchEpisode(to: next, newIndex: idx + 1)
    }

    private func switchEpisode(to episode: EmbyItem, newIndex: Int) {
        guard let store, let ctx = store.authContext else { return }
        let prevPos = currentSeconds()
        store.reportPlaybackProgress(
            resolution: session.resolution,
            positionSeconds: prevPos,
            isPaused: true,
            kind: .stop
        )

        showTransientBanner("正在加载：\(episode.displayTitle)")
        Task {
            do {
                let resolved = try await store.client.resolvePlayback(ctx: ctx, item: episode)
                session.resolution = resolved
                session.currentEpisodeIndex = newIndex
                hasAttemptedHLSFallback = false
                externalCues = []
                activeSubtitleText = nil
                selectedExternalSubtitleId = nil
                let targetURL = isUsingHLS ? resolved.hlsURL : resolved.directURL
                loadStream(url: targetURL, startAtSeconds: resolved.resumeSeconds)
                autoSelectPreferredChineseSubtitleIfNeeded()
            } catch {
                showTransientBanner("加载分集失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Audio & Subtitle Selection (Native AVMediaSelectionGroup + External WebVTT)

    private func refreshEmbeddedTrackOptions(for item: AVPlayerItem) async {
        let asset = item.asset
        if let audible = try? await asset.loadMediaSelectionGroup(for: .audible) {
            self.embeddedAudioOptions = audible.options
            self.selectedEmbeddedAudioOption = item.currentMediaSelection.selectedMediaOption(in: audible)
        }
        if let legible = try? await asset.loadMediaSelectionGroup(for: .legible) {
            self.embeddedSubtitleOptions = legible.options
            self.selectedEmbeddedSubtitleOption = item.currentMediaSelection.selectedMediaOption(in: legible)
        }
        menuRevision += 1
    }

    func selectEmbeddedAudio(_ option: AVMediaSelectionOption) {
        guard let item = player.currentItem else { return }
        Task {
            if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) {
                item.select(option, in: group)
                self.selectedEmbeddedAudioOption = option
                self.showTransientBanner("已切换音轨：\(option.displayName)")
            }
        }
    }

    func selectEmbeddedSubtitle(_ option: AVMediaSelectionOption?) {
        guard let item = player.currentItem else { return }
        selectedExternalSubtitleId = nil
        externalCues = []
        activeSubtitleText = nil

        Task {
            if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
                item.select(option, in: group)
                self.selectedEmbeddedSubtitleOption = option
                if let option {
                    self.showTransientBanner("已切换内嵌字幕：\(option.displayName)")
                } else {
                    self.showTransientBanner("已关闭字幕")
                }
            }
        }
    }

    func selectExternalSubtitle(_ track: ExternalSubtitleTrack) {
        if let item = player.currentItem {
            Task {
                if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
                    item.select(nil, in: group)
                    self.selectedEmbeddedSubtitleOption = nil
                }
            }
        }

        selectedExternalSubtitleId = track.id
        showTransientBanner("正在加载字幕：\(track.title)")

        guard let store, let token = store.activeProfile?.accessToken else { return }
        let targetTrack: ExternalSubtitleTrack
        if let activeLine = store.activeLine {
            targetTrack = store.remappedExternalSubtitles(for: session.resolution, targetLine: activeLine)
                .first(where: { $0.id == track.id }) ?? track
        } else {
            targetTrack = track
        }

        let clientRef = store.client
        Task {
            let cues = await clientRef.fetchExternalSubtitles(url: targetTrack.vttURL, accessToken: token)
            guard self.selectedExternalSubtitleId == track.id else { return }
            self.externalCues = cues
            if cues.isEmpty {
                self.showTransientBanner("该外挂字幕暂不可用，可尝试选择其他字幕轨")
            } else {
                self.showTransientBanner("已加载字幕：\(track.title)")
            }
        }
    }

    private func autoSelectPreferredChineseSubtitleIfNeeded() {
        let tracks = session.resolution.externalSubtitles
        guard !tracks.isEmpty else { return }
        if let zhTrack = tracks.first(where: { $0.language == "中文" || $0.title.contains("中") || $0.title.contains("简") }) {
            selectExternalSubtitle(zhTrack)
        }
    }

    // MARK: - Transient Banner

    func showTransientBanner(_ text: String) {
        bannerTask?.cancel()
        statusBanner = text
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }
}

// MARK: - AVPlayerViewController tvOS Wrapper

private struct TVAVPlayerViewControllerRepresentable: UIViewControllerRepresentable {
    @ObservedObject var controller: CinemaPlayerController
    let availableLines: [EdgeLine]
    let latencies: [String: LineLatency]
    let onSwitchToVLCKit: () -> Void

    final class Coordinator {
        var lastMenuSignature: String = ""
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let playerVC = AVPlayerViewController()
        playerVC.player = controller.player
        playerVC.showsPlaybackControls = true
        let sig = currentMenuSignature()
        context.coordinator.lastMenuSignature = sig
        playerVC.transportBarCustomMenuItems = buildCustomMenuItems()
        return playerVC
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== controller.player {
            uiViewController.player = controller.player
        }
        let sig = currentMenuSignature()
        if sig != context.coordinator.lastMenuSignature {
            context.coordinator.lastMenuSignature = sig
            uiViewController.transportBarCustomMenuItems = buildCustomMenuItems()
        }
    }

    private func currentMenuSignature() -> String {
        let lineSig = availableLines.map { line in
            let ms = latencies[line.id]?.ms.map(String.init) ?? "-"
            return "\(line.id):\(line.name):\(ms)"
        }.joined(separator: "|")
        let prevId = controller.session.previousEpisode?.id ?? "none"
        let nextId = controller.session.nextEpisode?.id ?? "none"
        return "\(controller.currentLineId)#\(controller.playbackRate)#\(controller.isUsingHLS)#\(prevId)#\(nextId)#\(controller.menuRevision)#\(lineSig)"
    }

    private func buildCustomMenuItems() -> [UIMenuElement] {
        var items: [UIMenuElement] = []

        // 0. Decoder Engine Switcher Menu (TVVLCKit vs System AVPlayer)
        let engineMenu = UIMenu(
            title: "播放内核",
            image: UIImage(systemName: "cpu"),
            children: [
                UIAction(
                    title: TVPlayerEngineKind.vlcKit.title,
                    state: .off
                ) { _ in
                    Task { @MainActor in
                        onSwitchToVLCKit()
                    }
                },
                UIAction(
                    title: TVPlayerEngineKind.avPlayer.title,
                    state: .on
                ) { _ in },
            ]
        )
        items.append(engineMenu)

        // 1. Live Multi-Edge Line Switcher Menu
        var lineActions: [UIAction] = availableLines.map { line in
            let isCurrent = (line.id == controller.currentLineId)
            let title: String
            if let summary = latencies[line.id]?.statusSummary {
                title = "\(line.name)（\(summary)）"
            } else {
                title = line.name
            }
            return UIAction(
                title: title,
                state: isCurrent ? .on : .off
            ) { _ in
                Task { @MainActor in
                    controller.switchEdgeLine(line)
                }
            }
        }
        lineActions.append(
            UIAction(
                title: "打开完整线路测速面板",
                image: UIImage(systemName: "speedometer")
            ) { _ in
                Task { @MainActor in
                    controller.showLinePickerSheet = true
                }
            }
        )
        let lineMenu = UIMenu(
            title: "切换线路",
            image: UIImage(systemName: "antenna.radiowaves.left.and.right"),
            children: lineActions
        )
        items.append(lineMenu)

        // 2. Audio & Subtitle Track Selector Sheet Trigger
        let trackAction = UIAction(
            title: "音轨与字幕",
            image: UIImage(systemName: "captions.bubble")
        ) { _ in
            Task { @MainActor in
                controller.showTrackPickerSheet = true
            }
        }
        items.append(trackAction)

        // 3. Playback Speed Menu
        let speedActions: [UIAction] = controller.availableRates.map { rate in
            let label = rate == 1.0 ? "1.0x 正常" : String(format: "%.2gx", rate)
            return UIAction(
                title: label,
                state: abs(controller.playbackRate - rate) < 0.01 ? .on : .off
            ) { _ in
                Task { @MainActor in
                    controller.setPlaybackRate(rate)
                }
            }
        }
        let speedMenu = UIMenu(
            title: "播放倍速",
            image: UIImage(systemName: "gauge.with.dots.needle.67percent"),
            children: speedActions
        )
        items.append(speedMenu)

        // 4. Direct vs Compatibility Mode Menu
        let modeMenu = UIMenu(
            title: "播放画质",
            image: UIImage(systemName: "sparkles.tv"),
            children: [
                UIAction(
                    title: "原画直连（保留画质与进度）",
                    state: !controller.isUsingHLS ? .on : .off
                ) { _ in
                    Task { @MainActor in
                        controller.toggleTransportMode(useHLS: false)
                    }
                },
                UIAction(
                    title: "兼容流畅（实时转码保流畅）",
                    state: controller.isUsingHLS ? .on : .off
                ) { _ in
                    Task { @MainActor in
                        controller.toggleTransportMode(useHLS: true)
                    }
                },
            ]
        )
        items.append(modeMenu)

        // 5. Previous / Next Episode Controls (Series Only)
        if controller.session.previousEpisode != nil {
            items.append(
                UIAction(
                    title: "上一集",
                    image: UIImage(systemName: "backward.end.fill")
                ) { _ in
                    Task { @MainActor in
                        controller.playPreviousEpisode()
                    }
                }
            )
        }
        if controller.session.nextEpisode != nil {
            items.append(
                UIAction(
                    title: "下一集",
                    image: UIImage(systemName: "forward.end.fill")
                ) { _ in
                    Task { @MainActor in
                        controller.playNextEpisode()
                    }
                }
            )
        }

        return items
    }
}

// MARK: - AVPlayer Cinema Subview

private struct AVPlayerCinemaTVView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var controller: CinemaPlayerController

    let onSwitchToVLCKit: (ActivePlaybackSession) -> Void
    let onRequestExit: () -> Void

    init(
        initialSession: ActivePlaybackSession,
        onSwitchToVLCKit: @escaping (ActivePlaybackSession) -> Void,
        onRequestExit: @escaping () -> Void
    ) {
        _controller = StateObject(
            wrappedValue: CinemaPlayerController(
                session: initialSession,
                activeLineId: ""
            )
        )
        self.onSwitchToVLCKit = onSwitchToVLCKit
        self.onRequestExit = onRequestExit
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TVAVPlayerViewControllerRepresentable(
                controller: controller,
                availableLines: store.activeProfile?.lines ?? [],
                latencies: store.latencies,
                onSwitchToVLCKit: {
                    let handoff = controller.buildHandoffSession()
                    controller.cleanup(reportStop: false)
                    onSwitchToVLCKit(handoff)
                }
            )
            .ignoresSafeArea()

            // External Emby WebVTT Subtitle Overlay (non-interactive so Siri Remote stays on AVPlayer)
            if let subtitleText = controller.activeSubtitleText, !subtitleText.isEmpty {
                VStack {
                    Spacer()
                    Text(subtitleText)
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .shadow(color: .black.opacity(0.9), radius: 6, y: 2)
                        .padding(.horizontal, 34)
                        .padding(.vertical, 14)
                        .cinemaGlassSurface(.ultraThin, cornerRadius: 16, tint: Color.black.opacity(0.42))
                        .padding(.horizontal, 120)
                        .padding(.bottom, 120)
                }
                .allowsHitTesting(false)
            }

            // Top Status Toast Banner (Line switch / Speed / Track confirmation)
            if let banner = controller.statusBanner {
                VStack {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .foregroundColor(Color.obsidianBg)
                        Text(banner)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(Color.obsidianBg)
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 14)
                    .background(Color.champagneGold)
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.5), radius: 16, y: 6)
                    .padding(.top, 46)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.statusBanner)
        .onAppear {
            controller.attachAndStart(store: store)
        }
        .onDisappear {
            controller.cleanup(reportStop: true)
        }
        .onExitCommand {
            controller.cleanup(reportStop: true)
            onRequestExit()
        }
        .sheet(isPresented: $controller.showLinePickerSheet) {
            LineSwitcherSheetTVView { chosenLine in
                controller.switchEdgeLine(chosenLine)
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $controller.showTrackPickerSheet) {
            trackPickerSheet
        }
    }

    // MARK: - Audio & Subtitle Picker Sheet

    private var trackPickerSheet: some View {
        let backdropURL = store.authContext.flatMap {
            store.client.backdropURL(ctx: $0, item: controller.session.resolution.item, maxWidth: 1280)
        }
        return ZStack {
            CinemaAmbientBackdropView(imageURL: backdropURL, intensity: 0.38)
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("音轨与字幕设置")
                                .font(.system(size: 40, weight: .bold))
                                .foregroundColor(Color.textPrimary)
                            Text("支持切换视频内嵌音轨、内嵌字幕及影库外挂字幕")
                                .font(.system(size: 22))
                                .foregroundColor(Color.textSecondary)
                        }
                        Spacer()
                        Button("切至全格式内核 (VLCKit)") {
                            controller.showTrackPickerSheet = false
                            let handoff = controller.buildHandoffSession()
                            controller.cleanup(reportStop: false)
                            onSwitchToVLCKit(handoff)
                        }
                        .buttonStyle(CinemaGhostButtonStyle())

                        Button("返回播放") {
                            controller.showTrackPickerSheet = false
                        }
                        .buttonStyle(CinemaPrimaryButtonStyle())
                    }

                    // Audio Tracks
                    VStack(alignment: .leading, spacing: 18) {
                        Text("音轨选择")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(Color.champagneSoft)

                        if controller.embeddedAudioOptions.isEmpty {
                            Text("当前影片仅包含默认音轨")
                                .font(.system(size: 22))
                                .foregroundColor(Color.textSecondary)
                        } else {
                            VStack(spacing: 14) {
                                ForEach(Array(controller.embeddedAudioOptions.enumerated()), id: \.offset) { _, opt in
                                    let isSelected = (opt == controller.selectedEmbeddedAudioOption)
                                    Button {
                                        controller.selectEmbeddedAudio(opt)
                                        controller.showTrackPickerSheet = false
                                    } label: {
                                        trackRow(title: opt.displayName, subtitle: "影片内嵌音轨", isSelected: isSelected)
                                    }
                                    .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18))
                                }
                            }
                        }
                    }

                    // Subtitle Tracks (Off + External Emby VTT + Embedded)
                    VStack(alignment: .leading, spacing: 18) {
                        Text("字幕选择")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(Color.champagneSoft)

                        VStack(spacing: 14) {
                            let isSubtitleOff = (controller.selectedExternalSubtitleId == nil && controller.selectedEmbeddedSubtitleOption == nil)
                            Button {
                                controller.selectEmbeddedSubtitle(nil)
                                controller.showTrackPickerSheet = false
                            } label: {
                                trackRow(title: "关闭字幕", subtitle: "不显示任何字幕", isSelected: isSubtitleOff)
                            }
                            .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18))

                            ForEach(controller.session.resolution.externalSubtitles) { track in
                                let isSelected = (controller.selectedExternalSubtitleId == track.id)
                                Button {
                                    controller.selectExternalSubtitle(track)
                                    controller.showTrackPickerSheet = false
                                } label: {
                                    trackRow(
                                        title: track.title,
                                        subtitle: "影库外挂字幕 · \(track.language)",
                                        isSelected: isSelected
                                    )
                                }
                                .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18))
                            }

                            ForEach(Array(controller.embeddedSubtitleOptions.enumerated()), id: \.offset) { _, opt in
                                let isSelected = (controller.selectedExternalSubtitleId == nil && opt == controller.selectedEmbeddedSubtitleOption)
                                Button {
                                    controller.selectEmbeddedSubtitle(opt)
                                    controller.showTrackPickerSheet = false
                                } label: {
                                    trackRow(title: opt.displayName, subtitle: "影片内嵌字幕", isSelected: isSelected)
                                }
                                .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18))
                            }
                        }
                    }
                }
                .padding(68)
            }
        }
    }

    private func trackRow(title: String, subtitle: String, isSelected: Bool) -> some View {
        HStack(spacing: 20) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 28))
                .foregroundColor(isSelected ? Color.champagneGold : Color.textSecondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundColor(Color.textPrimary)
                Text(subtitle)
                    .font(.system(size: 19))
                    .foregroundColor(Color.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
        .background(
            ZStack {
                Rectangle().fill(.thinMaterial)
                isSelected ? Color.champagneGold.opacity(0.14) : Color.obsidianBg.opacity(0.30)
            }
        )
    }
}

// MARK: - Dual-Engine Cinema Player Entry View (Auto-Selects TVVLCKit for Full-Format Media)

public struct CinemaPlayerTVView: View {
    @EnvironmentObject private var store: AppStore

    @State private var currentSession: ActivePlaybackSession
    @State private var activeEngine: TVPlayerEngineKind
    @State private var engineGeneration: Int = 0

    public init(initialSession: ActivePlaybackSession) {
        let shouldUseVLC = !initialSession.preferHLS && initialSession.resolution.mediaSource.requiresFullFormatEngine
        _currentSession = State(initialValue: initialSession)
        _activeEngine = State(initialValue: shouldUseVLC ? .vlcKit : .avPlayer)
    }

    public var body: some View {
        Group {
            if activeEngine == .vlcKit {
                VLCPlayerTVView(
                    initialSession: currentSession,
                    onSwitchToAVPlayer: { handoff in
                        currentSession = handoff
                        engineGeneration += 1
                        activeEngine = .avPlayer
                    },
                    onRequestExit: {
                        store.dismissPlayback()
                    }
                )
                .id("vlc_\(engineGeneration)")
            } else {
                AVPlayerCinemaTVView(
                    initialSession: currentSession,
                    onSwitchToVLCKit: { handoff in
                        currentSession = handoff
                        engineGeneration += 1
                        activeEngine = .vlcKit
                    },
                    onRequestExit: {
                        store.dismissPlayback()
                    }
                )
                .id("av_\(engineGeneration)")
            }
        }
    }
}
