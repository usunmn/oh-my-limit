import CodexBarCore
import Foundation

/// Ask OpenCode itself so workspace selection and login renewal stay with the CLI.
enum OpenCodeLimits {
    private struct Response: Decodable {
        let data: Workspace?
        struct Workspace: Decodable { let go: Allowance? }
        struct Allowance: Decodable {
            let rolling: Meter
            let weekly, monthly: Meter?
        }
        struct Meter: Decodable {
            let percent: Double
            let resetsAt: Double
        }
    }

    static func binary(in environment: [String: String], home: String) -> String? {
        var directories = (environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }.map(String.init)
        directories += ["\(home)/.opencode/bin", "\(home)/.bun/bin", "\(home)/.npm-global/bin"]
        return directories.map { "\($0)/opencode" }.first { path in
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                && !directory.boolValue && FileManager.default.isExecutableFile(atPath: path)
        }
    }

    static func fetch(environment: [String: String]) async throws -> CodexUsageSnapshot? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard OpenCodeGoSettingsReader.apiKey(environment: environment) == nil,
              let executable = binary(in: environment, home: home.path) else { return nil }
        let result = try await SubprocessRunner.run(
            binary: executable, arguments: ["api", "GET", "/api/experimental/usage/limits"],
            environment: environment, timeout: 25, maxOutputBytes: 1_048_576,
            currentDirectoryURL: home, label: "opencode-usage")
        try Task.checkCancellation()
        return try parse(Data(result.stdout.utf8))
    }

    static func parse(_ data: Data) throws -> CodexUsageSnapshot? {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let go = response.data?.go else { return nil }
        var windows: [CodexQuotaWindow] = []
        func add(_ meter: Response.Meter, _ key: String, _ label: String, _ minutes: Int) throws {
            guard (0...100).contains(meter.percent), meter.resetsAt > 0 else {
                throw CodexBarError.malformedResponse
            }
            windows.append(CodexQuotaWindow(
                id: "opencode.\(key)", label: label, usedPercent: meter.percent,
                windowDurationMins: minutes, resetsAt: Date(timeIntervalSince1970: meter.resetsAt / 1000)))
        }
        try add(go.rolling, "primary", "5시간", 300)
        if let weekly = go.weekly { try add(weekly, "secondary", "주간", 10080) }
        if let monthly = go.monthly { try add(monthly, "tertiary", "월간", 43200) }
        return CodexUsageSnapshot(identity: CodexIdentity(planType: "OpenCode Go"),
                                  windows: windows, source: .codexBar)
    }
}
