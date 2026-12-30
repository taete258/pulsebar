import Foundation

/// Local-first, read-only collector for Claude Code CLI, AGY CLI, and Ollama Local.
/// Security guarantees:
/// - Never spawns shell subprocesses.
/// - Never reads credentials, API keys, or *.pbtxt state files.
/// - Refuses symlinks and caps scanned file count & read chunk size.
/// - Reads Claude quota only through the user's own `claude` binary; that CLI contacts Anthropic, PulseBar does not.
/// - Ollama queries are strictly locked to loopback http://127.0.0.1:<port>/api/ps with short timeouts.
public final class AIUsageCollector: @unchecked Sendable {
    private static let maxClaudeFilesScanned = 2_000
    private static let claudeReadChunkBytes = 256 * 1024 // Larger chunks are no faster and keep more memory
    private static let maxClaudeLineBytes = 64 * 1024 * 1024
    private static let claudeQuotaInterval: TimeInterval = 15 * 60
    private static let claudeQuotaRetryInterval: TimeInterval = 2 * 60
    private static let claudeQuotaMaxAge: TimeInterval = 60 * 60
    private static let usageKey = Data("\"usage\"".utf8)
    private static let maxOllamaResponseBytes = 65_536
    private static let maxCLIOutputBytes = 65_536
    private let enableAGYCLIExec: Bool
    private let claudeUsageOutput: () -> Data?

    private let claudeProjectsURL: URL
    private let agyRootURL: URL
    private let agyCLIRootURL: URL
    private let calendar: Calendar

    private var lastSampleTime: Date?
    private var cachedMetrics = AIUsageMetrics()
    private var lastProviders: [Bool]?
    private var claudeLogs: [String: ClaudeLogState] = [:]
    private var claudeQuota: ClaudeQuota?
    private var lastQuotaAttempt: Date?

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
        enableAGYCLIExec: Bool = true,
        claudeUsageOutput: @escaping () -> Data? = AIUsageCollector.runClaudeUsage
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.claudeProjectsURL = claudeProjectsURL
            ?? home.appendingPathComponent(".claude/projects", isDirectory: true)
        self.agyRootURL = agyRootURL
            ?? home.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        self.agyCLIRootURL = agyCLIRootURL
            ?? home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        self.enableAGYCLIExec = enableAGYCLIExec
        self.claudeUsageOutput = claudeUsageOutput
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

        let providers = [settings.aiClaudeCodeEnabled, settings.aiAGYCLIEnabled, settings.aiOllamaEnabled]
        let providersChanged = lastProviders != providers
        lastProviders = providers
        if !forceRefresh && !providersChanged && cachedMetrics.isEnabled {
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
            result.claude = scanClaudeCode(now: now, claudeByDay: &claudeByDay)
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

        applyClaudeQuota(to: &result, settings: settings, now: now)
        cachedMetrics = result
        lastSampleTime = now
        return result
    }

    // MARK: - Live Claude Quota (`claude -p /usage`, no shell, uses no tokens)

    struct ClaudeQuota {
        let fiveHour: QuotaWindowStats
        let weekly: QuotaWindowStats
        let fetchedAt: Date
    }

    /// Fetches the plan quota when it is due and returns updated metrics, or nil when nothing was fetched.
    public func refreshClaudeQuota(settings: AppSettings, now: Date = Date(), force: Bool = false) -> AIUsageMetrics? {
        guard settings.aiTrackingEnabled, settings.aiClaudeCodeEnabled, cachedMetrics.isEnabled else { return nil }
        if !force, let last = lastQuotaAttempt {
            let isCurrent = claudeQuota?.fetchedAt == last && !hasPassedReset(claudeQuota, now: now)
            let wait = isCurrent ? Self.claudeQuotaInterval : Self.claudeQuotaRetryInterval
            if now.timeIntervalSince(last) < wait { return nil }
        }
        lastQuotaAttempt = now
        if let data = claudeUsageOutput(), let windows = Self.parseClaudeUsage(data, now: now) {
            claudeQuota = ClaudeQuota(fiveHour: windows.fiveHour, weekly: windows.weekly, fetchedAt: now)
        }
        applyClaudeQuota(to: &cachedMetrics, settings: settings, now: now)
        return cachedMetrics
    }

    private func hasPassedReset(_ quota: ClaudeQuota?, now: Date) -> Bool {
        [quota?.fiveHour.resetAt, quota?.weekly.resetAt].contains { $0.map { $0 <= now } ?? false }
    }

    private func applyClaudeQuota(to metrics: inout AIUsageMetrics, settings: AppSettings, now: Date) {
        // An old quota or one from before a reset would mislead, so show none instead.
        if let quota = claudeQuota, settings.aiClaudeCodeEnabled,
           now.timeIntervalSince(quota.fetchedAt) < Self.claudeQuotaMaxAge, !hasPassedReset(quota, now: now) {
            metrics.claude.fiveHourWindow = quota.fiveHour
            metrics.claude.weeklyWindow = quota.weekly
            metrics.claude.quotaUpdatedAt = quota.fetchedAt
        } else {
            metrics.claude.quotaUpdatedAt = nil
        }

        var windows: [QuotaWindowStats] = []
        if metrics.claude.isLiveQuota { windows += [metrics.claude.fiveHourWindow, metrics.claude.weeklyWindow] }
        if metrics.agy.isAvailable { windows += [metrics.agy.fiveHourWindow, metrics.agy.weeklyWindow] }
        metrics.remainingBudgetPercent = windows.map(\.remainingPercent).min()
        metrics.isLowBudgetAlert = (metrics.remainingBudgetPercent ?? 100) <= Double(settings.aiAlertThresholdPercent)
    }

    public static func runClaudeUsage() -> Data? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return runCLI(
            candidates: ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"],
            // No session file, MCP servers, or user settings, so the user's own hooks never run.
            arguments: ["-p", "/usage", "--output-format", "json", "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""],
            timeout: 20
        )
    }

    /// Parses the text `/usage` prints. The format is undocumented, so anything unexpected returns nil.
    public static func parseClaudeUsage(_ data: Data, now: Date = Date()) -> (fiveHour: QuotaWindowStats, weekly: QuotaWindowStats)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["is_error"] as? Bool != true,
              let text = root["result"] as? String else { return nil }

        func window(_ label: String) -> QuotaWindowStats? {
            guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(label + ":") }),
                  let match = line.firstMatch(of: /: (\d+(?:\.\d+)?)% used/),
                  let used = Double(match.1), used <= 100 else { return nil }
            return QuotaWindowStats(
                used: Int(used.rounded()),
                limit: 100,
                resetAt: parseReset(String(line), now: now),
                unitLabel: "left",
                exactRemainingPercent: 100 - used
            )
        }
        guard let fiveHour = window("Current session"), let weekly = window("Current week (all models)") else { return nil }
        return (fiveHour, weekly)
    }

    /// Reads e.g. "resets Jan 6, 2027 at 1pm (Asia/Bangkok)" or "resets 7:30pm (Asia/Bangkok)" as the next such time.
    private static func parseReset(_ line: String, now: Date) -> Date? {
        let pattern = /resets (?:([A-Z][a-z]{2}) (\d{1,2})(?:, \d{4})? at )?(\d{1,2})(?::(\d{2}))?(am|pm) \(([^)]+)\)/
        guard let match = line.firstMatch(of: pattern),
              let hour = Int(match.3), (1...12).contains(hour),
              let zone = TimeZone(identifier: String(match.6)) else { return nil }
        var parts = DateComponents()
        parts.hour = hour % 12 + (match.5 == "pm" ? 12 : 0)
        parts.minute = match.4.flatMap { Int($0) } ?? 0
        if let name = match.1, let day = match.2 {
            let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            guard let month = months.firstIndex(of: String(name)) else { return nil }
            parts.month = month + 1
            parts.day = Int(day)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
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

    // MARK: - Claude Code CLI Scanner (Read-Only Incremental JSONL)

    private struct ClaudeUsageSample {
        let dayKey: String
        let input: Int
        let output: Int
        let cacheRead: Int
        var total: Int { input + output }
    }

    /// What has been read from one log so far; logs only grow, so later scans read just the new bytes.
    private struct ClaudeLogState {
        let name: String
        let created: Date?
        var offset = 0
        var samples: [String: ClaudeUsageSample] = [:]
        var lastModel: (date: Date, name: String)?
    }

    private func scanClaudeCode(now: Date, claudeByDay: inout [String: Int]) -> ClaudeCodeStats {
        var stats = ClaudeCodeStats()
        let fm = FileManager.default
        guard fm.fileExists(atPath: claudeProjectsURL.path), !isSymlink(claudeProjectsURL) else {
            claudeLogs = [:]
            return stats
        }
        stats.isAvailable = true

        let dayCutoff = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(-7 * 86400)
        let todayKey = dayKeyFormatter.string(from: now)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey]

        guard let enumerator = fm.enumerator(
            at: claudeProjectsURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return stats
        }

        var candidateFiles: [(url: URL, mtime: Date, created: Date?, size: Int)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "jsonl" else { continue }
            guard let vals = try? fileURL.resourceValues(forKeys: keys),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate,
                  mtime >= dayCutoff else {
                continue
            }
            candidateFiles.append((fileURL, mtime, vals.creationDate, vals.fileSize ?? 0))
        }
        candidateFiles.sort { $0.mtime > $1.mtime }
        let limited = candidateFiles.prefix(Self.maxClaudeFilesScanned)
        stats.lastActivity = limited.first?.mtime

        var logs: [String: ClaudeLogState] = [:]
        // Claude Code repeats a message's usage on several lines (and in resumed sessions), so keep one per message id.
        var usageByMessage: [String: ClaudeUsageSample] = [:]
        var lastModel: (date: Date, name: String)?

        for entry in limited {
            var log = claudeLogs[entry.url.path] ?? ClaudeLogState(name: entry.url.path, created: entry.created)
            if log.created != entry.created || entry.size < log.offset {
                log = ClaudeLogState(name: entry.url.path, created: entry.created) // Replaced or truncated: read it again
            }
            if entry.size > log.offset {
                readNewLines(of: entry.url, mtime: entry.mtime, since: dayCutoff, into: &log)
            }
            logs[entry.url.path] = log

            usageByMessage.merge(log.samples) { $1.total >= $0.total ? $1 : $0 }
            if let model = log.lastModel, model.date > (lastModel?.date ?? .distantPast) {
                lastModel = model
            }
            // Subagent logs belong to a session that is already counted
            if !entry.url.path.contains("/subagents/"), log.samples.values.contains(where: { $0.dayKey == todayKey }) {
                stats.sessionsToday += 1
            }
        }
        claudeLogs = logs
        if let lastModel { stats.lastModel = lastModel.name }

        for sample in usageByMessage.values {
            if let dayTotal = claudeByDay[sample.dayKey] {
                claudeByDay[sample.dayKey] = dayTotal + sample.total
                stats.totalTokens7d += sample.total
            }
            if sample.dayKey == todayKey {
                stats.inputTokensToday += sample.input
                stats.outputTokensToday += sample.output
                stats.cacheReadTokensToday += sample.cacheRead
            }
        }
        return stats
    }

    private func readNewLines(of url: URL, mtime: Date, since cutoff: Date, into log: inout ClaudeLogState) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(log.offset))) != nil else { return }

        var pending = Data()
        var atEnd = false
        while !atEnd {
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: Self.claudeReadChunkBytes), !chunk.isEmpty else {
                    // The last line may still be being written: count it if complete, but read it again next time.
                    parseLine(pending, at: log.offset, mtime: mtime, since: cutoff, into: &log)
                    atEnd = true
                    return
                }
                pending.append(chunk)
                // Inside a long line: keep reading rather than rescanning everything so far
                let hasNewline = chunk.withUnsafeBytes { $0.contains(UInt8(ascii: "\n")) }
                guard hasNewline || pending.count > Self.maxClaudeLineBytes else { return }
                let ranges = pending.withUnsafeBytes { bytes in
                    bytes.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { $0.startIndex..<$0.endIndex }
                }
                for range in ranges.dropLast() {
                    parseLine(pending[range], at: log.offset + range.lowerBound, mtime: mtime, since: cutoff, into: &log)
                }
                let consumed = ranges.last?.lowerBound ?? 0
                log.offset += consumed
                pending = Data(pending[consumed...])
                if pending.count > Self.maxClaudeLineBytes {
                    log.offset += pending.count // Skip an absurdly long line instead of rereading it every scan
                    atEnd = true
                }
            }
        }
    }

    private func parseLine(_ line: Data, at offset: Int, mtime: Date, since cutoff: Date, into log: inout ClaudeLogState) {
        guard line.range(of: Self.usageKey) != nil,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        let message = obj["message"] as? [String: Any]
        guard let usage = (message?["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any]) else { return }
        let date = parseISO(obj["timestamp"] as? String) ?? mtime
        guard date >= cutoff else { return }

        let sample = ClaudeUsageSample(
            dayKey: dayKeyFormatter.string(from: date),
            input: max(0, (usage["input_tokens"] as? Int) ?? 0),
            output: max(0, (usage["output_tokens"] as? Int) ?? 0),
            cacheRead: max(0, (usage["cache_read_input_tokens"] as? Int) ?? 0)
        )
        let key = (message?["id"] as? String) ?? "\(log.name)#\(offset)"
        // Early streamed lines can carry partial counts; the largest is the final one.
        if sample.total >= (log.samples[key]?.total ?? 0) {
            log.samples[key] = sample
        }
        if let model = message?["model"] as? String, !model.isEmpty, model != "<synthetic>",
           date >= (log.lastModel?.date ?? .distantPast) {
            log.lastModel = (date, StringSanitizer.sanitize(model, maxLength: 32, fallback: "—"))
        }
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
        guard let data = Self.runCLI(candidates: candidates, arguments: ["usage", "--json"], timeout: 6) else {
            return nil
        }
        return Self.parseAGYUsageJSON(data)
    }

    private static func runCLI(candidates: [String], arguments: [String], timeout: TimeInterval) -> Data? {
        guard let binaryPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = arguments
        proc.currentDirectoryURL = FileManager.default.temporaryDirectory
        // Apps opened from Finder get a minimal PATH; npm-installed CLIs need to find `node`.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        proc.environment = environment
        proc.standardInput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        proc.standardOutput = stdoutPipe

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do {
            try proc.run()
        } catch {
            return nil
        }

        let wait = sem.wait(timeout: .now() + timeout)
        if wait == .timedOut {
            proc.terminate()
            return nil
        }
        guard proc.terminationStatus == 0 else {
            return nil
        }

        guard let data = try? stdoutPipe.fileHandleForReading.read(upToCount: maxCLIOutputBytes),
              !data.isEmpty else {
            return nil
        }
        return data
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
