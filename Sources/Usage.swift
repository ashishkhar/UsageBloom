import Foundation
import Security
import CommonCrypto

/// One quota window: remaining % plus where you "should" be if you spread usage evenly.
struct Window {
    var left: Double            // 0...100 remaining
    var reset: Date?
    var duration: TimeInterval  // window length in seconds
    /// Remaining right now: a window whose reset time has passed is full again,
    /// even if the last fetch was before the reset.
    var current: Double {
        if let r = reset, r < Date() { return 100 }
        return left
    }
    /// Ideal remaining fraction right now (time left / window length), 0...1.
    var pace: Double? {
        guard let r = reset, duration > 0, r > Date() else { return nil }
        return max(0, min(1, r.timeIntervalSinceNow / duration))
    }
}

struct Meter {
    var h: Window?      // 5-hour (Codex: primary window)
    var wk: Window?     // weekly
    var mo: Window?     // monthly (Cursor billing cycle)
    var source = ""
    var tags = ("H", "WK")   // labels for the h / wk slots
    var hasData: Bool { h != nil || wk != nil || mo != nil }
}

enum Provider: Int, CaseIterable {
    case claude, codex, cursor, gemini
    var appName: String { ["Claude", "ChatGPT", "Cursor", "Antigravity"][rawValue] }
    var title: String { ["Claude", "Codex", "Cursor", "Gemini · Antigravity"][rawValue] }
    var iconName: String { ["claude", "codex", "cursor", "antigravity"][rawValue] }
    var bundleID: String { ["com.anthropic.claudefordesktop", "com.openai.codex", "com.todesktop.230313mzl4w4u92", "com.google.antigravity"][rawValue] }
}

typealias Snapshot = [Provider: Meter]

/// Reads usage straight from each installed provider's own login.
/// Falls back to T3 Code's cached limits only when the direct call fails.
final class UsageStore {
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let lock = NSLock()
    private var snap: Snapshot = [:]
    private var busy = Set<Provider>()
    private var cursorKey: Data?
    private var lastDirect: [Provider: Date] = [:]
    private var lastSource: [Provider: String] = [:]

    private func direct(_ p: Provider, _ m: Meter?) -> Meter? {
        if m != nil { lock.lock(); lastDirect[p] = Date(); lock.unlock() }
        return m
    }

    /// T3's cache is only used when we haven't had a direct reading for 15 minutes;
    /// a transient API error (429, offline) keeps the last direct numbers instead.
    private func fallback(_ p: Provider, _ m: Meter?) -> Meter? {
        lock.lock(); defer { lock.unlock() }
        if let d = lastDirect[p], Date().timeIntervalSince(d) < 900 { return nil }
        return m
    }
    private var keychainDenied = false
    var cursorKeychainDenied: Bool {
        get { lock.lock(); defer { lock.unlock() }; return keychainDenied }
        set { lock.lock(); keychainDenied = newValue; lock.unlock() }
    }

    var snapshot: Snapshot { lock.lock(); defer { lock.unlock() }; return snap }

    /// Blocking; call off the main thread.
    func refresh(_ p: Provider) {
        lock.lock()
        if busy.contains(p) { lock.unlock(); return }
        busy.insert(p); lock.unlock()
        defer { lock.lock(); busy.remove(p); lock.unlock() }
        let m: Meter?
        switch p {
        case .claude: m = direct(p, claudeDirect()) ?? fallback(p, claudeFromT3())
        case .codex: m = direct(p, codexDirect())
        case .cursor:
            // Show something right away while macOS may be asking about the keychain.
            if snapshot[.cursor] == nil, let quick = cursorFromT3() { lock.lock(); snap[.cursor] = quick; lock.unlock() }
            m = direct(p, cursorDirect()) ?? fallback(p, cursorFromT3())
        case .gemini: m = direct(p, geminiDirect())
        }
        if let m {
            lock.lock()
            let changed = m.source != lastSource[p]
            lastSource[p] = m.source
            lock.unlock()
            if changed { log("\(p): \(m.source)") }
        }
        lock.lock()
        if let m { snap[p] = m }
        else if let last = lastDirect[p], Date().timeIntervalSince(last) < 900, var cached = snap[p] {
            cached.source = "Last reading · retrying"
            snap[p] = cached
        } else { snap[p] = nil }
        lock.unlock()
    }

    // MARK: - Claude: Claude Code's keychain login → api.anthropic.com/api/oauth/usage

    private func claudeDirect() -> Meter? {
        guard let raw = run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"], timeout: 8),
              let obj = json(raw) as? [String: Any],
              let oauth = obj["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else { return nil }
        if let exp = (oauth["expiresAt"] as? NSNumber)?.doubleValue, exp / 1000 < Date().timeIntervalSince1970 { return nil }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("claude-code/usage-bloom", forHTTPHeaderField: "User-Agent")
        guard let body = http(req), let o = json(body) as? [String: Any] else { return nil }
        func win(_ key: String, _ dur: TimeInterval) -> Window? {
            guard let w = o[key] as? [String: Any], let u = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
            return window(used: u, reset: parseISO(w["resets_at"] as? String), duration: dur)
        }
        var m = Meter(source: "Claude Code login")
        m.h = win("five_hour", 5 * 3600)
        m.wk = win("seven_day", 7 * 86400)
        return m.hasData ? m : nil
    }

    private func claudeFromT3() -> Meter? {
        guard let obj = jsonFile(".t3/caches/claudeAgent.json") else { return nil }
        var m = Meter(source: "T3 cache")
        for w in windows(obj) {
            guard let u = (w["usedPercent"] as? NSNumber)?.doubleValue else { continue }
            let reset = parseISO(w["resetsAt"] as? String)
            let mins = (w["windowDurationMins"] as? NSNumber)?.doubleValue ?? 0
            let kind = (w["kind"] as? String ?? "").lowercased()
            if kind == "session" || mins == 300 { m.h = window(used: u, reset: reset, duration: 5 * 3600) }
            else if kind == "weekly" || mins == 10080 { m.wk = window(used: u, reset: reset, duration: 7 * 86400) }
        }
        return m.hasData ? m : nil
    }

    // MARK: - Codex: ~/.codex/auth.json → chatgpt.com/backend-api/wham/usage

    private func codexDirect() -> Meter? {
        let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".codex")
        guard let d = try? Data(contentsOf: codexHome.appendingPathComponent("auth.json")),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let tokens = obj["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String else { return nil }
        var req = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
        req.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        if let acct = tokens["account_id"] as? String { req.setValue(acct, forHTTPHeaderField: "ChatGPT-Account-Id") }
        req.setValue("codex_cli_rs", forHTTPHeaderField: "User-Agent")
        guard let body = http(req), let o = json(body) as? [String: Any],
              let rl = o["rate_limit"] as? [String: Any] else { return nil }
        func win(_ key: String) -> Window? {
            guard let w = rl[key] as? [String: Any], let u = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let dur = (w["limit_window_seconds"] as? NSNumber)?.doubleValue ?? 0
            var reset: Date?
            if let at = (w["reset_at"] as? NSNumber)?.doubleValue { reset = Date(timeIntervalSince1970: at) }
            else if let after = (w["reset_after_seconds"] as? NSNumber)?.doubleValue { reset = Date().addingTimeInterval(after) }
            return window(used: u, reset: reset, duration: dur)
        }
        var m = Meter(source: "Codex login")
        m.h = win("primary_window")
        m.wk = win("secondary_window")
        return m.hasData ? m : nil
    }

    // MARK: - Cursor: Cursor's own (safe-storage encrypted) login → api2.cursor.sh

    private func cursorDirect() -> Meter? {
        guard let token = cursorToken() else { return nil }
        var req = URLRequest(url: URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage")!)
        req.httpMethod = "POST"
        req.httpBody = Data("{}".utf8)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let body = http(req), let o = json(body) as? [String: Any] else { return nil }
        let end = deepValue(o, "billingCycleEnd").flatMap(dateFrom)
        let start = deepValue(o, "billingCycleStart").flatMap(dateFrom)
        let dur = (start != nil && end != nil) ? end!.timeIntervalSince(start!) : 30 * 86400
        return cursorMeter(auto: deepNumber(o, "autoPercentUsed"), api: deepNumber(o, "apiPercentUsed"),
                           total: deepNumber(o, "totalPercentUsed"), reset: end, duration: dur, source: "Cursor login")
    }

    /// Cursor stores its access token as "cursor-safe-storage:v1:<base64>", an
    /// Electron/Chromium safeStorage blob ("v10" + AES-128-CBC). The key lives in
    /// the "Cursor Safe Storage" keychain item — macOS asks once ("Always Allow").
    private func cursorToken() -> String? {
        let db = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb").path
        guard let raw = run("/usr/bin/sqlite3", ["-readonly", db, "select value from ItemTable where key='cursorAuth/accessToken'"], timeout: 5)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let prefix = "cursor-safe-storage:v1:"
        guard raw.hasPrefix(prefix) else { return raw } // older Cursor builds stored it in plain text
        guard let blob = Data(base64Encoded: String(raw.dropFirst(prefix.count))) else { return nil }
        if cursorKey == nil {
            if cursorKeychainDenied { return nil }
            guard let pass = keychainPassword(service: "Cursor Safe Storage") else {
                cursorKeychainDenied = true
                log("cursor: keychain key not available (denied or missing) — using T3 cache; menu → Refresh now retries")
                return nil
            }
            cursorKey = pbkdf2(pass, salt: "saltysalt", rounds: 1003, length: 16)
        }
        guard let key = cursorKey else { return nil }
        let payload = blob.starts(with: Data("v10".utf8)) || blob.starts(with: Data("v11".utf8)) ? blob.dropFirst(3) : blob[...]
        guard let plain = aesCBCDecrypt(Data(payload), key: key, iv: Data(repeating: 0x20, count: 16)) else {
            log("cursor: could not decrypt the access token")
            cursorKey = nil
            return nil
        }
        return String(data: plain, encoding: .utf8)
    }

    private func cursorFromT3() -> Meter? {
        guard let obj = jsonFile(".t3/caches/cursor.json") else { return nil }
        var used: [String: Double] = [:]
        var reset: Date?
        var mins: Double = 43200
        for w in windows(obj) {
            guard let u = (w["usedPercent"] as? NSNumber)?.doubleValue else { continue }
            used[(w["id"] as? String ?? "").lowercased()] = u
            reset = reset ?? parseISO(w["resetsAt"] as? String)
            mins = (w["windowDurationMins"] as? NSNumber)?.doubleValue ?? mins
        }
        return cursorMeter(auto: used["autopercentused"], api: used["apipercentused"], total: used["totalpercentused"],
                           reset: reset, duration: mins * 60, source: "T3 cache")
    }

    /// Cursor has two monthly pools: "Cursor models" (Auto/Composer) and "Other models" (API).
    private func cursorMeter(auto: Double?, api: Double?, total: Double?, reset: Date?, duration: TimeInterval, source: String) -> Meter? {
        var m = Meter(source: source)
        if auto != nil || api != nil {
            m.tags = ("CUR", "OTH")
            m.h = auto.map { window(used: $0, reset: reset, duration: duration) }
            m.wk = api.map { window(used: $0, reset: reset, duration: duration) }
        } else if let total {
            m.mo = window(used: total, reset: reset, duration: duration)
        }
        return m.hasData ? m : nil
    }

    // MARK: - Gemini: Antigravity CLI `usage --json` on your installed Antigravity login

    private func geminiDirect() -> Meter? {
        for bin in antigravityBinaries() {
            guard let out = run(bin, ["usage", "--json"], timeout: 25), let o = json(out) as? [String: Any] else { continue }
            var m = Meter(source: "Antigravity login")
            // Newer CLIs: {"response": "Gemini Models\tWeekly Limit Remaining\t29%\t<reset>\n..."}
            if let text = o["response"] as? String {
                for line in text.split(separator: "\n") {
                    let f = line.split(separator: "\t").map(String.init)
                    guard f.count >= 3, f[0].lowercased().contains("gemini") else { continue } // never the Claude/GPT pool
                    guard let left = Double(f[2].replacingOccurrences(of: "%", with: "")), left.isFinite else { continue }
                    let reset = f.count > 3 ? parseISO(f[3]) : nil
                    if f[1].lowercased().contains("five") || f[1].contains("5h") { m.h = window(left: left, reset: reset, duration: 5 * 3600) }
                    else if f[1].lowercased().contains("week") { m.wk = window(left: left, reset: reset, duration: 7 * 86400) }
                }
            }
            // Older shape: command.data.groups[].buckets[]
            if let groups = ((o["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]] {
                for g in groups where (g["name"] as? String ?? "").lowercased().contains("gemini") {
                    for b in g["buckets"] as? [[String: Any]] ?? [] {
                        guard let frac = (b["remaining_fraction"] as? NSNumber)?.doubleValue else { continue }
                        let reset = parseISO((b["reset_time"] ?? b["resets_at"]) as? String)
                        let w = (b["window"] as? String ?? "").lowercased()
                        if w == "5h" { m.h = window(left: frac * 100, reset: reset, duration: 5 * 3600) }
                        else if w == "weekly" { m.wk = window(left: frac * 100, reset: reset, duration: 7 * 86400) }
                    }
                }
            }
            if m.hasData { return m }
        }
        return nil
    }

    /// The installed `agy` first; if it predates `usage`, the newest Antigravity CLI on disk.
    private func antigravityBinaries() -> [String] {
        var out: [String] = []
        let fm = FileManager.default
        for p in [home.appendingPathComponent(".local/bin/agy").path, "/opt/homebrew/bin/agy", "/usr/local/bin/agy"] where fm.isExecutableFile(atPath: p) { out.append(p) }
        let roots = [home.appendingPathComponent(".t3/tools/antigravity-acp/darwin-arm64/versions"),
                     home.appendingPathComponent(".gemini/antigravity-cli/updater")]
        var found: [(String, Date)] = []
        for root in roots {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for case let u as URL in e where u.lastPathComponent == "antigravity" || u.lastPathComponent == "agy" {
                if fm.isExecutableFile(atPath: u.path) {
                    found.append((u.path, (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast))
                }
            }
        }
        out += found.sorted { $0.1 > $1.1 }.map { $0.0 }
        return out
    }

    // MARK: - helpers

    private func window(used: Double, reset: Date?, duration: TimeInterval) -> Window {
        window(left: 100 - used, reset: reset, duration: duration)
    }

    private func window(left: Double, reset: Date?, duration: TimeInterval) -> Window {
        var l = max(0, min(100, left))
        var r = reset
        if let rr = r, rr.timeIntervalSince1970 < 86400 { r = nil }  // "1970" = window not started
        else if let rr = r, rr < Date() { l = 100 }                   // window already reset
        return Window(left: l, reset: r, duration: duration)
    }

    private func windows(_ obj: [String: Any]) -> [[String: Any]] {
        ((obj["usageLimits"] as? [String: Any])?["windows"] as? [[String: Any]]) ?? []
    }

    private func jsonFile(_ rel: String) -> [String: Any]? {
        guard let d = try? Data(contentsOf: home.appendingPathComponent(rel)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    private func json(_ s: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(s.utf8)) }

    private func deepValue(_ o: Any, _ key: String) -> Any? {
        if let d = o as? [String: Any] {
            if let v = d[key] { return v }
            for v in d.values { if let f = deepValue(v, key) { return f } }
        } else if let a = o as? [Any] {
            for v in a { if let f = deepValue(v, key) { return f } }
        }
        return nil
    }

    private func deepNumber(_ o: Any, _ key: String) -> Double? {
        let v = deepValue(o, key)
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private func dateFrom(_ v: Any) -> Date? {
        if let s = v as? String {
            if let n = Double(s) { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
            return parseISO(s)
        }
        if let n = (v as? NSNumber)?.doubleValue { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
        return nil
    }

    // Keep responses out of the shared disk cache. A timed-out completion never
    // races the consumer or supplies a response to a subsequent refresh.
    private static let session = URLSession(configuration: .ephemeral)
    private final class Response: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var body: String?
    }

    private func http(_ req: URLRequest) -> String? {
        var request = req
        request.timeoutInterval = 15
        let host = request.url?.host ?? "provider"
        let result = Response()
        let task = Self.session.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if (200..<300).contains(status), let data { result.body = String(data: data, encoding: .utf8) }
            if result.body == nil { log("http \(host): \(status)") }
            result.ready.signal()
        }
        task.resume()
        guard result.ready.wait(timeout: .now() + 20) == .success else {
            task.cancel()
            log("http \(host): timed out")
            return nil
        }
        return result.body
    }

    private func run(_ path: String, _ args: [String], timeout: TimeInterval) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func keychainPassword(service: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        guard status == errSecSuccess, let d = out as? Data else { log("keychain \(service): status \(status)"); return nil }
        return String(data: d, encoding: .utf8)
    }

    private func pbkdf2(_ pass: String, salt: String, rounds: UInt32, length: Int) -> Data? {
        var key = Data(repeating: 0, count: length)
        let p = Array(pass.utf8), s = Array(salt.utf8)
        let rc = key.withUnsafeMutableBytes { kb in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass, p.count, s, s.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), rounds,
                                 kb.bindMemory(to: UInt8.self).baseAddress, length)
        }
        return rc == kCCSuccess ? key : nil
    }

    private func aesCBCDecrypt(_ data: Data, key: Data, iv: Data) -> Data? {
        var out = Data(repeating: 0, count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let outCount = out.count
        let rc = out.withUnsafeMutableBytes { ob in
            data.withUnsafeBytes { db in key.withUnsafeBytes { kb in iv.withUnsafeBytes { ib in
                CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES128), CCOptions(kCCOptionPKCS7Padding),
                        kb.baseAddress, key.count, ib.baseAddress, db.baseAddress, data.count,
                        ob.baseAddress, outCount, &moved)
            } } }
        }
        guard rc == kCCSuccess else { return nil }
        return out.prefix(moved)
    }
}

private let isoFrac: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
}()
private let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
}()

func parseISO(_ s: String?) -> Date? {
    guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
    if let d = isoFrac.date(from: s) ?? isoPlain.date(from: s) { return d }
    // "+00:00" offsets with microseconds (Python / Anthropic style)
    let trimmed = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    return isoPlain.date(from: trimmed)
}
