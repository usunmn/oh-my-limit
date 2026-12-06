import Darwin
import Foundation
import OhMyLimitCore

/// Looks for a newer GitHub release and runs the installer that `oml update` runs.
/// A failed check changes nothing, so the popover shows the row only for a known newer release.
@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var availableVersion: String?
    @Published private(set) var isUpdating = false
    private var lastCheck: Date?
    private static let latestRelease = URL(string: "https://github.com/usunmn/oh-my-limit/releases/latest")!
    private static let installCommand =
        "set -o pipefail; curl -fsSL https://raw.githubusercontent.com/usunmn/oh-my-limit/main/scripts/install.sh | /bin/bash"
    private static let session = URLSession(configuration: .ephemeral)

    func start() {
        guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return }
        // Ticks hourly and compares dates, so a check missed while asleep or offline runs within an hour.
        let timer = Timer(fire: Date(timeIntervalSinceNow: 10), interval: 3_600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue(installed: installed) }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func update() {
        guard !isUpdating, let pid = Self.spawnInstaller() else { return }
        isUpdating = true
        // A successful install quits this app before the installer exits, so an exit seen here
        // means this copy was not replaced. Reap it and offer the button again.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while waitpid(pid, nil, 0) == -1 && errno == EINTR {}
            Task { @MainActor in self?.isUpdating = false }
        }
    }

    private func checkIfDue(installed: String) async {
        if let lastCheck, Date.now.timeIntervalSince(lastCheck) < 86_400 { return }
        var request = URLRequest(url: Self.latestRelease, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 30)
        request.httpMethod = "HEAD"
        guard let response = try? await Self.session.data(for: request).1 as? HTTPURLResponse,
              response.statusCode == 200, let url = response.url else { return }
        lastCheck = .now
        availableVersion = AppUpdate.newerVersion(releaseURL: url, installed: installed)
    }

    /// The installer quits this app and reopens the new copy, so it must outlive this process.
    /// At exit the kernel reparents untraced children to launchd without signaling them. A new
    /// session also keeps the child out of any kill aimed at this app's process group, and off
    /// any terminal that could hang up.
    private static func spawnInstaller() -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0
        else { return nil }
        var argv = (["/bin/bash", "-c", installCommand] as [String]).map { strdup($0) } + [nil]
        var envp = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.compactMap { $0 }.forEach { free($0) }
            envp.compactMap { $0 }.forEach { free($0) }
        }
        var pid: pid_t = 0
        guard posix_spawn(&pid, "/bin/bash", &actions, &attributes, &argv, &envp) == 0 else { return nil }
        return pid
    }
}
