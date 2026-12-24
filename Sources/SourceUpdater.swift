import Cocoa

/// Self-update straight from the live GitHub repo.
///
/// `build.sh` stamps the built app's Info.plist with the commit it was built
/// from (`TrapleBuildCommit`, or "dev" for a build from a branch or with local
/// changes). The updater looks for the newest `release-N` tag and asks the
/// GitHub API how it compares with that commit. If it is ahead it offers an
/// update: `verified-checkout.sh` (bundled) clones the repo into a temporary
/// folder and refuses unless the tag is signed with the release key built into
/// this app and is the commit that was offered. Then `./build.sh` runs there
/// (signs with this Mac's own certificate, so the Accessibility grant survives)
/// and relaunches. Whoever controls the GitHub account can't ship an update
/// without the release key. Nothing about this Mac's folders is stored or sent.
final class SourceUpdater {
    static let shared = SourceUpdater()

    static let repo = "spendolas/traple"
    static var cloneURL: String { "https://github.com/\(repo).git" }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(tag: String, subjects: [String], sha: String)
        case unsupported(String)   // dev build, or a commit that isn't on GitHub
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

    private var builtCommit: String? {
        Bundle.main.object(forInfoDictionaryKey: "TrapleBuildCommit") as? String
    }

    private var signersPath: String? { Bundle.main.path(forResource: "release_signers", ofType: nil) }
    private var verifierPath: String? { Bundle.main.path(forResource: "verified-checkout", ofType: "sh") }

    /// False for builds made before `tools/make-release-key.sh` was run.
    private var hasReleaseKey: Bool {
        guard verifierPath != nil, let path = signersPath,
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return text.split(separator: "\n").contains { !$0.hasPrefix("#") && !$0.allSatisfy(\.isWhitespace) }
    }

    private var logPath: String {
        NSHomeDirectory() + "/Library/Logs/Traple-update.log"
    }

    // MARK: - Scheduling

    /// First check shortly after launch, then weekly.
    func start() {
        guard autoCheck else { return }
        startTimer()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.check(manual: false)
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 7 * 24 * 3600, repeats: true) { [weak self] _ in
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
        guard let built = builtCommit, built.count == 40, built.allSatisfy({ $0.isHexDigit }) else {
            state = .unsupported("This copy was built from a branch or with local changes, so it doesn't self-update. Build from a clean main with ./build.sh.")
            if manual { alert("Updates", state) }
            return
        }
        guard hasReleaseKey else {
            state = .unsupported("This build has no release key, so it can't verify updates. Run tools/make-release-key.sh, then ./build.sh.")
            if manual { alert("Updates", state) }
            return
        }
        state = .checking
        fetchLatest(built: built) { [weak self] result in
            guard let self = self else { return }
            self.state = result
            if manual {
                if case .available = result { /* menu now shows the install row */ }
                else { self.alert("Updates", result) }
            }
        }
    }

    /// Highest `release-N` in GitHub's list of matching tags. Numeric, so
    /// release-10 beats release-9.
    static func latestRelease(inRefs refs: [[String: Any]]) -> String? {
        let prefix = "refs/tags/release-"
        let numbers = refs.compactMap { ref -> Int? in
            guard let name = ref["ref"] as? String, name.hasPrefix(prefix) else { return nil }
            let digits = name.dropFirst(prefix.count)
            guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(digits)
        }
        return numbers.max().map { "release-\($0)" }
    }

    private func request(_ path: String) -> URLRequest {
        let url = URL(string: "https://api.github.com/repos/\(Self.repo)/\(path)")!
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Traple-updater", forHTTPHeaderField: "User-Agent")
        return req
    }

    /// Two GitHub API calls: which release is the newest, and how does it
    /// compare with the build commit? Only decides what to offer; the signature
    /// is checked on the downloaded copy at install time.
    private func fetchLatest(built: String, done: @escaping (State) -> Void) {
        let req = request("git/matching-refs/tags/release-?per_page=100")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode
            let result: State
            if let err = err {
                result = .failed("Couldn't reach GitHub: \(err.localizedDescription)")
            } else if code == 403 || code == 429 {
                result = .failed("GitHub is rate-limiting update checks right now. Try again later.")
            } else if code == 200, let data = data,
                      let refs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                if let tag = Self.latestRelease(inRefs: refs) {
                    return self.fetchComparison(built: built, tag: tag, done: done)
                }
                result = .upToDate   // nothing released yet
            } else {
                result = .failed("Couldn't read GitHub's answer (status \(code ?? 0)).")
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    private func fetchComparison(built: String, tag: String, done: @escaping (State) -> Void) {
        let req = request("compare/\(built)...\(tag)")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let result: State
            if let err = err {
                result = .failed("Couldn't reach GitHub: \(err.localizedDescription)")
            } else if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
                result = .unsupported("This build's commit isn't on GitHub (\(built.prefix(7))), so it can't self-update. Build from a clean main with ./build.sh.")
            } else if let http = resp as? HTTPURLResponse, http.statusCode == 403 || http.statusCode == 429 {
                result = .failed("GitHub is rate-limiting update checks right now. Try again later.")
            } else if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                result = .failed("GitHub answered with status \(http.statusCode).")
            } else if let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let status = json["status"] as? String {
                switch status {
                case "identical": result = .upToDate
                case "ahead":
                    let commits = json["commits"] as? [[String: Any]] ?? []
                    let subjects = commits.suffix(5).reversed().compactMap { c -> String? in
                        let msg = (c["commit"] as? [String: Any])?["message"] as? String
                        return msg?.split(separator: "\n").first.map(String.init)
                    }
                    let sha = (commits.last?["sha"] as? String) ?? ""
                    result = .available(tag: tag, subjects: subjects, sha: sha)
                default:
                    // "behind" or "diverged": this build is not older than the release.
                    result = .upToDate
                }
            } else {
                result = .failed("Couldn't read GitHub's answer.")
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    // MARK: - Install

    func install() {
        guard case .available(let tag, _, let sha) = state,
              let built = builtCommit, let verifier = verifierPath, let signers = signersPath else { return }
        state = .updating
        queue.async { [weak self] in
            guard let self = self else { return }
            // build.sh kills this app part-way, so the script must outlive us and
            // must not write to a pipe we own: send all output to a log file.
            FileManager.default.createFile(atPath: self.logPath, contents: nil)
            guard let log = FileHandle(forWritingAtPath: self.logPath) else {
                return self.fail("Can't write \(self.logPath)")
            }
            let work = NSTemporaryDirectory() + "traple-update-\(UUID().uuidString.prefix(8))"
            let script = """
            set -e
            trap 'rm -rf "$2"' EXIT
            /bin/bash "$3" "$1" "$2" "$4" "$5" "$6" "$7"
            cd "$2"
            ./build.sh
            """
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", script, "traple-update", Self.cloneURL, work,
                           verifier, tag, built, sha, signers]
            p.environment = self.updateEnv()
            p.standardOutput = log
            p.standardError = log
            p.standardInput = FileHandle.nullDevice
            p.terminationHandler = { [weak self] proc in
                guard let self = self else { return }
                // Reaching here means the script failed before replacing the app
                // (on success build.sh kills and replaces us).
                if proc.terminationStatus != 0 {
                    let tail = (try? String(contentsOfFile: self.logPath, encoding: .utf8))?
                        .split(separator: "\n").suffix(12).joined(separator: "\n") ?? ""
                    self.fail("Update failed (exit \(proc.terminationStatus)). The current version is still running.\n\n\(tail)")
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

    private func updateEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
        return env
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
