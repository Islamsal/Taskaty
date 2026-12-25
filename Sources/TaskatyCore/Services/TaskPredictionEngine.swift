import Foundation

/// Pure, local, on-device predictive input engine for task titles.
/// Predicts nothing on cold start; learns strictly from tasks the user explicitly creates
/// and retains history across midnight resets.
public struct TaskPredictionEngine: Sendable {
    public static let defaultMaxEntries: Int = 500

    /// Produces a stable lowercased, single-spaced, trimmed lookup key.
    public static func normalizeKey(_ rawTitle: String) -> String {
        rawTitle
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }

    /// Trims leading whitespace while preserving trailing spaces so prefixes like `"review "`
    /// continue to match `"Review PRs"`.
    private static func trimLeadingWhitespace(_ rawInput: String) -> String {
        guard let firstNonWhitespace = rawInput.firstIndex(where: { !$0.isWhitespace }) else {
            return ""
        }
        return String(rawInput[firstNonWhitespace...])
    }

    /// Records a user-created task title into `history`, updating frequency, latest casing,
    /// and last-used timestamp. Prunes oldest/least-used entries beyond `maxEntries`.
    public static func record(
        title rawTitle: String,
        at now: Date = Date(),
        into history: inout [TaskTitleHistoryEntry],
        maxEntries: Int = defaultMaxEntries
    ) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let key = normalizeKey(trimmed)
        guard !key.isEmpty else { return }

        if let index = history.firstIndex(where: { $0.normalizedKey == key }) {
            history[index].title = trimmed
            history[index].useCount += 1
            history[index].lastUsedAt = now
        } else {
            history.append(
                TaskTitleHistoryEntry(
                    normalizedKey: key,
                    title: trimmed,
                    useCount: 1,
                    firstUsedAt: now,
                    lastUsedAt: now
                )
            )
        }

        let cap = max(1, maxEntries)
        if history.count > cap {
            history.sort { lhs, rhs in
                if lhs.useCount != rhs.useCount {
                    return lhs.useCount > rhs.useCount
                }
                return lhs.lastUsedAt > rhs.lastUsedAt
            }
            history.removeSubrange(cap...)
        }
    }

    /// Returns the best inline ghost-text prediction for `rawInput`, or `nil` on cold start,
    /// empty input, non-matching input, or exact full matches.
    public static func predict(
        for rawInput: String,
        history: [TaskTitleHistoryEntry],
        now: Date = Date()
    ) -> TaskTitlePrediction? {
        guard !history.isEmpty else { return nil }

        let prefix = trimLeadingWhitespace(rawInput)
        guard !prefix.isEmpty else { return nil }

        var bestEntry: TaskTitleHistoryEntry?
        var bestScore: Double = -.infinity

        for entry in history {
            let candidate = entry.title
            guard let range = candidate.range(of: prefix, options: [.anchored, .caseInsensitive]),
                  range.upperBound < candidate.endIndex else {
                continue
            }

            let score = rankingScore(for: entry, now: now)
            if let currentBest = bestEntry {
                if score > bestScore + 0.0001 {
                    bestEntry = entry
                    bestScore = score
                } else if abs(score - bestScore) <= 0.0001 && entry.lastUsedAt > currentBest.lastUsedAt {
                    bestEntry = entry
                    bestScore = score
                }
            } else {
                bestEntry = entry
                bestScore = score
            }
        }

        guard let best = bestEntry,
              let range = best.title.range(of: prefix, options: [.anchored, .caseInsensitive]),
              range.upperBound < best.title.endIndex else {
            return nil
        }

        let ghostSuffix = String(best.title[range.upperBound...])
        guard !ghostSuffix.isEmpty else { return nil }

        return TaskTitlePrediction(
            fullTitle: prefix + ghostSuffix,
            typedPrefix: prefix,
            ghostSuffix: ghostSuffix,
            canonicalTitle: best.title
        )
    }

    /// Ranks learned candidates by frequency + recency so repeated recent tasks surface first.
    private static func rankingScore(for entry: TaskTitleHistoryEntry, now: Date) -> Double {
        let frequencyScore = Double(entry.useCount) * 2.0
        guard entry.lastUsedAt <= now else {
            return frequencyScore
        }
        let ageDays = now.timeIntervalSince(entry.lastUsedAt) / 86_400.0
        let recencyBonus: Double
        if ageDays <= 1.0 {
            recencyBonus = 3.0
        } else if ageDays <= 7.0 {
            recencyBonus = 2.0
        } else if ageDays <= 30.0 {
            recencyBonus = 1.0
        } else {
            recencyBonus = 0.0
        }
        return frequencyScore + recencyBonus
    }
}
