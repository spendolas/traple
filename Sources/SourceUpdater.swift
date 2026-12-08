import Cocoa

/// Self-update by rebuilding from source.
///
/// `build.sh` stamps the built app's Info.plist with the repo it was built from
/// (`TrapleRepoPath`) and the commit (`TrapleBuildCommit`). The updater fetches
/// `origin/main` in that repo, and if the build commit is an ancestor of it,
/// offers to fast-forward the repo and re-run `build.sh` (which signs with this
/// Mac's own certificate, so the Accessibility grant survives).
final class SourceUpdater {
    static let shared = SourceUpdater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(count: Int, subjects: [String], sha: String)
        case unsupported(String)   // not built by build.sh, or build isn't from main
        case failed(String)
        case updating
    }

    private(set) var state: State = .idle {
        didSet { DispatchQueue.main.async { self.onChange?() } }
    }
    var onChange: (() -> Void)?

    private let autoKey = "autoUpdateCheck"
    private let queue = DispatchQueue(label: "traple.updater", qos: .utility)
    private var timer: Timer?

    var autoCheck: Bool {
        get { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: autoKey)
            newValue ? startTimer() : stopTimer()
        }
    }

    private var repoPath: String? {
        guard let p = Bundle.main.object(forInfoDictionaryKey: "TrapleRepoPath") as? String,
              FileManager.default.fileExists(atPath: p + "/.git") else { return nil }
        return p
    }

    private var builtCommit: String? {
        let c = Bundle.main.object(forInfoDictionaryKey: "TrapleBuildCommit") as? String
        return (c == nil || c == "unknown") ? nil : c
    }

    private var logPath: String {
        NSHomeDirectory() + "/Library/Logs/Traple-update.log"
    }

    // MARK: - Scheduling

    /// First check shortly after launch, then every 6 hours.
    func start() {
        guard autoCheck else { return }
        startTimer()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.check(manual: false)
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.check(manual: false)
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Check

    func check(manual: Bool) {
        switch state {
        case .checking, .updating: return
        default: break
        }
        guard let repo = repoPath, let built = builtCommit else {
            state = .unsupported("This copy wasn't built with build.sh, so it doesn't know where its source is.")
            if manual { alert("Updates", state) }
            return
        }
        state = .checking
        queue.async { [weak self] in
            guard let self = self else { return }
            let result = self.runCheck(repo: repo, built: built)
            DispatchQueue.main.async {
                self.state = result
                if manual {
                    if case .available = result { self.promptInstall() } else { self.alert("Updates", result) }
                }
            }
        }
    }

    private func runCheck(repo: String, built: String) -> State {
        let fetch = git(["fetch", "--quiet", "origin", "+refs/heads/main:refs/remotes/origin/main"], in: repo)
        guard fetch.status == 0 else {
            return .failed("git fetch failed: \(fetch.out.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let remote = git(["rev-parse", "origin/main"], in: repo)
        guard remote.status == 0 else { return .failed("origin/main not found") }
        let sha = remote.out.trimmingCharacters(in: .whitespacesAndNewlines)
        if sha == built { return .upToDate }
        // Build commit must be an ancestor of origin/main; otherwise it's a dev
        // build from a branch (or the commit is gone) and we don't touch it.
        let anc = git(["merge-base", "--is-ancestor", built, sha], in: repo)
        guard anc.status == 0 else {
            return .unsupported("This build isn't from the main branch history, so it won't self-update.")
        }
        let count = Int(git(["rev-list", "--count", "\(built)..\(sha)"], in: repo)
            .out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        if count == 0 { return .upToDate }
        let subjects = git(["log", "--format=%s", "-n", "5", "\(built)..\(sha)"], in: repo)
            .out.split(separator: "\n").map(String.init)
        return .available(count: count, subjects: subjects, sha: sha)
    }

    // MARK: - Install

    func promptInstall() {
        guard case let .available(count, subjects, sha) = state else { return }
        let a = NSAlert()
        a.messageText = "Update Traple?"
        let list = subjects.map { "• \($0)" }.joined(separator: "\n")
        a.informativeText = "\(count) new change\(count == 1 ? "" : "s") on main (\(sha.prefix(7))):\n\n\(list)\n\nTraple will pull, rebuild and restart. This takes about a minute."
        a.addButton(withTitle: "Update and Restart")
        a.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { install() }
    }

    private func install() {
        guard let repo = repoPath else { return }
        state = .updating
        queue.async { [weak self] in
            guard let self = self else { return }
            let branch = self.git(["rev-parse", "--abbrev-ref", "HEAD"], in: repo)
                .out.trimmingCharacters(in: .whitespacesAndNewlines)
            let dirty = self.git(["status", "--porcelain", "--untracked-files=no"], in: repo)
                .out.trimmingCharacters(in: .whitespacesAndNewlines)
            if branch != "main" {
                return self.fail("The source folder is on branch '\(branch)', not main. Switch it to main and try again.")
            }
            if !dirty.isEmpty {
                return self.fail("The source folder has uncommitted changes. Commit or stash them and try again.")
            }
            // build.sh kills this app part-way, so the script must outlive us and
            // must not write to a pipe we own: send all output to a log file.
            FileManager.default.createFile(atPath: self.logPath, contents: nil)
            guard let log = FileHandle(forWritingAtPath: self.logPath) else {
                return self.fail("Can't write \(self.logPath)")
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", "set -e; cd \"$1\"; git merge --ff-only origin/main; ./build.sh", "traple-update", repo]
            p.environment = self.gitEnv()
            p.standardOutput = log
            p.standardError = log
            p.standardInput = FileHandle.nullDevice
            p.terminationHandler = { [weak self] proc in
                guard let self = self else { return }
                // Reaching here means build.sh failed before replacing the app
                // (on success it kills and replaces us).
                if proc.terminationStatus != 0 {
                    let tail = (try? String(contentsOfFile: self.logPath, encoding: .utf8))?
                        .split(separator: "\n").suffix(12).joined(separator: "\n") ?? ""
                    self.fail("Rebuild failed (exit \(proc.terminationStatus)). The current version is still running.\n\n\(tail)")
                }
            }
            do { try p.run() } catch { self.fail("Couldn't start the update: \(error.localizedDescription)") }
        }
    }

    private func fail(_ message: String) {
        DispatchQueue.main.async {
            self.state = .failed(message)
            self.alert("Update failed", self.state)
        }
    }

    // MARK: - Helpers

    private func gitEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
        return env
    }

    private func git(_ args: [String], in repo: String, timeout: TimeInterval = 60) -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", repo] + args
        p.environment = gitEnv()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private func alert(_ title: String, _ s: State) {
        let text: String
        switch s {
        case .upToDate: text = "Traple is up to date."
        case .unsupported(let m), .failed(let m): text = m
        default: return
        }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}
