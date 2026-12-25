import Foundation

// MARK: - Device Identity

public struct DeviceIdentity: Codable, Hashable, Sendable {
    public let deviceId: String
    public let deviceName: String
    public let fingerprint: String
    public let platform: String

    public init(deviceId: String, deviceName: String, fingerprint: String, platform: String = "tvos") {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.fingerprint = fingerprint
        self.platform = platform
    }
}

// MARK: - Server Profiles & Multi-Edge Lines

public struct EdgeLine: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var url: String
    public var tag: String?

    public init(id: String = UUID().uuidString, name: String, url: String, tag: String? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.tag = tag
    }
}

public struct ServerProfile: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var username: String
    public var userId: String
    public var accessToken: String
    public var serverId: String
    public var serverName: String?
    public var lines: [EdgeLine]
    public var activeLineId: String
    public var lastLoginAt: TimeInterval

    public init(
        id: String = UUID().uuidString,
        name: String,
        username: String,
        userId: String,
        accessToken: String,
        serverId: String,
        serverName: String? = nil,
        lines: [EdgeLine],
        activeLineId: String,
        lastLoginAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.name = name
        self.username = username
        self.userId = userId
        self.accessToken = accessToken
        self.serverId = serverId
        self.serverName = serverName
        self.lines = lines
        self.activeLineId = activeLineId
        self.lastLoginAt = lastLoginAt
    }

    public var activeLine: EdgeLine? {
        lines.first(where: { $0.id == activeLineId }) ?? lines.first
    }
}

public struct LineLatency: Hashable, Sendable {
    public let lineId: String
    public let ok: Bool
    public let ms: Int?
    public let checkedAt: Date
    public let serverName: String?
    public let error: String?

    public var statusSummary: String {
        if ok, let ms {
            return "\(ms) 毫秒"
        }
        if ok {
            return "已连通"
        }
        return error ?? "暂时连不上"
    }
}

public struct EmbyAuthContext: Hashable, Sendable {
    public let baseUrl: String
    public let userId: String
    public let accessToken: String

    public init(baseUrl: String, userId: String, accessToken: String) {
        self.baseUrl = baseUrl
        self.userId = userId
        self.accessToken = accessToken
    }
}

public enum TVPlayerEngineKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case vlcKit
    case avPlayer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .vlcKit: return "全格式原生内核 (VLCKit)"
        case .avPlayer: return "系统精简内核 (AVPlayer)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .vlcKit: return "全格式内核"
        case .avPlayer: return "系统内核"
        }
    }

    public var subtitle: String {
        switch self {
        case .vlcKit: return "直解 4K HDR / MKV / 杜比全景声 / DTS 与特效外挂字幕"
        case .avPlayer: return "苹果系统原生内核，适合标准 MP4 与服务端转码流畅播放"
        }
    }
}

public enum PlaybackTransportMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case direct
    case compat

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return "智能优先原画"
        case .direct: return "强制原画直连"
        case .compat: return "兼容流畅模式"
        }
    }

    public var subtitle: String {
        switch self {
        case .auto: return "优先原画直连，若格式不兼容则自动切到兼容流"
        case .direct: return "始终尝试原画直连播放，画质与音质无损"
        case .compat: return "由影库服务端实时转成高兼容流畅画面"
        }
    }
}

// MARK: - Emby API Models

public struct EmbyUserData: Codable, Hashable, Sendable {
    public let playbackPositionTicks: Int64?
    public let playedPercentage: Double?
    public let played: Bool?
    public let isFavorite: Bool?
    public let unplayedItemCount: Int?

    enum CodingKeys: String, CodingKey {
        case playbackPositionTicks = "PlaybackPositionTicks"
        case playedPercentage = "PlayedPercentage"
        case played = "Played"
        case isFavorite = "IsFavorite"
        case unplayedItemCount = "UnplayedItemCount"
    }
}

public struct EmbyMediaStream: Codable, Identifiable, Hashable, Sendable {
    public let index: Int
    public let type: String
    public let codec: String?
    public let profile: String?
    public let language: String?
    public let displayTitle: String?
    public let title: String?
    public let width: Int?
    public let height: Int?
    public let bitRate: Int64?
    public let bitDepth: Int?
    public let videoRange: String?
    public let videoRangeType: String?
    public let colorTransfer: String?
    public let channels: Int?
    public let isDefault: Bool?
    public let isExternal: Bool?
    public let deliveryUrl: String?

    public var id: Int { index }

    enum CodingKeys: String, CodingKey {
        case index = "Index"
        case type = "Type"
        case codec = "Codec"
        case profile = "Profile"
        case language = "Language"
        case displayTitle = "DisplayTitle"
        case title = "Title"
        case width = "Width"
        case height = "Height"
        case bitRate = "BitRate"
        case bitDepth = "BitDepth"
        case videoRange = "VideoRange"
        case videoRangeType = "VideoRangeType"
        case colorTransfer = "ColorTransfer"
        case channels = "Channels"
        case isDefault = "IsDefault"
        case isExternal = "IsExternal"
        case deliveryUrl = "DeliveryUrl"
    }

    public var isVideo: Bool { type.caseInsensitiveCompare("Video") == .orderedSame }
    public var isAudio: Bool { type.caseInsensitiveCompare("Audio") == .orderedSame }
    public var isSubtitle: Bool { type.caseInsensitiveCompare("Subtitle") == .orderedSame }

    public var friendlyLanguage: String {
        guard let code = language?.lowercased(), !code.isEmpty else { return "默认语言" }
        switch code {
        case "chi", "zho", "zh", "chs", "cht", "zh-cn", "zh-tw": return "中文"
        case "eng", "en": return "英语"
        case "jpn", "ja": return "日语"
        case "kor", "ko": return "韩语"
        case "fre", "fra", "fr": return "法语"
        case "ger", "deu", "de": return "德语"
        case "spa", "es": return "西班牙语"
        case "rus", "ru": return "俄语"
        case "yue", "cantonese": return "粤语"
        default: return code.uppercased()
        }
    }

    public var friendlyLabel: String {
        if let display = displayTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty {
            return display
        }
        if let rawTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty {
            return rawTitle
        }
        if isAudio {
            let ch = channels.map { $0 >= 6 ? "环绕声" : "\($0) 声道" } ?? "音轨"
            return "\(friendlyLanguage) · \(ch)"
        }
        if isSubtitle {
            return "\(friendlyLanguage) 字幕 #\(index)"
        }
        return "轨道 #\(index)"
    }
}

public struct EmbyMediaSource: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String?
    public let path: String?
    public let container: String?
    public let size: Int64?
    public let bitrate: Int64?
    public let runTimeTicks: Int64?
    public let directStreamUrl: String?
    public let transcodingUrl: String?
    public let supportsDirectPlay: Bool?
    public let supportsDirectStream: Bool?
    public let supportsTranscoding: Bool?
    public let mediaStreams: [EmbyMediaStream]?

    public init(
        id: String,
        name: String? = nil,
        path: String? = nil,
        container: String? = nil,
        size: Int64? = nil,
        bitrate: Int64? = nil,
        runTimeTicks: Int64? = nil,
        directStreamUrl: String? = nil,
        transcodingUrl: String? = nil,
        supportsDirectPlay: Bool? = nil,
        supportsDirectStream: Bool? = nil,
        supportsTranscoding: Bool? = nil,
        mediaStreams: [EmbyMediaStream]? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.container = container
        self.size = size
        self.bitrate = bitrate
        self.runTimeTicks = runTimeTicks
        self.directStreamUrl = directStreamUrl
        self.transcodingUrl = transcodingUrl
        self.supportsDirectPlay = supportsDirectPlay
        self.supportsDirectStream = supportsDirectStream
        self.supportsTranscoding = supportsTranscoding
        self.mediaStreams = mediaStreams
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case path = "Path"
        case container = "Container"
        case size = "Size"
        case bitrate = "Bitrate"
        case runTimeTicks = "RunTimeTicks"
        case directStreamUrl = "DirectStreamUrl"
        case transcodingUrl = "TranscodingUrl"
        case supportsDirectPlay = "SupportsDirectPlay"
        case supportsDirectStream = "SupportsDirectStream"
        case supportsTranscoding = "SupportsTranscoding"
        case mediaStreams = "MediaStreams"
    }

    public var resolutionBadge: String? {
        guard let video = mediaStreams?.first(where: { $0.isVideo }) else { return nil }
        let width = video.width ?? 0
        let height = video.height ?? 0
        if width >= 3600 || height >= 2000 { return "4K 超高清" }
        if width >= 1800 || height >= 1000 { return "1080P 全高清" }
        if width >= 1200 || height >= 700 { return "720P 高清" }
        return nil
    }

    public var formattedSize: String? {
        guard let size, size > 0 else { return nil }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(size)
        var unitIndex = 0
        while value >= 1024 && unitIndex < units.count - 1 {
            value /= 1024
            unitIndex += 1
        }
        return String(format: unitIndex >= 3 ? "%.2f %@" : "%.1f %@", value, units[unitIndex])
    }

    public var friendlySourceTitle: String {
        var parts: [String] = []
        if let badge = resolutionBadge { parts.append(badge) }
        if let sz = formattedSize { parts.append(sz) }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        if let name, !name.isEmpty {
            return name
        }
        return "默认片源"
    }

    /// Detects whether this media source benefits from the built-in native TVVLCKit
    /// full-format decoding engine (MKV / TS / 4K HEVC 10bit / HDR / Dolby Vision /
    /// TrueHD Atmos / DTS / AC3 / EAC3 / FLAC / ASS / PGS / SRT).
    public var requiresFullFormatEngine: Bool {
        let containerText = (container ?? "").lowercased()
        let pathAndName = "\(path ?? "") \(name ?? "")".lowercased()

        let heavyContainers = ["mkv", "matroska", "ts", "m2ts", "mts", "avi", "rmvb", "rm", "iso"]
        if heavyContainers.contains(where: { containerText.contains($0) || pathAndName.contains(".\($0)") }) {
            return true
        }

        let heavyFilenameTokens = [
            "hevc", "h265", "h.265", "x265", "hdr10", "hdr", "dovi", "dolby",
            "truehd", "atmos", "dts", "ac3", "ac-3", "eac3", "e-ac-3", "flac", "10bit",
        ]
        if heavyFilenameTokens.contains(where: { pathAndName.contains($0) }) {
            return true
        }

        guard let streams = mediaStreams, !streams.isEmpty else {
            // Unprobed STRM sources often wrap MKV/HEVC; prefer full-format engine by default
            return containerText.isEmpty || (!containerText.contains("mp4") && !containerText.contains("mov"))
        }

        for stream in streams {
            let meta = [
                stream.codec,
                stream.profile,
                stream.displayTitle,
                stream.title,
                stream.videoRange,
                stream.videoRangeType,
                stream.colorTransfer,
            ]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()

            if stream.isVideo {
                if let depth = stream.bitDepth, depth >= 10 {
                    return true
                }
                let videoTokens = ["hevc", "h265", "h.265", "x265", "dvhe", "dvh1", "dovi", "dolby", "hdr", "hlg", "10bit", "main 10"]
                if videoTokens.contains(where: { meta.contains($0) }) {
                    return true
                }
            } else if stream.isAudio {
                let audioTokens = ["truehd", "atmos", "dts", "dca", "ac3", "ac-3", "eac3", "ec-3", "ec3", "dolby", "flac", "mlp"]
                if audioTokens.contains(where: { meta.contains($0) }) {
                    return true
                }
            } else if stream.isSubtitle {
                let subTokens = ["ass", "ssa", "pgs", "pgssub", "hdmv_pgs_subtitle", "subrip", "srt", "sup"]
                if subTokens.contains(where: { meta.contains($0) }) {
                    return true
                }
            }
        }

        return false
    }
}

public struct EmbyPerson: Codable, Hashable, Sendable {
    public let name: String
    public let role: String?
    public let type: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case role = "Role"
        case type = "Type"
    }
}

public struct EmbyStudio: Codable, Hashable, Sendable {
    public let name: String

    enum CodingKeys: String, CodingKey {
        case name = "Name"
    }
}

public struct EmbyItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let originalTitle: String?
    public let type: String
    public let collectionType: String?
    public let overview: String?
    public let productionYear: Int?
    public let communityRating: Double?
    public let officialRating: String?
    public let runTimeTicks: Int64?
    public let genres: [String]?
    public let taglines: [String]?
    public let studios: [EmbyStudio]?
    public let people: [EmbyPerson]?
    public let seriesId: String?
    public let seriesName: String?
    public let seasonId: String?
    public let seasonName: String?
    public let parentIndexNumber: Int?
    public let indexNumber: Int?
    public let childCount: Int?
    public let primaryImageAspectRatio: Double?
    public let imageTags: [String: String]?
    public let backdropImageTags: [String]?
    public let parentBackdropImageTags: [String]?
    public let parentBackdropItemId: String?
    public let seriesPrimaryImageTag: String?
    public let userData: EmbyUserData?
    public let mediaSources: [EmbyMediaSource]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case originalTitle = "OriginalTitle"
        case type = "Type"
        case collectionType = "CollectionType"
        case overview = "Overview"
        case productionYear = "ProductionYear"
        case communityRating = "CommunityRating"
        case officialRating = "OfficialRating"
        case runTimeTicks = "RunTimeTicks"
        case genres = "Genres"
        case taglines = "Taglines"
        case studios = "Studios"
        case people = "People"
        case seriesId = "SeriesId"
        case seriesName = "SeriesName"
        case seasonId = "SeasonId"
        case seasonName = "SeasonName"
        case parentIndexNumber = "ParentIndexNumber"
        case indexNumber = "IndexNumber"
        case childCount = "ChildCount"
        case primaryImageAspectRatio = "PrimaryImageAspectRatio"
        case imageTags = "ImageTags"
        case backdropImageTags = "BackdropImageTags"
        case parentBackdropImageTags = "ParentBackdropImageTags"
        case parentBackdropItemId = "ParentBackdropItemId"
        case seriesPrimaryImageTag = "SeriesPrimaryImageTag"
        case userData = "UserData"
        case mediaSources = "MediaSources"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名影片"
        originalTitle = try c.decodeIfPresent(String.self, forKey: .originalTitle)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "Video"
        collectionType = try c.decodeIfPresent(String.self, forKey: .collectionType)
        overview = try c.decodeIfPresent(String.self, forKey: .overview)
        productionYear = try c.decodeIfPresent(Int.self, forKey: .productionYear)
        communityRating = try c.decodeIfPresent(Double.self, forKey: .communityRating)
        officialRating = try c.decodeIfPresent(String.self, forKey: .officialRating)
        runTimeTicks = try c.decodeIfPresent(Int64.self, forKey: .runTimeTicks)
        genres = try c.decodeIfPresent([String].self, forKey: .genres)
        taglines = try c.decodeIfPresent([String].self, forKey: .taglines)
        studios = try c.decodeIfPresent([EmbyStudio].self, forKey: .studios)
        people = try c.decodeIfPresent([EmbyPerson].self, forKey: .people)
        seriesId = try c.decodeIfPresent(String.self, forKey: .seriesId)
        seriesName = try c.decodeIfPresent(String.self, forKey: .seriesName)
        seasonId = try c.decodeIfPresent(String.self, forKey: .seasonId)
        seasonName = try c.decodeIfPresent(String.self, forKey: .seasonName)
        parentIndexNumber = try c.decodeIfPresent(Int.self, forKey: .parentIndexNumber)
        indexNumber = try c.decodeIfPresent(Int.self, forKey: .indexNumber)
        childCount = try c.decodeIfPresent(Int.self, forKey: .childCount)
        primaryImageAspectRatio = try c.decodeIfPresent(Double.self, forKey: .primaryImageAspectRatio)
        imageTags = try c.decodeIfPresent([String: String].self, forKey: .imageTags)
        backdropImageTags = try c.decodeIfPresent([String].self, forKey: .backdropImageTags)
        parentBackdropImageTags = try c.decodeIfPresent([String].self, forKey: .parentBackdropImageTags)
        parentBackdropItemId = try c.decodeIfPresent(String.self, forKey: .parentBackdropItemId)
        seriesPrimaryImageTag = try c.decodeIfPresent(String.self, forKey: .seriesPrimaryImageTag)
        userData = try c.decodeIfPresent(EmbyUserData.self, forKey: .userData)
        mediaSources = try c.decodeIfPresent([EmbyMediaSource].self, forKey: .mediaSources)
    }

    public var isSeries: Bool { type == "Series" }
    public var isEpisode: Bool { type == "Episode" }
    public var isMovie: Bool { type == "Movie" }

    public var shortEpisodeTag: String? {
        guard isEpisode else { return nil }
        var parts: [String] = []
        if let season = parentIndexNumber { parts.append("第\(season)季") }
        if let ep = indexNumber { parts.append("第\(ep)集") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    public var displayTitle: String {
        if isEpisode, let seriesName, !seriesName.isEmpty {
            let tag = shortEpisodeTag ?? ""
            let prefix = [seriesName, tag].filter { !$0.isEmpty }.joined(separator: " ")
            return name.isEmpty ? prefix : "\(prefix) · \(name)"
        }
        return name.isEmpty ? "正在播放" : name
    }

    public var formattedRuntime: String {
        guard let ticks = runTimeTicks, ticks > 0 else { return "" }
        let totalMinutes = Int(round(Double(ticks) / 600_000_000.0))
        if totalMinutes < 60 {
            return "\(max(1, totalMinutes)) 分钟"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        return mins > 0 ? "\(hours) 小时 \(mins) 分" : "\(hours) 小时"
    }

    public var progressPercent: Double {
        if let pct = userData?.playedPercentage, !pct.isNaN {
            return min(100, max(0, pct))
        }
        if let pos = userData?.playbackPositionTicks, let total = runTimeTicks, pos > 0, total > 0 {
            return min(100, max(1, (Double(pos) / Double(total)) * 100.0))
        }
        return 0
    }

    public var resumeSeconds: Double {
        let ticks = userData?.playbackPositionTicks ?? 0
        guard ticks > 50_000_000 else { return 0 }
        return floor(Double(ticks) / 10_000_000.0)
    }

    public var formattedResumeTime: String? {
        guard resumeSeconds >= 5 else { return nil }
        let total = Int(resumeSeconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public var formattedRating: String? {
        guard let rating = communityRating, rating > 0 else { return nil }
        return String(format: "%.1f", rating)
    }
}

// MARK: - Playback Resolution & External Subtitles

public struct ExternalSubtitleTrack: Identifiable, Hashable, Sendable {
    public let id: String
    public let streamIndex: Int
    public let title: String
    public let language: String
    public let vttURL: URL
    public let isExternal: Bool

    public init(
        streamIndex: Int,
        title: String,
        language: String,
        vttURL: URL,
        isExternal: Bool = true
    ) {
        self.id = "ext_sub_\(streamIndex)"
        self.streamIndex = streamIndex
        self.title = title
        self.language = language
        self.vttURL = vttURL
        self.isExternal = isExternal
    }
}

public struct SubtitleCue: Identifiable, Hashable, Sendable {
    public let id: Int
    public let startTime: Double
    public let endTime: Double
    public let text: String
}

public struct PlaybackResolution: Identifiable, Hashable, Sendable {
    public var id: String { "\(item.id)_\(mediaSource.id)_\(playSessionId)" }
    public let item: EmbyItem
    public let mediaSource: EmbyMediaSource
    public let playSessionId: String
    public let directURL: URL
    public let hlsURL: URL
    public let resumeSeconds: Double
    public let displayTitle: String
    public let externalSubtitles: [ExternalSubtitleTrack]

    public init(
        item: EmbyItem,
        mediaSource: EmbyMediaSource,
        playSessionId: String,
        directURL: URL,
        hlsURL: URL,
        resumeSeconds: Double,
        displayTitle: String,
        externalSubtitles: [ExternalSubtitleTrack]
    ) {
        self.item = item
        self.mediaSource = mediaSource
        self.playSessionId = playSessionId
        self.directURL = directURL
        self.hlsURL = hlsURL
        self.resumeSeconds = resumeSeconds
        self.displayTitle = displayTitle
        self.externalSubtitles = externalSubtitles
    }

    public func withResumeSeconds(_ seconds: Double) -> PlaybackResolution {
        PlaybackResolution(
            item: item,
            mediaSource: mediaSource,
            playSessionId: playSessionId,
            directURL: directURL,
            hlsURL: hlsURL,
            resumeSeconds: max(0, seconds),
            displayTitle: displayTitle,
            externalSubtitles: externalSubtitles
        )
    }
}

public struct ActivePlaybackSession: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public var resolution: PlaybackResolution
    public var episodeQueue: [EmbyItem]
    public var currentEpisodeIndex: Int?
    public var preferHLS: Bool

    public init(
        resolution: PlaybackResolution,
        episodeQueue: [EmbyItem] = [],
        currentEpisodeIndex: Int? = nil,
        preferHLS: Bool = false
    ) {
        self.resolution = resolution
        self.episodeQueue = episodeQueue
        self.currentEpisodeIndex = currentEpisodeIndex
        self.preferHLS = preferHLS
    }

    public var previousEpisode: EmbyItem? {
        guard let idx = currentEpisodeIndex, idx > 0, idx - 1 < episodeQueue.count else { return nil }
        return episodeQueue[idx - 1]
    }

    public var nextEpisode: EmbyItem? {
        guard let idx = currentEpisodeIndex, idx + 1 < episodeQueue.count else { return nil }
        return episodeQueue[idx + 1]
    }
}

// MARK: - API Response Envelopes

public struct EmbyItemsResponse: Codable, Sendable {
    public let items: [EmbyItem]?
    public let totalRecordCount: Int?

    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }
}

public struct EmbySystemInfoPublic: Codable, Sendable {
    public let serverName: String?
    public let version: String?
    public let id: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
        case id = "Id"
    }
}

public struct EmbyAuthUser: Codable, Sendable {
    public let id: String?
    public let name: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
    }
}

public struct EmbyAuthResponse: Codable, Sendable {
    public let user: EmbyAuthUser?
    public let accessToken: String?
    public let serverId: String?

    enum CodingKeys: String, CodingKey {
        case user = "User"
        case accessToken = "AccessToken"
        case serverId = "ServerId"
    }
}

public struct EmbyPlaybackInfoResponse: Codable, Sendable {
    public let mediaSources: [EmbyMediaSource]?
    public let playSessionId: String?

    enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources"
        case playSessionId = "PlaySessionId"
    }
}

public struct PingResult: Sendable {
    public let ok: Bool
    public let ms: Int?
    public let serverName: String?
    public let version: String?
    public let error: String?
}

public struct AuthResult: Sendable {
    public let ok: Bool
    public let userId: String?
    public let username: String?
    public let accessToken: String?
    public let serverId: String?
    public let error: String?
}

public enum EmbyClientError: LocalizedError, Sendable {
    case invalidURL
    case unauthorized
    case httpStatus(Int)
    case networkFailure(String)
    case decodingFailure

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "观影服务地址格式不正确，请检查是否填写完整"
        case .unauthorized:
            return "登录状态已失效，请重新登录"
        case .httpStatus(let code):
            return "影库服务返回异常状态（\(code)），请尝试切换其他线路"
        case .networkFailure(let message):
            return message
        case .decodingFailure:
            return "影库返回的内容暂时无法识别，请稍后再试"
        }
    }
}

public enum PlaybackReportKind: String, Sendable {
    case start
    case progress
    case stop

    var endpointPath: String {
        switch self {
        case .start: return "/Sessions/Playing"
        case .progress: return "/Sessions/Playing/Progress"
        case .stop: return "/Sessions/Playing/Stopped"
        }
    }
}
