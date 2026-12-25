import CryptoKit
import Foundation

public final class EmbyClient: @unchecked Sendable {
    public static let shared = EmbyClient()

    private let clientName = "CloudAutoStrm"
    private let clientVersion = "0.4.0"
    private let asciiDeviceHeader = "CloudAutoStrm-AppleTV"
    private let deviceStorageKey = "cas_tvos_device_identity_v1"
    private let session: URLSession
    private let decoder: JSONDecoder

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
        self.decoder = JSONDecoder()
    }

    // MARK: - Device Identity & Headers

    public func getDeviceIdentity() -> DeviceIdentity {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: deviceStorageKey),
           let saved = try? JSONDecoder().decode(DeviceIdentity.self, from: data),
           !saved.deviceId.isEmpty,
           !saved.fingerprint.isEmpty {
            return saved
        }

        let deviceId = UUID().uuidString.lowercased()
        let rawHost = ProcessInfo.processInfo.hostName
            .replacingOccurrences(of: ".local", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceName = rawHost.isEmpty ? "Apple TV" : rawHost
        let digest = SHA256.hash(data: Data("cas-tvos:\(deviceId)".utf8))
        let fingerprint = digest.map { String(format: "%02x", $0) }.joined().prefix(16)
        let identity = DeviceIdentity(
            deviceId: deviceId,
            deviceName: deviceName,
            fingerprint: String(fingerprint),
            platform: "tvos"
        )
        if let encoded = try? JSONEncoder().encode(identity) {
            defaults.set(encoded, forKey: deviceStorageKey)
        }
        return identity
    }

    private func sanitizeHeaderToken(_ value: String) -> String {
        let asciiScalars = value.unicodeScalars.filter { scalar in
            scalar.isASCII && scalar.value >= 0x20 && scalar.value <= 0x7E
        }
        return String(String.UnicodeScalarView(asciiScalars))
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func buildEmbyHeaders(accessToken: String? = nil) -> [String: String] {
        let id = getDeviceIdentity()
        let safeDevice = asciiDeviceHeader
        let safeId = sanitizeHeaderToken(id.deviceId)
        var auth = "MediaBrowser Client=\"\(clientName)\", Device=\"\(safeDevice)\", DeviceId=\"\(safeId)\", Version=\"\(clientVersion)\""
        if let token = accessToken, !token.isEmpty {
            let safeToken = sanitizeHeaderToken(token)
            if !safeToken.isEmpty {
                auth += ", Token=\"\(safeToken)\""
            }
        }

        var headers: [String: String] = [
            "X-Emby-Authorization": auth,
            "X-CAS-Client-Device": "\(safeId);fp=\(sanitizeHeaderToken(id.fingerprint));platform=\(sanitizeHeaderToken(id.platform))",
            "Accept": "application/json",
        ]
        if let token = accessToken, !token.isEmpty {
            let safeToken = sanitizeHeaderToken(token)
            if !safeToken.isEmpty {
                headers["X-Emby-Token"] = safeToken
            }
        }
        return headers
    }

    // MARK: - URL Normalization & Multi-Edge Host Remapping

    public func normalizeBaseUrl(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return trimmed
        }
        return "http://\(trimmed)"
    }

    public func remapStreamUrlToLine(
        _ rawUrl: String,
        targetBaseUrl: String,
        accessToken: String,
        userId: String? = nil,
        deviceId: String? = nil
    ) -> String {
        let cleanTarget = normalizeBaseUrl(targetBaseUrl)
        guard !rawUrl.isEmpty, !cleanTarget.isEmpty,
              let targetComponents = URLComponents(string: cleanTarget) else {
            return rawUrl
        }

        let resolvedRaw: String
        if rawUrl.hasPrefix("/") {
            resolvedRaw = cleanTarget + rawUrl
        } else {
            resolvedRaw = rawUrl
        }

        guard var parsed = URLComponents(string: resolvedRaw) else {
            return rawUrl
        }

        parsed.scheme = targetComponents.scheme
        parsed.host = targetComponents.host
        parsed.port = targetComponents.port

        var items = parsed.queryItems ?? []
        if let userId, !userId.isEmpty {
            let hasUserId = items.contains { item in
                item.name.caseInsensitiveCompare("UserId") == .orderedSame
            }
            if !hasUserId {
                items.append(URLQueryItem(name: "UserId", value: userId))
            }
        }
        if let deviceId, !deviceId.isEmpty {
            let hasDeviceId = items.contains { item in
                item.name.caseInsensitiveCompare("DeviceId") == .orderedSame
            }
            if !hasDeviceId {
                items.append(URLQueryItem(name: "DeviceId", value: deviceId))
            }
        }
        if !accessToken.isEmpty {
            let hasKey = items.contains { item in
                item.name.caseInsensitiveCompare("api_key") == .orderedSame
                    || item.name.caseInsensitiveCompare("ApiKey") == .orderedSame
            }
            if !hasKey {
                items.append(URLQueryItem(name: "api_key", value: accessToken))
            }
        }
        if !items.isEmpty {
            parsed.queryItems = items
        }

        return parsed.url?.absoluteString ?? rawUrl
    }

    // MARK: - Core Request Helpers

    private func makeURL(baseUrl: String, path: String, query: [String: String?] = [:]) throws -> URL {
        let cleanBase = normalizeBaseUrl(baseUrl)
        guard !cleanBase.isEmpty else { throw EmbyClientError.invalidURL }
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard var components = URLComponents(string: cleanBase + normalizedPath) else {
            throw EmbyClientError.invalidURL
        }
        let queryItems = query
            .compactMap { key, val -> URLQueryItem? in
                guard let val, !val.isEmpty else { return nil }
                return URLQueryItem(name: key, value: val)
            }
            .sorted { $0.name < $1.name }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else { throw EmbyClientError.invalidURL }
        return url
    }

    private func getJSON<T: Decodable>(
        ctx: EmbyAuthContext,
        path: String,
        query: [String: String?] = [:],
        timeout: TimeInterval = 15
    ) async throws -> T {
        let url = try makeURL(baseUrl: ctx.baseUrl, path: path, query: query)
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        for (k, v) in buildEmbyHeaders(accessToken: ctx.accessToken) {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw EmbyClientError.networkFailure(friendlyNetworkError(error))
        }

        guard let http = response as? HTTPURLResponse else {
            throw EmbyClientError.networkFailure("未收到有效服务响应")
        }
        if http.statusCode == 401 {
            throw EmbyClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw EmbyClientError.httpStatus(http.statusCode)
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw EmbyClientError.decodingFailure
        }
    }

    private func friendlyNetworkError(_ error: Error) -> String {
        let nsError = error as NSError
        switch nsError.code {
        case NSURLErrorTimedOut:
            return "连接超时，该线路可能暂时不可达"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "找不到该服务地址，请检查域名或局域网地址是否正确"
        case NSURLErrorCannotConnectToHost:
            return "无法连接到该地址，请确认影库服务已启动且端口填写正确"
        case NSURLErrorNotConnectedToInternet:
            return "Apple TV 似乎未连接网络，请检查网络设置"
        default:
            return "连接线路失败，请检查网络或尝试切换其他线路"
        }
    }

    // MARK: - Ping & Authentication

    public func pingLine(baseUrl: String) async -> PingResult {
        let clean = normalizeBaseUrl(baseUrl)
        guard !clean.isEmpty,
              let url = try? makeURL(baseUrl: clean, path: "/System/Info/Public") else {
            return PingResult(ok: false, ms: nil, serverName: nil, version: nil, error: "请填写有效的服务地址")
        }

        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "GET"
        for (k, v) in buildEmbyHeaders() {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (data, response) = try await session.data(for: req)
            let elapsedMs = max(1, Int(round((CFAbsoluteTimeGetCurrent() - start) * 1000.0)))
            guard let http = response as? HTTPURLResponse else {
                return PingResult(ok: false, ms: nil, serverName: nil, version: nil, error: "服务无响应")
            }
            guard (200...299).contains(http.statusCode) else {
                return PingResult(ok: false, ms: nil, serverName: nil, version: nil, error: "服务返回状态 \(http.statusCode)")
            }
            let info = try? decoder.decode(EmbySystemInfoPublic.self, from: data)
            return PingResult(
                ok: true,
                ms: elapsedMs,
                serverName: info?.serverName ?? "私人影库",
                version: info?.version,
                error: nil
            )
        } catch {
            return PingResult(ok: false, ms: nil, serverName: nil, version: nil, error: friendlyNetworkError(error))
        }
    }

    public func authenticateByName(baseUrl: String, username: String, password: String) async -> AuthResult {
        let clean = normalizeBaseUrl(baseUrl)
        guard !clean.isEmpty,
              let url = try? makeURL(baseUrl: clean, path: "/Users/AuthenticateByName") else {
            return AuthResult(ok: false, userId: nil, username: nil, accessToken: nil, serverId: nil, error: "请先填写观影服务地址")
        }

        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "POST"
        for (k, v) in buildEmbyHeaders() {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: String] = [
            "Username": trimmedUser,
            "Pw": password,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload, options: [])

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return AuthResult(ok: false, userId: nil, username: nil, accessToken: nil, serverId: nil, error: "未收到登录服务响应")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return AuthResult(ok: false, userId: nil, username: nil, accessToken: nil, serverId: nil, error: "账号名或密码不对，请核对后再试")
            }
            if http.statusCode == 404 {
                return AuthResult(ok: false, userId: nil, username: nil, accessToken: nil, serverId: nil, error: "该地址未开启标准影库登录服务，请检查端口号")
            }
            guard (200...299).contains(http.statusCode),
                  let auth = try? decoder.decode(EmbyAuthResponse.self, from: data),
                  let token = auth.accessToken, !token.isEmpty,
                  let userId = auth.user?.id, !userId.isEmpty else {
                return AuthResult(ok: false, userId: nil, username: nil, accessToken: nil, serverId: nil, error: "登录失败，请检查地址与账号状态")
            }

            return AuthResult(
                ok: true,
                userId: userId,
                username: auth.user?.name ?? trimmedUser,
                accessToken: token,
                serverId: auth.serverId ?? "",
                error: nil
            )
        } catch {
            return AuthResult(ok: false, userId: nil, username: nil, accessToken: nil, serverId: nil, error: friendlyNetworkError(error))
        }
    }

    // MARK: - Library & Discovery APIs

    public func fetchUserViews(ctx: EmbyAuthContext) async throws -> [EmbyItem] {
        let res: EmbyItemsResponse = try await getJSON(ctx: ctx, path: "/Users/\(ctx.userId)/Views")
        return (res.items ?? []).filter { $0.collectionType?.lowercased() != "livetv" }
    }

    public func fetchResumeItems(ctx: EmbyAuthContext, limit: Int = 16) async throws -> [EmbyItem] {
        let res: EmbyItemsResponse = try await getJSON(
            ctx: ctx,
            path: "/Users/\(ctx.userId)/Items/Resume",
            query: [
                "Limit": String(limit),
                "Recursive": "true",
                "Fields": "PrimaryImageAspectRatio,BasicSyncInfo,Overview,CommunityRating,ProductionYear,RunTimeTicks,MediaSources,Genres",
                "ImageTypeLimit": "1",
                "EnableImageTypes": "Primary,Backdrop,Thumb",
                "MediaTypes": "Video",
            ]
        )
        return res.items ?? []
    }

    public func fetchLatestItems(ctx: EmbyAuthContext, parentId: String? = nil, limit: Int = 18) async throws -> [EmbyItem] {
        let items: [EmbyItem] = try await getJSON(
            ctx: ctx,
            path: "/Users/\(ctx.userId)/Items/Latest",
            query: [
                "ParentId": parentId,
                "Limit": String(limit),
                "Fields": "PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres",
                "ImageTypeLimit": "1",
                "EnableImageTypes": "Primary,Backdrop,Thumb",
                "IncludeItemTypes": "Movie,Series",
            ]
        )
        return items
    }

    public func fetchTopRatedItems(ctx: EmbyAuthContext, limit: Int = 18) async throws -> [EmbyItem] {
        let primary: EmbyItemsResponse = try await getJSON(
            ctx: ctx,
            path: "/Users/\(ctx.userId)/Items",
            query: [
                "SortBy": "CommunityRating,SortName",
                "SortOrder": "Descending",
                "IncludeItemTypes": "Movie,Series",
                "Recursive": "true",
                "Limit": String(limit),
                "MinCommunityRating": "7",
                "Fields": "PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres",
                "ImageTypeLimit": "1",
                "EnableImageTypes": "Primary,Backdrop",
            ]
        )
        if let list = primary.items, list.count >= 4 {
            return list
        }
        let fallback: EmbyItemsResponse = try await getJSON(
            ctx: ctx,
            path: "/Users/\(ctx.userId)/Items",
            query: [
                "SortBy": "CommunityRating,DateCreated",
                "SortOrder": "Descending",
                "IncludeItemTypes": "Movie,Series",
                "Recursive": "true",
                "Limit": String(limit),
                "Fields": "PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres",
                "ImageTypeLimit": "1",
                "EnableImageTypes": "Primary,Backdrop",
            ]
        )
        return fallback.items ?? []
    }

    public func fetchLibraryItems(
        ctx: EmbyAuthContext,
        parentId: String? = nil,
        includeTypes: String = "Movie,Series",
        sortBy: String = "DateCreated,SortName",
        sortOrder: String = "Descending",
        startIndex: Int = 0,
        limit: Int = 40
    ) async throws -> (items: [EmbyItem], totalCount: Int) {
        let res: EmbyItemsResponse = try await getJSON(
            ctx: ctx,
            path: "/Users/\(ctx.userId)/Items",
            query: [
                "ParentId": parentId,
                "Recursive": "true",
                "IncludeItemTypes": includeTypes,
                "SortBy": sortBy,
                "SortOrder": sortOrder,
                "StartIndex": String(startIndex),
                "Limit": String(limit),
                "Fields": "PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,Genres",
                "ImageTypeLimit": "1",
                "EnableImageTypes": "Primary,Backdrop",
            ]
        )
        let list = res.items ?? []
        return (list, res.totalRecordCount ?? list.count)
    }

    public func searchItems(ctx: EmbyAuthContext, term: String) async throws -> [EmbyItem] {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let res: EmbyItemsResponse = try await getJSON(
            ctx: ctx,
            path: "/Users/\(ctx.userId)/Items",
            query: [
                "SearchTerm": clean,
                "Recursive": "true",
                "IncludeItemTypes": "Movie,Series,Episode",
                "Limit": "36",
                "Fields": "PrimaryImageAspectRatio,Overview,CommunityRating,ProductionYear,RunTimeTicks,SeriesName,ParentIndexNumber,IndexNumber,Genres",
                "ImageTypeLimit": "1",
                "EnableImageTypes": "Primary,Backdrop,Thumb",
            ]
        )
        return res.items ?? []
    }

    public func fetchItemDetail(ctx: EmbyAuthContext, itemId: String) async throws -> EmbyItem {
        try await getJSON(
            ctx: ctx,
            path: "/Users/\(ctx.userId)/Items/\(itemId)",
            query: [
                "Fields": "Overview,Genres,People,MediaSources,MediaStreams,Studios,Taglines,CommunityRating,OfficialRating,ProductionYear,RunTimeTicks,UserData",
            ]
        )
    }

    public func fetchSeriesSeasons(ctx: EmbyAuthContext, seriesId: String) async throws -> [EmbyItem] {
        let res: EmbyItemsResponse = try await getJSON(
            ctx: ctx,
            path: "/Shows/\(seriesId)/Seasons",
            query: [
                "UserId": ctx.userId,
                "Fields": "ItemCounts,PrimaryImageAspectRatio,Overview",
            ]
        )
        return res.items ?? []
    }

    public func fetchSeasonEpisodes(ctx: EmbyAuthContext, seriesId: String, seasonId: String?) async throws -> [EmbyItem] {
        let res: EmbyItemsResponse = try await getJSON(
            ctx: ctx,
            path: "/Shows/\(seriesId)/Episodes",
            query: [
                "UserId": ctx.userId,
                "SeasonId": seasonId,
                "Fields": "Overview,PrimaryImageAspectRatio,RunTimeTicks,MediaSources,UserData",
            ]
        )
        return res.items ?? []
    }

    // MARK: - Playback Resolution, Subtitles & Progress Reporting

    private func buildTVOSDeviceProfile() -> [String: Any] {
        [
            "MaxStreamingBitrate": 160_000_000,
            "DirectPlayProfiles": [
                [
                    "Container": "mp4,m4v,mov",
                    "Type": "Video",
                    "VideoCodec": "hevc,h264",
                    "AudioCodec": "aac,ac3,eac3,flac,alac,mp3",
                ],
                [
                    "Container": "mkv,ts,m2ts,avi",
                    "Type": "Video",
                    "VideoCodec": "hevc,h264,vp9,av1",
                    "AudioCodec": "aac,ac3,eac3,truehd,dts,flac,mp3,opus",
                ],
            ],
            "TranscodingProfiles": [
                [
                    "Container": "ts",
                    "Type": "Video",
                    "AudioCodec": "aac,ac3,eac3",
                    "VideoCodec": "hevc,h264",
                    "Context": "Streaming",
                    "Protocol": "hls",
                    "MaxAudioChannels": "6",
                    "MinSegments": "1",
                    "BreakOnNonKeyFrames": true,
                ],
            ],
            "SubtitleProfiles": [
                ["Format": "vtt", "Method": "External"],
                ["Format": "srt", "Method": "External"],
                ["Format": "ass", "Method": "External"],
                ["Format": "ssa", "Method": "External"],
            ],
        ]
    }

    public func buildMediaUrlsForLine(
        ctx: EmbyAuthContext,
        itemId: String,
        mediaSource: EmbyMediaSource,
        audioStreamIndex: Int? = nil
    ) throws -> (directURL: URL, hlsURL: URL) {
        let cleanBase = normalizeBaseUrl(ctx.baseUrl)
        let sourceId = mediaSource.id.isEmpty ? itemId : mediaSource.id
        let deviceId = getDeviceIdentity().deviceId

        let directString: String
        if let rawDirect = mediaSource.directStreamUrl, !rawDirect.isEmpty {
            directString = remapStreamUrlToLine(
                rawDirect,
                targetBaseUrl: cleanBase,
                accessToken: ctx.accessToken,
                userId: ctx.userId,
                deviceId: deviceId
            )
        } else {
            let directBuilt = try makeURL(
                baseUrl: cleanBase,
                path: "/Videos/\(itemId)/stream",
                query: [
                    "Static": "true",
                    "MediaSourceId": sourceId,
                    "UserId": ctx.userId,
                    "DeviceId": deviceId,
                    "api_key": ctx.accessToken,
                ]
            )
            directString = directBuilt.absoluteString
        }

        let hlsString: String
        if let rawHls = mediaSource.transcodingUrl, !rawHls.isEmpty {
            hlsString = remapStreamUrlToLine(
                rawHls,
                targetBaseUrl: cleanBase,
                accessToken: ctx.accessToken,
                userId: ctx.userId,
                deviceId: deviceId
            )
        } else {
            var hlsQuery: [String: String?] = [
                "MediaSourceId": sourceId,
                "UserId": ctx.userId,
                "DeviceId": deviceId,
                "api_key": ctx.accessToken,
                "VideoCodec": "hevc,h264",
                "AudioCodec": "aac,ac3,eac3",
                "TranscodingMaxAudioChannels": "6",
                "SegmentContainer": "ts",
            ]
            if let audioStreamIndex, audioStreamIndex >= 0 {
                hlsQuery["AudioStreamIndex"] = String(audioStreamIndex)
            }
            let hlsBuilt = try makeURL(baseUrl: cleanBase, path: "/Videos/\(itemId)/master.m3u8", query: hlsQuery)
            hlsString = hlsBuilt.absoluteString
        }

        guard let directURL = URL(string: directString),
              let hlsURL = URL(string: hlsString) else {
            throw EmbyClientError.invalidURL
        }
        return (directURL, hlsURL)
    }

    public func buildSubtitleVttUrl(
        ctx: EmbyAuthContext,
        itemId: String,
        mediaSourceId: String,
        stream: EmbyMediaStream
    ) -> URL? {
        let cleanBase = normalizeBaseUrl(ctx.baseUrl)
        guard !cleanBase.isEmpty else { return nil }
        let deviceId = getDeviceIdentity().deviceId

        if let delivery = stream.deliveryUrl, !delivery.isEmpty {
            let vttNormalized: String
            if delivery.lowercased().contains(".vtt") {
                vttNormalized = delivery
            } else {
                vttNormalized = "/Videos/\(itemId)/\(mediaSourceId)/Subtitles/\(stream.index)/0/Stream.vtt"
            }
            let remapped = remapStreamUrlToLine(
                vttNormalized,
                targetBaseUrl: cleanBase,
                accessToken: ctx.accessToken,
                userId: ctx.userId,
                deviceId: deviceId
            )
            return URL(string: remapped)
        }

        return try? makeURL(
            baseUrl: cleanBase,
            path: "/Videos/\(itemId)/\(mediaSourceId)/Subtitles/\(stream.index)/0/Stream.vtt",
            query: [
                "UserId": ctx.userId,
                "DeviceId": deviceId,
                "api_key": ctx.accessToken,
            ]
        )
    }

    public func resolvePlayback(
        ctx: EmbyAuthContext,
        item: EmbyItem,
        preferredMediaSourceId: String? = nil,
        audioStreamIndex: Int? = nil
    ) async throws -> PlaybackResolution {
        let cleanBase = normalizeBaseUrl(ctx.baseUrl)
        guard !cleanBase.isEmpty else { throw EmbyClientError.invalidURL }

        var mediaSources: [EmbyMediaSource] = []
        var playSessionId = "cas_tvos_\(Int(Date().timeIntervalSince1970))"

        // 1. Try POST /Items/{id}/PlaybackInfo with Apple TV profile
        if let postURL = try? makeURL(
            baseUrl: cleanBase,
            path: "/Items/\(item.id)/PlaybackInfo",
            query: [
                "UserId": ctx.userId,
                "AutoOpenLiveStream": "true",
            ]
        ) {
            var postReq = URLRequest(url: postURL, timeoutInterval: 15)
            postReq.httpMethod = "POST"
            for (k, v) in buildEmbyHeaders(accessToken: ctx.accessToken) {
                postReq.setValue(v, forHTTPHeaderField: k)
            }
            postReq.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")

            var body: [String: Any] = [
                "UserId": ctx.userId,
                "DeviceProfile": buildTVOSDeviceProfile(),
            ]
            if let preferredMediaSourceId, !preferredMediaSourceId.isEmpty {
                body["MediaSourceId"] = preferredMediaSourceId
            }
            if let audioStreamIndex {
                body["AudioStreamIndex"] = audioStreamIndex
            }
            postReq.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

            if let (data, resp) = try? await session.data(for: postReq),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let decoded = try? decoder.decode(EmbyPlaybackInfoResponse.self, from: data),
               let list = decoded.mediaSources, !list.isEmpty {
                mediaSources = list
                if let sid = decoded.playSessionId, !sid.isEmpty {
                    playSessionId = sid
                }
            }
        }

        // 2. Fallback to GET /Items/{id}/PlaybackInfo
        if mediaSources.isEmpty {
            if let decoded: EmbyPlaybackInfoResponse = try? await getJSON(
                ctx: ctx,
                path: "/Items/\(item.id)/PlaybackInfo",
                query: ["UserId": ctx.userId],
                timeout: 12
            ), let list = decoded.mediaSources, !list.isEmpty {
                mediaSources = list
                if let sid = decoded.playSessionId, !sid.isEmpty {
                    playSessionId = sid
                }
            } else if let existing = item.mediaSources, !existing.isEmpty {
                mediaSources = existing
            }
        }

        let chosen: EmbyMediaSource
        if let preferredId = preferredMediaSourceId,
           let matched = mediaSources.first(where: { $0.id == preferredId }) {
            chosen = matched
        } else if let first = mediaSources.first {
            chosen = first
        } else {
            chosen = EmbyMediaSource(id: item.id, name: item.name)
        }

        let urls = try buildMediaUrlsForLine(
            ctx: ctx,
            itemId: item.id,
            mediaSource: chosen,
            audioStreamIndex: audioStreamIndex
        )

        let sourceId = chosen.id.isEmpty ? item.id : chosen.id
        let subtitleStreams = (chosen.mediaStreams ?? []).filter { stream in
            guard stream.isSubtitle else { return false }
            let codec = (stream.codec ?? "").lowercased()
            // Skip image-based PGS/VobSub tracks for WebVTT text overlay
            if codec == "pgssub" || codec == "hdmv_pgs_subtitle" || codec == "dvdsub" || codec == "dvbsub" {
                return false
            }
            return true
        }

        let externalSubtitles: [ExternalSubtitleTrack] = subtitleStreams.compactMap { stream in
            guard let vttURL = buildSubtitleVttUrl(
                ctx: ctx,
                itemId: item.id,
                mediaSourceId: sourceId,
                stream: stream
            ) else {
                return nil
            }
            return ExternalSubtitleTrack(
                streamIndex: stream.index,
                title: stream.friendlyLabel,
                language: stream.friendlyLanguage,
                vttURL: vttURL,
                isExternal: stream.isExternal ?? false
            )
        }

        return PlaybackResolution(
            item: item,
            mediaSource: chosen,
            playSessionId: playSessionId,
            directURL: urls.directURL,
            hlsURL: urls.hlsURL,
            resumeSeconds: item.resumeSeconds,
            displayTitle: item.displayTitle,
            externalSubtitles: externalSubtitles
        )
    }

    public func fetchExternalSubtitles(url: URL, accessToken: String) async -> [SubtitleCue] {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        for (k, v) in buildEmbyHeaders(accessToken: accessToken) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.setValue("text/vtt, text/plain, */*", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                return []
            }
            return WebVTTParser.parse(text)
        } catch {
            return []
        }
    }

    public func reportPlayback(
        ctx: EmbyAuthContext,
        kind: PlaybackReportKind,
        itemId: String,
        mediaSourceId: String,
        playSessionId: String,
        positionSeconds: Double,
        isPaused: Bool
    ) async {
        guard let url = try? makeURL(baseUrl: ctx.baseUrl, path: kind.endpointPath) else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        for (k, v) in buildEmbyHeaders(accessToken: ctx.accessToken) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let ticks = max(0, Int64(floor(positionSeconds * 10_000_000.0)))
        let payload: [String: Any] = [
            "ItemId": itemId,
            "MediaSourceId": mediaSourceId,
            "PlaySessionId": playSessionId,
            "PositionTicks": ticks,
            "IsPaused": isPaused,
            "CanSeek": true,
            "PlayMethod": "DirectStream",
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload, options: [])
        _ = try? await session.data(for: req)
    }

    // MARK: - Image URL Builders

    public func posterURL(ctx: EmbyAuthContext, item: EmbyItem, maxWidth: Int = 460) -> URL? {
        let cleanBase = normalizeBaseUrl(ctx.baseUrl)
        guard !cleanBase.isEmpty else { return nil }
        let primaryTag = item.imageTags?["Primary"]
        let tag = primaryTag ?? item.seriesPrimaryImageTag
        let targetId = primaryTag != nil ? item.id : (item.seriesId ?? item.id)
        return try? makeURL(
            baseUrl: cleanBase,
            path: "/Items/\(targetId)/Images/Primary",
            query: [
                "maxWidth": String(maxWidth),
                "quality": "88",
                "tag": tag,
                "api_key": ctx.accessToken,
            ]
        )
    }

    public func backdropURL(ctx: EmbyAuthContext, item: EmbyItem, maxWidth: Int = 1600) -> URL? {
        let cleanBase = normalizeBaseUrl(ctx.baseUrl)
        guard !cleanBase.isEmpty else { return nil }

        if let ownTag = item.backdropImageTags?.first, !ownTag.isEmpty {
            return try? makeURL(
                baseUrl: cleanBase,
                path: "/Items/\(item.id)/Images/Backdrop/0",
                query: [
                    "maxWidth": String(maxWidth),
                    "quality": "84",
                    "tag": ownTag,
                    "api_key": ctx.accessToken,
                ]
            )
        }

        if let parentId = item.parentBackdropItemId ?? item.seriesId,
           let parentTag = item.parentBackdropImageTags?.first, !parentTag.isEmpty {
            return try? makeURL(
                baseUrl: cleanBase,
                path: "/Items/\(parentId)/Images/Backdrop/0",
                query: [
                    "maxWidth": String(maxWidth),
                    "quality": "84",
                    "tag": parentTag,
                    "api_key": ctx.accessToken,
                ]
            )
        }

        if let thumbTag = item.imageTags?["Thumb"], !thumbTag.isEmpty {
            return try? makeURL(
                baseUrl: cleanBase,
                path: "/Items/\(item.id)/Images/Thumb",
                query: [
                    "maxWidth": String(maxWidth),
                    "quality": "84",
                    "tag": thumbTag,
                    "api_key": ctx.accessToken,
                ]
            )
        }

        return posterURL(ctx: ctx, item: item, maxWidth: min(maxWidth, 640))
    }
}

// MARK: - WebVTT Subtitle Parser

public enum WebVTTParser {
    public static func parse(_ raw: String) -> [SubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []
        var nextId = 1

        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            if lines[0].hasPrefix("WEBVTT") || lines[0].hasPrefix("NOTE") || lines[0].hasPrefix("STYLE") {
                continue
            }

            guard let timingIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timingLine = lines[timingIdx]
            let parts = timingLine.components(separatedBy: "-->")
            guard parts.count >= 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1].components(separatedBy: " ").first(where: { !$0.isEmpty }) ?? parts[1]) else {
                continue
            }

            let textLines = lines[(timingIdx + 1)...]
            let joined = textLines.joined(separator: "\n")
            let cleaned = stripTags(joined).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, end > start else { continue }

            cues.append(SubtitleCue(id: nextId, startTime: start, endTime: end, text: cleaned))
            nextId += 1
        }
        return cues.sorted { $0.startTime < $1.startTime }
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let segments = trimmed.components(separatedBy: ":")
        if segments.count == 3,
           let h = Double(segments[0]),
           let m = Double(segments[1]),
           let s = Double(segments[2]) {
            return h * 3600.0 + m * 60.0 + s
        }
        if segments.count == 2,
           let m = Double(segments[0]),
           let s = Double(segments[1]) {
            return m * 60.0 + s
        }
        return nil
    }

    private static func stripTags(_ text: String) -> String {
        var result = ""
        var inAngle = false
        var inBrace = false
        for ch in text {
            if ch == "<" {
                inAngle = true
                continue
            }
            if ch == ">" && inAngle {
                inAngle = false
                continue
            }
            if ch == "{" {
                inBrace = true
                continue
            }
            if ch == "}" && inBrace {
                inBrace = false
                continue
            }
            if !inAngle && !inBrace {
                result.append(ch)
            }
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
