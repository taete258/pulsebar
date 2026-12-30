import Foundation

public enum WidgetKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case cpu
    case gpu
    case memory
    case network
    case disk
    case power
    case ai
    case processes

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .network: return "Network"
        case .disk: return "Disk"
        case .power: return "Power & Thermals"
        case .ai: return "AI Local Stats"
        case .processes: return "Top Processes"
        }
    }

    public var defaultSpan: Int {
        switch self {
        case .memory, .network, .ai, .processes:
            return 2
        case .cpu, .gpu, .disk, .power:
            return 1
        }
    }
}

public struct WidgetLayoutItem: Codable, Equatable, Sendable, Identifiable {
    public var kind: WidgetKind
    public var isEnabled: Bool
    /// Grid column span: strictly 1 (1x1) or 2 (2x1 Wide).
    public var columnSpan: Int

    public var id: String { kind.rawValue }

    public init(kind: WidgetKind, isEnabled: Bool = true, columnSpan: Int? = nil) {
        self.kind = kind
        self.isEnabled = isEnabled
        let rawSpan = columnSpan ?? kind.defaultSpan
        self.columnSpan = (rawSpan == 2) ? 2 : 1
    }

    public func sanitized() -> WidgetLayoutItem {
        WidgetLayoutItem(kind: kind, isEnabled: isEnabled, columnSpan: columnSpan == 2 ? 2 : 1)
    }
}

public extension Array where Element == WidgetLayoutItem {
    static var defaultLayout: [WidgetLayoutItem] {
        WidgetKind.allCases.map { WidgetLayoutItem(kind: $0) }
    }

    /// Enabled sections as popover rows: a full-width section alone, or up to two half-width ones.
    var packedRows: [[WidgetLayoutItem]] {
        var rows = [[WidgetLayoutItem]]()
        for item in self where item.isEnabled {
            if item.columnSpan == 1, let last = rows.last, last.count == 1, last[0].columnSpan == 1 {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows
    }

    /// Ensures every WidgetKind exists exactly once and spans are strictly 1 or 2.
    func normalizedLayout() -> [WidgetLayoutItem] {
        var seen = Set<WidgetKind>()
        var result = [WidgetLayoutItem]()
        for item in self where !seen.contains(item.kind) {
            seen.insert(item.kind)
            result.append(item.sanitized())
        }
        for kind in WidgetKind.allCases where !seen.contains(kind) {
            result.append(WidgetLayoutItem(kind: kind))
        }
        return result
    }
}
