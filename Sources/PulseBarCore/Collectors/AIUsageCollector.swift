import Foundation

/// Local-first, read-only collector for Claude Code CLI, AGY CLI, and Ollama Local.
/// Security guarantees:
/// - Never spawns shell subprocesses.
/// - Never reads credentials, API keys, or *.pbtxt state files.
/// - Refuses symlinks and caps scanned file count & per-file read size.
/// - Ollama queries are strictly locked to loopback http://127.0.0.1:<port>/api/ps with short timeouts.
public final class AIUsageCollector: @unchecked Sendable {
    private static let maxClaudeFilesScanned = 120
    private static let maxClaudeFileReadBytes = 4 * 1024 * 1024 // 4 MB tail cap per JSONL file
    private static let usageKey = Data("\"usage\"".utf8)
    private static let maxOllamaResponseBytes = 65_536
    private static let maxAGYCLIOutputBytes = 65_536
    private let enableAGYCLIExec: Bool

    private let claudeProjectsURL: URL
    private let agyRootURL: URL
    private let agyCLIRootURL: URL
    private let calendar: Calendar

    private var lastSampleTime: Date?
    private var cachedMetrics = AIUsageMetrics()

    private let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE"
        return f
    }()

    public init(
        claudeProjectsURL: URL? = nil,
        agyRootURL: URL? = nil,
        agyCLIRootURL: URL? = nil,
        enableAGYCLIExec: Bool = true
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.claudeProjectsURL = claudeProjectsURL
            ?? home.appendingPathComponent(".claude/projects", isDirectory: true)
        self.agyRootURL = agyRootURL
            ?? home.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        self.agyCLIRootURL = agyCLIRootURL
            ?? home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        self.enableAGYCLIExec = enableAGYCLIExec
        self.calendar = Calendar(identifier: .gregorian)
    }

    public func clearCache() {
        lastSampleTime = nil
        cachedMetrics = AIUsageMetrics()
    }

    public func sample(settings: AppSettings, now: Date = Date(), forceRefresh: Bool = false) -> AIUsageMetrics {
        guard settings.aiTrackingEnabled else {
            var disabled = AIUsageMetrics()
            disabled.isEnabled = false
            cachedMetrics = disabled
            lastSampleTime = now
            return disabled
        }

        if !forceRefresh {
            if settings.aiRefreshInterval == 0, lastSampleTime != nil {
                return cachedMetrics
            }
            if let last = lastSampleTime, now.timeIntervalSince(last) < settings.aiRefreshInterval {
                return cachedMetrics
            }
        }

        var result = AIUsageMetrics()
        result.isEnabled = true
        result.lastUpdated = now

        let dayKeys = last7DayKeys(endingOn: now)
        var claudeByDay = Dictionary(uniqueKeysWithValues: dayKeys.map { ($0.key, 0) })
        var agyByDay = Dictionary(uniqueKeysWithValues: dayKeys.map { ($0.key, 0) })

        if settings.aiClaudeCodeEnabled {
            result.claude = scanClaudeCode(now: now, settings: settings, claudeByDay: &claudeByDay)
        }
        if settings.aiAGYCLIEnabled {
            result.agy = scanAGYCLI(now: now, settings: settings, agyByDay: &agyByDay)
        }
        if settings.aiOllamaEnabled {
            result.ollama = queryOllamaLoopback(port: settings.aiOllamaPort)
        }

        result.daily7d = dayKeys.map { entry in
            DailyTokenBucket(
                id: entry.key,
                label: entry.label,
                claudeTokens: claudeByDay[entry.key] ?? 0,
                agyActivityCount: agyByDay[entry.key] ?? 0
            )
        }

        let minRemaining = min(
            result.claude.isAvailable ? min(result.claude.fiveHourWindow.remainingPercent, result.claude.weeklyWindow.remainingPercent) : 100,
            result.agy.isAvailable ? min(result.agy.fiveHourWindow.remainingPercent, result.agy.weeklyWindow.remainingPercent) : 100
        )
        result.remainingBudgetPercent = minRemaining
        result.isLowBudgetAlert = minRemaining <= Double(settings.aiAlertThresholdPercent)

        cachedMetrics = result
        lastSampleTime = now
        return result
    }

    // MARK: - Strict Loopback Validation (Public for Tests)

    public static func validatedOllamaLoopbackURL(port: Int) -> URL? {
        guard (1_024...65_535).contains(port) else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/api/ps"
        guard let url = components.url, isStrictLoopbackURL(url) else { return nil }
        return url
    }

    public static func isStrictLoopbackURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" else { return false }
        guard let host = url.host?.lowercased() else { return false }
        guard host == "127.0.0.1" || host == "localhost" else { return false }
        guard let port = url.port, (1_024...65_535).contains(port) else { return false }
        return url.user == nil && url.password == nil
    }

    // MARK: - Claude Code CLI Scanner (Read-Only Bounded JSONL)

    private struct ClaudeUsageSample {
        let date: Date
        let dayKey: String
        let input: Int
        let output: Int
        let cacheRead: Int
        var total: Int { input + output }
    }

    private func scanClaudeCode(now: Date, settings: AppSettings, claudeByDay: inout [String: Int]) -> ClaudeCodeStats {
        var stats = ClaudeCodeStats()
        stats.fiveHourWindow = QuotaWindowStats(used: 0, limit: settings.aiClaude5hTokenLimit, resetAt: now.addingTimeInterval(5 * 3600), unitLabel: "tok")
        stats.weeklyWindow = QuotaWindowStats(used: 0, limit: settings.aiClaudeWeeklyTokenLimit, resetAt: nextWeeklyReset(from: now), unitLabel: "tok")

        let fm = FileManager.default
        guard fm.fileExists(atPath: claudeProjectsURL.path) else {
            return stats
        }
        guard !isSymlink(claudeProjectsURL) else {
            return stats
        }
        stats.isAvailable = true

        let fiveHourCutoff = now.addingTimeInterval(-5 * 3600)
        let weeklyCutoff = now.addingTimeInterval(-7 * 86400)
        let dayCutoff = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)) ?? weeklyCutoff
        let todayKey = dayKeyFormatter.string(from: now)

        guard let enumerator = fm.enumerator(
            at: claudeProjectsURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return stats
        }

        var candidateFiles: [(url: URL, mtime: Date, size: Int)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "jsonl" else { continue }
            guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate,
                  mtime >= dayCutoff else {
                continue
            }
            candidateFiles.append((fileURL, mtime, vals.fileSize ?? 0))
        }

        candidateFiles.sort { $0.mtime > $1.mtime }
        let limited = candidateFiles.prefix(Self.maxClaudeFilesScanned)
        var sessionsTodaySet = Set<String>()
        var tokens5h = 0
        var oldest5h: Date?
        var tokensWeek = 0
        var oldestWeek: Date?
        // Claude Code repeats a message's usage on several lines (and in resumed sessions), so keep one per message id.
        var usageByMessage: [String: ClaudeUsageSample] = [:]

        for entry in limited {
            autoreleasepool {
                if entry.mtime > (stats.lastActivity ?? .distantPast) {
                    stats.lastActivity = entry.mtime
                }
                guard let data = readBoundedTail(of: entry.url, fileSize: entry.size, maxBytes: Self.maxClaudeFileReadBytes) else {
                    return
                }

                let isTruncated = entry.size > Self.maxClaudeFileReadBytes
                // Split raw bytes: about 10% faster per scan than splitting Data.
                let lines = data.withUnsafeBytes { bytes in
                    bytes.split(separator: UInt8(ascii: "\n")).map { $0.startIndex..<$0.endIndex }
                }
                let startIndex = (isTruncated && lines.count > 1) ? 1 : 0

                for lineRange in lines[startIndex...] {
                    let line = data[lineRange]
                    guard line.range(of: Self.usageKey) != nil,
                          let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                        continue
                    }

                    let timestampStr = obj["timestamp"] as? String
                    let sampleDate = parseISO(timestampStr) ?? entry.mtime
                    let sampleDayKey = dayKeyFormatter.string(from: sampleDate)

                    let message = obj["message"] as? [String: Any]
                    let usage = (message?["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any])
                    guard let usage else { continue }

                    let inputTok = max(0, (usage["input_tokens"] as? Int) ?? 0)
                    let outputTok = max(0, (usage["output_tokens"] as? Int) ?? 0)
                    let cacheTok = max(0, (usage["cache_read_input_tokens"] as? Int) ?? 0)
                    let sample = ClaudeUsageSample(date: sampleDate, dayKey: sampleDayKey, input: inputTok, output: outputTok, cacheRead: cacheTok)
                    let messageKey = (message?["id"] as? String) ?? "\(entry.url.path)#\(lineRange.lowerBound)"
                    // Early streamed lines can carry partial counts; the largest is the final one.
                    if sample.total >= (usageByMessage[messageKey]?.total ?? 0) {
                        usageByMessage[messageKey] = sample
                    }

                    if sampleDayKey == todayKey {
                        sessionsTodaySet.insert(entry.url.lastPathComponent)
                    }

                    if let modelRaw = message?["model"] as? String, !modelRaw.isEmpty,
                       sampleDate >= (stats.lastActivity ?? .distantPast) || stats.lastModel == "—" {
                        stats.lastModel = StringSanitizer.sanitize(modelRaw, maxLength: 32, fallback: "—")
                    }
                }
            }
        }

        for sample in usageByMessage.values {
            if claudeByDay[sample.dayKey] != nil {
                claudeByDay[sample.dayKey, default: 0] += sample.total
                stats.totalTokens7d += sample.total
            }
            if sample.date >= fiveHourCutoff {
                tokens5h += sample.total
                oldest5h = min(oldest5h ?? sample.date, sample.date)
            }
            if sample.date >= weeklyCutoff {
                tokensWeek += sample.total
                oldestWeek = min(oldestWeek ?? sample.date, sample.date)
            }
            if sample.dayKey == todayKey {
                stats.inputTokensToday += sample.input
                stats.outputTokensToday += sample.output
                stats.cacheReadTokensToday += sample.cacheRead
            }
        }

        stats.sessionsToday = sessionsTodaySet.count
        stats.fiveHourWindow = QuotaWindowStats(
            used: tokens5h,
            limit: settings.aiClaude5hTokenLimit,
            resetAt: oldest5h?.addingTimeInterval(5 * 3600) ?? now.addingTimeInterval(5 * 3600),
            unitLabel: "tok"
        )
        stats.weeklyWindow = QuotaWindowStats(
            used: tokensWeek,
            limit: settings.aiClaudeWeeklyTokenLimit,
            resetAt: oldestWeek?.addingTimeInterval(7 * 86400) ?? nextWeeklyReset(from: now),
            unitLabel: "tok"
        )
        return stats
    }

    // MARK: - AGY CLI Metadata Scanner (No credentials / pbtxt read)

    private func scanAGYCLI(now: Date, settings: AppSettings, agyByDay: inout [String: Int]) -> AGYCLIStats {
        var stats = AGYCLIStats()
        stats.fiveHourWindow = QuotaWindowStats(used: 0, limit: settings.aiAGY5hConvLimit, resetAt: now.addingTimeInterval(5 * 3600), unitLabel: "conv")
        stats.weeklyWindow = QuotaWindowStats(used: 0, limit: settings.aiAGYWeeklyConvLimit, resetAt: nextWeeklyReset(from: now), unitLabel: "conv")

        let fm = FileManager.default
        let hasAppRoot = fm.fileExists(atPath: agyRootURL.path) && !isSymlink(agyRootURL)
        let hasCLIRoot = fm.fileExists(atPath: agyCLIRootURL.path) && !isSymlink(agyCLIRootURL)
        guard hasAppRoot || hasCLIRoot else { return stats }

        stats.isAvailable = true
        let todayKey = dayKeyFormatter.string(from: now)
        let fiveHourCutoff = now.addingTimeInterval(-5 * 3600)
        let weeklyCutoff = now.addingTimeInterval(-7 * 86400)

        var conv5h = 0
        var oldest5h: Date?
        var convWeek = 0
        var oldestWeek: Date?

        let conversationDirs = [
            agyRootURL.appendingPathComponent("conversations", isDirectory: true),
            agyCLIRootURL.appendingPathComponent("conversations", isDirectory: true)
        ]

        for dir in conversationDirs where fm.fileExists(atPath: dir.path) && !isSymlink(dir) {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in items where item.pathExtension.lowercased() == "db" {
                guard let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
                      vals.isSymbolicLink != true,
                      vals.isRegularFile == true else { continue }

                stats.conversationCount += 1
                stats.totalStorageBytes &+= UInt64(max(0, vals.fileSize ?? 0))

                if let mtime = vals.contentModificationDate {
                    if mtime > (stats.lastActivity ?? .distantPast) {
                        stats.lastActivity = mtime
                    }
                    let key = dayKeyFormatter.string(from: mtime)
                    if agyByDay[key] != nil {
                        agyByDay[key, default: 0] += 1
                    }
                    if key == todayKey {
                        stats.activeTodayCount += 1
                    }
                    if mtime >= fiveHourCutoff {
                        conv5h += 1
                        if mtime < (oldest5h ?? .distantFuture) {
                            oldest5h = mtime
                        }
                    }
                    if mtime >= weeklyCutoff {
                        convWeek += 1
                        if mtime < (oldestWeek ?? .distantFuture) {
                            oldestWeek = mtime
                        }
                    }
                }
            }
        }

        stats.fiveHourWindow = QuotaWindowStats(
            used: conv5h,
            limit: settings.aiAGY5hConvLimit,
            resetAt: oldest5h?.addingTimeInterval(5 * 3600) ?? now.addingTimeInterval(5 * 3600),
            unitLabel: "conv"
        )
        stats.weeklyWindow = QuotaWindowStats(
            used: convWeek,
            limit: settings.aiAGYWeeklyConvLimit,
            resetAt: oldestWeek?.addingTimeInterval(7 * 86400) ?? nextWeeklyReset(from: now),
            unitLabel: "conv"
        )

        let logDir = agyCLIRootURL.appendingPathComponent("log", isDirectory: true)
        if fm.fileExists(atPath: logDir.path) && !isSymlink(logDir) {
            let todayCompact = todayKey.replacingOccurrences(of: "-", with: "")
            if let logs = try? fm.contentsOfDirectory(
                at: logDir,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) {
                for log in logs where log.lastPathComponent.hasPrefix("cli-\(todayCompact)") {
                    if !isSymlink(log) {
                        stats.cliLogsToday += 1
                    }
                }
            }
        }

        // Override local conversation estimates with REAL quota from `agy usage --json` when available
        if enableAGYCLIExec, let groups = fetchLiveAGYQuotaGroups(), !groups.isEmpty {
            stats.isAvailable = true
            stats.isLiveQuota = true
            stats.quotaGroups = groups
            let primary = groups.first { $0.name.lowercased().contains("gemini") } ?? groups[0]
            stats.fiveHourWindow = primary.fiveHour
            stats.weeklyWindow = primary.weekly
        }

        return stats
    }

    // MARK: - Live AGY CLI Quota (`agy usage --json`, no shell, fixed absolute path)

    private func fetchLiveAGYQuotaGroups() -> [AGYQuotaGroupStats]? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
        guard let binaryPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["usage", "--json"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        proc.standardOutput = stdoutPipe

        do {
            try proc.run()
        } catch {
            return nil
        }

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }

        let wait = sem.wait(timeout: .now() + 6.0)
        if wait == .timedOut {
            proc.terminate()
            return nil
        }
        guard proc.terminationStatus == 0 else {
            return nil
        }

        guard let data = try? stdoutPipe.fileHandleForReading.read(upToCount: Self.maxAGYCLIOutputBytes),
              !data.isEmpty else {
            return nil
        }
        return Self.parseAGYUsageJSON(data)
    }

    public static func parseAGYUsageJSON(_ data: Data) -> [AGYQuotaGroupStats]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStd = ISO8601DateFormatter()
        isoStd.formatOptions = [.withInternetDateTime]

        var result: [AGYQuotaGroupStats] = []
        for group in groups.prefix(8) {
            let rawName = (group["name"] as? String) ?? "Models"
            let name = StringSanitizer.sanitize(rawName, maxLength: 40, fallback: "Models")
            let buckets = (group["buckets"] as? [[String: Any]]) ?? []

            var fiveHour = QuotaWindowStats(unitLabel: "left", exactRemainingPercent: 100)
            var weekly = QuotaWindowStats(unitLabel: "left", exactRemainingPercent: 100)

            for bucket in buckets {
                let windowType = (bucket["window"] as? String)?.lowercased() ?? ""
                let remainingFraction = (bucket["remaining_fraction"] as? Double)
                    ?? (bucket["remaining_fraction"] as? NSNumber)?.doubleValue
                guard let frac = remainingFraction, frac.isFinite else { continue }
                let remainingPct = SafeArithmetic.clampFinite(frac * 100.0, min: 0, max: 100)
                let resetStr = bucket["reset_time"] as? String
                let resetDate = resetStr.flatMap { isoFrac.date(from: $0) ?? isoStd.date(from: $0) }

                let stat = QuotaWindowStats(
                    used: Int((100.0 - remainingPct).rounded()),
                    limit: 100,
                    resetAt: resetDate,
                    unitLabel: "left",
                    exactRemainingPercent: remainingPct
                )
                if windowType == "5h" {
                    fiveHour = stat
                } else if windowType == "weekly" {
                    weekly = stat
                }
            }

            result.append(AGYQuotaGroupStats(name: name, fiveHour: fiveHour, weekly: weekly))
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Ollama Local Loopback Query (Strictly 127.0.0.1)

    private func queryOllamaLoopback(port: Int) -> OllamaLocalStats {
        var stats = OllamaLocalStats()
        stats.endpoint = "http://127.0.0.1:\(port)"
        guard let url = Self.validatedOllamaLoopbackURL(port: port) else {
            stats.statusNote = "Invalid port"
            return stats
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.75
        config.timeoutIntervalForResource = 1.1
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false

        let session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 0.75)
        request.httpMethod = "GET"

        final class Box: @unchecked Sendable {
            var data: Data?
            var statusCode: Int = 0
            var error: Error?
        }

        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { data, response, error in
            if let http = response as? HTTPURLResponse {
                box.statusCode = http.statusCode
            }
            if let data, data.count <= Self.maxOllamaResponseBytes {
                box.data = data
            }
            box.error = error
            sem.signal()
        }
        task.resume()
        let waitResult = sem.wait(timeout: .now() + 1.2)
        if waitResult == .timedOut {
            task.cancel()
            stats.statusNote = "Offline"
            return stats
        }

        guard box.error == nil, box.statusCode == 200, let data = box.data else {
            stats.statusNote = "Offline"
            return stats
        }

        stats.isReachable = true
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            stats.statusNote = "Running · No models loaded"
            return stats
        }

        var parsed: [OllamaLoadedModel] = []
        for item in models.prefix(16) {
            let rawName = (item["name"] as? String) ?? (item["model"] as? String) ?? "model"
            let name = StringSanitizer.sanitize(rawName, maxLength: 48, fallback: "model")
            let size = UInt64(max(0, (item["size"] as? Int64) ?? Int64((item["size"] as? Int) ?? 0)))
            let vram = UInt64(max(0, (item["size_vram"] as? Int64) ?? Int64((item["size_vram"] as? Int) ?? 0)))
            let details = item["details"] as? [String: Any]
            let paramRaw = (details?["parameter_size"] as? String) ?? ""
            let param = StringSanitizer.sanitize(paramRaw, maxLength: 16, fallback: "")
            parsed.append(OllamaLoadedModel(name: name, parameterSize: param, sizeBytes: size, vramBytes: vram))
        }

        stats.loadedModels = parsed
        stats.statusNote = parsed.isEmpty ? "Running · Idle" : "\(parsed.count) loaded"
        return stats
    }

    // MARK: - Helpers

    private func last7DayKeys(endingOn now: Date) -> [(key: String, label: String)] {
        let start = calendar.startOfDay(for: now)
        return (-6...0).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return (dayKeyFormatter.string(from: date), shortDayFormatter.string(from: date))
        }
    }

    private func nextWeeklyReset(from now: Date) -> Date {
        let start = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: start) // 1 = Sun, 2 = Mon
        let daysUntilMonday = (weekday == 2) ? 7 : ((9 - weekday) % 7)
        return calendar.date(byAdding: .day, value: daysUntilMonday, to: start) ?? now.addingTimeInterval(7 * 86400)
    }

    private func parseISO(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return isoWithFractional.date(from: value) ?? isoBasic.date(from: value)
    }

    private func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private func readBoundedTail(of url: URL, fileSize: Int, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        if fileSize > maxBytes {
            try? handle.seek(toOffset: UInt64(fileSize - maxBytes))
        }
        return try? handle.read(upToCount: maxBytes)
    }
}

/// Prevents HTTP redirects on loopback requests so Ollama can never bounce to a remote host.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
