import Foundation

/// Central text sanitization and validation utilities for TaskatyCore.
/// Strips ASCII control characters and Unicode Bidi override/isolate characters
/// that could spoof display order or corrupt logs/JSON rendering.
public enum TaskTextSanitizer {
    public static let maxTaskTitleLength: Int = 200
    public static let maxStepTitleLength: Int = 200
    public static let maxStepsPerTask: Int = 100

    /// Returns `true` if scalar is an ASCII control char (`0x00...0x1F`, `0x7F`) or
    /// a Unicode bidirectional override/isolate/embedding control (`U+202A...U+202E`,
    /// `U+2066...U+2069`, `U+200E`, `U+200F`, `U+061C`).
    private static func isForbiddenScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v <= 0x1F || v == 0x7F { return true }
        if (0x202A...0x202E).contains(v) { return true }
        if (0x2066...0x2069).contains(v) { return true }
        if v == 0x200E || v == 0x200F || v == 0x061C { return true }
        return false
    }

    /// Strips forbidden control/Bidi characters, optionally collapses line breaks/tabs to spaces,
    /// trims surrounding whitespace, and enforces `maxLength` in characters.
    public static func sanitize(
        _ raw: String,
        maxLength: Int? = nil,
        collapseWhitespaceControls: Bool = true
    ) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)

        for scalar in raw.unicodeScalars {
            let v = scalar.value
            if collapseWhitespaceControls && (v == 0x09 || v == 0x0A || v == 0x0D) {
                scalars.append(" ")
            } else if !isForbiddenScalar(scalar) {
                scalars.append(scalar)
            }
        }

        let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        if let maxLength, maxLength >= 0, trimmed.count > maxLength {
            return String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    /// Validates `TSK-XXXX-XX` invite code format (ASCII uppercase alphanumerics).
    public static func isValidICode(_ raw: String) -> Bool {
        let trimmed = sanitize(raw, maxLength: 32)
        let pattern = #"^TSK-[A-Z0-9]{4}-[A-Z0-9]{2}$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }

    /// Strict validation matching `AppSettings.generateICode()` unambiguous alphabet (`A-HJ-NP-Z2-9`).
    public static func isStrictICode(_ raw: String) -> Bool {
        let trimmed = sanitize(raw, maxLength: 32).uppercased()
        let pattern = #"^TSK-[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{2}$"#
        return trimmed.range(of: pattern, options: .regularExpression) != nil
    }
}
