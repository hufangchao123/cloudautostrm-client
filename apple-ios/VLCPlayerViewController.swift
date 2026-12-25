import AVFoundation
import MobileVLCKit
import UIKit

// MARK: - Playback Input & Result Contracts

public struct VLCSubtitleTrackInput {
    public let label: String
    public let language: String
    public let url: String
    public let mimeType: String
    public let isDefault: Bool

    public init(
        label: String,
        language: String = "",
        url: String,
        mimeType: String = "",
        isDefault: Bool = false
    ) {
        self.label = label
        self.language = language
        self.url = url
        self.mimeType = mimeType
        self.isDefault = isDefault
    }
}

public struct VLCPlayerPlaybackConfig {
    public let url: URL
    public let title: String
    public let subtitle: String
    public let resumeMs: Int64
    public let authToken: String
    public let userAgent: String
    public let subtitles: [VLCSubtitleTrackInput]
    public let hasPrev: Bool
    public let hasNext: Bool

    public init(
        url: URL,
        title: String,
        subtitle: String = "",
        resumeMs: Int64 = 0,
        authToken: String = "",
        userAgent: String = "",
        subtitles: [VLCSubtitleTrackInput] = [],
        hasPrev: Bool = false,
        hasNext: Bool = false
    ) {
        self.url = url
        self.title = title
        self.subtitle = subtitle
        self.resumeMs = max(0, resumeMs)
        self.authToken = authToken
        self.userAgent = userAgent
        self.subtitles = subtitles
        self.hasPrev = hasPrev
        self.hasNext = hasNext
    }
}

public struct VLCPlayerPlaybackResult {
    public let completed: Bool
    public let positionMs: Int64
    public let durationMs: Int64
    public let action: String
    public let error: String?

    public init(
        completed: Bool,
        positionMs: Int64,
        durationMs: Int64,
        action: String,
        error: String? = nil
    ) {
        self.completed = completed
        self.positionMs = max(0, positionMs)
        self.durationMs = max(0, durationMs)
        self.action = action
        self.error = error
    }
}

// MARK: - Native Full-Format MobileVLCKit Cinema Player

public final class VLCPlayerViewController: UIViewController, VLCMediaPlayerDelegate {

    // MARK: - Theme Palette (Obsidian #050608 + Champagne Gold #E5B869)

    private enum Theme {
        static let obsidianBg = UIColor(red: 5.0 / 255.0, green: 6.0 / 255.0, blue: 8.0 / 255.0, alpha: 1.0)
        static let obsidianCard = UIColor(red: 17.0 / 255.0, green: 20.0 / 255.0, blue: 27.0 / 255.0, alpha: 0.94)
        static let champagneGold = UIColor(red: 229.0 / 255.0, green: 184.0 / 255.0, blue: 105.0 / 255.0, alpha: 1.0)
        static let champagneSoft = UIColor(red: 243.0 / 255.0, green: 211.0 / 255.0, blue: 150.0 / 255.0, alpha: 1.0)
        static let textPrimary = UIColor(red: 238.0 / 255.0, green: 240.0 / 255.0, blue: 245.0 / 255.0, alpha: 1.0)
        static let textSecondary = UIColor(red: 155.0 / 255.0, green: 163.0 / 255.0, blue: 180.0 / 255.0, alpha: 1.0)
        static let pillBg = UIColor(white: 1.0, alpha: 0.12)
        static let pillBorder = UIColor(white: 1.0, alpha: 0.18)
    }

    private static let defaultUserAgent = "CloudAutoStrm/0.2.0 (iOS; VLCKit)"
    private static let speedSteps: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private static let osdAutoHideDelay: TimeInterval = 3.5

    // MARK: - State

    private let config: VLCPlayerPlaybackConfig
    private let onFinish: (VLCPlayerPlaybackResult) -> Void

    private let mediaPlayer = VLCMediaPlayer()

    private var previousIdleTimerDisabled: Bool = false
    private var hasAppliedResumeSeek: Bool = false
    private var resumeSeekRetryCount: Int = 0
    private var hasAttachedExternalSubtitles: Bool = false
    private var isScrubbing: Bool = false
    private var isControlsVisible: Bool = true
    private var hasFinished: Bool = false
    private var speedIndex: Int = 1 // 1.0x

    private var lastKnownPositionMs: Int64 = 0
    private var lastKnownDurationMs: Int64 = 0

    private var autoHideWorkItem: DispatchWorkItem?
    private var hudHideWorkItem: DispatchWorkItem?

    // MARK: - UI Elements

    private let videoView = UIView()
    private let controlsOverlay = UIView()

    private let topBarContainer = UIView()
    private let topGradientLayer = CAGradientLayer()
    private let backButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let lineBadgeLabel = UILabel()
    private let engineBadgeLabel = UILabel()
    private let prevEpisodeButton = UIButton(type: .system)
    private let nextEpisodeButton = UIButton(type: .system)
    private let switchLineButton = UIButton(type: .system)

    private let bottomBarContainer = UIView()
    private let bottomGradientLayer = CAGradientLayer()
    private let currentTimeLabel = UILabel()
    private let totalTimeLabel = UILabel()
    private let progressSlider = UISlider()
    private let seekBackwardButton = UIButton(type: .system)
    private let playPauseButton = UIButton(type: .system)
    private let seekForwardButton = UIButton(type: .system)
    private let audioTrackButton = UIButton(type: .system)
    private let subtitleTrackButton = UIButton(type: .system)
    private let speedButton = UIButton(type: .system)

    private let loadingStack = UIStackView()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let loadingLabel = UILabel()

    private let centerHudLabel = UILabel()

    private let errorOverlayView = UIView()
    private let errorCardView = UIView()
    private let errorTitleLabel = UILabel()
    private let errorDetailLabel = UILabel()
    private let errorRetryButton = UIButton(type: .system)
    private let errorSwitchLineButton = UIButton(type: .system)
    private let errorCloseButton = UIButton(type: .system)

    // MARK: - Lifecycle

    public init(config: VLCPlayerPlaybackConfig, onFinish: @escaping (VLCPlayerPlaybackResult) -> Void) {
        self.config = config
        self.onFinish = onFinish
        self.lastKnownPositionMs = config.resumeMs
        super.init(nibName: nil, bundle: nil)
        self.modalPresentationStyle = .fullScreen
        self.modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        autoHideWorkItem?.cancel()
        hudHideWorkItem?.cancel()
        mediaPlayer.delegate = nil
        if mediaPlayer.isPlaying {
            mediaPlayer.stop()
        }
        mediaPlayer.drawable = nil
    }

    public override var prefersStatusBarHidden: Bool { true }
    public override var prefersHomeIndicatorAutoHidden: Bool { true }
    public override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.bottom] }
    public override var shouldAutorotate: Bool { true }
    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.obsidianBg

        configureAudioSession()
        setupHierarchy()
        setupConstraints()
        setupGestures()
        bindActions()
        startPlayback(fromMs: config.resumeMs)
        scheduleAutoHide()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsStatusBarAppearanceUpdate()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        topGradientLayer.frame = topBarContainer.bounds
        bottomGradientLayer.frame = bottomBarContainer.bounds
    }

    // MARK: - Audio Session & Playback Engine

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // Non-fatal; playback continues with default audio route
        }
    }

    private func startPlayback(fromMs: Int64) {
        hideErrorOverlay()
        setLoadingVisible(true, text: "正在加载原画视频流…")

        lastKnownPositionMs = max(0, fromMs)
        hasAppliedResumeSeek = (lastKnownPositionMs <= 1_000)
        resumeSeekRetryCount = 0
        hasAttachedExternalSubtitles = false

        mediaPlayer.delegate = self
        mediaPlayer.drawable = videoView

        let media = VLCMedia(url: config.url)
        let ua = config.userAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveUA = ua.isEmpty ? Self.defaultUserAgent : ua

        media.addOption(":network-caching=2000")
        media.addOption(":http-reconnect=true")
        media.addOption(":http-user-agent=\(effectiveUA)")
        media.addOption(":avcodec-hw=any")
        media.addOption(":videotoolbox")
        media.addOption(":audio-time-stretch")

        mediaPlayer.media = media
        mediaPlayer.rate = Self.speedSteps[speedIndex]
        mediaPlayer.play()
        updatePlayPauseButton(isPlaying: true)
    }

    private func attachExternalSubtitlesOnce() {
        guard !hasAttachedExternalSubtitles else { return }
        hasAttachedExternalSubtitles = true
        guard !config.subtitles.isEmpty else { return }

        var enforcedOne = false
        for track in config.subtitles.prefix(12) {
            let raw = track.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = raw.lowercased()
            guard (lower.hasPrefix("http://") || lower.hasPrefix("https://")),
                  let subURL = URL(string: raw) else {
                continue
            }
            let shouldEnforce = track.isDefault && !enforcedOne
            if shouldEnforce {
                enforcedOne = true
            }
            _ = mediaPlayer.addPlaybackSlave(subURL, type: .subtitle, enforce: shouldEnforce)
        }
    }

    private func applyResumeSeekIfNeeded() {
        guard !hasAppliedResumeSeek, lastKnownPositionMs > 1_000 else { return }
        let targetMs = lastKnownPositionMs
        if mediaPlayer.isSeekable || resumeSeekRetryCount >= 3 {
            hasAppliedResumeSeek = true
            mediaPlayer.time = VLCTime(number: NSNumber(value: targetMs))
            showCenterHud("已续播至 \(formatTime(ms: targetMs))")
        } else {
            resumeSeekRetryCount += 1
        }
    }

    private func snapshotProgress() {
        let timeMs = mediaPlayer.time.value?.int64Value ?? Int64(mediaPlayer.time.intValue)
        if timeMs > 0 {
            lastKnownPositionMs = timeMs
        }
        if let length = mediaPlayer.media?.length {
            let durMs = length.value?.int64Value ?? Int64(length.intValue)
            if durMs > 0 {
                lastKnownDurationMs = durMs
            }
        }
    }

    // MARK: - VLCMediaPlayerDelegate

    @objc public func mediaPlayerStateChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.hasFinished else { return }
            self.snapshotProgress()

            switch self.mediaPlayer.state {
            case .opening:
                self.setLoadingVisible(true, text: "正在连接播放线路…")
            case .buffering:
                if !self.mediaPlayer.isPlaying {
                    self.setLoadingVisible(true, text: "正在缓冲高画质画面…")
                }
            case .playing:
                self.hideErrorOverlay()
                self.setLoadingVisible(false)
                self.updatePlayPauseButton(isPlaying: true)
                self.applyResumeSeekIfNeeded()
                self.attachExternalSubtitlesOnce()
                self.scheduleAutoHide()
            case .paused:
                self.setLoadingVisible(false)
                self.updatePlayPauseButton(isPlaying: false)
                self.cancelAutoHide()
            case .ended:
                self.setLoadingVisible(false)
                if self.lastKnownDurationMs > 0 {
                    self.lastKnownPositionMs = self.lastKnownDurationMs
                }
                self.finish(action: "ended", completed: true, error: nil)
            case .error:
                self.setLoadingVisible(false)
                self.updatePlayPauseButton(isPlaying: false)
                self.showErrorOverlay(
                    detail: "当前观影线路暂时无响应或片源加载受阻，建议重试加载或切换其他线路。"
                )
            case .stopped, .esAdded:
                break
            @unknown default:
                break
            }
        }
    }

    @objc public func mediaPlayerTimeChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.hasFinished else { return }
            self.snapshotProgress()
            self.setLoadingVisible(false)
            self.applyResumeSeekIfNeeded()
            self.attachExternalSubtitlesOnce()

            guard !self.isScrubbing else { return }
            self.refreshTimelineLabels()
        }
    }

    // MARK: - UI Setup

    private func setupHierarchy() {
        videoView.backgroundColor = Theme.obsidianBg
        videoView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoView)

        controlsOverlay.backgroundColor = .clear
        controlsOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controlsOverlay)

        // Top Bar
        topBarContainer.translatesAutoresizingMaskIntoConstraints = false
        topGradientLayer.colors = [
            Theme.obsidianBg.withAlphaComponent(0.88).cgColor,
            Theme.obsidianBg.withAlphaComponent(0.42).cgColor,
            UIColor.clear.cgColor,
        ]
        topGradientLayer.locations = [0.0, 0.65, 1.0]
        topBarContainer.layer.addSublayer(topGradientLayer)
        controlsOverlay.addSubview(topBarContainer)

        configurePillButton(backButton, title: "返回", systemImage: "chevron.left", highlighted: false)

        titleLabel.text = config.title.isEmpty ? "正在播放" : config.title
        titleLabel.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        lineBadgeLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        lineBadgeLabel.textColor = Theme.champagneSoft
        lineBadgeLabel.backgroundColor = Theme.champagneGold.withAlphaComponent(0.18)
        lineBadgeLabel.layer.cornerRadius = 9
        lineBadgeLabel.layer.masksToBounds = true
        lineBadgeLabel.layer.borderWidth = 1
        lineBadgeLabel.layer.borderColor = Theme.champagneGold.withAlphaComponent(0.45).cgColor
        lineBadgeLabel.textAlignment = .center
        lineBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        if !config.subtitle.isEmpty {
            lineBadgeLabel.text = "  \(config.subtitle)  "
            lineBadgeLabel.isHidden = false
        } else {
            lineBadgeLabel.isHidden = true
        }

        engineBadgeLabel.text = "  全格式原生内核  "
        engineBadgeLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        engineBadgeLabel.textColor = Theme.textSecondary
        engineBadgeLabel.backgroundColor = Theme.pillBg
        engineBadgeLabel.layer.cornerRadius = 9
        engineBadgeLabel.layer.masksToBounds = true
        engineBadgeLabel.textAlignment = .center
        engineBadgeLabel.translatesAutoresizingMaskIntoConstraints = false

        configurePillButton(prevEpisodeButton, title: "上一集", systemImage: "backward.end.fill", highlighted: false)
        configurePillButton(nextEpisodeButton, title: "下一集", systemImage: "forward.end.fill", highlighted: false)
        configurePillButton(switchLineButton, title: "换线", systemImage: "antenna.radiowaves.left.and.right", highlighted: true)
        prevEpisodeButton.isHidden = !config.hasPrev
        nextEpisodeButton.isHidden = !config.hasNext

        // Bottom Bar
        bottomBarContainer.translatesAutoresizingMaskIntoConstraints = false
        bottomGradientLayer.colors = [
            UIColor.clear.cgColor,
            Theme.obsidianBg.withAlphaComponent(0.55).cgColor,
            Theme.obsidianBg.withAlphaComponent(0.92).cgColor,
        ]
        bottomGradientLayer.locations = [0.0, 0.35, 1.0]
        bottomBarContainer.layer.addSublayer(bottomGradientLayer)
        controlsOverlay.addSubview(bottomBarContainer)

        currentTimeLabel.text = formatTime(ms: config.resumeMs)
        currentTimeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        currentTimeLabel.textColor = Theme.textPrimary
        currentTimeLabel.translatesAutoresizingMaskIntoConstraints = false

        totalTimeLabel.text = "00:00"
        totalTimeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        totalTimeLabel.textColor = Theme.textSecondary
        totalTimeLabel.textAlignment = .right
        totalTimeLabel.translatesAutoresizingMaskIntoConstraints = false

        progressSlider.minimumValue = 0
        progressSlider.maximumValue = 1
        progressSlider.value = 0
        progressSlider.minimumTrackTintColor = Theme.champagneGold
        progressSlider.maximumTrackTintColor = UIColor(white: 1.0, alpha: 0.25)
        progressSlider.thumbTintColor = Theme.champagneGold
        progressSlider.translatesAutoresizingMaskIntoConstraints = false

        configureIconCircleButton(seekBackwardButton, systemImage: "gobackward.10", primary: false, size: 42)
        configureIconCircleButton(playPauseButton, systemImage: "pause.fill", primary: true, size: 50)
        configureIconCircleButton(seekForwardButton, systemImage: "goforward.10", primary: false, size: 42)

        configurePillButton(audioTrackButton, title: "音轨", systemImage: "waveform", highlighted: false)
        configurePillButton(subtitleTrackButton, title: "字幕", systemImage: "captions.bubble", highlighted: false)
        configurePillButton(speedButton, title: "1.0x", systemImage: nil, highlighted: false)

        // Loading indicator
        loadingIndicator.color = Theme.champagneGold
        loadingIndicator.hidesWhenStopped = true

        loadingLabel.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        loadingLabel.textColor = Theme.textPrimary
        loadingLabel.textAlignment = .center

        loadingStack.axis = .vertical
        loadingStack.alignment = .center
        loadingStack.spacing = 10
        loadingStack.isUserInteractionEnabled = false
        loadingStack.translatesAutoresizingMaskIntoConstraints = false
        loadingStack.addArrangedSubview(loadingIndicator)
        loadingStack.addArrangedSubview(loadingLabel)
        view.addSubview(loadingStack)

        // Center transient HUD
        centerHudLabel.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        centerHudLabel.textColor = Theme.obsidianBg
        centerHudLabel.backgroundColor = Theme.champagneGold.withAlphaComponent(0.95)
        centerHudLabel.textAlignment = .center
        centerHudLabel.layer.cornerRadius = 18
        centerHudLabel.layer.masksToBounds = true
        centerHudLabel.alpha = 0
        centerHudLabel.isUserInteractionEnabled = false
        centerHudLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(centerHudLabel)

        // Error overlay card
        setupErrorOverlay()
    }

    private func setupErrorOverlay() {
        errorOverlayView.backgroundColor = Theme.obsidianBg.withAlphaComponent(0.86)
        errorOverlayView.isHidden = true
        errorOverlayView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorOverlayView)

        errorCardView.backgroundColor = Theme.obsidianCard
        errorCardView.layer.cornerRadius = 24
        errorCardView.layer.borderWidth = 1.2
        errorCardView.layer.borderColor = Theme.champagneGold.withAlphaComponent(0.45).cgColor
        errorCardView.translatesAutoresizingMaskIntoConstraints = false
        errorOverlayView.addSubview(errorCardView)

        errorTitleLabel.text = "视频暂时无法播放"
        errorTitleLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
        errorTitleLabel.textColor = Theme.textPrimary
        errorTitleLabel.textAlignment = .center

        errorDetailLabel.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        errorDetailLabel.textColor = Theme.textSecondary
        errorDetailLabel.textAlignment = .center
        errorDetailLabel.numberOfLines = 0

        configureModalActionButton(errorRetryButton, title: "重新加载", primary: true)
        configureModalActionButton(errorSwitchLineButton, title: "切换线路", primary: false)
        configureModalActionButton(errorCloseButton, title: "返回影库", primary: false)

        let buttonRow = UIStackView(arrangedSubviews: [errorRetryButton, errorSwitchLineButton, errorCloseButton])
        buttonRow.axis = .horizontal
        buttonRow.spacing = 10
        buttonRow.distribution = .fillEqually

        let cardStack = UIStackView(arrangedSubviews: [errorTitleLabel, errorDetailLabel, buttonRow])
        cardStack.axis = .vertical
        cardStack.spacing = 16
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        errorCardView.addSubview(cardStack)

        NSLayoutConstraint.activate([
            errorOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
            errorOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            errorOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            errorOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            errorCardView.centerXAnchor.constraint(equalTo: errorOverlayView.centerXAnchor),
            errorCardView.centerYAnchor.constraint(equalTo: errorOverlayView.centerYAnchor),
            errorCardView.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            errorCardView.leadingAnchor.constraint(greaterThanOrEqualTo: errorOverlayView.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            errorCardView.trailingAnchor.constraint(lessThanOrEqualTo: errorOverlayView.safeAreaLayoutGuide.trailingAnchor, constant: -24),

            cardStack.topAnchor.constraint(equalTo: errorCardView.topAnchor, constant: 24),
            cardStack.bottomAnchor.constraint(equalTo: errorCardView.bottomAnchor, constant: -24),
            cardStack.leadingAnchor.constraint(equalTo: errorCardView.leadingAnchor, constant: 20),
            cardStack.trailingAnchor.constraint(equalTo: errorCardView.trailingAnchor, constant: -20),
        ])
    }

    private func setupConstraints() {
        // Top Bar Layout
        let badgeRow = UIStackView(arrangedSubviews: [lineBadgeLabel, engineBadgeLabel])
        badgeRow.axis = .horizontal
        badgeRow.spacing = 6
        badgeRow.alignment = .center

        let titleStack = UIStackView(arrangedSubviews: [titleLabel, badgeRow])
        titleStack.axis = .vertical
        titleStack.spacing = 4
        titleStack.alignment = .leading
        titleStack.translatesAutoresizingMaskIntoConstraints = false

        let topRightStack = UIStackView(arrangedSubviews: [prevEpisodeButton, nextEpisodeButton, switchLineButton])
        topRightStack.axis = .horizontal
        topRightStack.spacing = 8
        topRightStack.alignment = .center
        topRightStack.translatesAutoresizingMaskIntoConstraints = false

        let topContentStack = UIStackView(arrangedSubviews: [backButton, titleStack, topRightStack])
        topContentStack.axis = .horizontal
        topContentStack.spacing = 12
        topContentStack.alignment = .center
        topContentStack.translatesAutoresizingMaskIntoConstraints = false
        topBarContainer.addSubview(topContentStack)

        backButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        backButton.setContentHuggingPriority(.required, for: .horizontal)
        topRightStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        topRightStack.setContentHuggingPriority(.required, for: .horizontal)
        titleStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Bottom Bar Layout
        let timelineStack = UIStackView(arrangedSubviews: [currentTimeLabel, progressSlider, totalTimeLabel])
        timelineStack.axis = .horizontal
        timelineStack.spacing = 10
        timelineStack.alignment = .center

        let transportStack = UIStackView(arrangedSubviews: [seekBackwardButton, playPauseButton, seekForwardButton])
        transportStack.axis = .horizontal
        transportStack.spacing = 14
        transportStack.alignment = .center

        let toolsStack = UIStackView(arrangedSubviews: [audioTrackButton, subtitleTrackButton, speedButton])
        toolsStack.axis = .horizontal
        toolsStack.spacing = 8
        toolsStack.alignment = .center

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let controlsRow = UIStackView(arrangedSubviews: [transportStack, spacer, toolsStack])
        controlsRow.axis = .horizontal
        controlsRow.spacing = 10
        controlsRow.alignment = .center

        let bottomStack = UIStackView(arrangedSubviews: [timelineStack, controlsRow])
        bottomStack.axis = .vertical
        bottomStack.spacing = 12
        bottomStack.translatesAutoresizingMaskIntoConstraints = false
        bottomBarContainer.addSubview(bottomStack)

        NSLayoutConstraint.activate([
            videoView.topAnchor.constraint(equalTo: view.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            videoView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            controlsOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            controlsOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            controlsOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controlsOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            topBarContainer.topAnchor.constraint(equalTo: controlsOverlay.topAnchor),
            topBarContainer.leadingAnchor.constraint(equalTo: controlsOverlay.leadingAnchor),
            topBarContainer.trailingAnchor.constraint(equalTo: controlsOverlay.trailingAnchor),

            topContentStack.topAnchor.constraint(equalTo: topBarContainer.safeAreaLayoutGuide.topAnchor, constant: 10),
            topContentStack.leadingAnchor.constraint(equalTo: topBarContainer.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            topContentStack.trailingAnchor.constraint(equalTo: topBarContainer.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            topContentStack.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor, constant: -16),

            lineBadgeLabel.heightAnchor.constraint(equalToConstant: 20),
            engineBadgeLabel.heightAnchor.constraint(equalToConstant: 20),

            bottomBarContainer.bottomAnchor.constraint(equalTo: controlsOverlay.bottomAnchor),
            bottomBarContainer.leadingAnchor.constraint(equalTo: controlsOverlay.leadingAnchor),
            bottomBarContainer.trailingAnchor.constraint(equalTo: controlsOverlay.trailingAnchor),

            bottomStack.topAnchor.constraint(equalTo: bottomBarContainer.topAnchor, constant: 18),
            bottomStack.leadingAnchor.constraint(equalTo: bottomBarContainer.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            bottomStack.trailingAnchor.constraint(equalTo: bottomBarContainer.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            bottomStack.bottomAnchor.constraint(equalTo: bottomBarContainer.safeAreaLayoutGuide.bottomAnchor, constant: -12),

            currentTimeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            totalTimeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),

            loadingStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            centerHudLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerHudLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -44),
            centerHudLabel.heightAnchor.constraint(equalToConstant: 36),
            centerHudLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
    }

    private func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleCanvasTap(_:)))
        tap.cancelsTouchesInView = false
        videoView.addGestureRecognizer(tap)

        let overlayTap = UITapGestureRecognizer(target: self, action: #selector(handleOverlayTap(_:)))
        overlayTap.cancelsTouchesInView = false
        controlsOverlay.addGestureRecognizer(overlayTap)
    }

    private func bindActions() {
        backButton.addTarget(self, action: #selector(handleBackTapped), for: .touchUpInside)
        prevEpisodeButton.addTarget(self, action: #selector(handlePrevEpisodeTapped), for: .touchUpInside)
        nextEpisodeButton.addTarget(self, action: #selector(handleNextEpisodeTapped), for: .touchUpInside)
        switchLineButton.addTarget(self, action: #selector(handleSwitchLineTapped), for: .touchUpInside)

        seekBackwardButton.addTarget(self, action: #selector(handleSeekBackwardTapped), for: .touchUpInside)
        playPauseButton.addTarget(self, action: #selector(handlePlayPauseTapped), for: .touchUpInside)
        seekForwardButton.addTarget(self, action: #selector(handleSeekForwardTapped), for: .touchUpInside)

        audioTrackButton.addTarget(self, action: #selector(handleAudioTrackTapped(_:)), for: .touchUpInside)
        subtitleTrackButton.addTarget(self, action: #selector(handleSubtitleTrackTapped(_:)), for: .touchUpInside)
        speedButton.addTarget(self, action: #selector(handleSpeedCycleTapped), for: .touchUpInside)

        progressSlider.addTarget(self, action: #selector(handleSliderTouchDown), for: .touchDown)
        progressSlider.addTarget(self, action: #selector(handleSliderValueChanged), for: .valueChanged)
        progressSlider.addTarget(self, action: #selector(handleSliderTouchEnd), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        errorRetryButton.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        errorSwitchLineButton.addTarget(self, action: #selector(handleSwitchLineTapped), for: .touchUpInside)
        errorCloseButton.addTarget(self, action: #selector(handleBackTapped), for: .touchUpInside)
    }

    // MARK: - Button Styling Helpers

    private func configurePillButton(_ button: UIButton, title: String, systemImage: String?, highlighted: Bool) {
        button.setTitle(systemImage != nil ? " \(title)" : title, for: .normal)
        if let systemImage {
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            button.setImage(UIImage(systemName: systemImage, withConfiguration: symbolConfig), for: .normal)
        }
        button.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        button.tintColor = highlighted ? Theme.obsidianBg : Theme.textPrimary
        button.setTitleColor(highlighted ? Theme.obsidianBg : Theme.textPrimary, for: .normal)
        button.backgroundColor = highlighted ? Theme.champagneGold : Theme.pillBg
        button.layer.cornerRadius = 16
        button.layer.borderWidth = 1
        button.layer.borderColor = (highlighted ? Theme.champagneSoft : Theme.pillBorder).cgColor
        button.contentEdgeInsets = UIEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func configureIconCircleButton(_ button: UIButton, systemImage: String, primary: Bool, size: CGFloat) {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: primary ? 20 : 18, weight: .bold)
        button.setImage(UIImage(systemName: systemImage, withConfiguration: symbolConfig), for: .normal)
        button.tintColor = primary ? Theme.obsidianBg : Theme.textPrimary
        button.backgroundColor = primary ? Theme.champagneGold : Theme.pillBg
        button.layer.cornerRadius = size / 2.0
        button.layer.borderWidth = primary ? 0 : 1
        button.layer.borderColor = Theme.pillBorder.cgColor
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: size),
            button.heightAnchor.constraint(equalToConstant: size),
        ])
    }

    private func configureModalActionButton(_ button: UIButton, title: String, primary: Bool) {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        button.setTitleColor(primary ? Theme.obsidianBg : Theme.textPrimary, for: .normal)
        button.backgroundColor = primary ? Theme.champagneGold : Theme.pillBg
        button.layer.cornerRadius = 14
        button.layer.borderWidth = primary ? 0 : 1
        button.layer.borderColor = Theme.pillBorder.cgColor
        button.contentEdgeInsets = UIEdgeInsets(top: 11, left: 12, bottom: 11, right: 12)
    }

    // MARK: - Actions & Gestures

    @objc private func handleCanvasTap(_ gesture: UITapGestureRecognizer) {
        toggleControlsVisibility()
    }

    @objc private func handleOverlayTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: controlsOverlay)
        if topBarContainer.frame.contains(point) || bottomBarContainer.frame.contains(point) {
            scheduleAutoHide()
            return
        }
        toggleControlsVisibility()
    }

    @objc private func handleBackTapped() {
        finish(action: "close", completed: false, error: nil)
    }

    @objc private func handlePrevEpisodeTapped() {
        finish(action: "prev", completed: false, error: nil)
    }

    @objc private func handleNextEpisodeTapped() {
        finish(action: "next", completed: false, error: nil)
    }

    @objc private func handleSwitchLineTapped() {
        finish(action: "switch_line", completed: false, error: nil)
    }

    @objc private func handleRetryTapped() {
        startPlayback(fromMs: lastKnownPositionMs)
        scheduleAutoHide()
    }

    @objc private func handlePlayPauseTapped() {
        if mediaPlayer.isPlaying {
            mediaPlayer.pause()
            updatePlayPauseButton(isPlaying: false)
            cancelAutoHide()
        } else {
            mediaPlayer.play()
            mediaPlayer.rate = Self.speedSteps[speedIndex]
            updatePlayPauseButton(isPlaying: true)
            scheduleAutoHide()
        }
    }

    @objc private func handleSeekBackwardTapped() {
        mediaPlayer.jumpBackward(10)
        showCenterHud("快退 10 秒")
        scheduleAutoHide()
    }

    @objc private func handleSeekForwardTapped() {
        mediaPlayer.jumpForward(10)
        showCenterHud("快进 10 秒")
        scheduleAutoHide()
    }

    @objc private func handleSpeedCycleTapped() {
        speedIndex = (speedIndex + 1) % Self.speedSteps.count
        let nextRate = Self.speedSteps[speedIndex]
        mediaPlayer.rate = nextRate
        let label = formatSpeedLabel(nextRate)
        speedButton.setTitle(label, for: .normal)
        showCenterHud("播放倍速：\(label)")
        scheduleAutoHide()
    }

    @objc private func handleSliderTouchDown() {
        isScrubbing = true
        cancelAutoHide()
    }

    @objc private func handleSliderValueChanged() {
        guard lastKnownDurationMs > 0 else { return }
        let previewMs = Int64(Double(progressSlider.value) * Double(lastKnownDurationMs))
        currentTimeLabel.text = formatTime(ms: previewMs)
    }

    @objc private func handleSliderTouchEnd() {
        defer {
            isScrubbing = false
            scheduleAutoHide()
        }
        let ratio = min(1.0, max(0.0, progressSlider.value))
        if lastKnownDurationMs > 0 {
            let targetMs = Int64(Double(ratio) * Double(lastKnownDurationMs))
            lastKnownPositionMs = targetMs
            mediaPlayer.time = VLCTime(number: NSNumber(value: targetMs))
            currentTimeLabel.text = formatTime(ms: targetMs)
            showCenterHud("跳转至 \(formatTime(ms: targetMs))")
        } else {
            mediaPlayer.position = ratio
        }
    }

    // MARK: - Audio Track Picker (iPhone + iPad Safe)

    @objc private func handleAudioTrackTapped(_ sender: UIButton) {
        cancelAutoHide()

        let names = mediaPlayer.audioTrackNames.compactMap { $0 as? String }
        let indexes = mediaPlayer.audioTrackIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
        let currentIdx = mediaPlayer.currentAudioTrackIndex
        let count = min(names.count, indexes.count)

        let sheet = UIAlertController(
            title: "选择音轨",
            message: count > 0 ? "支持直接切换影片内嵌多语种与全景声音轨" : "当前影片仅包含默认音轨",
            preferredStyle: .actionSheet
        )

        for i in 0..<count {
            let idx = indexes[i]
            let rawName = names[i].trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName: String
            if idx == -1 || rawName.caseInsensitiveCompare("Disable") == .orderedSame {
                displayName = "静音（关闭音轨）"
            } else {
                displayName = rawName.isEmpty ? "音轨 #\(i + 1)" : rawName
            }
            let prefix = (idx == currentIdx) ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: "\(prefix)\(displayName)", style: .default) { [weak self] _ in
                guard let self else { return }
                self.mediaPlayer.currentAudioTrackIndex = idx
                self.showCenterHud("已切换：\(displayName)")
                self.scheduleAutoHide()
            })
        }

        sheet.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
            self?.scheduleAutoHide()
        })

        configurePopoverIfNeeded(sheet, sourceView: sender)
        present(sheet, animated: true)
    }

    // MARK: - Subtitle Track & Delay Picker (iPhone + iPad Safe)

    @objc private func handleSubtitleTrackTapped(_ sender: UIButton) {
        cancelAutoHide()

        let names = mediaPlayer.videoSubTitlesNames.compactMap { $0 as? String }
        let indexes = mediaPlayer.videoSubTitlesIndexes.compactMap { ($0 as? NSNumber)?.int32Value }
        let currentIdx = mediaPlayer.currentVideoSubTitleIndex
        let delaySec = Double(mediaPlayer.currentVideoSubTitleDelay) / 1_000_000.0
        let delaySummary: String
        if abs(delaySec) < 0.01 {
            delaySummary = "当前字幕时间同步：正常（0 秒）"
        } else {
            let sign = delaySec > 0 ? "+" : ""
            delaySummary = String(format: "当前字幕时间同步：%@%.1f 秒", sign, delaySec)
        }

        let sheet = UIAlertController(
            title: "字幕与时间微调",
            message: delaySummary,
            preferredStyle: .actionSheet
        )

        // Turn off subtitles
        let offPrefix = (currentIdx == -1) ? "✓ " : ""
        sheet.addAction(UIAlertAction(title: "\(offPrefix)关闭字幕", style: .default) { [weak self] _ in
            guard let self else { return }
            self.mediaPlayer.currentVideoSubTitleIndex = -1
            self.showCenterHud("已关闭字幕")
            self.scheduleAutoHide()
        })

        let count = min(names.count, indexes.count)
        for i in 0..<count {
            let idx = indexes[i]
            let rawName = names[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if idx == -1 || rawName.caseInsensitiveCompare("Disable") == .orderedSame {
                continue
            }
            let displayName = rawName.isEmpty ? "字幕 #\(i + 1)" : rawName
            let prefix = (idx == currentIdx) ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: "\(prefix)\(displayName)", style: .default) { [weak self] _ in
                guard let self else { return }
                self.mediaPlayer.currentVideoSubTitleIndex = idx
                self.showCenterHud("已切换字幕：\(displayName)")
                self.scheduleAutoHide()
            })
        }

        // Subtitle timing offset controls (±0.5s = ±500,000 microseconds)
        sheet.addAction(UIAlertAction(title: "字幕提前 0.5 秒（-0.5s）", style: .default) { [weak self] _ in
            guard let self else { return }
            self.adjustSubtitleDelay(deltaMicroseconds: -500_000)
        })
        sheet.addAction(UIAlertAction(title: "字幕延后 0.5 秒（+0.5s）", style: .default) { [weak self] _ in
            guard let self else { return }
            self.adjustSubtitleDelay(deltaMicroseconds: 500_000)
        })
        if abs(delaySec) >= 0.01 {
            sheet.addAction(UIAlertAction(title: "重置字幕时间同步", style: .default) { [weak self] _ in
                guard let self else { return }
                self.mediaPlayer.currentVideoSubTitleDelay = 0
                self.showCenterHud("字幕时间已重置同步")
                self.scheduleAutoHide()
            })
        }

        sheet.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
            self?.scheduleAutoHide()
        })

        configurePopoverIfNeeded(sheet, sourceView: sender)
        present(sheet, animated: true)
    }

    private func adjustSubtitleDelay(deltaMicroseconds: Int) {
        let updated = mediaPlayer.currentVideoSubTitleDelay + deltaMicroseconds
        mediaPlayer.currentVideoSubTitleDelay = updated
        let sec = Double(updated) / 1_000_000.0
        let sign = sec > 0 ? "+" : ""
        showCenterHud(String(format: "字幕时间：%@%.1f 秒", sign, sec))
        scheduleAutoHide()
    }

    private func configurePopoverIfNeeded(_ controller: UIAlertController, sourceView: UIView) {
        if let popover = controller.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = sourceView.bounds
            popover.permittedArrowDirections = [.down, .up]
        }
    }

    // MARK: - OSD & HUD Presentation

    private func toggleControlsVisibility() {
        setControlsVisible(!isControlsVisible, animated: true)
        if isControlsVisible {
            scheduleAutoHide()
        } else {
            cancelAutoHide()
        }
    }

    private func setControlsVisible(_ visible: Bool, animated: Bool) {
        isControlsVisible = visible
        let apply = {
            self.controlsOverlay.alpha = visible ? 1.0 : 0.0
        }
        if animated {
            UIView.animate(withDuration: 0.22, animations: apply)
        } else {
            apply()
        }
    }

    private func scheduleAutoHide() {
        cancelAutoHide()
        guard mediaPlayer.isPlaying, !isScrubbing, errorOverlayView.isHidden else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.mediaPlayer.isPlaying, !self.isScrubbing else { return }
            self.setControlsVisible(false, animated: true)
        }
        autoHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.osdAutoHideDelay, execute: work)
    }

    private func cancelAutoHide() {
        autoHideWorkItem?.cancel()
        autoHideWorkItem = nil
    }

    private func setLoadingVisible(_ visible: Bool, text: String = "") {
        if visible {
            loadingLabel.text = text
            loadingStack.isHidden = false
            loadingIndicator.startAnimating()
        } else {
            loadingIndicator.stopAnimating()
            loadingStack.isHidden = true
        }
    }

    private func showCenterHud(_ text: String) {
        hudHideWorkItem?.cancel()
        centerHudLabel.text = "   \(text)   "
        UIView.animate(withDuration: 0.16) {
            self.centerHudLabel.alpha = 1.0
        }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.22) {
                self?.centerHudLabel.alpha = 0.0
            }
        }
        hudHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private func showErrorOverlay(detail: String) {
        cancelAutoHide()
        setControlsVisible(true, animated: false)
        errorDetailLabel.text = detail
        errorOverlayView.isHidden = false
    }

    private func hideErrorOverlay() {
        errorOverlayView.isHidden = true
    }

    private func updatePlayPauseButton(isPlaying: Bool) {
        let symbol = isPlaying ? "pause.fill" : "play.fill"
        let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .bold)
        playPauseButton.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
    }

    private func refreshTimelineLabels() {
        currentTimeLabel.text = formatTime(ms: lastKnownPositionMs)
        if lastKnownDurationMs > 0 {
            totalTimeLabel.text = formatTime(ms: lastKnownDurationMs)
            let progress = Float(Double(lastKnownPositionMs) / Double(lastKnownDurationMs))
            progressSlider.value = min(1.0, max(0.0, progress))
        } else {
            progressSlider.value = min(1.0, max(0.0, mediaPlayer.position))
        }
    }

    // MARK: - Formatting

    private func formatTime(ms: Int64) -> String {
        let totalSec = max(0, Int(ms / 1_000))
        let hours = totalSec / 3_600
        let mins = (totalSec % 3_600) / 60
        let secs = totalSec % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    private func formatSpeedLabel(_ rate: Float) -> String {
        if abs(rate - 1.0) < 0.01 { return "1.0x" }
        return String(format: "%.2gx", rate)
    }

    // MARK: - Finish & Cleanup

    private func finish(action: String, completed: Bool, error: String?) {
        guard !hasFinished else { return }
        hasFinished = true

        snapshotProgress()
        cancelAutoHide()
        hudHideWorkItem?.cancel()
        hudHideWorkItem = nil

        mediaPlayer.delegate = nil
        mediaPlayer.stop()
        mediaPlayer.drawable = nil

        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled

        let result = VLCPlayerPlaybackResult(
            completed: completed,
            positionMs: lastKnownPositionMs,
            durationMs: lastKnownDurationMs,
            action: action,
            error: error
        )

        if presentingViewController != nil {
            dismiss(animated: true) { [onFinish] in
                onFinish(result)
            }
        } else {
            onFinish(result)
        }
    }
}
