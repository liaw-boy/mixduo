import Foundation

/// Update check (at most daily when enabled in settings; only the version is fetched). The feed is a small JSON document:
/// `{"version": "2.1.0", "url": "https://example.com/download", "notes": "..."}`
public struct UpdateInfo: Equatable, Sendable {
    public let version: String
    public let downloadURL: URL
    public let notes: String
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate
    case available(UpdateInfo)
    case failed(String)
}

public enum UpdateChecker {
    /// Numeric dotted comparison ("2.10.0" > "2.9.1"); missing parts count as 0.
    /// Download pages are only ever opened on GitHub, even if the feed response were tampered with.
    static let allowedDownloadHost = "github.com"

    public static func isNewer(_ remote: String, than local: String) -> Bool {
        let r = remote.split(separator: ".").map { Int($0) ?? 0 }
        let l = local.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0
            let b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// Only https feeds are accepted, so an update notice cannot be spoofed over plain HTTP.
    public static func validatedFeedURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Accepts either the simple feed format or a GitHub "latest release" API response.
    public static func evaluate(feedData: Data, currentVersion: String) -> UpdateCheckResult {
        struct Feed: Decodable { let version: String; let url: String; let notes: String? }
        struct GitHubRelease: Decodable { let tag_name: String; let html_url: String; let body: String? }

        let decoder = JSONDecoder()
        let parsed: (version: String, url: String, notes: String)
        if let feed = try? decoder.decode(Feed.self, from: feedData) {
            parsed = (feed.version, feed.url, feed.notes ?? "")
        } else if let release = try? decoder.decode(GitHubRelease.self, from: feedData) {
            let tag = release.tag_name
            parsed = (tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag, release.html_url, release.body ?? "")
        } else {
            return .failed("更新資訊格式不正確")
        }
        guard let url = validatedFeedURL(parsed.url), url.host?.lowercased() == allowedDownloadHost else {
            return .failed("更新資訊格式不正確")
        }
        // The version is shown in menus: accept plain dotted numbers only.
        guard parsed.version.range(of: "^[0-9]{1,6}(\\.[0-9]{1,6}){0,3}$", options: .regularExpression) != nil else {
            return .failed("更新資訊格式不正確")
        }
        guard isNewer(parsed.version, than: currentVersion) else { return .upToDate }
        return .available(UpdateInfo(version: parsed.version, downloadURL: url, notes: parsed.notes))
    }

    /// Daily throttle for automatic checks; `last` is nil when never checked.
    public static func isAutoCheckDue(last: Date?, now: Date = Date(), interval: TimeInterval = 24 * 3600) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    public static func check(
        feedURLText: String,
        currentVersion: String,
        loader: (URL) async throws -> Data = { try await URLSession.shared.data(from: $0).0 }
    ) async -> UpdateCheckResult {
        guard let url = validatedFeedURL(feedURLText) else { return .failed("請輸入有效的 https 更新網址") }
        do {
            return evaluate(feedData: try await loader(url), currentVersion: currentVersion)
        } catch {
            return .failed("無法連線至更新伺服器")
        }
    }
}
