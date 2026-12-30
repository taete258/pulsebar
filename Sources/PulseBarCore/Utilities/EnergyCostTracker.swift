import Foundation

/// Persisted energy counter state (daily & monthly kWh buckets).
public struct PersistedEnergyLedger: Codable, Equatable, Sendable {
    public var dayKey: String
    public var monthKey: String
    public var todayKWh: Double
    public var monthKWh: Double

    public init(dayKey: String, monthKey: String, todayKWh: Double = 0, monthKWh: Double = 0) {
        self.dayKey = dayKey
        self.monthKey = monthKey
        self.todayKWh = SafeArithmetic.clampFinite(todayKWh, min: 0, max: 100_000)
        self.monthKWh = SafeArithmetic.clampFinite(monthKWh, min: 0, max: 1_000_000)
    }
}

/// Integrates system wall/power wattage into kWh and updates published cost readouts
/// at the user-configured frequency while guarding against sleep-gap spikes.
public final class EnergyCostTracker {
    private static let ledgerFilename = "energy_ledger.json"
    /// Maximum integration step (seconds) so overnight Mac sleep never bills sleeping hours at pre-sleep wattage.
    private static let maxIntegrationStepSeconds: TimeInterval = 65.0
    /// Ledger writes are hourly at most (plus on quit), so a crash loses no more than an hour of usage.
    private static let persistIntervalSeconds: TimeInterval = 3600.0

    private let storageRoot: URL?
    private var ledger: PersistedEnergyLedger
    private var lastSampleDate: Date?
    private var lastPublishedDate: Date?
    private var lastPersistedDate: Date?
    private var cachedSnapshot = ElectricityCostSnapshot()

    public init(storageRoot: URL? = nil, now: Date = Date()) {
        self.storageRoot = storageRoot
        let (day, month) = Self.keys(for: now)
        if let loaded = try? SecureAppStorage.readSecureJSON(
            PersistedEnergyLedger.self,
            filename: Self.ledgerFilename,
            customRoot: storageRoot
        ) {
            var sanitized = PersistedEnergyLedger(
                dayKey: loaded.dayKey,
                monthKey: loaded.monthKey,
                todayKWh: loaded.todayKWh,
                monthKWh: loaded.monthKWh
            )
            Self.rolloverIfNeeded(&sanitized, currentDay: day, currentMonth: month)
            self.ledger = sanitized
        } else {
            self.ledger = PersistedEnergyLedger(dayKey: day, monthKey: month)
        }
    }

    public func reset(now: Date = Date()) {
        let (day, month) = Self.keys(for: now)
        ledger = PersistedEnergyLedger(dayKey: day, monthKey: month, todayKWh: 0, monthKWh: 0)
        lastSampleDate = now
        lastPublishedDate = nil
        persistIfNeeded(now: now, force: true)
    }

    /// Feeds a new power draw sample and returns the cost snapshot (refreshing display values
    /// only when `settings.electricityUpdateInterval` elapses or when forced).
    public func recordSample(
        currentUseWatts: Double,
        currentChargeWatts: Double,
        isExternalPower: Bool,
        settings: AppSettings,
        now: Date = Date(),
        forcePublish: Bool = false
    ) -> ElectricityCostSnapshot {
        guard settings.electricityCostEnabled else {
            lastSampleDate = nil
            lastPublishedDate = nil
            var off = ElectricityCostSnapshot()
            off.isEnabled = false
            off.currencySymbol = settings.electricityCurrency.symbol
            off.ratePerKWh = settings.electricityRatePerKWh
            off.updateIntervalSeconds = settings.electricityUpdateInterval
            cachedSnapshot = off
            return off
        }

        let (day, month) = Self.keys(for: now)
        Self.rolloverIfNeeded(&ledger, currentDay: day, currentMonth: month)

        // Effective wall draw: system use + positive battery charging watts when plugged into AC,
        // or system use when on battery.
        let safeUse = SafeArithmetic.clampFinite(currentUseWatts, min: 0, max: 1000)
        let positiveCharge = isExternalPower ? SafeArithmetic.clampFinite(currentChargeWatts, min: 0, max: 500) : 0
        let totalWallWatts = safeUse + positiveCharge

        if let prev = lastSampleDate {
            let dt = now.timeIntervalSince(prev)
            if dt > 0 && dt <= Self.maxIntegrationStepSeconds {
                let addedKWh = (totalWallWatts * (dt / 3600.0)) / 1000.0
                if addedKWh.isFinite && addedKWh > 0 {
                    ledger.todayKWh += addedKWh
                    ledger.monthKWh += addedKWh
                }
            }
        }
        lastSampleDate = now

        let interval = SafeArithmetic.clampFinite(settings.electricityUpdateInterval, min: 5, max: 86_400, fallback: 3600)
        let shouldPublish: Bool
        if forcePublish || lastPublishedDate == nil || !cachedSnapshot.isEnabled {
            shouldPublish = true
        } else if let lastPub = lastPublishedDate,
                  now.timeIntervalSince(lastPub) >= interval || Self.keys(for: lastPub).day != day {
            shouldPublish = true
        } else {
            shouldPublish = false
        }

        if shouldPublish {
            let rate = SafeArithmetic.clampFinite(settings.electricityRatePerKWh, min: 0, max: 1000, fallback: 4.18)
            var snap = ElectricityCostSnapshot()
            snap.isEnabled = true
            snap.currencySymbol = settings.electricityCurrency.symbol
            snap.ratePerKWh = rate
            snap.updateIntervalSeconds = interval
            snap.liveCostPerHour = (totalWallWatts / 1000.0) * rate
            snap.todayKWh = ledger.todayKWh
            snap.todayCost = ledger.todayKWh * rate
            snap.monthKWh = ledger.monthKWh
            snap.monthCost = ledger.monthKWh * rate
            cachedSnapshot = snap
            lastPublishedDate = now
        } else {
            // Keep currency/rate/interval metadata current if user edited settings
            cachedSnapshot.currencySymbol = settings.electricityCurrency.symbol
            cachedSnapshot.ratePerKWh = settings.electricityRatePerKWh
            cachedSnapshot.updateIntervalSeconds = interval
        }
        persistIfNeeded(now: now, force: false)

        return cachedSnapshot
    }

    /// Saves usage accumulated since the last hourly write; call before the app quits.
    public func persistNow(now: Date = Date()) {
        persistIfNeeded(now: now, force: true)
    }

    private func persistIfNeeded(now: Date, force: Bool) {
        if !force, let last = lastPersistedDate, now.timeIntervalSince(last) < Self.persistIntervalSeconds {
            return
        }
        lastPersistedDate = now
        try? SecureAppStorage.writeSecureJSON(ledger, filename: Self.ledgerFilename, customRoot: storageRoot)
    }

    private static func rolloverIfNeeded(_ ledger: inout PersistedEnergyLedger, currentDay: String, currentMonth: String) {
        if ledger.monthKey != currentMonth {
            ledger.monthKey = currentMonth
            ledger.monthKWh = 0
            ledger.dayKey = currentDay
            ledger.todayKWh = 0
        } else if ledger.dayKey != currentDay {
            ledger.dayKey = currentDay
            ledger.todayKWh = 0
        }
    }

    private static func keys(for date: Date) -> (day: String, month: String) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let monthStr = String(format: "%04d-%02d", y, m)
        let dayStr = String(format: "%04d-%02d-%02d", y, m, d)
        return (dayStr, monthStr)
    }
}
