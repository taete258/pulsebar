import Foundation
import Darwin
import SystemConfiguration
import CoreWLAN

public final class NetworkCollector {
    private var prevRxBytes: UInt64 = 0
    private var prevTxBytes: UInt64 = 0
    private var lastSampleTime: Date?
    private var peakDown: Double = 0
    private var peakUp: Double = 0
    private var baselineRxBytes: UInt64?
    private var baselineTxBytes: UInt64?

    public init() {}

    public func sample(includeExtendedDetails: Bool, includeWiFiSignal: Bool = false, now: Date = Date()) -> NetworkMetrics {
        var m = NetworkMetrics()

        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return m
        }
        defer { freeifaddrs(firstAddr) }

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0
        var primaryInterface = "en0"
        var primaryIPv4 = "—"

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let addr = cursor {
            defer { cursor = addr.pointee.ifa_next }

            guard let cName = addr.pointee.ifa_name else { continue }
            let name = String(cString: cName)
            let flags = Int32(addr.pointee.ifa_flags)

            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp, !isLoopback else { continue }

            // Track physical Ethernet/Wi-Fi/Thunderbolt interfaces (en*)
            guard name.hasPrefix("en") else { continue }

            if let sa = addr.pointee.ifa_addr {
                let family = Int32(sa.pointee.sa_family)
                if family == AF_LINK, let dataPtr = addr.pointee.ifa_data {
                    let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    totalRx &+= UInt64(ifData.ifi_ibytes)
                    totalTx &+= UInt64(ifData.ifi_obytes)
                } else if family == AF_INET && primaryIPv4 == "—" {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let res = getnameinfo(
                        sa,
                        socklen_t(sa.pointee.sa_len),
                        &hostBuf,
                        socklen_t(hostBuf.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    if res == 0 {
                        let utf8Bytes = hostBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                        let ip = String(decoding: utf8Bytes, as: UTF8.self)
                        if !ip.hasPrefix("169.254.") {
                            primaryIPv4 = StringSanitizer.sanitize(ip, maxLength: 45, fallback: "—")
                            primaryInterface = StringSanitizer.sanitize(name, maxLength: 16, fallback: "en0")
                        }
                    }
                }
            }
        }

        m.interfaceName = primaryInterface
        m.localIPv4 = primaryIPv4

        if baselineRxBytes == nil {
            baselineRxBytes = totalRx
            baselineTxBytes = totalTx
        }
        m.totalDownloadedBytes = SafeArithmetic.safeDelta(totalRx, baselineRxBytes ?? totalRx)
        m.totalUploadedBytes = SafeArithmetic.safeDelta(totalTx, baselineTxBytes ?? totalTx)

        if let prevTime = lastSampleTime {
            let elapsed = now.timeIntervalSince(prevTime)
            let dRx = SafeArithmetic.safeDelta(totalRx, prevRxBytes)
            let dTx = SafeArithmetic.safeDelta(totalTx, prevTxBytes)
            let downRate = SafeArithmetic.safeRatePerSecond(delta: dRx, elapsed: elapsed)
            let upRate = SafeArithmetic.safeRatePerSecond(delta: dTx, elapsed: elapsed)
            m.downloadBytesPerSec = downRate
            m.uploadBytesPerSec = upRate
            peakDown = max(peakDown, downRate)
            peakUp = max(peakUp, upRate)
        }

        prevRxBytes = totalRx
        prevTxBytes = totalTx
        lastSampleTime = now
        m.peakDownloadBytesPerSec = peakDown
        m.peakUploadBytesPerSec = peakUp

        // Visibility-gated extended Wi-Fi & routing details (zero external network traffic!)
        if includeExtendedDetails || includeWiFiSignal {
            if let wifi = CWWiFiClient.shared().interface() {
                m.rssiDBm = wifi.rssiValue()
                m.noiseDBm = wifi.noiseMeasurement()
                m.txRateMbps = SafeArithmetic.clampFinite(wifi.transmitRate(), min: 0, max: 50_000)
                if let ssid = wifi.ssid(), !ssid.isEmpty {
                    m.ssidOrType = "Wi-Fi · " + StringSanitizer.sanitize(ssid, maxLength: 32, fallback: "Wi-Fi")
                } else {
                    m.ssidOrType = "Wi-Fi"
                }
                if let ch = wifi.wlanChannel() {
                    let band: String
                    switch ch.channelBand {
                    case .band2GHz: band = "2.4 GHz"
                    case .band5GHz: band = "5 GHz"
                    case .band6GHz: band = "6 GHz"
                    default: band = ""
                    }
                    m.channelInfo = band.isEmpty ? "Ch \(ch.channelNumber)" : "\(band), Ch \(ch.channelNumber)"
                }
            }
        }
        if includeExtendedDetails {
            let (router, dns) = Self.readGatewayAndDNS()
            m.routerIPv4 = router
            m.dnsServer = dns
        }

        return m
    }

    private static func readGatewayAndDNS() -> (router: String, dns: String) {
        guard let store = SCDynamicStoreCreate(nil, "PulseBar" as CFString, nil, nil) else {
            return ("—", "—")
        }
        var router = "—"
        var dns = "—"

        if let ipv4 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
           let r = ipv4["Router"] as? String {
            router = StringSanitizer.sanitize(r, maxLength: 45, fallback: "—")
        }
        if let dnsDict = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any],
           let servers = dnsDict["ServerAddresses"] as? [String],
           let first = servers.first {
            dns = StringSanitizer.sanitize(first, maxLength: 45, fallback: "—")
        }
        return (router, dns)
    }
}
