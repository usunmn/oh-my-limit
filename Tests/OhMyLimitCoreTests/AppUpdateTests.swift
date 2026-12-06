import Foundation
import Testing
@testable import OhMyLimitCore

struct AppUpdateTests {
    private static func release(_ version: String) -> URL {
        URL(string: "https://github.com/usunmn/oh-my-limit/releases/tag/v\(version)")!
    }

    @Test(arguments: [
        ("0.1.4", "0.1.3", "0.1.4"),
        ("0.1.10", "0.1.9", "0.1.10"),
        ("0.2.0", "0.1.12", "0.2.0"),
        ("1.0", "0.9.9", "1.0"),
        ("0.1.3.1", "0.1.3", "0.1.3.1"),
        ("0.1.3", "0.1.3", nil),
        ("0.1.9", "0.1.10", nil),
        ("0.1.2", "0.1.3", nil),
        ("0.2", "0.2.0", nil),
    ] as [(String, String, String?)])
    func comparesDottedNumbers(latest: String, installed: String, expected: String?) {
        #expect(AppUpdate.newerVersion(releaseURL: Self.release(latest), installed: installed) == expected)
    }

    @Test(arguments: [
        "https://github.com/usunmn/oh-my-limit/releases/latest",
        "https://github.com/usunmn/oh-my-limit/releases",
        "https://github.com/usunmn/oh-my-limit/releases/tag/0.2.0",
        "https://github.com/usunmn/oh-my-limit/releases/tag/v",
        "https://github.com/usunmn/oh-my-limit/releases/tag/vnext",
        "https://github.com/usunmn/oh-my-limit/releases/tag/v0.2.0-beta",
        "https://github.com/usunmn/oh-my-limit/releases/tag/v0..2",
        "https://github.com/usunmn/oh-my-limit/releases/tag/v+1.0",
    ])
    func ignoresURLsWithoutANumericVersionTag(url: String) {
        #expect(AppUpdate.newerVersion(releaseURL: URL(string: url)!, installed: "0.1.3") == nil)
    }

    @Test(arguments: ["", "dev", "0.1.x", "0.1.3 (4)", "v0.1.3"])
    func ignoresAnUnparseableInstalledVersion(installed: String) {
        #expect(AppUpdate.newerVersion(releaseURL: Self.release("9.9.9"), installed: installed) == nil)
    }
}
