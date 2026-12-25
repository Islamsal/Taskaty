import SwiftUI
import TaskatyCore

// MARK: - Task Customization Popover (Triggered by Notion-style `⋮⋮` Grip)

/// Smoked-glass inspector popover (~274pt wide) for adjusting a task's active period,
/// converting between standard and Progression modes, adding steps, renaming, or deleting.
public struct TaskCustomizationPopover: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let task: TaskItem
    public let store: TaskStore
    public let onRequestAddStep: (() -> Void)?
    public let onDismiss: () -> Void

    private var l10n: TaskatyL10n { TaskatyL10n(language) }

    @ViewState private var customHours: Int
    @ViewState private var editedTitle: String
    @ViewState private var isCustomExpanded: Bool
    @ViewState private var hoveredOption: String?
    @FocusState private var isTitleFocused: Bool

    public init(
        task: TaskItem,
        store: TaskStore,
        onRequestAddStep: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.task = task
        self.store = store
        self.onRequestAddStep = onRequestAddStep
        self.onDismiss = onDismiss

        if case .customHours(let hours) = task.period {
            _customHours = State(initialValue: hours)
            _isCustomExpanded = State(initialValue: true)
        } else {
            _customHours = State(initialValue: 6)
            _isCustomExpanded = State(initialValue: false)
        }
        _editedTitle = State(initialValue: task.title)
    }

    private var isCustomPeriod: Bool {
        if case .customHours = task.period { return true }
        return false
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Period Section
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.period)
                    .taskatySectionLabel(palette: palette)
                    .padding(.horizontal, 4)

                periodOptionRow(
                    id: "thisDay",
                    title: l10n.thisDay,
                    subtitle: l10n.isArabic ? "يتجدد عند منتصف الليل" : "Resets at 12:00 AM",
                    icon: "sun.max",
                    isSelected: task.period == .thisDay
                ) {
                    store.updateTaskPeriod(taskId: task.id, period: .thisDay)
                }

                periodOptionRow(
                    id: "24h",
                    title: l10n.twentyFourHours,
                    subtitle: l10n.isArabic ? "24 ساعة من البدء" : "Full 24h from start",
                    icon: "clock.arrow.circlepath",
                    isSelected: task.period == .twentyFourHours
                ) {
                    store.updateTaskPeriod(taskId: task.id, period: .twentyFourHours)
                }

                periodOptionRow(
                    id: "custom",
                    title: l10n.customHours,
                    subtitle: isCustomPeriod ? (l10n.isArabic ? "نشطة لـ \(customHours) س" : "Active for \(customHours)h") : (l10n.isArabic ? "اضبط 1 – 168 ساعة" : "Set 1h – 168h"),
                    icon: "timer",
                    isSelected: isCustomPeriod
                ) {
                    withAnimation(TaskatyMetrics.springSnappy) {
                        isCustomExpanded = true
                    }
                    store.updateTaskPeriod(taskId: task.id, period: .customHours(customHours))
                }

                if isCustomExpanded || isCustomPeriod {
                    customHoursStepper
                        .padding(.top, 2)
                }
            }

            sectionDivider

            // 2. Focus Section (Dynamic Island 25m Ambient Pulse)
            if !task.isCompleted || store.activeFocusSession?.taskId == task.id {
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.focusSection)
                        .taskatySectionLabel(palette: palette)
                        .padding(.horizontal, 4)

                    if let session = store.activeFocusSession, session.taskId == task.id {
                        actionRow(
                            id: "toggleFocusPause",
                            title: session.isPaused ? l10n.resumeFocus : l10n.pauseFocus,
                            icon: session.isPaused ? "play.fill" : "pause.fill",
                            tint: palette.textPrimary
                        ) {
                            store.togglePauseFocus()
                        }

                        actionRow(
                            id: "stopFocus",
                            title: l10n.stopFocus,
                            icon: "xmark.circle",
                            tint: palette.textSecondary
                        ) {
                            store.stopFocus()
                            onDismiss()
                        }
                    } else {
                        let isSwitching = store.activeFocusSession != nil
                        let focusTitle: String = {
                            if isSwitching {
                                return l10n.isArabic
                                    ? "نقل التركيز لهذه المهمة (25 د)"
                                    : "Switch Focus to This Task (25m)"
                            }
                            return l10n.focusInIsland25m
                        }()
                        actionRow(
                            id: "startFocus25",
                            title: focusTitle,
                            icon: "timer",
                            tint: palette.textPrimary
                        ) {
                            store.startFocus(taskId: task.id, durationMinutes: 25)
                            onDismiss()
                        }
                    }
                }

                sectionDivider
            }

            // 3. Progression Section
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.progressionBadge)
                    .taskatySectionLabel(palette: palette)
                    .padding(.horizontal, 4)

                if task.isProgression {
                    actionRow(
                        id: "addStep",
                        title: l10n.isArabic ? "إضافة خطوة" : "Add Step",
                        icon: "plus.circle",
                        tint: palette.textPrimary
                    ) {
                        onDismiss()
                        onRequestAddStep?()
                    }

                    actionRow(
                        id: "toStandard",
                        title: l10n.convertToSingleTask,
                        icon: "circle",
                        tint: palette.textSecondary
                    ) {
                        store.convertToNormalTask(taskId: task.id)
                        onDismiss()
                    }
                } else {
                    actionRow(
                        id: "toProgression",
                        title: l10n.setToProgression,
                        icon: "point.topleft.down.to.point.bottomright.curvepath",
                        tint: palette.textPrimary
                    ) {
                        store.convertToProgression(taskId: task.id)
                        onDismiss()
                        onRequestAddStep?()
                    }
                }
            }

            sectionDivider

            // 4. Rename & Delete Section
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.isArabic ? "المهمة" : "Task")
                    .taskatySectionLabel(palette: palette)
                    .padding(.horizontal, 4)

                TextField(l10n.isArabic ? "عنوان المهمة" : "Task title", text: $editedTitle)
                    .textFieldStyle(.plain)
                    .font(TaskatyTypography.stepTitle)
                    .foregroundStyle(palette.textPrimary)
                    .focused($isTitleFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                            .fill(palette.interactive)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                            .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                    }
                    .onSubmit {
                        commitRename()
                    }
                    .onChange(of: isTitleFocused) { _, focused in
                        if !focused {
                            commitRename()
                        }
                    }

                actionRow(
                    id: "delete",
                    title: l10n.isArabic ? "حذف المهمة" : "Delete Task",
                    icon: "trash",
                    tint: palette.danger
                ) {
                    let idToDelete = task.id
                    onDismiss()
                    DispatchQueue.main.async {
                        store.deleteTask(taskId: idToDelete)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 274)
        .smokedGlassSurface(cornerRadius: TaskatyMetrics.radiusPanel, elevated: true)
        .onDisappear {
            commitRename()
        }
    }

    // MARK: - Subviews

    private var sectionDivider: some View {
        Rectangle()
            .fill(palette.hairline)
            .frame(height: 1)
    }

    private func periodOptionRow(
        id: String,
        title: String,
        subtitle: String,
        icon: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredOption == id

        return Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(TaskatyTypography.stepTitle.weight(isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? palette.textPrimary : palette.textSecondary)

                    Text(subtitle)
                        .font(TaskatyTypography.micro)
                        .foregroundStyle(palette.textTertiary)
                }

                Spacer(minLength: 4)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.lightCore)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                    .fill(
                        isSelected
                            ? palette.activeNavTint
                            : (isHovered ? palette.interactive.opacity(0.65) : Color.clear)
                    )
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredOption = hovering ? id : (hoveredOption == id ? nil : hoveredOption)
            }
        }
    }

    private var customHoursStepper: some View {
        HStack(spacing: 8) {
            Text(l10n.isArabic ? "المدة" : "Duration")
                .font(TaskatyTypography.caption)
                .foregroundStyle(palette.textSecondary)

            Spacer(minLength: 4)

            Button {
                adjustCustomHours(by: -1)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(customHours > 1 ? palette.textPrimary : palette.textMuted)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.interactive)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .disabled(customHours <= 1)

            Text(l10n.isArabic ? "\(customHours) س" : "\(customHours)h")
                .font(TaskatyTypography.numeric)
                .foregroundStyle(palette.textPrimary)
                .frame(minWidth: 38, alignment: .center)

            Button {
                adjustCustomHours(by: 1)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(customHours < 168 ? palette.textPrimary : palette.textMuted)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.interactive)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.hairlineStrong, lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .disabled(customHours >= 168)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .fill(palette.panel)
        }
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 0.75)
        }
    }

    private func actionRow(
        id: String,
        title: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredOption == id

        return Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 18)

                Text(title)
                    .font(TaskatyTypography.stepTitle)
                    .foregroundStyle(tint)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusBadge, style: .continuous)
                    .fill(
                        isHovered
                            ? (id == "delete" ? palette.danger.opacity(0.12) : palette.interactive.opacity(0.75))
                            : Color.clear
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(TaskatyMetrics.easeHover) {
                hoveredOption = hovering ? id : (hoveredOption == id ? nil : hoveredOption)
            }
        }
    }

    // MARK: - Helpers

    private func adjustCustomHours(by delta: Int) {
        let next = min(
            max(customHours + delta, TaskPeriod.validCustomHoursRange.lowerBound),
            TaskPeriod.validCustomHoursRange.upperBound
        )
        customHours = next
        store.updateTaskPeriod(taskId: task.id, period: .customHours(next))
    }

    private func commitRename() {
        let sanitized = TaskTextSanitizer.sanitizeTitle(editedTitle)
        if !sanitized.isEmpty && sanitized != task.title {
            store.updateTaskTitle(taskId: task.id, title: sanitized)
            editedTitle = sanitized
        } else if sanitized.isEmpty {
            editedTitle = task.title
        }
    }
}
