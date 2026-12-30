import Foundation
import IOKit
import CSysBridge

public struct PowerAndSMCResult: Sendable {
    public var power: PowerMetrics
    public var cpuTempC: Double
    public var gpuTempC: Double
    public var ssdTempC: Double
}

public final class PowerAndSMCCollector {
    private var lastSMCTime: Date?
    private var cachedSMC = pb_smc_snapshot_t()

    public init() {}

    public func sample(smcInterval: TimeInterval, now: Date = Date()) -> PowerAndSMCResult {
        if lastSMCTime == nil || now.timeIntervalSince(lastSMCTime!) >= max(1.0, smcInterval) {
            cachedSMC = pb_read_smc_snapshot()
            lastSMCTime = now
        }

        var p = PowerMetrics()
        p.fanLeftRPM = Int(max(0, cachedSMC.fan_left_rpm))
        p.fanRightRPM = Int(max(0, cachedSMC.fan_right_rpm))
        p.fanCount = Int(max(0, cachedSMC.fan_count))
        p.currentUseWatts = SafeArithmetic.clampFinite(cachedSMC.system_power_watts, min: 0, max: 500)
        p.thermalStateLabel = Self.thermalLabel(for: ProcessInfo.processInfo.thermalState)

        // Read AppleSmartBattery IOKit properties (no root privileges required)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = propsRef?.takeRetainedValue() as? [String: Any] {
                p.hasBattery = true
                p.isCharging = (dict["IsCharging"] as? Bool) ?? false
                p.isExternalPowerConnected = (dict["ExternalConnected"] as? Bool) ?? false
                p.cycleCount = max(0, (dict["CycleCount"] as? NSNumber)?.intValue ?? 0)

                let curCap = (dict["CurrentCapacity"] as? NSNumber)?.doubleValue ?? 0
                let maxCap = (dict["MaxCapacity"] as? NSNumber)?.doubleValue ?? 100
                // On modern Apple Silicon, CurrentCapacity is already 0..100 when MaxCapacity == 100;
                // AppleRawCurrentCapacity / AppleRawMaxCapacity holds mAh.
                if maxCap > 0 {
                    let pct = (maxCap == 100) ? curCap : (curCap / maxCap * 100.0)
                    p.batteryPercent = Int(SafeArithmetic.clampFinite(pct, min: 0, max: 100).rounded())
                }

                let rawMax = (dict["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
                    ?? (dict["NominalChargeCapacity"] as? NSNumber)?.doubleValue
                    ?? 0
                let designCap = (dict["DesignCapacity"] as? NSNumber)?.doubleValue ?? 0
                if rawMax > 0 && designCap > 0 {
                    let health = (rawMax / designCap) * 100.0
                    p.batteryHealthPercent = Int(SafeArithmetic.clampFinite(health, min: 10, max: 100).rounded())
                }

                // Battery temperature (typically deci-Kelvin e.g. 3062 => 33.05°C, or centi-Celsius)
                if let rawTemp = (dict["VirtualTemperature"] as? NSNumber)?.doubleValue
                    ?? (dict["Temperature"] as? NSNumber)?.doubleValue {
                    let c: Double
                    if rawTemp > 2000 {
                        c = (rawTemp / 100.0) > 100 ? (rawTemp / 10.0 - 273.15) : (rawTemp / 100.0)
                    } else {
                        c = rawTemp / 10.0
                    }
                    if c > 0 && c < 100 {
                        p.batteryTemperatureC = c
                    }
                }

                // Current Charge (+/- Watts): Voltage (mV) * signed InstantAmperage/Amperage (mA) / 1e6
                let voltageMV = (dict["Voltage"] as? NSNumber)?.doubleValue ?? 0
                let amperageMA = (dict["InstantAmperage"] as? NSNumber)?.doubleValue
                    ?? (dict["Amperage"] as? NSNumber)?.doubleValue
                    ?? 0
                if voltageMV > 0 {
                    let chargeW = (voltageMV * amperageMA) / 1_000_000.0
                    p.currentChargeWatts = SafeArithmetic.clampFinite(chargeW, min: -300, max: 300)
                }

                if let adapter = dict["AdapterDetails"] as? [String: Any],
                   let watts = (adapter["Watts"] as? NSNumber)?.intValue {
                    p.adapterWatts = max(0, min(500, watts))
                }

                // Fallback for Current Use (system load watts) when SMC PSTR is unavailable
                if p.currentUseWatts <= 0.05 {
                    if let telemetry = dict["PowerTelemetryData"] as? [String: Any] {
                        if let sysLoadMW = (telemetry["SystemLoad"] as? NSNumber)?.doubleValue, sysLoadMW > 0 {
                            p.currentUseWatts = SafeArithmetic.clampFinite(sysLoadMW / 1000.0, min: 0, max: 500)
                        } else if let sysInMW = (telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue, sysInMW > 0 {
                            let sysInW = sysInMW / 1000.0
                            let posCharge = max(0, p.currentChargeWatts)
                            p.currentUseWatts = SafeArithmetic.clampFinite(max(0, sysInW - posCharge), min: 0, max: 500)
                        }
                    }
                    // When discharging on battery, battery discharge power equals current system use
                    if p.currentUseWatts <= 0.05 && !p.isExternalPowerConnected && p.currentChargeWatts < 0 {
                        p.currentUseWatts = abs(p.currentChargeWatts)
                    }
                }
            }
        }

        return PowerAndSMCResult(
            power: p,
            cpuTempC: SafeArithmetic.clampFinite(cachedSMC.cpu_temp_c, min: 0, max: 130),
            gpuTempC: SafeArithmetic.clampFinite(cachedSMC.gpu_temp_c, min: 0, max: 130),
            ssdTempC: SafeArithmetic.clampFinite(cachedSMC.ssd_temp_c, min: 0, max: 130)
        )
    }

    private static func thermalLabel(for state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "High"
        case .critical: return "Critical"
        @unknown default: return "Normal"
        }
    }
}
