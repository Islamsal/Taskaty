import Foundation

// MARK: - UI Text Sanitization & Strict iCode Validation

/// Strips invisible control characters, BiDi override/isolate spoofing scalars, and zero-width
/// markers from user-supplied text before display or submission.
enum TaskTextSanitizer {
    static let maxTaskTitleLength = 240
    static let maxICodeInputLength = 16

    private static let iCodeRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: "^TSK-[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{2}$")
    }()

    /// Strips control (`Cc`) and BiDi/zero-width spoofing scalars, optionally clamping length.
    static func stripControlAndBiDi(_ raw: String, maxLength: Int? = nil) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)

        for scalar in raw.unicodeScalars {
            let v = scalar.value
            // Control characters (C0, DEL, C1)
            if v <= 0x1F || (v >= 0x7F && v <= 0x9F) { continue }
            // Zero-width, LRM/RLM, line/paragraph separators
            if v == 0x200B || v == 0x200C || v == 0x200D || v == 0x200E || v == 0x200F { continue }
            if v == 0x2028 || v == 0x2029 || v == 0xFEFF { continue }
            // BiDi embeddings, overrides & isolates
            if (v >= 0x202A && v <= 0x202E) || (v >= 0x2066 && v <= 0x2069) { continue }
            scalars.append(scalar)
        }

        let cleaned = String(scalars)
        if let maxLength, cleaned.count > maxLength {
            return String(cleaned.prefix(maxLength))
        }
        return cleaned
    }

    static func sanitizeTitle(_ raw: String, maxLength: Int = maxTaskTitleLength) -> String {
        stripControlAndBiDi(raw, maxLength: maxLength)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sanitizeICodeInput(_ raw: String) -> String {
        stripControlAndBiDi(raw, maxLength: maxICodeInputLength)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    static func isValidICode(_ sanitizedUppercase: String) -> Bool {
        guard let regex = iCodeRegex else { return false }
        let range = NSRange(location: 0, length: (sanitizedUppercase as NSString).length)
        return regex.firstMatch(in: sanitizedUppercase, range: range) != nil
    }
}
