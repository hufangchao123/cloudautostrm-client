import AVFoundation
import SwiftUI
import TVVLCKit
import UIKit

// MARK: - VLC Track Choice Model

public struct VLCTrackChoice: Identifiable, Hashable, Sendable {
    public let id: Int32
    public let name: String

    public init(id: Int32, name: String) {
        self.id = id
        self.name = name
    }
}

// MARK: - Non-isolated ObjC Delegate Proxy (Swift 5.9 Concurrency Safe)

private final class TVVLCDelegateProxy: NSObject, VLCMediaPlayerDelegate {
    var onStateChanged: (() -> Void)?
    var onTimeChanged: (() -> Void)?

    @objc func mediaPlayerStateChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChanged?()
        }
    }

    @objc func mediaPlayerTimeChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.onTimeChanged?()
        }
    }
}

// MARK: - TVVLCKit Playback Controller

@MainActor
public final class VLCPlayerTVController: ObservableObject {
    public let mediaPlayer = VLCMediaPlayer()

    @Published public var session: ActivePlaybackSession
    @Published public var currentLineId: String
    @Published public var isPlaying: Bool = false
    @Published public var isBuffering: Bool = true
    @Published public var currentSeconds: Double = 0
    @Published public var durationSeconds: Double = 0
    @Published public var playbackRate: Float = 1.0

    @Published public var isHudVisible: Bool = false
    @Published public var isSeekBarPeeking: Bool = false
    @Published public var statusBanner: String?
    @Published public var centerHudText: String?
    @Published public var errorMessage: String?

    @Published public var audioTracks: [VLCTrackChoice] = []
    @Published public var subtitleTracks: [VLCTrackChoice] = []
    @Published public var selectedAudioTrackIndex: Int32 = -1
    @Published public var selectedSubtitleTrackIndex: Int32 = -1
    @Published public var subtitleDelaySeconds: Double = 0

    @Published public var showLinePickerSheet: Bool = false
    @Published public var showTrackPickerSheet: Bool = false

    public let availableRates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private static let defaultUserAgent = "CloudAutoStrm/0.4.0 (tvOS; TVVLCKit)"

    private weak var store: AppStore?
    private let delegateProxy = TVVLCDelegateProxy()

    private var pendingSeekSeconds: Double = 0
    private var hasAppliedResumeSeek: Bool = false
    private var resumeSeekRetryCount: Int = 0
    private var hasAttachedExternalSubtitles: Bool = false
    private var lastProgressReportDate: Date = .distantPast
    private var isCleanedUp: Bool = false
    private var hasStarted: Bool = false

    private var hudHideTask: Task<Void, Never>?
    private var seekPeekTask: Task<Void, Never>?
    private var centerHudTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?

    public init(session: ActivePlaybackSession, activeLineId: String = "") {
        self.session = session
        self.currentLineId = activeLineId
        self.currentSeconds = max(0, session.resolution.resumeSeconds)
        if let ticks = session.resolution.mediaSource.runTimeTicks ?? session.resolution.item.runTimeTicks,
           ticks > 0 {
            self.durationSeconds = Double(ticks) / 10_000_000.0
        }

        delegateProxy.onStateChanged = { [weak self] in
            self?.handleStateChanged()
        }
        delegateProxy.onTimeChanged = { [weak self] in
            self?.handleTimeChanged()
        }
        mediaPlayer.delegate = delegateProxy
    }

    public func attachDrawable(_ view: UIView) {
        if (mediaPlayer.drawable as? UIView) !== view {
            mediaPlayer.drawable = view
        }
    }

    public func attachAndStart(store: AppStore) {
        guard !hasStarted else { return }
        hasStarted = true
        self.store = store
        self.currentLineId = store.activeLine?.id ?? currentLineId

        configureAudioSession()
        UIApplication.shared.isIdleTimerDisabled = true

        let startURL: URL
        if let line = store.activeLine,
           let remapped = store.resolveRemappedStreamURL(
               for: session.resolution,
               targetLine: line,
               preferHLS: false
           ) {
            startURL = remapped
        } else {
            startURL = session.resolution.directURL
        }

        loadStream(url: startURL, startAtSeconds: session.resolution.resumeSeconds)
        showTransientBanner("已启用全格式原生内核 (VLCKit)")
    }

    public func cleanup(reportStop: Bool = true) {
        guard !isCleanedUp else { return }
        isCleanedUp = true

        hudHideTask?.cancel()
        seekPeekTask?.cancel()
        centerHudTask?.cancel()
        bannerTask?.cancel()

        snapshotTime()
        if reportStop {
            store?.reportPlaybackProgress(
                resolution: session.resolution,
                positionSeconds: currentSeconds,
                isPaused: true,
                kind: .stop
            )
        }

        mediaPlayer.delegate = nil
        mediaPlayer.stop()
        mediaPlayer.drawable = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    public func buildHandoffSession() -> ActivePlaybackSession {
        snapshotTime()
        var copy = session
        copy.resolution = session.resolution.withResumeSeconds(currentSeconds)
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

    public func loadStream(url: URL, startAtSeconds: Double) {
        errorMessage = nil
        isBuffering = true
        pendingSeekSeconds = max(0, startAtSeconds)
        hasAppliedResumeSeek = (pendingSeekSeconds <= 1.0)
        resumeSeekRetryCount = 0
        hasAttachedExternalSubtitles = false

        let media = VLCMedia(url: url)
        media.addOption(":network-caching=2000")
        media.addOption(":http-reconnect=true")
        media.addOption(":http-user-agent=\(Self.defaultUserAgent)")
        media.addOption(":avcodec-hw=any")
        media.addOption(":videotoolbox")
        media.addOption(":audio-time-stretch")

        mediaPlayer.media = media
        mediaPlayer.rate = playbackRate
        mediaPlayer.play()

        store?.reportPlaybackProgress(
            resolution: session.resolution,
            positionSeconds: pendingSeekSeconds,
            isPaused: false,
            kind: .start
        )
    }

    public func retryCurrentStream() {
        snapshotTime()
        let retryURL: URL
        if let line = store?.activeLine,
           let remapped = store?.resolveRemappedStreamURL(
               for: session.resolution,
               targetLine: line,
               preferHLS: false
           ) {
            retryURL = remapped
        } else {
            retryURL = session.resolution.directURL
        }
        loadStream(url: retryURL, startAtSeconds: currentSeconds)
        showTransientBanner("正在重新连接播放线路…")
    }

    // MARK: - VLC Delegate Events

    private func handleStateChanged() {
        guard !isCleanedUp else { return }
        snapshotTime()

        switch mediaPlayer.state {
        case .opening, .buffering:
            isBuffering = !mediaPlayer.isPlaying
        case .playing:
            errorMessage = nil
            isBuffering = false
            isPlaying = true
            applyResumeSeekIfNeeded()
            attachExternalSubtitlesOnce()
            refreshTrackCatalog()
            if isHudVisible {
                scheduleHudAutoHide()
            }
        case .paused:
            isBuffering = false
            isPlaying = false
            hudHideTask?.cancel()
            store?.reportPlaybackProgress(
                resolution: session.resolution,
                positionSeconds: currentSeconds,
                isPaused: true,
                kind: .progress
            )
        case .ended:
            isBuffering = false
            isPlaying = false
            handlePlaybackEnded()
        case .error:
            isBuffering = false
            isPlaying = false
            errorMessage = "当前观影线路连接受阻或片源暂不可用，可重试加载、切换其他线路，或切至系统精简内核播放。"
        case .esAdded:
            refreshTrackCatalog()
        case .stopped:
            isPlaying = false
        @unknown default:
            break
        }
    }

    private func handleTimeChanged() {
        guard !isCleanedUp else { return }
        snapshotTime()
        isBuffering = false
        isPlaying = mediaPlayer.isPlaying
        applyResumeSeekIfNeeded()
        attachExternalSubtitlesOnce()

        let now = Date()
        if now.timeIntervalSince(lastProgressReportDate) >= 15 {
            lastProgressReportDate = now
            store?.reportPlaybackProgress(
                resolution: session.resolution,
                positionSeconds: currentSeconds,
                isPaused: !isPlaying,
                kind: .progress
            )
        }
    }

    private func snapshotTime() {
        let timeMs = mediaPlayer.time.value?.int64Value ?? Int64(mediaPlayer.time.intValue)
        if timeMs > 0 {
            currentSeconds = Double(timeMs) / 1_000.0
        }
        if let length = mediaPlayer.media?.length {
            let durMs = length.value?.int64Value ?? Int64(length.intValue)
            if durMs > 0 {
                durationSeconds = Double(durMs) / 1_000.0
            }
        }
    }

    private func applyResumeSeekIfNeeded() {
        guard !hasAppliedResumeSeek, pendingSeekSeconds > 1.0 else { return }
        if mediaPlayer.isSeekable || resumeSeekRetryCount >= 3 {
            hasAppliedResumeSeek = true
            let targetMs = Int64(pendingSeekSeconds * 1_000.0)
            mediaPlayer.time = VLCTime(number: NSNumber(value: targetMs))
            currentSeconds = pendingSeekSeconds
            showCenterHud("已续播至 \(Self.formatSeconds(pendingSeekSeconds))")
        } else {
            resumeSeekRetryCount += 1
        }
    }

    private func attachExternalSubtitlesOnce() {
        guard !hasAttachedExternalSubtitles else { return }
        hasAttachedExternalSubtitles = true

        let allTracks: [ExternalSubtitleTrack]
        if let store, let line = store.activeLine {
            allTracks = store.remappedExternalSubtitles(for: session.resolution, targetLine: line)
        } else {
            allTracks = session.resolution.externalSubtitles
        }

        // Only attach genuinely external subtitles (embedded MKV ASS/PGS/SRT are decoded natively by TVVLCKit)
        let externalOnly = allTracks.filter { $0.isExternal }
        guard !externalOnly.isEmpty else { return }

        var enforcedOne = false
        for track in externalOnly.prefix(12) {
            let isChinese = track.language == "中文" || track.title.contains("中") || track.title.contains("简")
            let shouldEnforce = isChinese && !enforcedOne
            if shouldEnforce {
                enforcedOne = true
            }
            _ = mediaPlayer.addPlaybackSlave(track.vttURL, type: .subtitle, enforce: shouldEnforce)
        }
    }

    private func handlePlaybackEnded() {
        let finalPos = max(currentSeconds, durationSeconds)
        store?.reportPlaybackProgress(
            resolution: session.resolution,
            positionSeconds: finalPos,
            isPaused: true,
            kind: .stop
        )
        if session.nextEpisode != nil {
            showTransientBanner("本集播放完毕，正在为您续播下一集…")
            playNextEpisode()
        } else {
            showTransientBanner("影片已播放完毕，观影进度已同步")
            showHud()
        }
    }

    // MARK: - Siri Remote & Playback Controls

    public func togglePlayPause() {
        if mediaPlayer.isPlaying {
            mediaPlayer.pause()
            isPlaying = false
            showCenterHud("已暂停")
            showHud(autoHide: false)
        } else {
            mediaPlayer.play()
            mediaPlayer.rate = playbackRate
            isPlaying = true
            showCenterHud("继续播放")
            if isHudVisible {
                scheduleHudAutoHide()
            }
        }
    }

    public func seekRelative(seconds delta: Int32) {
        if delta < 0 {
            mediaPlayer.jumpBackward(abs(delta))
            showCenterHud("快退 \(abs(delta)) 秒")
        } else if delta > 0 {
            mediaPlayer.jumpForward(delta)
            showCenterHud("快进 \(delta) 秒")
        }
        let estimated = max(0, currentSeconds + Double(delta))
        currentSeconds = durationSeconds > 0 ? min(durationSeconds, estimated) : estimated

        if isHudVisible {
            scheduleHudAutoHide()
        } else {
            peekSeekBarBriefly()
        }
    }

    public func cyclePlaybackRate() {
        let currentIdx = availableRates.firstIndex(where: { abs($0 - playbackRate) < 0.01 }) ?? 1
        let nextIdx = (currentIdx + 1) % availableRates.count
        setPlaybackRate(availableRates[nextIdx])
    }

    public func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        mediaPlayer.rate = rate
        let label = rate == 1.0 ? "1.0x 正常" : String(format: "%.2gx", rate)
        showCenterHud("播放倍速：\(label)")
        if isHudVisible {
            scheduleHudAutoHide()
        }
    }

    // MARK: - HUD Visibility

    public func showHud(autoHide: Bool = true) {
        refreshTrackCatalog()
        isHudVisible = true
        isSeekBarPeeking = false
        if autoHide && isPlaying {
            scheduleHudAutoHide()
        } else {
            hudHideTask?.cancel()
        }
    }

    public func hideHud() {
        hudHideTask?.cancel()
        isHudVisible = false
    }

    public func scheduleHudAutoHide() {
        hudHideTask?.cancel()
        guard isPlaying, !showTrackPickerSheet, !showLinePickerSheet else { return }
        hudHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.isHudVisible = false
        }
    }

    private func peekSeekBarBriefly() {
        seekPeekTask?.cancel()
        isSeekBarPeeking = true
        seekPeekTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            self?.isSeekBarPeeking = false
        }
    }

    // MARK: - Track Catalog (Audio, Subtitle & Delay)

    public func refreshTrackCatalog() {
        let audioNames = mediaPlayer.audioTrackNames.compactMap { $0 as? String }
        let audioIndexes = mediaPlayer.audioTrackIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
        var parsedAudio: [VLCTrackChoice] = []
        for i in 0..<min(audioNames.count, audioIndexes.count) {
            let idx = audioIndexes[i]
            let raw = audioNames[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if idx == -1 || raw.caseInsensitiveCompare("Disable") == .orderedSame {
                continue
            }
            parsedAudio.append(VLCTrackChoice(id: idx, name: raw.isEmpty ? "音轨 #\(i + 1)" : raw))
        }
        audioTracks = parsedAudio
        selectedAudioTrackIndex = mediaPlayer.currentAudioTrackIndex

        let subNames = mediaPlayer.videoSubTitlesNames.compactMap { $0 as? String }
        let subIndexes = mediaPlayer.videoSubTitlesIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
        var parsedSubs: [VLCTrackChoice] = []
        for i in 0..<min(subNames.count, subIndexes.count) {
            let idx = subIndexes[i]
            let raw = subNames[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if idx == -1 || raw.caseInsensitiveCompare("Disable") == .orderedSame {
                continue
            }
            parsedSubs.append(VLCTrackChoice(id: idx, name: raw.isEmpty ? "字幕 #\(i + 1)" : raw))
        }
        subtitleTracks = parsedSubs
        selectedSubtitleTrackIndex = mediaPlayer.currentVideoSubTitleIndex
        subtitleDelaySeconds = Double(mediaPlayer.currentVideoSubTitleDelay) / 1_000_000.0
    }

    public func selectAudioTrack(_ index: Int32, name: String) {
        mediaPlayer.currentAudioTrackIndex = index
        selectedAudioTrackIndex = index
        showTransientBanner("已切换音轨：\(name)")
    }

    public func selectSubtitleTrack(_ index: Int32, name: String?) {
        mediaPlayer.currentVideoSubTitleIndex = index
        selectedSubtitleTrackIndex = index
        if index == -1 {
            showTransientBanner("已关闭字幕")
        } else {
            showTransientBanner("已切换字幕：\(name ?? "默认字幕")")
        }
    }

    public func adjustSubtitleDelay(deltaSeconds: Double) {
        if abs(deltaSeconds) < 0.001 {
            mediaPlayer.currentVideoSubTitleDelay = 0
            subtitleDelaySeconds = 0
            showTransientBanner("字幕时间已重置同步")
            return
        }
        let deltaMicros = Int(round(deltaSeconds * 1_000_000.0))
        let updated = mediaPlayer.currentVideoSubTitleDelay + deltaMicros
        mediaPlayer.currentVideoSubTitleDelay = updated
        subtitleDelaySeconds = Double(updated) / 1_000_000.0
        let sign = subtitleDelaySeconds > 0 ? "+" : ""
        showTransientBanner(String(format: "字幕时间微调：%@%.1f 秒", sign, subtitleDelaySeconds))
    }

    // MARK: - Live Multi-Edge Line Switching

    public func switchEdgeLine(_ targetLine: EdgeLine) {
        guard let store else { return }
        snapshotTime()
        let savedPosition = currentSeconds
        store.switchActiveLine(targetLine.id, silent: true)
        currentLineId = targetLine.id

        guard let nextURL = store.resolveRemappedStreamURL(
            for: session.resolution,
            targetLine: targetLine,
            preferHLS: false
        ) else {
            showTransientBanner("目标线路地址无效，请检查该线路设置")
            return
        }

        showTransientBanner("已切至「\(targetLine.name)」，正在从原进度无缝续播…")
        loadStream(url: nextURL, startAtSeconds: savedPosition)
    }

    // MARK: - Previous / Next Episode

    public func playPreviousEpisode() {
        guard let prev = session.previousEpisode, let idx = session.currentEpisodeIndex else { return }
        switchEpisode(to: prev, newIndex: idx - 1)
    }

    public func playNextEpisode() {
        guard let next = session.nextEpisode, let idx = session.currentEpisodeIndex else { return }
        switchEpisode(to: next, newIndex: idx + 1)
    }

    private func switchEpisode(to episode: EmbyItem, newIndex: Int) {
        guard let store, let ctx = store.authContext else { return }
        snapshotTime()
        store.reportPlaybackProgress(
            resolution: session.resolution,
            positionSeconds: currentSeconds,
            isPaused: true,
            kind: .stop
        )

        showTransientBanner("正在加载：\(episode.displayTitle)")
        Task {
            do {
                let resolved = try await store.client.resolvePlayback(ctx: ctx, item: episode)
                session.resolution = resolved
                session.currentEpisodeIndex = newIndex
                currentSeconds = resolved.resumeSeconds
                durationSeconds = Double(resolved.mediaSource.runTimeTicks ?? episode.runTimeTicks ?? 0) / 10_000_000.0

                let targetURL: URL
                if let activeLine = store.activeLine,
                   let remapped = store.resolveRemappedStreamURL(
                       for: resolved,
                       targetLine: activeLine,
                       preferHLS: false
                   ) {
                    targetURL = remapped
                } else {
                    targetURL = resolved.directURL
                }
                loadStream(url: targetURL, startAtSeconds: resolved.resumeSeconds)
            } catch {
                showTransientBanner("加载分集失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Banners & Formatting

    public func showTransientBanner(_ text: String) {
        bannerTask?.cancel()
        statusBanner = text
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    public func showCenterHud(_ text: String) {
        centerHudTask?.cancel()
        centerHudText = text
        centerHudTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.centerHudText = nil
        }
    }

    public var progressFraction: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, currentSeconds / durationSeconds))
    }

    public var speedLabel: String {
        playbackRate == 1.0 ? "1.0x" : String(format: "%.2gx", playbackRate)
    }

    public static func formatSeconds(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3_600
        let m = (total % 3_600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - UIKit Video Surface & Siri Remote Gesture Host

private final class FocusableVLCVideoView: UIView {
    var allowsFocus: Bool = true
    override var canBecomeFocused: Bool { allowsFocus }
}

private final class VLCVideoHostViewController: UIViewController {
    let videoView = FocusableVLCVideoView()

    var onSeekLeft: (() -> Void)?
    var onSeekRight: (() -> Void)?
    var onShowHud: (() -> Void)?

    private var remoteGestures: [UIGestureRecognizer] = []

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        videoView.allowsFocus ? [videoView] : []
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 5.0 / 255.0, green: 6.0 / 255.0, blue: 8.0 / 255.0, alpha: 1.0)

        videoView.backgroundColor = view.backgroundColor
        videoView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoView)

        NSLayoutConstraint.activate([
            videoView.topAnchor.constraint(equalTo: view.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            videoView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        installSiriRemoteGestures()
    }

    func setRemoteHandlingEnabled(_ enabled: Bool) {
        let changed = (videoView.allowsFocus != enabled)
        videoView.allowsFocus = enabled
        for gesture in remoteGestures {
            gesture.isEnabled = enabled
        }
        if changed && enabled {
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
        }
    }

    private func installSiriRemoteGestures() {
        let leftTap = UITapGestureRecognizer(target: self, action: #selector(handleLeftArrow))
        leftTap.allowedPressTypes = [NSNumber(value: UIPress.PressType.leftArrow.rawValue)]

        let rightTap = UITapGestureRecognizer(target: self, action: #selector(handleRightArrow))
        rightTap.allowedPressTypes = [NSNumber(value: UIPress.PressType.rightArrow.rawValue)]

        let selectTap = UITapGestureRecognizer(target: self, action: #selector(handleOpenHud))
        selectTap.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]

        let upTap = UITapGestureRecognizer(target: self, action: #selector(handleOpenHud))
        upTap.allowedPressTypes = [NSNumber(value: UIPress.PressType.upArrow.rawValue)]

        let downTap = UITapGestureRecognizer(target: self, action: #selector(handleOpenHud))
        downTap.allowedPressTypes = [NSNumber(value: UIPress.PressType.downArrow.rawValue)]

        let swipeDown = UISwipeGestureRecognizer(target: self, action: #selector(handleOpenHud))
        swipeDown.direction = .down

        let swipeUp = UISwipeGestureRecognizer(target: self, action: #selector(handleOpenHud))
        swipeUp.direction = .up

        remoteGestures = [leftTap, rightTap, selectTap, upTap, downTap, swipeDown, swipeUp]
        for gesture in remoteGestures {
            view.addGestureRecognizer(gesture)
        }
    }

    @objc private func handleLeftArrow() {
        onSeekLeft?()
    }

    @objc private func handleRightArrow() {
        onSeekRight?()
    }

    @objc private func handleOpenHud() {
        onShowHud?()
    }
}

private struct TVVLCVideoRepresentable: UIViewControllerRepresentable {
    @ObservedObject var controller: VLCPlayerTVController

    func makeUIViewController(context: Context) -> VLCVideoHostViewController {
        let vc = VLCVideoHostViewController()
        controller.attachDrawable(vc.videoView)
        vc.onSeekLeft = { [weak controller] in
            Task { @MainActor in
                controller?.seekRelative(seconds: -10)
            }
        }
        vc.onSeekRight = { [weak controller] in
            Task { @MainActor in
                controller?.seekRelative(seconds: 10)
            }
        }
        vc.onShowHud = { [weak controller] in
            Task { @MainActor in
                controller?.showHud()
            }
        }
        vc.setRemoteHandlingEnabled(!controller.isHudVisible && controller.errorMessage == nil)
        return vc
    }

    func updateUIViewController(_ uiViewController: VLCVideoHostViewController, context: Context) {
        controller.attachDrawable(uiViewController.videoView)
        let shouldHandleRemote = !controller.isHudVisible
            && controller.errorMessage == nil
            && !controller.showTrackPickerSheet
            && !controller.showLinePickerSheet
        uiViewController.setRemoteHandlingEnabled(shouldHandleRemote)
    }
}

// MARK: - Full-Screen TVVLCKit SwiftUI View

public struct VLCPlayerTVView: View {
    private enum HudFocusTarget: Hashable {
        case playPause
    }

    @EnvironmentObject private var store: AppStore
    @StateObject private var controller: VLCPlayerTVController
    @FocusState private var focusedHudControl: HudFocusTarget?

    public let onSwitchToAVPlayer: (ActivePlaybackSession) -> Void
    public let onRequestExit: () -> Void

    public init(
        initialSession: ActivePlaybackSession,
        onSwitchToAVPlayer: @escaping (ActivePlaybackSession) -> Void,
        onRequestExit: @escaping () -> Void
    ) {
        _controller = StateObject(
            wrappedValue: VLCPlayerTVController(
                session: initialSession,
                activeLineId: ""
            )
        )
        self.onSwitchToAVPlayer = onSwitchToAVPlayer
        self.onRequestExit = onRequestExit
    }

    public var body: some View {
        ZStack {
            Color(hex: 0x050608).ignoresSafeArea()

            TVVLCVideoRepresentable(controller: controller)
                .ignoresSafeArea()

            // Buffering Indicator
            if controller.isBuffering && controller.errorMessage == nil {
                VStack(spacing: 18) {
                    ProgressView()
                        .scaleEffect(1.6)
                        .tint(Color.champagneGold)
                    Text("全格式内核正在缓冲原画视频流…")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(Color.textPrimary)
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 28)
                .cinemaGlassSurface(
                    .ultraThin,
                    cornerRadius: 24,
                    tint: Color.obsidianBg.opacity(0.38),
                    isHighlighted: true
                )
                .allowsHitTesting(false)
            }

            // Center Transient Action Pill (Seek / Speed / Pause)
            if let hudText = controller.centerHudText {
                Text(hudText)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(Color.obsidianBg)
                    .padding(.horizontal, 36)
                    .padding(.vertical, 16)
                    .background(Color.champagneGold.opacity(0.96))
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.6), radius: 20, y: 8)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            // Brief Seek Timeline Peek (when D-Pad Left/Right pressed with HUD hidden)
            if controller.isSeekBarPeeking && !controller.isHudVisible && controller.errorMessage == nil {
                VStack {
                    Spacer()
                    compactSeekPeekBar
                        .padding(.horizontal, 90)
                        .padding(.bottom, 64)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Full Interactive Siri Remote HUD Overlay
            if controller.isHudVisible && controller.errorMessage == nil {
                cinemaHudOverlay
                    .transition(.opacity)
            }

            // Error Recovery Overlay
            if let errText = controller.errorMessage {
                errorRecoveryOverlay(message: errText)
                    .transition(.opacity)
            }

            // Top Status Toast Banner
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
                    .shadow(color: Color.black.opacity(0.55), radius: 16, y: 6)
                    .padding(.top, 44)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.isHudVisible)
        .animation(.easeInOut(duration: 0.2), value: controller.statusBanner)
        .animation(.easeInOut(duration: 0.16), value: controller.centerHudText)
        .onAppear {
            controller.attachAndStart(store: store)
        }
        .onDisappear {
            controller.cleanup(reportStop: true)
        }
        .onPlayPauseCommand {
            controller.togglePlayPause()
        }
        .onExitCommand {
            if controller.isHudVisible {
                controller.hideHud()
            } else {
                controller.cleanup(reportStop: true)
                onRequestExit()
            }
        }
        .onChange(of: controller.isHudVisible) { visible in
            if visible {
                focusedHudControl = .playPause
            }
        }
        .sheet(isPresented: $controller.showLinePickerSheet) {
            LineSwitcherSheetTVView { chosenLine in
                controller.switchEdgeLine(chosenLine)
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $controller.showTrackPickerSheet) {
            vlcTrackPickerSheet
        }
    }

    // MARK: - Compact Timeline Peek

    private var compactSeekPeekBar: some View {
        VStack(spacing: 12) {
            HStack {
                Text(VLCPlayerTVController.formatSeconds(controller.currentSeconds))
                    .font(.system(size: 24, weight: .bold).monospacedDigit())
                    .foregroundColor(Color.champagneSoft)
                Spacer()
                Text(VLCPlayerTVController.formatSeconds(controller.durationSeconds))
                    .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    .foregroundColor(Color.textSecondary)
            }
            progressBarTrack
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 22)
        .cinemaGlassSurface(
            .ultraThin,
            cornerRadius: 22,
            tint: Color.obsidianBg.opacity(0.36)
        )
    }

    // MARK: - Full Interactive Cinema HUD

    private var cinemaHudOverlay: some View {
        VStack(spacing: 0) {
            // Top Info Header
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(controller.session.resolution.displayTitle)
                        .font(.system(size: 38, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    HStack(spacing: 14) {
                        Text(TVPlayerEngineKind.vlcKit.title)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(Color.obsidianBg)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .background(Color.champagneGold)
                            .clipShape(Capsule())

                        if let lineName = store.activeLine?.name {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color.champagneGold)
                                    .frame(width: 8, height: 8)
                                Text("当前线路：\(lineName)")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(Color.champagneSoft)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .cinemaGlassPill(.ultraThin, tint: Color.obsidianBg.opacity(0.32), isHighlighted: true)
                        }

                        Text("方向左右键快退/快进 10 秒 · 按返回键隐藏菜单")
                            .font(.system(size: 19))
                            .foregroundColor(Color.textSecondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .cinemaGlassPill(.ultraThin, tint: Color.obsidianBg.opacity(0.28))
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 76)
            .padding(.top, 52)
            .padding(.bottom, 34)
            .background(
                LinearGradient(
                    colors: [Color.black.opacity(0.88), Color.black.opacity(0.45), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            Spacer()

            // Bottom Timeline & Control Dock
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    HStack {
                        Text(VLCPlayerTVController.formatSeconds(controller.currentSeconds))
                            .font(.system(size: 24, weight: .bold).monospacedDigit())
                            .foregroundColor(Color.textPrimary)
                        Spacer()
                        Text("倍速 \(controller.speedLabel)")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(Color.champagneSoft)
                        Spacer()
                        Text(VLCPlayerTVController.formatSeconds(controller.durationSeconds))
                            .font(.system(size: 24, weight: .semibold).monospacedDigit())
                            .foregroundColor(Color.textSecondary)
                    }
                    progressBarTrack
                }

                // Transport Row
                HStack(spacing: 20) {
                    Button {
                        controller.seekRelative(seconds: -30)
                    } label: {
                        Label("-30秒", systemImage: "gobackward.30")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button {
                        controller.seekRelative(seconds: -10)
                    } label: {
                        Label("-10秒", systemImage: "gobackward.10")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button {
                        controller.togglePlayPause()
                    } label: {
                        Label(
                            controller.isPlaying ? "暂停播放" : "继续播放",
                            systemImage: controller.isPlaying ? "pause.fill" : "play.fill"
                        )
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())
                    .focused($focusedHudControl, equals: .playPause)

                    Button {
                        controller.seekRelative(seconds: 10)
                    } label: {
                        Label("+10秒", systemImage: "goforward.10")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button {
                        controller.seekRelative(seconds: 30)
                    } label: {
                        Label("+30秒", systemImage: "goforward.30")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }

                // Tools Row
                HStack(spacing: 18) {
                    Button {
                        controller.refreshTrackCatalog()
                        controller.showTrackPickerSheet = true
                    } label: {
                        Label("音轨与字幕", systemImage: "captions.bubble")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button {
                        controller.cyclePlaybackRate()
                    } label: {
                        Label("倍速 \(controller.speedLabel)", systemImage: "gauge.with.dots.needle.67percent")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button {
                        controller.showLinePickerSheet = true
                    } label: {
                        Label("切换线路", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    if controller.session.previousEpisode != nil {
                        Button {
                            controller.playPreviousEpisode()
                        } label: {
                            Label("上一集", systemImage: "backward.end.fill")
                        }
                        .buttonStyle(CinemaGhostButtonStyle())
                    }

                    if controller.session.nextEpisode != nil {
                        Button {
                            controller.playNextEpisode()
                        } label: {
                            Label("下一集", systemImage: "forward.end.fill")
                        }
                        .buttonStyle(CinemaGhostButtonStyle())
                    }

                    Button {
                        let handoff = controller.buildHandoffSession()
                        controller.cleanup(reportStop: false)
                        onSwitchToAVPlayer(handoff)
                    } label: {
                        Label("系统内核 (AVPlayer)", systemImage: "cpu")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button {
                        controller.hideHud()
                    } label: {
                        Label("收起", systemImage: "chevron.down")
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 32)
            .cinemaGlassSurface(
                .ultraThin,
                cornerRadius: 28,
                tint: Color.obsidianBg.opacity(0.36)
            )
            .padding(.horizontal, 56)
            .padding(.bottom, 44)
        }
        .ignoresSafeArea()
    }

    private var progressBarTrack: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(height: 10)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.champagneGold, Color.champagneSoft],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(12, geo.size.width * CGFloat(controller.progressFraction)), height: 10)
            }
        }
        .frame(height: 10)
    }

    // MARK: - Error Recovery Card

    private func errorRecoveryOverlay(message: String) -> some View {
        ZStack {
            Color.black.opacity(0.84).ignoresSafeArea()
            VStack(spacing: 28) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 58))
                    .foregroundColor(Color.champagneGold)
                Text("视频暂时无法播放")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(Color.textPrimary)
                Text(message)
                    .font(.system(size: 24))
                    .foregroundColor(Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 880)

                HStack(spacing: 22) {
                    Button("重新加载") {
                        controller.retryCurrentStream()
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())

                    Button("切换线路") {
                        controller.showLinePickerSheet = true
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button("切至系统内核 (AVPlayer)") {
                        let handoff = controller.buildHandoffSession()
                        controller.cleanup(reportStop: false)
                        onSwitchToAVPlayer(handoff)
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button("返回影库") {
                        controller.cleanup(reportStop: true)
                        onRequestExit()
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }
            }
            .padding(54)
            .cinemaGlassSurface(
                .regular,
                cornerRadius: 30,
                tint: Color.obsidianBg.opacity(0.36),
                isHighlighted: true
            )
        }
    }

    // MARK: - Audio, Subtitle & Delay Picker Sheet

    private var vlcTrackPickerSheet: some View {
        let backdropURL = store.authContext.flatMap {
            store.client.backdropURL(ctx: $0, item: controller.session.resolution.item, maxWidth: 1280)
        }
        return ZStack {
            CinemaAmbientBackdropView(imageURL: backdropURL, intensity: 0.38)
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("音轨、字幕与时间同步")
                                .font(.system(size: 40, weight: .bold))
                                .foregroundColor(Color.textPrimary)
                            Text("全格式原生内核 (VLCKit) 直解多声道全景声、DTS 音轨及内嵌/外挂特效字幕")
                                .font(.system(size: 22))
                                .foregroundColor(Color.textSecondary)
                        }
                        Spacer()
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

                        if controller.audioTracks.isEmpty {
                            Text("当前影片仅包含默认音轨")
                                .font(.system(size: 22))
                                .foregroundColor(Color.textSecondary)
                        } else {
                            VStack(spacing: 14) {
                                ForEach(controller.audioTracks) { track in
                                    let isSelected = (track.id == controller.selectedAudioTrackIndex)
                                    Button {
                                        controller.selectAudioTrack(track.id, name: track.name)
                                        controller.showTrackPickerSheet = false
                                    } label: {
                                        vlcTrackRow(title: track.name, subtitle: "原生解码音轨", isSelected: isSelected)
                                    }
                                    .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18))
                                }
                            }
                        }
                    }

                    // Subtitle Tracks
                    VStack(alignment: .leading, spacing: 18) {
                        Text("字幕选择")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(Color.champagneSoft)

                        VStack(spacing: 14) {
                            Button {
                                controller.selectSubtitleTrack(-1, name: nil)
                                controller.showTrackPickerSheet = false
                            } label: {
                                vlcTrackRow(
                                    title: "关闭字幕",
                                    subtitle: "不显示任何字幕",
                                    isSelected: controller.selectedSubtitleTrackIndex == -1
                                )
                            }
                            .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18))

                            ForEach(controller.subtitleTracks) { track in
                                let isSelected = (track.id == controller.selectedSubtitleTrackIndex)
                                Button {
                                    controller.selectSubtitleTrack(track.id, name: track.name)
                                    controller.showTrackPickerSheet = false
                                } label: {
                                    vlcTrackRow(
                                        title: track.name,
                                        subtitle: "内嵌或已挂载外挂字幕（支持 ASS / PGS / SRT / VTT）",
                                        isSelected: isSelected
                                    )
                                }
                                .buttonStyle(CinemaCardButtonStyle(cornerRadius: 18))
                            }
                        }
                    }

                    // Subtitle Delay Fine-Tuning
                    VStack(alignment: .leading, spacing: 18) {
                        let sign = controller.subtitleDelaySeconds > 0 ? "+" : ""
                        Text(String(format: "字幕时间微调（当前：%@%.1f 秒）", sign, controller.subtitleDelaySeconds))
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(Color.champagneSoft)

                        HStack(spacing: 20) {
                            Button("提前 0.5 秒") {
                                controller.adjustSubtitleDelay(deltaSeconds: -0.5)
                            }
                            .buttonStyle(CinemaGhostButtonStyle())

                            Button("重置同步 (0秒)") {
                                controller.adjustSubtitleDelay(deltaSeconds: 0)
                            }
                            .buttonStyle(CinemaGhostButtonStyle())

                            Button("延后 0.5 秒") {
                                controller.adjustSubtitleDelay(deltaSeconds: 0.5)
                            }
                            .buttonStyle(CinemaGhostButtonStyle())
                        }
                    }
                }
                .padding(68)
            }
        }
    }

    private func vlcTrackRow(title: String, subtitle: String, isSelected: Bool) -> some View {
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
