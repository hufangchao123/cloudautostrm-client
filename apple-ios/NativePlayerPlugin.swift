import Capacitor
import Foundation
import UIKit

/// Capacitor 6 bridge plugin exposing `"NativePlayer"` on iOS / iPadOS.
/// Uses the exact same JS API contract as Android's `NativePlayerPlugin.java`,
/// launching `VLCPlayerViewController` powered by VideoLAN `MobileVLCKit` for
/// full-format 4K HEVC 10bit / HDR / MKV / TrueHD Atmos / DTS / ASS / PGS decoding.
@objc(NativePlayerPlugin)
public class NativePlayerPlugin: CAPPlugin {

    @objc public func play(_ call: CAPPluginCall) {
        let rawUrl = (call.getString("url") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerUrl = rawUrl.lowercased()
        guard (lowerUrl.hasPrefix("http://") || lowerUrl.hasPrefix("https://")),
              let mediaURL = URL(string: rawUrl) else {
            call.reject("播放地址无效，无法启动原生播放器")
            return
        }

        let rawTitle = (call.getString("title") ?? "CloudAutoStrm")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? "CloudAutoStrm" : rawTitle
        let subtitle = (call.getString("subtitle") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let authToken = (call.getString("authToken") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let userAgent = (call.getString("userAgent") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resumeMs = max(0, readInt64Param(call, key: "resumeMs", defaultValue: 0))
        let hasPrev = call.getBool("hasPrev") ?? false
        let hasNext = call.getBool("hasNext") ?? false
        let subtitles = parseSubtitles(from: call)

        let config = VLCPlayerPlaybackConfig(
            url: mediaURL,
            title: title,
            subtitle: subtitle,
            resumeMs: resumeMs,
            authToken: authToken,
            userAgent: userAgent,
            subtitles: subtitles,
            hasPrev: hasPrev,
            hasNext: hasNext
        )

        DispatchQueue.main.async { [weak self] in
            guard let self, let presenter = self.resolvePresentingViewController() else {
                call.reject("当前页面尚未就绪，无法启动原生播放器")
                return
            }

            let playerVC = VLCPlayerViewController(config: config) { result in
                var payload: [String: Any] = [
                    "completed": result.completed,
                    "positionMs": result.positionMs,
                    "durationMs": result.durationMs,
                    "action": result.action,
                ]
                if let error = result.error, !error.isEmpty {
                    payload["error"] = error
                }
                call.resolve(payload)
            }

            presenter.present(playerVC, animated: true)
        }
    }

    // MARK: - Helpers

    private func resolvePresentingViewController() -> UIViewController? {
        guard var top = self.bridge?.viewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private func readInt64Param(_ call: CAPPluginCall, key: String, defaultValue: Int64) -> Int64 {
        guard let raw = call.options[key] else { return defaultValue }
        if let number = raw as? NSNumber {
            return number.int64Value
        }
        if let intVal = raw as? Int {
            return Int64(intVal)
        }
        if let dblVal = raw as? Double, dblVal.isFinite {
            return Int64(dblVal)
        }
        if let strVal = raw as? String,
           let parsed = Int64(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return defaultValue
    }

    private func parseSubtitles(from call: CAPPluginCall) -> [VLCSubtitleTrackInput] {
        var rawItems: [[String: Any]] = []

        // 1. Accept structured `subtitles` JS array directly
        if let arr = call.options["subtitles"] as? [[String: Any]], !arr.isEmpty {
            rawItems = arr
        } else if let jsArr = call.getArray("subtitles") {
            rawItems = jsArr.compactMap { $0 as? [String: Any] }
        }

        // 2. Fallback to serialized `subtitlesJson` string
        if rawItems.isEmpty,
           let jsonStr = call.getString("subtitlesJson")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !jsonStr.isEmpty,
           let data = jsonStr.data(using: .utf8),
           let decoded = try? JSONSerialization.jsonObject(with: data, options: []) as? [[String: Any]] {
            rawItems = decoded
        }

        var tracks: [VLCSubtitleTrackInput] = []
        for item in rawItems {
            let urlStr = ((item["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !urlStr.isEmpty else { continue }
            let label = ((item["label"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let language = ((item["language"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let mimeType = ((item["mimeType"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isDefault: Bool
            if let b = item["isDefault"] as? Bool {
                isDefault = b
            } else if let n = item["isDefault"] as? NSNumber {
                isDefault = n.boolValue
            } else {
                isDefault = false
            }

            tracks.append(
                VLCSubtitleTrackInput(
                    label: label.isEmpty ? "字幕" : label,
                    language: language,
                    url: urlStr,
                    mimeType: mimeType,
                    isDefault: isDefault
                )
            )
        }
        return tracks
    }
}
