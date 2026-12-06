import Foundation

public enum AppUpdate {
    /// The version in `releaseURL`, where `https://github.com/usunmn/oh-my-limit/releases/latest`
    /// redirects (`…/releases/tag/v<version>`), when it is newer than `installed`. Mirrors
    /// `latest_version` in scripts/oml. Versions compare as dotted numbers, so 0.1.10 > 0.1.9.
    public static func newerVersion(releaseURL: URL, installed: String) -> String? {
        let path = releaseURL.path
        guard let tag = path.range(of: "/tag/v", options: .backwards) else { return nil }
        let latest = String(path[tag.upperBound...])
        guard let newer = numbers(latest), let current = numbers(installed) else { return nil }
        let count = max(newer.count, current.count)
        let padded = { (version: [Int]) in version + Array(repeating: 0, count: count - version.count) }
        return padded(current).lexicographicallyPrecedes(padded(newer)) ? latest : nil
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil }
        return numbers.count == parts.count ? numbers : nil
    }
}
