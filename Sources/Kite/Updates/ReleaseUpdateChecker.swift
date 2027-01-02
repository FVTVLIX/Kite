import Foundation

public struct ReleaseUpdateInfo: Equatable, Sendable {
    public let tagName: String
    public let title: String
    public let releaseURL: URL
    public let dmgDownloadURL: URL?
    public let isPrerelease: Bool
    public let notes: String

    public init(
        tagName: String,
        title: String,
        releaseURL: URL,
        dmgDownloadURL: URL? = nil,
        isPrerelease: Bool = true,
        notes: String = ""
    ) {
        self.tagName = tagName
        self.title = title
        self.releaseURL = releaseURL
        self.dmgDownloadURL = dmgDownloadURL
        self.isPrerelease = isPrerelease
        self.notes = notes
    }
}

public enum UpdateCheckStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case updateAvailable(ReleaseUpdateInfo)
    case failed(String)
}

/// Pure-Swift, zero-dependency GitHub Releases update checker for Kite.
public final class ReleaseUpdateChecker: @unchecked Sendable {
    public static let defaultRepo = "FVTVLIX/Kite"
    public static let fallbackAppVersion = "0.6.0-alpha"

    private let repo: String
    private let urlSession: URLSession

    public init(repo: String = ReleaseUpdateChecker.defaultRepo, urlSession: URLSession = .shared) {
        self.repo = repo
        self.urlSession = urlSession
    }

    public static var currentAppVersion: String {
        if let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, !short.isEmpty {
            return short
        }
        return fallbackAppVersion
    }

    public func checkForUpdates(
        currentVersion: String = ReleaseUpdateChecker.currentAppVersion,
        includePrereleases: Bool = true
    ) async -> UpdateCheckStatus {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=8") else {
            return .failed("Invalid update endpoint.")
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Kite-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        do {
            let (data, response) = try await urlSession.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failed("GitHub API returned HTTP \(http.statusCode).")
            }
            let releases = Self.parseReleasesJSON(data)
            guard let latest = Self.latestUpdate(
                from: releases,
                currentVersion: currentVersion,
                includePrereleases: includePrereleases
            ) else {
                return .upToDate(currentVersion: currentVersion)
            }
            return .updateAvailable(latest)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Pure Static Parsing & Version Comparison

    public static func parseReleasesJSON(_ data: Data) -> [ReleaseUpdateInfo] {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        var results: [ReleaseUpdateInfo] = []
        for obj in array {
            if (obj["draft"] as? Bool) == true { continue }
            guard let tag = obj["tag_name"] as? String, !tag.isEmpty,
                  let htmlStr = obj["html_url"] as? String,
                  let htmlURL = URL(string: htmlStr) else {
                continue
            }
            let title = (obj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tag
            let prerelease = (obj["prerelease"] as? Bool) ?? false
            let body = (obj["body"] as? String) ?? ""

            var dmgURL: URL?
            if let assets = obj["assets"] as? [[String: Any]] {
                for asset in assets {
                    if let name = asset["name"] as? String,
                       name.lowercased().hasSuffix(".dmg"),
                       let dlStr = asset["browser_download_url"] as? String,
                       let dl = URL(string: dlStr) {
                        dmgURL = dl
                        break
                    }
                }
            }

            results.append(
                ReleaseUpdateInfo(
                    tagName: tag,
                    title: title,
                    releaseURL: htmlURL,
                    dmgDownloadURL: dmgURL,
                    isPrerelease: prerelease,
                    notes: body
                )
            )
        }
        return results
    }

    public static func latestUpdate(
        from releases: [ReleaseUpdateInfo],
        currentVersion: String,
        includePrereleases: Bool = true
    ) -> ReleaseUpdateInfo? {
        let candidates = includePrereleases ? releases : releases.filter { !$0.isPrerelease }
        let sorted = candidates.sorted { compareVersions($0.tagName, $1.tagName) > 0 }
        guard let newest = sorted.first else { return nil }
        return compareVersions(newest.tagName, currentVersion) > 0 ? newest : nil
    }

    /// Semantic version comparison supporting `v` prefixes and pre-release labels (`0.3.0 > 0.3.0-alpha > 0.2.0-alpha`).
    /// Returns `1` if `lhs > rhs`, `-1` if `lhs < rhs`, `0` if equal.
    public static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let a = parseVersion(lhs)
        let b = parseVersion(rhs)

        let count = max(a.core.count, b.core.count)
        for i in 0..<count {
            let av = i < a.core.count ? a.core[i] : 0
            let bv = i < b.core.count ? b.core[i] : 0
            if av != bv { return av > bv ? 1 : -1 }
        }

        // Same numeric core: stable release > prerelease
        switch (a.prerelease, b.prerelease) {
        case (nil, nil): return 0
        case (nil, .some): return 1
        case (.some, nil): return -1
        case (.some(let ap), .some(let bp)):
            if ap == bp { return 0 }
            return ap.localizedStandardCompare(bp) == .orderedDescending ? 1 : -1
        }
    }

    private struct ParsedVersion {
        let core: [Int]
        let prerelease: String?
    }

    private static func parseVersion(_ raw: String) -> ParsedVersion {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("v") {
            cleaned.removeFirst()
        }
        let parts = cleaned.split(separator: "-", maxSplits: 1).map(String.init)
        let coreNums = parts[0]
            .split(separator: ".")
            .map { Int($0.filter(\.isNumber)) ?? 0 }
        let pre = parts.count > 1 && !parts[1].isEmpty ? parts[1].lowercased() : nil
        return ParsedVersion(core: coreNums, prerelease: pre)
    }
}
