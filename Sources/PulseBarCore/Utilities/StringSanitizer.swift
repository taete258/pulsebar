import Foundation

public enum StringSanitizer {
    /// Unicode bidirectional override/isolate code points that can spoof UI labels (Trojan Source / RLO attacks).
    private static let forbiddenScalars: Set<UInt32> = [
        0x061C, // ARABIC LETTER MARK
        0x200E, // LEFT-TO-RIGHT MARK
        0x200F, // RIGHT-TO-LEFT MARK
        0x202A, // LEFT-TO-RIGHT EMBEDDING
        0x202B, // RIGHT-TO-LEFT EMBEDDING
        0x202C, // POP DIRECTIONAL FORMATTING
        0x202D, // LEFT-TO-RIGHT OVERRIDE
        0x202E, // RIGHT-TO-LEFT OVERRIDE
        0x2066, // LEFT-TO-RIGHT ISOLATE
        0x2067, // RIGHT-TO-LEFT ISOLATE
        0x2068, // FIRST STRONG ISOLATE
        0x2069  // POP DIRECTIONAL ISOLATE
    ]

    /// Sanitizes untrusted external strings (process names, interface names, volume labels)
    /// by stripping control & bidi-spoofing characters and capping length.
    public static func sanitize(_ raw: String, maxLength: Int = 64, fallback: String = "Unknown") -> String {
        let cap = max(1, maxLength)
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(min(raw.unicodeScalars.count, cap))

        for scalar in raw.unicodeScalars {
            let v = scalar.value
            // Skip C0/C1 control characters and DEL
            if v < 0x20 || (v >= 0x7F && v <= 0x9F) {
                continue
            }
            if forbiddenScalars.contains(v) {
                continue
            }
            scalars.append(scalar)
            if scalars.count >= cap {
                break
            }
        }

        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }
}
