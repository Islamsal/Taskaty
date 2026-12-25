import Foundation

/// A single milestone step inside a progression task.
public struct ProgressionStep: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var isCompleted: Bool
    public var completedAt: Date?
    public var iconName: String?

    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        iconName: String? = nil
    ) {
        self.id = id
        self.title = TaskTextSanitizer.sanitize(title, maxLength: TaskTextSanitizer.maxStepTitleLength)
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.iconName = iconName
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case isCompleted
        case completedAt
        case iconName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        let rawTitle = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.title = TaskTextSanitizer.sanitize(rawTitle, maxLength: TaskTextSanitizer.maxStepTitleLength)
        self.isCompleted = (try? container.decodeIfPresent(Bool.self, forKey: .isCompleted)) ?? false
        self.completedAt = try? container.decodeIfPresent(Date.self, forKey: .completedAt)
        self.iconName = try? container.decodeIfPresent(String.self, forKey: .iconName)
    }
}
