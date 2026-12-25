import Foundation
import UIKit
import Capacitor

private struct IOSExternalPlayerSpec {
    let id: String
    let name: String
    let probeSchemes: [String]
    let description: String

    func buildLaunchURL(streamURL: String, title: String) -> URL? {
        let encodedURL = Self.percentEncodeQueryValue(streamURL)
        let encodedTitle = Self.percentEncodeQueryValue(title)

        switch id {
        case "infuse":
            return URL(string: "infuse://x-callback-url/play?url=\(encodedURL)")
        case "vidhub":
            return URL(string: "open-vidhub://x-callback-url/open?url=\(encodedURL)")
        case "senplayer":
            return URL(string: "senplayer://x-callback-url/play?url=\(encodedURL)")
        case "vlc":
            if encodedTitle.isEmpty {
                return URL(string: "vlc-x-callback://x-callback-url/stream?url=\(encodedURL)")
            }
            return URL(string: "vlc-x-callback://x-callback-url/stream?url=\(encodedURL)&filename=\(encodedTitle)")
        case "nplayer":
            // nPlayer uses nplayer-http://... and nplayer-https://...
            let lower = streamURL.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                return URL(string: "nplayer-\(streamURL)")
            }
            return nil
        default:
            return nil
        }
    }

    func isInstalled() -> Bool {
        for scheme in probeSchemes {
            if let probeURL = URL(string: "\(scheme)://"),
               UIApplication.shared.canOpenURL(probeURL) {
                return true
            }
        }
        return false
    }

    private static func percentEncodeQueryValue(_ raw: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }
}

@objc(ExternalPlayerPlugin)
public class ExternalPlayerPlugin: CAPPlugin {

    private let knownPlayers: [IOSExternalPlayerSpec] = [
        IOSExternalPlayerSpec(
            id: "infuse",
            name: "Infuse",
            probeSchemes: ["infuse"],
            description: "画质出众的苹果生态全能影院播放器，支持高码率与全景声"
        ),
        IOSExternalPlayerSpec(
            id: "vidhub",
            name: "VidHub",
            probeSchemes: ["open-vidhub"],
            description: "界面精致的移动端与平板高画质视频播放器"
        ),
        IOSExternalPlayerSpec(
            id: "senplayer",
            name: "SenPlayer",
            probeSchemes: ["senplayer"],
            description: "轻量流畅的苹果设备直连播放器，支持多种字幕格式"
        ),
        IOSExternalPlayerSpec(
            id: "vlc",
            name: "VLC",
            probeSchemes: ["vlc-x-callback"],
            description: "经典跨平台全能播放器，兼容各类封装与音轨"
        ),
        IOSExternalPlayerSpec(
            id: "nplayer",
            name: "nPlayer",
            probeSchemes: ["nplayer-http", "nplayer-https"],
            description: "口碑出众的手势播放软件，支持多音轨与外挂字幕"
        ),
    ]

    // MARK: - Detect Installed External Players

    @objc public func detectPlayers(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                call.resolve(["players": []])
                return
            }

            let list: [[String: Any]] = self.knownPlayers.map { spec in
                [
                    "id": spec.id,
                    "name": spec.name,
                    "scheme": spec.probeSchemes.first ?? "",
                    "packageName": spec.id,
                    "installed": spec.isInstalled(),
                    "description": spec.description,
                ]
            }

            call.resolve(["players": list])
        }
    }

    /// Alias matching Android plugin method name for seamless cross-platform calls
    @objc public func listPlayers(_ call: CAPPluginCall) {
        detectPlayers(call)
    }

    // MARK: - Launch External Player (with Automatic Fallback)

    @objc public func launchExternalPlayer(_ call: CAPPluginCall) {
        let rawURL = (call.getString("url") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (call.getString("title") ?? "CloudAutoStrm")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedId = (call.getString("playerId") ?? call.getString("packageName") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let copyOnFallback = call.getBool("copyOnFallback") ?? true

        let lowerURL = rawURL.lowercased()
        guard lowerURL.hasPrefix("http://") || lowerURL.hasPrefix("https://"),
              URL(string: rawURL) != nil else {
            call.resolve([
                "ok": false,
                "message": "播放地址无效，无法拉起外部播放器",
            ])
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else {
                call.resolve([
                    "ok": false,
                    "message": "插件状态异常，请稍后重试",
                ])
                return
            }

            var candidateOrder: [IOSExternalPlayerSpec] = []
            if !requestedId.isEmpty,
               let preferred = self.knownPlayers.first(where: { $0.id == requestedId }) {
                candidateOrder.append(preferred)
            }
            for spec in self.knownPlayers where !candidateOrder.contains(where: { $0.id == spec.id }) {
                candidateOrder.append(spec)
            }

            // Pick the requested player if installed, otherwise fall back to the first installed player
            let chosen: IOSExternalPlayerSpec?
            if !requestedId.isEmpty,
               let preferred = candidateOrder.first(where: { $0.id == requestedId }),
               preferred.isInstalled() {
                chosen = preferred
            } else {
                chosen = candidateOrder.first(where: { $0.isInstalled() })
            }

            guard let targetPlayer = chosen,
                  let launchURL = targetPlayer.buildLaunchURL(streamURL: rawURL, title: title) else {
                if copyOnFallback {
                    UIPasteboard.general.string = rawURL
                }
                let tip = copyOnFallback
                    ? "未在设备上检测到 Infuse、VidHub、SenPlayer、VLC 或 nPlayer，已帮您复制播放地址，安装任意播放器后粘贴即可观看"
                    : "未在设备上检测到 Infuse、VidHub、SenPlayer、VLC 或 nPlayer，请先在 App Store 安装任一播放器"
                call.resolve([
                    "ok": false,
                    "fallbackCopied": copyOnFallback,
                    "message": tip,
                ])
                return
            }

            let isFallback = !requestedId.isEmpty && targetPlayer.id != requestedId
            UIApplication.shared.open(launchURL, options: [:]) { success in
                if success {
                    call.resolve([
                        "ok": true,
                        "launchedPlayerId": targetPlayer.id,
                        "launchedPlayerName": targetPlayer.name,
                        "launchedPackage": targetPlayer.id,
                        "usedFallback": isFallback,
                        "message": isFallback
                            ? "未检测到首选播放器，已自动使用 \(targetPlayer.name) 打开影片"
                            : "已调用 \(targetPlayer.name) 打开影片",
                    ])
                } else {
                    if copyOnFallback {
                        UIPasteboard.general.string = rawURL
                    }
                    call.resolve([
                        "ok": false,
                        "fallbackCopied": copyOnFallback,
                        "message": "拉起 \(targetPlayer.name) 失败，已帮您复制播放地址，可切换至播放器粘贴打开",
                    ])
                }
            }
        }
    }

    /// Alias matching Android plugin method name for seamless cross-platform calls
    @objc public func openVideo(_ call: CAPPluginCall) {
        launchExternalPlayer(call)
    }
}
