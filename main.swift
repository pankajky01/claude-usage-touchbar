// UsageBar: shows Claude (and ChatGPT, if Codex is logged in) usage limits on the Touch Bar.
// Tap the bar to hide it; tap the ✳ button in the Control Strip to bring it back.
import AppKit
import Darwin

// MARK: - Private DFRFoundation (Control Strip button)

private let dfrHandle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)
private typealias PresenceFn = @convention(c) (CFString, Bool) -> Void
private typealias CloseBoxFn = @convention(c) (Bool) -> Void
private func dfrSymbol<T>(_ name: String, _ type: T.Type) -> T? {
    guard let h = dfrHandle, let p = dlsym(h, name) else { return nil }
    return unsafeBitCast(p, to: type)
}

// MARK: - Model

enum Brand { case claude, chatgpt }

struct UsageWindow {
    let label: String
    let usedPercent: Double
    let resetsAt: Date?
}

struct ProviderUsage {
    let brand: Brand
    var windows: [UsageWindow] = []
    var error: String? = nil
    /// Latest fetch failed; these are the last known numbers.
    var stale = false
}

enum FetchError: Error { case http(Int), badResponse, noLogin, renewFailed, saveFailed }

private func num(_ v: Any?) -> Double? {
    if let d = v as? Double { return d }
    if let i = v as? Int { return Double(i) }
    if let s = v as? String { return Double(s) }
    return nil
}

private func parseDate(_ v: Any?) -> Date? {
    if let n = num(v) { return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n) }
    guard let s = v as? String else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

func countdown(_ d: Date?) -> String {
    guard let d else { return "–" }
    let s = max(0, Int(d.timeIntervalSinceNow))
    let days = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if days > 0 { return "\(days)d \(h)h" }
    if h > 0 { return "\(h)h \(m)m" }
    return "\(m)m"
}

private func describe(_ e: Error, cli: String = "claude") -> String {
    switch e {
    case FetchError.noLogin: return "not logged in"
    case FetchError.http(401), FetchError.renewFailed: return "login expired · run \(cli)"
    case FetchError.saveFailed: return "couldn't save login · run \(cli)"
    case FetchError.http(403): return "access denied (403)"
    case FetchError.http(let c): return "error \(c)"
    default: return "offline"
    }
}

func logLine(_ msg: String) {
    let path = NSHomeDirectory() + "/Library/Logs/UsageBar.log"
    let line = "\(Date()) \(msg)\n"
    if let h = FileHandle(forWritingAtPath: path) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        FileManager.default.createFile(atPath: path, contents: line.data(using: .utf8))
    }
}

private func getJSON(_ url: URL, headers: [String: String]) async throws -> [String: Any] {
    var req = URLRequest(url: url, timeoutInterval: 20)
    for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
    let (data, resp) = try await URLSession.shared.data(for: req)
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    if code != 200 {
        // Log the server's reply (never the login token) so problems can be diagnosed.
        let body = String(data: data.prefix(500), encoding: .utf8) ?? ""
        logLine("HTTP \(code) from \(url.host ?? ""): \(body)")
        throw FetchError.http(code)
    }
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FetchError.badResponse }
    return obj
}

// MARK: - Claude

// Claude Code keeps its login in the macOS Keychain (or ~/.claude/.credentials.json).
// The access token lasts a few hours. When it runs out, UsageBar renews it the same way
// Claude Code does (refresh token -> platform.claude.com) and saves the new login back,
// so Claude Code keeps working with it too.

private let keychainService = "Claude Code-credentials"
private let credentialsFile = NSHomeDirectory() + "/.claude/.credentials.json"
private let oauthTokenURL = URL(string: "https://platform.claude.com/v1/oauth/token")!
private let oauthClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"  // Claude Code's public OAuth client

struct ClaudeCreds {
    var root: [String: Any]
    var keychainAccount: String?   // nil => came from credentialsFile

    var oauth: [String: Any] { root["claudeAiOauth"] as? [String: Any] ?? [:] }
    var accessToken: String? { oauth["accessToken"] as? String }
    var refreshToken: String? { oauth["refreshToken"] as? String }
    var expiresAt: Date? { num(oauth["expiresAt"]).map { Date(timeIntervalSince1970: $0 > 1e12 ? $0 / 1000 : $0) } }
}

@discardableResult
private func runSecurity(_ args: [String], stdin: String? = nil) -> (status: Int32, out: Data) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = args
    let out = Pipe(), inp = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    if stdin != nil { p.standardInput = inp }
    guard (try? p.run()) != nil else { return (-1, Data()) }
    if let stdin {
        inp.fileHandleForWriting.write(stdin.data(using: .utf8)!)
        try? inp.fileHandleForWriting.close()
    }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, data)
}

func loadClaudeCreds() throws -> ClaudeCreds {
    let secret = runSecurity(["find-generic-password", "-s", keychainService, "-w"])
    if secret.status == 0, let root = try? JSONSerialization.jsonObject(with: secret.out) as? [String: Any] {
        // The item's account name, so the save goes back into the same item.
        let attrs = String(data: runSecurity(["find-generic-password", "-s", keychainService]).out, encoding: .utf8) ?? ""
        var account = NSUserName()
        if let r = attrs.range(of: #""acct"<blob>="([^"]*)""#, options: .regularExpression) {
            account = String(attrs[r].dropFirst(#""acct"<blob>=""#.count).dropLast())
        }
        let c = ClaudeCreds(root: root, keychainAccount: account)
        if c.accessToken != nil { return c }
    }
    if let file = FileManager.default.contents(atPath: credentialsFile),
       let root = try? JSONSerialization.jsonObject(with: file) as? [String: Any] {
        let c = ClaudeCreds(root: root, keychainAccount: nil)
        if c.accessToken != nil { return c }
    }
    throw FetchError.noLogin
}

private func saveClaudeCreds(_ c: ClaudeCreds) throws {
    let data = try JSONSerialization.data(withJSONObject: c.root)
    if let account = c.keychainAccount {
        // Same command Claude Code uses: update in place via `security -i` (secret on stdin, not argv).
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let safeAccount = account.replacingOccurrences(of: "\"", with: "")
        let cmd = "add-generic-password -U -a \"\(safeAccount)\" -s \"\(keychainService)\" -X \"\(hex)\"\n"
        let r = runSecurity(["-i"], stdin: cmd)
        guard r.status == 0 else { throw FetchError.saveFailed }
    } else {
        try data.write(to: URL(fileURLWithPath: credentialsFile), options: .atomic)
    }
}

/// Hands out a working access token, renewing it when it has run out (or is about to).
actor ClaudeAuth {
    static let shared = ClaudeAuth()
    private var inFlight: Task<String, Error>?
    /// `open UsageBar.app --args --renew-now` renews once at start (for testing renewal).
    private var renewOnceAtStart = CommandLine.arguments.contains("--renew-now")

    func token(forceRenew: Bool = false) async throws -> String {
        let forceRenew = forceRenew || renewOnceAtStart
        renewOnceAtStart = false
        let creds = try loadClaudeCreds()
        let fresh = creds.expiresAt.map { $0 > Date().addingTimeInterval(5 * 60) } ?? true
        if fresh && !forceRenew, let t = creds.accessToken { return t }
        if let t = inFlight { return try await t.value }
        let task = Task { try await ClaudeAuth.renew(staleToken: creds.accessToken) }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private static func renew(staleToken: String?) async throws -> String {
        // Re-read right before renewing: Claude Code may have just renewed it itself.
        var creds = try loadClaudeCreds()
        if let t = creds.accessToken, t != staleToken,
           let exp = creds.expiresAt, exp > Date().addingTimeInterval(5 * 60) { return t }
        guard let refresh = creds.refreshToken else { throw FetchError.renewFailed }

        var req = URLRequest(url: oauthTokenURL, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "grant_type": "refresh_token", "refresh_token": refresh, "client_id": oauthClientID,
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = j["access_token"] as? String else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] ?? "?"
            logLine("Login renewal failed: HTTP \(code), error=\(msg)")
            throw FetchError.renewFailed
        }
        var oauth = creds.oauth
        oauth["accessToken"] = access
        if let r = j["refresh_token"] as? String { oauth["refreshToken"] = r }
        if let secs = num(j["expires_in"]) { oauth["expiresAt"] = Int((Date().timeIntervalSince1970 + secs) * 1000) }
        if let scope = j["scope"] as? String { oauth["scopes"] = scope.split(separator: " ").map(String.init) }
        creds.root["claudeAiOauth"] = oauth
        do {
            try saveClaudeCreds(creds)
        } catch {
            logLine("Login renewed but saving it FAILED; run `claude` once to log in again")
            throw error
        }
        logLine("Login renewed; valid until \(creds.expiresAt.map { "\($0)" } ?? "?")")
        return access
    }
}

func fetchClaude() async -> ProviderUsage {
    var u = ProviderUsage(brand: .claude)
    do {
        let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
        func headers(_ t: String) -> [String: String] {
            ["Authorization": "Bearer \(t)", "anthropic-beta": "oauth-2025-04-20", "Accept": "application/json"]
        }
        var token = try await ClaudeAuth.shared.token()
        let j: [String: Any]
        do {
            j = try await getJSON(usageURL, headers: headers(token))
        } catch FetchError.http(401) {
            // Token was rejected before its expiry time: renew once and retry.
            token = try await ClaudeAuth.shared.token(forceRenew: true)
            j = try await getJSON(usageURL, headers: headers(token))
        }
        for (key, label) in [("five_hour", "5h"), ("seven_day", "7d")] {
            guard let w = j[key] as? [String: Any] else { continue }
            let used = num(w["utilization"]) ?? 0
            u.windows.append(UsageWindow(label: label, usedPercent: min(100, max(0, used)), resetsAt: parseDate(w["resets_at"])))
        }
        if u.windows.isEmpty { u.error = "no data"; logLine("Claude: no usage windows in reply, keys: \(j.keys.sorted())") }
        else { logLine("Claude OK: " + u.windows.map { "\($0.label) \(Int($0.usedPercent))% used" }.joined(separator: ", ")) }
    } catch {
        u.error = describe(error)
        logLine("Claude fetch failed: \(error)")
    }
    return u
}

// MARK: - ChatGPT (via the Codex CLI login, only if ~/.codex/auth.json exists)

private func windowLabel(_ seconds: Double) -> String {
    if seconds >= 86400 * 6 { return "7d" }
    if seconds >= 86400 { return "\(Int((seconds / 86400).rounded()))d" }
    if seconds > 0 { return "\(Int((seconds / 3600).rounded()))h" }
    return ""
}

// The Codex CLI keeps its ChatGPT login in ~/.codex/auth.json. Its access token runs out
// after a while; UsageBar renews it the same way Codex does (refresh token ->
// auth.openai.com) and writes it back, holding Codex's ~/.codex/auth.lock while it does.

private let codexAuthPath = NSHomeDirectory() + "/.codex/auth.json"
private let codexLockPath = NSHomeDirectory() + "/.codex/auth.lock"
private let openaiTokenURL = URL(string: "https://auth.openai.com/oauth/token")!
private let codexClientID = "app_EMoamEEZ73f0CkXaXp7hrann"  // Codex CLI's public OAuth client

private func loadCodexAuth() -> [String: Any]? {
    guard let data = FileManager.default.contents(atPath: codexAuthPath),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tokens = j["tokens"] as? [String: Any], tokens["access_token"] is String else { return nil }
    return j
}

/// Expiry time from a JWT access token's `exp` claim.
private func jwtExpiry(_ token: String) -> Date? {
    let parts = token.split(separator: ".")
    guard parts.count >= 2 else { return nil }
    var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b64.count % 4 != 0 { b64 += "=" }
    guard let data = Data(base64Encoded: b64),
          let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let exp = num(claims["exp"]) else { return nil }
    return Date(timeIntervalSince1970: exp)
}

/// Runs `body` while holding Codex's auth lock (waits up to ~5 s for it).
private func withCodexLock<T>(_ body: () async throws -> T) async throws -> T {
    let fd = open(codexLockPath, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { return try await body() }
    defer { close(fd) }
    var locked = false
    for _ in 0..<50 {
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { locked = true; break }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    defer { if locked { flock(fd, LOCK_UN) } }
    return try await body()
}

/// Writes auth.json atomically, keeping it private to you (0600).
private func saveCodexAuth(_ j: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys])
    let tmp = codexAuthPath + ".usagebar-tmp"
    guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]),
          rename(tmp, codexAuthPath) == 0 else {
        try? FileManager.default.removeItem(atPath: tmp)
        throw FetchError.saveFailed
    }
}

actor ChatGPTAuth {
    static let shared = ChatGPTAuth()
    private var inFlight: Task<[String: Any], Error>?
    /// `open UsageBar.app --args --renew-chatgpt-now` renews once at start (for testing renewal).
    private var renewOnceAtStart = CommandLine.arguments.contains("--renew-chatgpt-now")

    /// Returns the tokens section of a working login, renewing it when it has run out (or is about to).
    func tokens(forceRenew: Bool = false) async throws -> [String: Any] {
        let forceRenew = forceRenew || renewOnceAtStart
        renewOnceAtStart = false
        guard let auth = loadCodexAuth(), let tokens = auth["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String else { throw FetchError.noLogin }
        let fresh = jwtExpiry(access).map { $0 > Date().addingTimeInterval(5 * 60) } ?? true
        if fresh && !forceRenew { return tokens }
        if let t = inFlight { return try await t.value }
        let task = Task { try await withCodexLock { try await ChatGPTAuth.renew(staleToken: access) } }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private static func renew(staleToken: String) async throws -> [String: Any] {
        // Re-read under the lock: Codex may have just renewed it itself.
        guard var auth = loadCodexAuth(), var tokens = auth["tokens"] as? [String: Any] else { throw FetchError.noLogin }
        if let a = tokens["access_token"] as? String, a != staleToken,
           let exp = jwtExpiry(a), exp > Date().addingTimeInterval(5 * 60) { return tokens }
        guard let refresh = tokens["refresh_token"] as? String else { throw FetchError.renewFailed }

        var req = URLRequest(url: openaiTokenURL, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "client_id": codexClientID, "grant_type": "refresh_token",
            "refresh_token": refresh, "scope": "openid profile email",
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = j["access_token"] as? String else {
            let err = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] ?? "?"
            logLine("ChatGPT login renewal failed: HTTP \(code), error=\(err)")
            throw FetchError.renewFailed
        }
        tokens["access_token"] = access
        if let r = j["refresh_token"] as? String { tokens["refresh_token"] = r }
        if let id = j["id_token"] as? String { tokens["id_token"] = id }
        auth["tokens"] = tokens
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        auth["last_refresh"] = f.string(from: Date())
        do {
            try saveCodexAuth(auth)
        } catch {
            logLine("ChatGPT login renewed but saving it FAILED; run `codex` once to log in again")
            throw error
        }
        logLine("ChatGPT login renewed; valid until \(jwtExpiry(access).map { "\($0)" } ?? "?")")
        return tokens
    }
}

/// Returns nil when there's no ChatGPT login to show (no Codex, or Codex uses an API key).
func fetchChatGPT() async -> ProviderUsage? {
    guard loadCodexAuth() != nil else { return nil }
    var u = ProviderUsage(brand: .chatgpt)
    do {
        let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
        func headers(_ t: [String: Any]) -> [String: String] {
            var h = ["Authorization": "Bearer \(t["access_token"] as? String ?? "")",
                     "Accept": "application/json", "User-Agent": "codex_cli_rs"]
            if let acc = t["account_id"] as? String { h["ChatGPT-Account-Id"] = acc }
            return h
        }
        var tokens = try await ChatGPTAuth.shared.tokens()
        let r: [String: Any]
        do {
            r = try await getJSON(usageURL, headers: headers(tokens))
        } catch FetchError.http(401) {
            // Token was rejected before its expiry time: renew once and retry.
            tokens = try await ChatGPTAuth.shared.tokens(forceRenew: true)
            r = try await getJSON(usageURL, headers: headers(tokens))
        }
        let rl = r["rate_limit"] as? [String: Any] ?? [:]
        for key in ["primary_window", "secondary_window"] {
            guard let w = rl[key] as? [String: Any] else { continue }
            let used = num(w["used_percent"]) ?? 0
            var reset = parseDate(w["reset_at"])
            if reset == nil, let after = num(w["reset_after_seconds"]) { reset = Date().addingTimeInterval(after) }
            u.windows.append(UsageWindow(label: windowLabel(num(w["limit_window_seconds"]) ?? 0),
                                         usedPercent: min(100, max(0, used)), resetsAt: reset))
        }
        if u.windows.isEmpty { u.error = "no data"; logLine("ChatGPT: no usage windows in reply, keys: \(r.keys.sorted())") }
        else { logLine("ChatGPT OK: " + u.windows.map { "\($0.label) \(Int($0.usedPercent))% used" }.joined(separator: ", ")) }
    } catch {
        u.error = describe(error, cli: "codex")
        logLine("ChatGPT fetch failed: \(error)")
    }
    return u
}

func fetchAll() async -> [ProviderUsage] {
    async let chatgpt = fetchChatGPT()
    async let claude = fetchClaude()
    var result: [ProviderUsage] = []
    result.append(await claude)
    if let c = await chatgpt { result.append(c) }
    return result
}

// MARK: - Drawing

private let gray = NSColor(white: 0.72, alpha: 1)
private let claudeOrange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)

private func appIcon(_ path: String) -> NSImage? {
    FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
}
private let claudeAppIcon = appIcon("/Applications/Claude.app")
private let chatgptAppIcon = appIcon("/Applications/ChatGPT.app")

/// Colour by how much is remaining (the number shown is how much is used).
func levelColor(used: Double, stale: Bool) -> NSColor {
    if stale { return gray }
    let remaining = 100 - used
    if remaining > 60 { return NSColor(srgbRed: 0.40, green: 0.85, blue: 0.40, alpha: 1) }  // green
    if remaining >= 30 { return NSColor(srgbRed: 0.98, green: 0.85, blue: 0.25, alpha: 1) } // yellow
    if remaining >= 10 { return NSColor(srgbRed: 0.99, green: 0.58, blue: 0.20, alpha: 1) } // orange
    return NSColor(srgbRed: 0.97, green: 0.30, blue: 0.30, alpha: 1)                        // red
}

func drawIcon(_ brand: Brand, in r: NSRect) {
    let bg = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
    // Use the real icon from the installed Claude / ChatGPT app; macOS app icons have
    // ~10% transparent padding, so draw slightly larger to fill the slot.
    if let icon = brand == .claude ? claudeAppIcon : chatgptAppIcon {
        icon.draw(in: r.insetBy(dx: -r.width * 0.1, dy: -r.height * 0.1))
        return
    }
    switch brand {
    case .claude:
        claudeOrange.setFill(); bg.fill()
        let c = NSPoint(x: r.midX, y: r.midY)
        let rays = NSBezierPath()
        for k in 0..<12 {
            let a = Double(k) * .pi / 6
            let inner: CGFloat = 1.5, outer: CGFloat = k % 2 == 0 ? 7.5 : 6
            rays.move(to: NSPoint(x: c.x + inner * cos(a), y: c.y + inner * sin(a)))
            rays.line(to: NSPoint(x: c.x + outer * cos(a), y: c.y + outer * sin(a)))
        }
        rays.lineWidth = 1.8
        rays.lineCapStyle = .round
        NSColor.white.setStroke(); rays.stroke()
    case .chatgpt:
        NSColor(white: 0.96, alpha: 1).setFill(); bg.fill()
        let c = NSPoint(x: r.midX, y: r.midY)
        let hex = NSBezierPath()
        for k in 0..<6 {
            let a = Double(k) * .pi / 3 + .pi / 6
            let p = NSPoint(x: c.x + 6.5 * cos(a), y: c.y + 6.5 * sin(a))
            k == 0 ? hex.move(to: p) : hex.line(to: p)
        }
        hex.close()
        hex.lineWidth = 1.8
        hex.lineJoinStyle = .round
        NSColor.black.setStroke(); hex.stroke()
    }
}

final class UsageView: NSView {
    var providers: [ProviderUsage] = [] { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var onTap: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() { onTap?() }

    override var intrinsicContentSize: NSSize { NSSize(width: layout(draw: false), height: 30) }
    override func draw(_ dirtyRect: NSRect) { _ = layout(draw: true) }

    /// Lays everything out left to right; draws when `draw` is true. Returns total width.
    private func layout(draw: Bool) -> CGFloat {
        var x: CGFloat = 8
        let midY: CGFloat = bounds.height > 0 ? bounds.midY : 15

        func text(_ s: String, _ font: NSFont, _ color: NSColor) {
            let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
            let size = a.size()
            if draw { a.draw(at: NSPoint(x: x, y: midY - size.height / 2)) }
            x += ceil(size.width)
        }

        if providers.isEmpty { text("Loading usage…", .systemFont(ofSize: 14, weight: .medium), gray) }

        for (i, p) in providers.enumerated() {
            if i > 0 { x += 24 }
            if draw { drawIcon(p.brand, in: NSRect(x: x, y: midY - 10, width: 20, height: 20)) }
            x += 20 + 10
            if let err = p.error {
                text(err, .systemFont(ofSize: 14, weight: .medium), gray)
                continue
            }
            for (j, w) in p.windows.enumerated() {
                if j > 0 { x += 14 }
                text(w.label, .systemFont(ofSize: 12, weight: .medium), gray)
                x += 5
                let color = levelColor(used: w.usedPercent, stale: p.stale)
                text("\(p.stale ? "~" : "")\(Int(w.usedPercent.rounded()))%", .systemFont(ofSize: 16, weight: .bold), color)
                x += 6
                let barW: CGFloat = 44, barH: CGFloat = 6
                if draw {
                    let track = NSRect(x: x, y: midY - barH / 2, width: barW, height: barH)
                    NSColor(white: 1, alpha: 0.14).setFill()
                    NSBezierPath(roundedRect: track, xRadius: barH / 2, yRadius: barH / 2).fill()
                    let fill = NSRect(x: x, y: track.minY, width: max(barH, barW * CGFloat(w.usedPercent) / 100), height: barH)
                    color.setFill()
                    NSBezierPath(roundedRect: fill, xRadius: barH / 2, yRadius: barH / 2).fill()
                }
                x += barW
                if w.resetsAt != nil {  // no reset time (e.g. no 5h session running): show nothing
                    x += 8
                    text(countdown(w.resetsAt), .monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .white)
                }
            }
        }
        return x + 8
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    private let barID = NSTouchBarItem.Identifier("app.usagebar.main")
    private let trayID = NSTouchBarItem.Identifier("app.usagebar.tray")
    private let usageView = UsageView(frame: .zero)
    private var touchBar: NSTouchBar!
    private var trayItem: NSCustomTouchBarItem!
    private var statusItem: NSStatusItem!
    private var timers: [Timer] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        touchBar = NSTouchBar()
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [barID]

        usageView.onTap = { [weak self] in self?.hideBar() }

        // Control Strip button that brings the bar back.
        trayItem = NSCustomTouchBarItem(identifier: trayID)
        let button = NSButton(title: "", target: self, action: #selector(showBar))
        button.attributedTitle = NSAttributedString(string: "✳︎", attributes: [
            .foregroundColor: claudeOrange, .font: NSFont.systemFont(ofSize: 18, weight: .bold)])
        if let icon = claudeAppIcon?.copy() as? NSImage {
            icon.size = NSSize(width: 26, height: 26)
            button.image = icon
            button.imagePosition = .imageOnly
            button.isBordered = false
        }
        trayItem.view = button
        NSTouchBarItem.addSystemTrayItem(trayItem)
        dfrSymbol("DFRElementSetControlStripPresenceForIdentifier", PresenceFn.self)?(trayID.rawValue as CFString, true)
        dfrSymbol("DFRSystemModalShowsCloseBoxWhenFrontMost", CloseBoxFn.self)?(false)

        // Menu bar item, mainly so you can refresh or quit.
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "✳︎ …"
        let menu = NSMenu()
        menu.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Refresh Now", action: #selector(refresh), keyEquivalent: "r").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit UsageBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        showBar()
        refresh()
        timers.append(Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.refresh() })
        timers.append(Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.usageView.needsDisplay = true })
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        // Keep the bar on screen: re-show after app switches, wake, and every 10 seconds.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(autoShow), name: name, object: nil)
        }
        timers.append(Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.autoShow() })
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == barID else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = usageView
        return item
    }

    /// When you tap the bar it hides until this time, then comes back on its own.
    private var hiddenUntil = Date.distantPast

    @objc func showBar() {
        hiddenUntil = .distantPast
        NSTouchBar.presentSystemModalTouchBar(touchBar, placement: 1, systemTrayItemIdentifier: trayID)
    }

    /// Seconds the normal Touch Bar stays after you tap the usage bar.
    private let hideSeconds: TimeInterval = 5
    private var comeBackTimer: Timer?

    @objc func hideBar() {
        hiddenUntil = Date().addingTimeInterval(hideSeconds)
        NSTouchBar.minimizeSystemModalTouchBar(touchBar)
        comeBackTimer?.invalidate()
        comeBackTimer = Timer.scheduledTimer(withTimeInterval: hideSeconds, repeats: false) { [weak self] _ in
            self?.autoShow()
        }
    }

    /// Puts the bar back if macOS or another app took the Touch Bar over.
    @objc func autoShow() {
        guard Date() >= hiddenUntil else { return }
        NSTouchBar.presentSystemModalTouchBar(touchBar, placement: 1, systemTrayItemIdentifier: trayID)
    }

    @objc func refresh() {
        Task.detached {
            let fetched = await fetchAll()
            await MainActor.run {
                var result = fetched
                // If a fetch fails, keep the last known numbers, shown grey with "~".
                for i in result.indices where result[i].error != nil {
                    if let old = self.usageView.providers.first(where: { $0.brand == result[i].brand }), !old.windows.isEmpty {
                        result[i] = ProviderUsage(brand: old.brand, windows: old.windows, error: nil, stale: true)
                    }
                }
                self.usageView.providers = result
                if let claude = result.first(where: { $0.brand == .claude }), let left = claude.windows.map(\.usedPercent).max() {
                    self.statusItem.button?.title = "✳︎ \(Int(left.rounded()))%"
                } else {
                    self.statusItem.button?.title = "✳︎ –"
                }
            }
        }
    }
}

// `UsageBar --once` prints the numbers and exits (handy for checking it works).
if CommandLine.arguments.contains("--once") {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        for p in await fetchAll() {
            let name = "Claude"
            if let e = p.error { print("\(name): \(e)") }
            for w in p.windows { print("\(name) \(w.label): \(Int(w.usedPercent.rounded()))% used, resets in \(countdown(w.resetsAt))") }
        }
        done.signal()
    }
    done.wait()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
