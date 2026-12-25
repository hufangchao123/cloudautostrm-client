import Foundation
import SwiftUI

private struct PersistedTVState: Codable {
    var profiles: [ServerProfile]
    var activeProfileId: String
    var preferredPlayMode: PlaybackTransportMode
}

@MainActor
public final class AppStore: ObservableObject {
    private let storageKey = "cas_tvos_app_state_v1"
    public let client: EmbyClient

    @Published public var profiles: [ServerProfile] = []
    @Published public var activeProfileId: String = ""
    @Published public var preferredPlayMode: PlaybackTransportMode = .auto
    @Published public var showLoginScreen: Bool = false

    @Published public var latencies: [String: LineLatency] = [:]
    @Published public var isMeasuringLines: Bool = false
    @Published public var lineRevision: Int = 0

    // Home dashboard state
    @Published public var views: [EmbyItem] = []
    @Published public var resumeItems: [EmbyItem] = []
    @Published public var latestItems: [EmbyItem] = []
    @Published public var topRatedItems: [EmbyItem] = []
    @Published public var libraryShelves: [String: [EmbyItem]] = [:]
    @Published public var isLoadingHome: Bool = false
    @Published public var homeError: String?

    // Playback state
    @Published public var activePlayback: ActivePlaybackSession?
    @Published public var isPreparingPlayback: Bool = false

    // Transient banner message
    @Published public var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    public init(client: EmbyClient = .shared) {
        self.client = client
        loadPersistedState()
    }

    // MARK: - Computed Properties

    public var activeProfile: ServerProfile? {
        guard !profiles.isEmpty else { return nil }
        return profiles.first(where: { $0.id == activeProfileId }) ?? profiles.first
    }

    public var activeLine: EdgeLine? {
        activeProfile?.activeLine
    }

    public var authContext: EmbyAuthContext? {
        guard let profile = activeProfile,
              let line = profile.activeLine,
              !profile.accessToken.isEmpty,
              !profile.userId.isEmpty,
              !line.url.isEmpty else {
            return nil
        }
        return EmbyAuthContext(
            baseUrl: line.url,
            userId: profile.userId,
            accessToken: profile.accessToken
        )
    }

    public var isAuthenticated: Bool {
        authContext != nil && !showLoginScreen
    }

    public var heroItem: EmbyItem? {
        resumeItems.first ?? latestItems.first ?? topRatedItems.first
    }

    // MARK: - Persistence

    private func loadPersistedState() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(PersistedTVState.self, from: data) else {
            return
        }
        self.profiles = saved.profiles
        self.activeProfileId = saved.activeProfileId
        self.preferredPlayMode = saved.preferredPlayMode
    }

    public func persistState() {
        let payload = PersistedTVState(
            profiles: profiles,
            activeProfileId: activeProfileId,
            preferredPlayMode: preferredPlayMode
        )
        if let encoded = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
    }

    // MARK: - Toast Notification

    public func showToast(_ text: String) {
        toastTask?.cancel()
        toastMessage = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Authentication & Profile Management

    public func login(
        profileName: String,
        username: String,
        password: String,
        lines: [EdgeLine],
        selectedLineId: String
    ) async -> String? {
        let targetLine = lines.first(where: { $0.id == selectedLineId }) ?? lines.first
        let cleanUrl = client.normalizeBaseUrl(targetLine?.url ?? "")
        guard !cleanUrl.isEmpty, let targetLine else {
            return "请先填写要登录的观影服务地址"
        }

        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty else {
            return "请输入观影账号名"
        }

        let auth = await client.authenticateByName(baseUrl: cleanUrl, username: trimmedUser, password: password)
        guard auth.ok, let token = auth.accessToken, let userId = auth.userId else {
            return auth.error ?? "登录失败，请检查账号、密码或线路地址"
        }

        let ping = await client.pingLine(baseUrl: cleanUrl)
        var validLines: [EdgeLine] = lines.compactMap { line in
            let url = client.normalizeBaseUrl(line.url)
            guard !url.isEmpty else { return nil }
            let label = line.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return EdgeLine(id: line.id, name: label.isEmpty ? "默认线路" : label, url: url, tag: line.tag)
        }
        if !validLines.contains(where: { $0.id == targetLine.id }) {
            let label = targetLine.name.trimmingCharacters(in: .whitespacesAndNewlines)
            validLines.insert(
                EdgeLine(id: targetLine.id, name: label.isEmpty ? "默认线路" : label, url: cleanUrl, tag: targetLine.tag),
                at: 0
            )
        }

        let trimmedProfile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = !trimmedProfile.isEmpty ? trimmedProfile : (ping.serverName ?? "我的私人影库")

        let profile = ServerProfile(
            name: finalName,
            username: auth.username ?? trimmedUser,
            userId: userId,
            accessToken: token,
            serverId: auth.serverId ?? "",
            serverName: ping.serverName ?? finalName,
            lines: validLines,
            activeLineId: targetLine.id,
            lastLoginAt: Date().timeIntervalSince1970
        )

        profiles.insert(profile, at: 0)
        activeProfileId = profile.id
        showLoginScreen = false
        lineRevision += 1
        persistState()
        showToast("欢迎回来，\(profile.username)")

        await loadHomeDashboard()
        return nil
    }

    public func enterProfile(_ profileId: String) {
        guard let found = profiles.first(where: { $0.id == profileId }) else { return }
        activeProfileId = found.id
        showLoginScreen = false
        lineRevision += 1
        persistState()
        showToast("已进入影库：\(found.name)")
        Task {
            await loadHomeDashboard()
        }
    }

    public func removeProfile(_ profileId: String) {
        profiles.removeAll { $0.id == profileId }
        if activeProfileId == profileId {
            activeProfileId = profiles.first?.id ?? ""
            if activeProfileId.isEmpty {
                showLoginScreen = true
                clearDashboard()
            }
        }
        persistState()
    }

    public func signOutToLogin() {
        activePlayback = nil
        showLoginScreen = true
    }

    public func setPreferredPlayMode(_ mode: PlaybackTransportMode) {
        preferredPlayMode = mode
        persistState()
        showToast("已切换播放偏好：\(mode.title)")
    }

    // MARK: - Multi-Edge Line Switching & Latency Testing

    @discardableResult
    public func switchActiveLine(_ lineId: String, silent: Bool = false) -> Bool {
        guard let idx = profiles.firstIndex(where: { $0.id == activeProfile?.id }),
              let target = profiles[idx].lines.first(where: { $0.id == lineId }) else {
            return false
        }
        if profiles[idx].activeLineId == target.id {
            return true
        }
        profiles[idx].activeLineId = target.id
        lineRevision += 1
        persistState()
        if !silent {
            showToast("已切换到线路：\(target.name)")
        }
        return true
    }

    @discardableResult
    public func addLine(name: String, url: String, tag: String? = nil) -> EdgeLine? {
        guard let idx = profiles.firstIndex(where: { $0.id == activeProfile?.id }) else { return nil }
        let cleanUrl = client.normalizeBaseUrl(url)
        guard !cleanUrl.isEmpty else { return nil }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = EdgeLine(name: cleanName.isEmpty ? "备用线路" : cleanName, url: cleanUrl, tag: tag)
        profiles[idx].lines.append(line)
        persistState()
        showToast("已新增线路：\(line.name)")
        return line
    }

    public func removeLine(_ lineId: String) {
        guard let idx = profiles.firstIndex(where: { $0.id == activeProfile?.id }) else { return }
        guard profiles[idx].lines.count > 1 else {
            showToast("至少需要保留一条可用线路")
            return
        }
        profiles[idx].lines.removeAll { $0.id == lineId }
        if profiles[idx].activeLineId == lineId, let first = profiles[idx].lines.first {
            profiles[idx].activeLineId = first.id
            lineRevision += 1
        }
        persistState()
        showToast("已删除该线路")
    }

    public func measureLineLatency(_ line: EdgeLine) async {
        let res = await client.pingLine(baseUrl: line.url)
        latencies[line.id] = LineLatency(
            lineId: line.id,
            ok: res.ok,
            ms: res.ms,
            checkedAt: Date(),
            serverName: res.serverName,
            error: res.error
        )
    }

    public func measureAllActiveLines() async {
        guard let lines = activeProfile?.lines, !lines.isEmpty else { return }
        isMeasuringLines = true
        defer { isMeasuringLines = false }

        let clientRef = client
        let results: [LineLatency] = await withTaskGroup(of: LineLatency.self) { group in
            for line in lines {
                group.addTask {
                    let res = await clientRef.pingLine(baseUrl: line.url)
                    return LineLatency(
                        lineId: line.id,
                        ok: res.ok,
                        ms: res.ms,
                        checkedAt: Date(),
                        serverName: res.serverName,
                        error: res.error
                    )
                }
            }
            var collected: [LineLatency] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        for entry in results {
            latencies[entry.lineId] = entry
        }
    }

    // MARK: - Home Dashboard Loading

    private func clearDashboard() {
        views = []
        resumeItems = []
        latestItems = []
        topRatedItems = []
        libraryShelves = [:]
        homeError = nil
    }

    nonisolated private static func fetchSafe<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async -> Result<T, Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    public func loadHomeDashboard() async {
        guard let ctx = authContext else { return }
        isLoadingHome = true
        homeError = nil
        defer { isLoadingHome = false }

        let clientRef = client
        async let viewsTask = Self.fetchSafe { try await clientRef.fetchUserViews(ctx: ctx) }
        async let resumeTask = Self.fetchSafe { try await clientRef.fetchResumeItems(ctx: ctx, limit: 16) }
        async let latestTask = Self.fetchSafe { try await clientRef.fetchLatestItems(ctx: ctx, limit: 18) }
        async let topRatedTask = Self.fetchSafe { try await clientRef.fetchTopRatedItems(ctx: ctx, limit: 18) }

        let (viewsRes, resumeRes, latestRes, topRes) = await (viewsTask, resumeTask, latestTask, topRatedTask)

        var firstError: Error?
        switch viewsRes {
        case .success(let list): self.views = list
        case .failure(let err): firstError = firstError ?? err
        }
        switch resumeRes {
        case .success(let list): self.resumeItems = list
        case .failure(let err): firstError = firstError ?? err
        }
        switch latestRes {
        case .success(let list): self.latestItems = list
        case .failure(let err): firstError = firstError ?? err
        }
        switch topRes {
        case .success(let list): self.topRatedItems = list
        case .failure(let err): firstError = firstError ?? err
        }

        if views.isEmpty && resumeItems.isEmpty && latestItems.isEmpty && topRatedItems.isEmpty {
            homeError = firstError?.localizedDescription ?? "暂时无法加载影库内容，请检查当前线路是否畅通"
            return
        }

        // Load up to 4 per-library shelves concurrently
        let shelfViews = Array(views.prefix(4))
        var shelves: [String: [EmbyItem]] = [:]
        await withTaskGroup(of: (String, [EmbyItem]).self) { group in
            for view in shelfViews {
                group.addTask {
                    if let items = try? await clientRef.fetchLatestItems(ctx: ctx, parentId: view.id, limit: 14), !items.isEmpty {
                        return (view.id, items)
                    }
                    if let fallback = try? await clientRef.fetchLibraryItems(ctx: ctx, parentId: view.id, limit: 14) {
                        return (view.id, fallback.items)
                    }
                    return (view.id, [])
                }
            }
            for await (viewId, items) in group {
                if !items.isEmpty {
                    shelves[viewId] = items
                }
            }
        }
        self.libraryShelves = shelves
    }

    // MARK: - Playback Launch & Reporting

    public func startPlayback(
        item: EmbyItem,
        episodeQueue: [EmbyItem] = [],
        preferredMediaSourceId: String? = nil,
        audioStreamIndex: Int? = nil
    ) async {
        guard let ctx = authContext else {
            showToast("请先登录影库账号")
            return
        }

        isPreparingPlayback = true
        defer { isPreparingPlayback = false }

        do {
            var playableItem = item
            var queue = episodeQueue

            // If user tapped "Play" directly on a Series card, pick the first unplayed or first episode
            if item.isSeries {
                let seasons = try await client.fetchSeriesSeasons(ctx: ctx, seriesId: item.id)
                let firstSeasonId = seasons.first?.id
                let episodes = try await client.fetchSeasonEpisodes(ctx: ctx, seriesId: item.id, seasonId: firstSeasonId)
                if let targetEp = episodes.first(where: { ($0.userData?.played ?? false) == false }) ?? episodes.first {
                    playableItem = targetEp
                    queue = episodes
                } else {
                    showToast("该剧集暂无可播放的分集")
                    return
                }
            }

            let resolved = try await client.resolvePlayback(
                ctx: ctx,
                item: playableItem,
                preferredMediaSourceId: preferredMediaSourceId,
                audioStreamIndex: audioStreamIndex
            )
            let epIndex = queue.firstIndex(where: { $0.id == playableItem.id })
            let preferHLS = (preferredPlayMode == .compat)

            activePlayback = ActivePlaybackSession(
                resolution: resolved,
                episodeQueue: queue,
                currentEpisodeIndex: epIndex,
                preferHLS: preferHLS
            )
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func resolveRemappedStreamURL(
        for resolution: PlaybackResolution,
        targetLine: EdgeLine,
        preferHLS: Bool
    ) -> URL? {
        guard let profile = activeProfile else { return nil }
        let raw = preferHLS ? resolution.hlsURL.absoluteString : resolution.directURL.absoluteString
        let remapped = client.remapStreamUrlToLine(
            raw,
            targetBaseUrl: targetLine.url,
            accessToken: profile.accessToken,
            userId: profile.userId,
            deviceId: client.getDeviceIdentity().deviceId
        )
        return URL(string: remapped)
    }

    public func remappedExternalSubtitles(
        for resolution: PlaybackResolution,
        targetLine: EdgeLine
    ) -> [ExternalSubtitleTrack] {
        guard let profile = activeProfile else { return resolution.externalSubtitles }
        let deviceId = client.getDeviceIdentity().deviceId
        return resolution.externalSubtitles.compactMap { track in
            let remapped = client.remapStreamUrlToLine(
                track.vttURL.absoluteString,
                targetBaseUrl: targetLine.url,
                accessToken: profile.accessToken,
                userId: profile.userId,
                deviceId: deviceId
            )
            guard let url = URL(string: remapped) else { return nil }
            return ExternalSubtitleTrack(
                streamIndex: track.streamIndex,
                title: track.title,
                language: track.language,
                vttURL: url,
                isExternal: track.isExternal
            )
        }
    }

    public func reportPlaybackProgress(
        resolution: PlaybackResolution,
        positionSeconds: Double,
        isPaused: Bool,
        kind: PlaybackReportKind
    ) {
        guard let ctx = authContext else { return }
        let clientRef = client
        Task.detached(priority: .utility) {
            await clientRef.reportPlayback(
                ctx: ctx,
                kind: kind,
                itemId: resolution.item.id,
                mediaSourceId: resolution.mediaSource.id,
                playSessionId: resolution.playSessionId,
                positionSeconds: positionSeconds,
                isPaused: isPaused
            )
        }
    }

    public func dismissPlayback() {
        activePlayback = nil
        Task {
            await loadHomeDashboard()
        }
    }
}
